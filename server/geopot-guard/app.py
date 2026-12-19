"""Geopot Guard — API zariadení pre mazanie Geopot OS na diaľku (DECISIONS D171, georgonr/gsec-os docs/STUDY-GUARD.md).

Verejne (cez kontajner geopot → https://geopot.eu/geopot/guard/v1/…), vlastný limit, nie limit administrácie:
  POST register | check | ack   telo = riadky kľúč=hodnota (UTF-8), hlavička X-Guard-Sig = ECDSA P-256/SHA-256
                                podpis tela kľúčom zariadenia z Android Keystore (verejný kľúč z registrácie)
  Odpoveď 200 = riadky + posledný riadok sig=<Ed25519 podpis všetkých predchádzajúcich bajtov kľúčom servera>.
  Chyby (4xx) sú nepodpísané – telefón ich nikdy nepovažuje za kontakt.

Interne (len sieť Docker gsec, nginx ich nepublikuje; Bearer token zo secrets): /internal/… pre administráciu
(zoznam, príkaz WIPE, zrušenie, premenovanie, odstránenie, auditný záznam, vlastník, lehota samomazania).

Lehota samomazania (D173, geopot-os G21): 1–90 dní, predvolene 14, nastavuje ju správca pre každé zariadenie.
Ide do každej odpovede register/check ako wipe_days + wipe_days_device + wipe_days_issued – v tej istej podpísanej
správe ako príkazy (Ed25519, viazané na zariadenie a na nonce požiadavky). Staré Guard (Fold 1.0) polia ignoruje
a má pevných 14 dní; nové hlási caps=wipe_days a lehotu, ktorá u neho práve platí (wipe_days).

D174 (ADMIN-DEVICES-UX): nový telefón je nepriradený (owner = ''), kým ho superadmin nepriradí; používatelia
zariadení (tabuľka device_users – iba títo sa dajú priradiť a smú do administrácie zariadení); odstránenie zo zoznamu
je iba príznak (status removed, ostáva v Histórii); väzba „ten istý telefón pred vymazaním“ (predecessor_id, návrh
kandidáta, potvrdzuje superadmin); audit s rolou iniciátora (by_role) a archívom testovacích záznamov (archived).

Dáta: /data/guard.sqlite (WAL) + každú hodinu konzistentná kópia /data/guard-backup.sqlite (nočná záloha na B2
zálohuje celý server/ okrem postgres a backups – D116).
"""
import asyncio
import base64
import hashlib
import json
import os
import re
import secrets
import sqlite3
import threading
import time
from collections import deque
from contextlib import contextmanager

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec, ed25519
from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse, PlainTextResponse, Response

DATA = os.environ.get("GUARD_DATA", "/data")
KEY_FILE = os.environ.get("GUARD_KEY", "/secrets/server-ed25519.pem")
TOKEN_FILE = os.environ.get("GUARD_ADMIN_TOKEN", "/secrets/admin_token")
DB_PATH = os.path.join(DATA, "guard.sqlite")

MAX_BODY = 32 * 1024
TS_WINDOW_MS = 30 * 24 * 3600 * 1000      # hodiny telefónu môžu byť zle (pred synchronizáciou); replay chránia nonce
NONCE_KEEP_MS = 31 * 24 * 3600 * 1000
CMD_LIFETIME_MS = 24 * 3600 * 1000        # appka odmietne príkaz platný dlhšie ako 24 h
DEFAULT_WIPE_DAYS = 14
MIN_WIPE_DAYS, MAX_WIPE_DAYS = 1, 90
DEFAULT_OWNER = os.environ.get("GUARD_DEFAULT_OWNER", "gg")   # vlastník záznamov spred D173 (migrácia)
UNASSIGNED = ""                                              # D174: nový telefón nemá vlastníka, kým ho gg nepriradí
LINK_WINDOW_MS = 30 * 86400000                               # návrh predchodcu: zmazaný najviac 30 dní pred registráciou
ROLES = ("admin", "user")                                    # kto spustil akciu v administrácii (posiela admin)
OWNER_RE = re.compile(r"^[a-z0-9._=/-]{1,64}$")              # localpart Matrix účtu
GRACE_MS = 3600 * 1000                                       # telefón: hodina milosti po prekročení lehoty
CHECK_MIN_INTERVAL_S = 15                 # jedno zariadenie najviac raz za 15 s
REGISTER_LIMIT_PER_HOUR = 30              # nové registrácie spolu (ochrana pred zaplavením)
HEX32 = re.compile(r"^[0-9a-f]{32}$")
KEYRE = re.compile(r"^[a-z0-9_]+$")

app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)
_lock = threading.Lock()
_last_check: dict[str, float] = {}
_registrations: deque = deque()


def now_ms() -> int:
    return int(time.time() * 1000)


# ------------------------------------------------------------------ úložisko
def db() -> sqlite3.Connection:
    c = sqlite3.connect(DB_PATH, timeout=10, isolation_level=None)
    c.row_factory = sqlite3.Row
    c.execute("pragma journal_mode=wal")
    c.execute("pragma foreign_keys=on")
    return c


@contextmanager
def dbc():
    c = db()
    try:
        yield c
    finally:
        c.close()


def init_db():
    os.makedirs(DATA, exist_ok=True)
    with dbc() as c:
        c.executescript("""
        create table if not exists devices (
            id text primary key, pubkey text not null, name text not null, model text, product text,
            build text, fingerprint text, sdk text, strongbox integer, app_version text, attestation text,
            registered_at integer not null, last_contact integer, status text not null default 'active');
        create table if not exists commands (
            id text primary key, device_id text not null references devices(id) on delete cascade,
            type text not null, nonce text not null, issued integer not null, expires integer not null,
            status text not null, created_by text not null, created_at integer not null,
            delivered_at integer, executed_at integer, cancelled_by text, cancelled_at integer);
        create table if not exists nonces (device_id text not null, nonce text not null, ts integer not null,
            primary key (device_id, nonce));
        create table if not exists audit (id integer primary key autoincrement, ts integer not null,
            actor text not null, action text not null, device_id text, details text);
        create index if not exists commands_device on commands(device_id, status);
        """)
        # D173: vlastník, lehota samomazania, dátum zmazania (migrácia existujúcej DB – iba pridanie stĺpcov)
        have = {r["name"] for r in c.execute("pragma table_info(devices)")}
        for col, ddl in (("owner", f"text not null default '{DEFAULT_OWNER}'"),
                         ("wipe_days", f"integer not null default {DEFAULT_WIPE_DAYS}"),
                         ("wipe_days_issued", "integer"),
                         ("wipe_days_sent", "integer"),
                         ("supports_wipe_days", "integer not null default 0"),
                         ("reported_wipe_days", "integer"),
                         ("wiped_at", "integer")):
            if col not in have:
                c.execute(f"alter table devices add column {col} {ddl}")
        c.execute("update devices set wiped_at=(select max(executed_at) from commands where device_id=devices.id "
                  "and status='executed') where status='wiped' and wiped_at is null")
        # D174: predchodca, odstránenie ako príznak, odmietnuté návrhy predchodcu; rola iniciátora a archív v audite
        have = {r["name"] for r in c.execute("pragma table_info(devices)")}
        for col, ddl in (("predecessor_id", "text"), ("removed_at", "integer"), ("link_rejected", "text")):
            if col not in have:
                c.execute(f"alter table devices add column {col} {ddl}")
        have = {r["name"] for r in c.execute("pragma table_info(audit)")}
        for col, ddl in (("by_role", "text"), ("archived", "integer not null default 0")):
            if col not in have:
                c.execute(f"alter table audit add column {col} {ddl}")
        c.execute("update audit set by_role='device' where actor='device' and by_role is null")
        c.execute("create table if not exists device_users (name text primary key, added_at integer not null, "
                  "added_by text not null)")


def audit(c, actor: str, action: str, device_id: str | None = None, *, role: str | None = None, **details):
    """role = kto akciu spustil: device (telefón), admin (správca), user (používateľ sám), auto."""
    if role is None and actor == "device":
        role = "device"
    c.execute("insert into audit (ts, actor, action, device_id, details, by_role) values (?,?,?,?,?,?)",
              (now_ms(), actor, action, device_id, json.dumps(details, ensure_ascii=False) if details else None, role))


def backup_snapshot():
    tmp = os.path.join(DATA, "guard-backup.sqlite.tmp")
    src = db()
    try:
        dst = sqlite3.connect(tmp)
        src.backup(dst)
        dst.close()
        os.replace(tmp, os.path.join(DATA, "guard-backup.sqlite"))
    finally:
        src.close()


# ------------------------------------------------------------------ kryptografia
_server_key: ed25519.Ed25519PrivateKey | None = None


def server_key() -> ed25519.Ed25519PrivateKey:
    global _server_key
    if _server_key is None:
        with open(KEY_FILE, "rb") as f:
            k = serialization.load_pem_private_key(f.read(), password=None)
        if not isinstance(k, ed25519.Ed25519PrivateKey):
            raise RuntimeError("kľúč servera nie je Ed25519")
        _server_key = k
    return _server_key


def wire_encode(fields: dict) -> str:
    out = []
    for k, v in fields.items():
        v = "" if v is None else str(v)
        if not KEYRE.match(k) or "\n" in v or "\r" in v:
            raise ValueError(k)
        out.append(f"{k}={v}\n")
    return "".join(out)


def wire_parse(text: str) -> dict:
    if not text.endswith("\n"):
        raise ValueError("koniec")
    m = {}
    for line in text[:-1].split("\n"):
        k, sep, v = line.partition("=")
        if not sep or not KEYRE.match(k) or k in m:
            raise ValueError("riadok")
        m[k] = v
    return m


def signed(fields: dict) -> Response:
    payload = wire_encode(fields).encode()
    sig = base64.b64encode(server_key().sign(payload)).decode()
    return Response(payload + f"sig={sig}\n".encode(), media_type="text/plain; charset=utf-8",
                    headers={"Cache-Control": "no-store"})


def verify_device(pub_b64: str, body: bytes, sig_b64: str) -> bool:
    try:
        pub = serialization.load_der_public_key(base64.b64decode(pub_b64, validate=True))
        if not isinstance(pub, ec.EllipticCurvePublicKey) or pub.curve.name != "secp256r1":
            return False
        pub.verify(base64.b64decode(sig_b64, validate=True), body, ec.ECDSA(hashes.SHA256()))
        return True
    except (InvalidSignature, ValueError, TypeError):
        return False


def err(code: int, reason: str) -> PlainTextResponse:
    return PlainTextResponse(reason + "\n", status_code=code, headers={"Cache-Control": "no-store"})


# ------------------------------------------------------------------ API zariadení
async def read_request(req: Request, op: str):
    """Spoločné overenie: veľkosť, formát, verzia, op, ID, čas a nonce. Vracia (fields, body) alebo Response."""
    body = await req.body()
    if len(body) > MAX_BODY:
        return err(413, "too_large")
    try:
        f = wire_parse(body.decode("utf-8"))
    except (UnicodeDecodeError, ValueError):
        return err(400, "malformed")
    if f.get("v") != "1" or f.get("op") != op:
        return err(400, "version_or_op")
    if not HEX32.match(f.get("device", "")) or not HEX32.match(f.get("nonce", "")):
        return err(400, "malformed")
    try:
        ts = int(f.get("ts", ""))
    except ValueError:
        return err(400, "malformed")
    if abs(ts - now_ms()) > TS_WINDOW_MS:
        return err(400, "clock")
    if not req.headers.get("x-guard-sig"):
        return err(401, "unsigned")
    return f, body


def use_nonce(c, device_id: str, nonce: str) -> bool:
    try:
        c.execute("insert into nonces (device_id, nonce, ts) values (?,?,?)", (device_id, nonce, now_ms()))
        return True
    except sqlite3.IntegrityError:
        return False


def base_response(op: str, f: dict) -> dict:
    return {"v": "1", "op": op, "device": f["device"], "req_nonce": f["nonce"], "server_time": now_ms(), "result": "ok"}


def caps_update(c, dev: str, f: dict):
    """Čo hlási telefón: podpora lehoty a lehota, ktorá u neho práve platí (pred spracovaním tejto odpovede)."""
    if "wipe_days" not in (f.get("caps") or "").split(","):
        return
    rep_days = f.get("wipe_days", "")
    rep_days = int(rep_days) if rep_days.isdigit() and MIN_WIPE_DAYS <= int(rep_days) <= MAX_WIPE_DAYS else None
    c.execute("update devices set supports_wipe_days=1, reported_wipe_days=? where id=?", (rep_days, dev))


def add_policy(c, resp: dict, dev: str):
    """Lehota do podpísanej odpovede (+ zapamätať, čo sa poslalo – podľa toho sa počíta termín zmazania)."""
    d = c.execute("select wipe_days, wipe_days_issued, registered_at from devices where id=?", (dev,)).fetchone()
    resp.update(wipe_days=d["wipe_days"], wipe_days_device=dev, wipe_days_issued=d["wipe_days_issued"] or d["registered_at"])
    c.execute("update devices set wipe_days_sent=? where id=?", (d["wipe_days"], dev))


@app.post("/geopot/guard/v1/register")
async def register(req: Request):
    r = await read_request(req, "register")
    if isinstance(r, Response):
        return r
    f, body = r
    if not verify_device(f.get("pub", ""), body, req.headers["x-guard-sig"]):
        return err(401, "bad_signature")
    dev = f["device"]
    with _lock, dbc() as c:
        row = c.execute("select pubkey, status from devices where id=?", (dev,)).fetchone()
        if row and row["pubkey"] != f["pub"]:
            audit(c, "device", "register_conflict", dev)
            return err(409, "device_exists")
        if not row:
            t = time.time()
            while _registrations and _registrations[0] < t - 3600:
                _registrations.popleft()
            if len(_registrations) >= REGISTER_LIMIT_PER_HOUR:
                return err(429, "rate_limited")
            _registrations.append(t)
        if not use_nonce(c, dev, f["nonce"]):
            return err(409, "replay")
        model = (f.get("model") or "?")[:80]
        info = (model, (f.get("product") or "")[:40], (f.get("build") or "")[:40], (f.get("fingerprint") or "")[:200],
                (f.get("sdk") or "")[:8], 1 if f.get("strongbox") == "1" else 0, (f.get("app_version") or "")[:20],
                (f.get("attestation") or "")[:24000])
        if row:
            c.execute("update devices set model=?, product=?, build=?, fingerprint=?, sdk=?, strongbox=?, app_version=?, "
                      "attestation=?, last_contact=? where id=?", info + (now_ms(), dev))
            if row["status"] == "removed":          # odstránený zo zoznamu a znova sa ozval → späť medzi aktívne
                c.execute("update devices set status='active', removed_at=null where id=?", (dev,))
            audit(c, "device", "reregister", dev, was_removed=row["status"] == "removed")
        else:
            t0 = now_ms()
            c.execute("insert into devices (id, pubkey, name, model, product, build, fingerprint, sdk, strongbox, "
                      "app_version, attestation, registered_at, last_contact, owner, wipe_days, wipe_days_issued) "
                      "values (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                      (dev, f["pub"], model) + info + (t0, t0, UNASSIGNED, DEFAULT_WIPE_DAYS, t0))
            audit(c, "device", "register", dev, model=model, build=info[2], strongbox=info[5], owner=UNASSIGNED,
                  wipe_days=DEFAULT_WIPE_DAYS)
        caps_update(c, dev, f)
        resp = base_response("register", f)
        add_policy(c, resp, dev)
    return signed(resp)


def load_device(c, dev: str, body: bytes, sig: str):
    row = c.execute("select * from devices where id=?", (dev,)).fetchone()
    if not row or row["status"] == "removed":   # odstránený = ako neexistujúci (telefón sa zaregistruje znova)
        return None, err(410, "unknown_device")
    if not verify_device(row["pubkey"], body, sig):
        audit(c, "device", "bad_signature", dev)
        return None, err(401, "bad_signature")
    return row, None


@app.post("/geopot/guard/v1/check")
async def check(req: Request):
    r = await read_request(req, "check")
    if isinstance(r, Response):
        return r
    f, body = r
    dev = f["device"]
    with _lock, dbc() as c:
        row, e = load_device(c, dev, body, req.headers["x-guard-sig"])
        if e:
            return e
        t = time.time()
        if t - _last_check.get(dev, 0) < CHECK_MIN_INTERVAL_S:
            return err(429, "rate_limited")
        _last_check[dev] = t
        if not use_nonce(c, dev, f["nonce"]):
            return err(409, "replay")
        now = now_ms()
        c.execute("update devices set last_contact=?, build=coalesce(?, build), app_version=coalesce(?, app_version) "
                  "where id=?", (now, (f.get("build") or None), (f.get("app_version") or "")[:20] or None, dev))
        c.execute("update commands set status='expired' where device_id=? and status in ('pending','delivered') "
                  "and expires<=?", (dev, now))
        cmd = c.execute("select * from commands where device_id=? and status in ('pending','delivered') "
                        "order by created_at limit 1", (dev,)).fetchone()
        caps_update(c, dev, f)
        resp = base_response("check", f)
        add_policy(c, resp, dev)
        if cmd:
            resp.update(cmd_id=cmd["id"], cmd_type=cmd["type"], cmd_device=dev, cmd_issued=cmd["issued"],
                        cmd_expires=cmd["expires"], cmd_nonce=cmd["nonce"])
            if cmd["status"] == "pending":
                c.execute("update commands set status='delivered', delivered_at=? where id=?", (now, cmd["id"]))
                audit(c, "device", "command_delivered", dev, command=cmd["id"])
    return signed(resp)


@app.post("/geopot/guard/v1/ack")
async def ack(req: Request):
    r = await read_request(req, "ack")
    if isinstance(r, Response):
        return r
    f, body = r
    dev = f["device"]
    with _lock, dbc() as c:
        row, e = load_device(c, dev, body, req.headers["x-guard-sig"])
        if e:
            return e
        if not use_nonce(c, dev, f["nonce"]):
            return err(409, "replay")
        cmd = c.execute("select * from commands where id=? and device_id=?", (f.get("cmd", ""), dev)).fetchone()
        if not cmd or cmd["nonce"] != f.get("cmd_nonce"):
            audit(c, "device", "ack_unknown_command", dev, command=f.get("cmd", "")[:64])
            return err(404, "unknown_command")
        if cmd["status"] in ("delivered", "pending"):
            c.execute("update commands set status='executed', executed_at=? where id=?", (now_ms(), cmd["id"]))
            c.execute("update devices set status='wiped', wiped_at=? where id=?", (now_ms(), dev))
            audit(c, "device", "command_executed", dev, command=cmd["id"])
    resp = base_response("ack", f)
    resp["cmd"] = cmd["id"]
    return signed(resp)


# ------------------------------------------------------------------ interné API pre administráciu
def authorized(req: Request) -> bool:
    try:
        with open(TOKEN_FILE) as fh:
            tok = fh.read().strip()
    except OSError:
        return False
    got = req.headers.get("authorization", "")
    return bool(tok) and secrets.compare_digest(got, "Bearer " + tok)


def iso(ms):
    return None if ms is None else time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(ms / 1000))


@app.middleware("http")
async def internal_guard(req: Request, call_next):
    if req.url.path.startswith("/internal/") and not authorized(req):
        return JSONResponse({"error": "unauthorized"}, status_code=401)
    return await call_next(req)


def device_view(c, d) -> dict:
    now = now_ms()
    cmds = [dict(x) for x in c.execute("select id, type, status, issued, expires, created_by, created_at, delivered_at, "
                                       "executed_at, cancelled_by, cancelled_at from commands where device_id=? "
                                       "order by created_at desc limit 5", (d["id"],))]
    for x in cmds:
        if x["status"] in ("pending", "delivered") and x["expires"] <= now:
            x["status"] = "expired"
    supports = bool(d["supports_wipe_days"])
    # lehota, ktorá v telefóne platí od posledného kontaktu: nové Guard prevzalo hodnotu z poslednej odpovede,
    # staré Guard (Fold 1.0) má pevných 14 dní
    eff = (d["wipe_days_sent"] or d["wipe_days"]) if supports else DEFAULT_WIPE_DAYS
    deadline = None
    if d["status"] == "active" and d["last_contact"] is not None:
        deadline = d["last_contact"] + eff * 86400000 + GRACE_MS
    return {"id": d["id"], "name": d["name"], "model": d["model"], "product": d["product"], "build": d["build"],
            "sdk": d["sdk"], "strongbox": bool(d["strongbox"]), "app_version": d["app_version"],
            "registered_at": iso(d["registered_at"]), "last_contact": iso(d["last_contact"]),
            "offline_days": None if d["last_contact"] is None else round((now - d["last_contact"]) / 86400000, 1),
            "offline_minutes": None if d["last_contact"] is None else int((now - d["last_contact"]) / 60000),
            "status": d["status"], "wiped_at": iso(d["wiped_at"]), "owner": d["owner"],
            "wipe_days": d["wipe_days"], "wipe_days_effective": eff, "supports_wipe_days": supports,
            "reported_wipe_days": d["reported_wipe_days"],
            "wipe_days_pending": supports and d["wipe_days_sent"] != d["wipe_days"],
            "wipe_deadline": iso(deadline), "commands": cmds,
            "registered_ms": d["registered_at"], "removed_at": iso(d["removed_at"]),
            "predecessor_id": d["predecessor_id"],
            "successor_id": (c.execute("select id from devices where predecessor_id=? limit 1", (d["id"],)).fetchone() or {"id": None})["id"],
            "link_candidate": link_candidate(c, d)}


def link_candidate(c, d):
    """Návrh „ten istý telefón pred vymazaním“: po vymazaní má telefón nový kľúč aj ID, preto iba podľa modelu a času –
    zmazaný telefón toho istého modelu najviac 30 dní pred registráciou, bez nasledovníka, neodmietnutý. Potvrdzuje gg."""
    if d["status"] != "active" or d["predecessor_id"]:
        return None
    rejected = set(json.loads(d["link_rejected"] or "[]"))
    for x in c.execute("select id, name, owner, wiped_at from devices where status='wiped' and model=? and id<>? "
                       "and wiped_at is not null and wiped_at<=? and wiped_at>=? "
                       "and id not in (select predecessor_id from devices where predecessor_id is not null) "
                       "order by wiped_at desc", (d["model"], d["id"], d["registered_at"], d["registered_at"] - LINK_WINDOW_MS)):
        if x["id"] not in rejected:
            return {"id": x["id"], "name": x["name"], "owner": x["owner"], "wiped_at": iso(x["wiped_at"])}
    return None


@app.get("/internal/devices")
async def list_devices(owner: str = ""):
    """Všetky zariadenia; s ?owner=X iba zariadenia daného vlastníka (administrácia pre bežného používateľa)."""
    with dbc() as c:
        if owner:
            rows = c.execute("select * from devices where owner=? order by registered_at desc", (owner,))
        else:
            rows = c.execute("select * from devices order by registered_at desc")
        return {"devices": [device_view(c, d) for d in rows]}


def owner_mismatch(d, j: dict) -> bool:
    """Obrana do hĺbky: ak administrácia pošle owner (bežný používateľ), cudzie zariadenie = 404."""
    want = j.get("owner")
    return want is not None and str(want) != d["owner"]


def role_of(j: dict) -> str | None:
    r = j.get("actor_role")
    return r if r in ROLES else None


async def jbody(req: Request) -> dict:
    try:
        j = await req.json()
        return j if isinstance(j, dict) else {}
    except ValueError:
        return {}


@app.post("/internal/devices/{dev}/wipe")
async def create_wipe(dev: str, req: Request):
    j = await jbody(req)
    actor = str(j.get("actor", ""))[:64]
    if not actor:
        return JSONResponse({"error": "actor"}, status_code=400)
    with _lock, dbc() as c:
        d = c.execute("select * from devices where id=?", (dev,)).fetchone()
        if not d or owner_mismatch(d, j):
            return JSONResponse({"error": "unknown_device"}, status_code=404)
        if d["status"] != "active":
            return JSONResponse({"error": "not_active"}, status_code=409)
        if str(j.get("confirm_name", "")) != d["name"]:
            audit(c, actor, "wipe_confirm_mismatch", dev, role=role_of(j))
            return JSONResponse({"error": "confirm_name"}, status_code=400)
        now = now_ms()
        open_cmd = c.execute("select id from commands where device_id=? and status in ('pending','delivered') "
                             "and expires>?", (dev, now)).fetchone()
        if open_cmd:
            return JSONResponse({"error": "command_exists", "command": open_cmd["id"]}, status_code=409)
        cid = "c" + secrets.token_hex(8)
        c.execute("insert into commands (id, device_id, type, nonce, issued, expires, status, created_by, created_at) "
                  "values (?,?,?,?,?,?,?,?,?)", (cid, dev, "WIPE", secrets.token_hex(16), now, now + CMD_LIFETIME_MS,
                                                 "pending", actor, now))
        audit(c, actor, "wipe_requested", dev, role=role_of(j), command=cid, name=d["name"])
    return {"command": cid, "expires": iso(now + CMD_LIFETIME_MS)}


@app.post("/internal/commands/{cid}/cancel")
async def cancel(cid: str, req: Request):
    j = await jbody(req)
    actor = str(j.get("actor", ""))[:64]
    if not actor:
        return JSONResponse({"error": "actor"}, status_code=400)
    with _lock, dbc() as c:
        cmd = c.execute("select c.*, d.owner from commands c join devices d on d.id=c.device_id where c.id=?",
                        (cid,)).fetchone()
        if not cmd or owner_mismatch(cmd, j):
            return JSONResponse({"error": "unknown_command"}, status_code=404)
        if cmd["status"] != "pending":
            return JSONResponse({"error": "not_pending", "status": cmd["status"]}, status_code=409)
        c.execute("update commands set status='cancelled', cancelled_by=?, cancelled_at=? where id=? and status='pending'",
                  (actor, now_ms(), cid))
        audit(c, actor, "wipe_cancelled", cmd["device_id"], role=role_of(j), command=cid)
    return {"ok": True}


@app.post("/internal/devices/{dev}/rename")
async def rename(dev: str, req: Request):
    j = await jbody(req)
    actor = str(j.get("actor", ""))[:64]
    name = " ".join(str(j.get("name", "")).split())[:60]
    if not actor or not name:
        return JSONResponse({"error": "name"}, status_code=400)
    with _lock, dbc() as c:
        d = c.execute("select name from devices where id=?", (dev,)).fetchone()
        if not d:
            return JSONResponse({"error": "unknown_device"}, status_code=404)
        c.execute("update devices set name=? where id=?", (name, dev))
        audit(c, actor, "rename", dev, role=role_of(j), old=d["name"], new=name)
    return {"ok": True}


@app.post("/internal/devices/{dev}/wipe_days")
async def set_wipe_days(dev: str, req: Request):
    """Lehota samomazania 1–90 dní (iba superadmin – kontroluje administrácia). Telefón ju prevezme pri ďalšej kontrole."""
    j = await jbody(req)
    actor = str(j.get("actor", ""))[:64]
    days = j.get("days")
    if isinstance(days, str) and days.strip().isdigit():
        days = int(days.strip())
    if not actor or not isinstance(days, int) or isinstance(days, bool) or not MIN_WIPE_DAYS <= days <= MAX_WIPE_DAYS:
        return JSONResponse({"error": "days"}, status_code=400)
    with _lock, dbc() as c:
        d = c.execute("select wipe_days from devices where id=?", (dev,)).fetchone()
        if not d:
            return JSONResponse({"error": "unknown_device"}, status_code=404)
        c.execute("update devices set wipe_days=?, wipe_days_issued=? where id=?", (days, now_ms(), dev))
        audit(c, actor, "wipe_days_set", dev, role=role_of(j), old=d["wipe_days"], new=days)
    return {"ok": True}


@app.post("/internal/devices/{dev}/owner")
async def set_owner(dev: str, req: Request):
    """Priradenie zariadenia používateľovi gsec (localpart; existenciu účtu overuje administrácia)."""
    j = await jbody(req)
    actor, owner = str(j.get("actor", ""))[:64], str(j.get("owner", "")).strip()
    if not actor or not OWNER_RE.match(owner):
        return JSONResponse({"error": "owner"}, status_code=400)
    with _lock, dbc() as c:
        d = c.execute("select owner from devices where id=?", (dev,)).fetchone()
        if not d:
            return JSONResponse({"error": "unknown_device"}, status_code=404)
        c.execute("update devices set owner=? where id=?", (owner, dev))
        audit(c, actor, "assign", dev, role=role_of(j), old=d["owner"], new=owner)
    return {"ok": True}


@app.post("/internal/devices/{dev}/remove")
async def remove(dev: str, req: Request):
    """D174: odstránenie zo zoznamu je iba príznak – záznam ostáva v Histórii (dohľadateľnosť)."""
    j = await jbody(req)
    actor = str(j.get("actor", ""))[:64]
    if not actor:
        return JSONResponse({"error": "actor"}, status_code=400)
    with _lock, dbc() as c:
        d = c.execute("select name, status from devices where id=?", (dev,)).fetchone()
        if not d or d["status"] == "removed":
            return JSONResponse({"error": "unknown_device"}, status_code=404)
        if c.execute("select 1 from commands where device_id=? and status='pending'", (dev,)).fetchone():
            return JSONResponse({"error": "command_pending"}, status_code=409)
        c.execute("update devices set status='removed', removed_at=? where id=?", (now_ms(), dev))
        c.execute("delete from nonces where device_id=?", (dev,))
        audit(c, actor, "remove", dev, role=role_of(j), name=d["name"], was=d["status"])
    return {"ok": True}


TEST_AUDIT_WHERE = ("(actor like 'claude-test%' or actor like 'claude (test%' or device_id in "
                    "(select device_id from audit where action='register' and details like '%Geopot probe%'))")


@app.get("/internal/audit")
async def audit_log(req: Request, limit: int = 200, actor: str = "", action: str = "", since: int = 0, until: int = 0,
                    archived: int = 0):
    """Filtre: device (aj viackrát), actor, action (čiarkou), since/until (ms), archived=1 = archív testov."""
    where, args = ["a.archived=?"], [1 if archived else 0]
    devs = [x for x in req.query_params.getlist("device") if HEX32.match(x)]
    if req.query_params.getlist("device"):
        where.append(f"a.device_id in ({','.join('?' * len(devs)) or 'null'})")
        args += devs
    if actor:
        where.append("a.actor=?"); args.append(actor[:64])
    acts = [x for x in action.split(",") if KEYRE.match(x)]
    if action:
        where.append(f"a.action in ({','.join('?' * len(acts)) or 'null'})"); args += acts
    if since:
        where.append("a.ts>=?"); args.append(since)
    if until:
        where.append("a.ts<?"); args.append(until)
    with dbc() as c:
        rows = c.execute("select a.id, a.ts, a.actor, a.action, a.device_id, a.details, a.by_role, d.name, d.model "
                         "from audit a left join devices d on d.id=a.device_id where " + " and ".join(where) +
                         " order by a.id desc limit ?", args + [max(1, min(limit, 1000))])
        out = [{"id": r["id"], "ts": iso(r["ts"]), "ms": r["ts"], "actor": r["actor"], "action": r["action"],
                "device": r["device_id"], "name": r["name"], "model": r["model"], "by_role": r["by_role"],
                "details": json.loads(r["details"]) if r["details"] else {}} for r in rows]
        tests = c.execute(f"select count(*) from audit where archived=0 and {TEST_AUDIT_WHERE}").fetchone()[0]
        n_arch = c.execute("select count(*) from audit where archived=1").fetchone()[0]
        return {"audit": out, "tests_pending": tests, "archived_count": n_arch}


@app.post("/internal/audit/archive_tests")
async def archive_tests(req: Request):
    """Testovacie záznamy (claude-test…, Geopot probe) do archívu – nemažú sa; samotná archivácia ide do auditu."""
    j = await jbody(req)
    actor = str(j.get("actor", ""))[:64]
    if not actor:
        return JSONResponse({"error": "actor"}, status_code=400)
    with _lock, dbc() as c:
        n = c.execute(f"update audit set archived=1 where archived=0 and {TEST_AUDIT_WHERE}").rowcount
        if n:
            audit(c, actor, "archive_tests", role=role_of(j), count=n)
    return {"archived": n}


# ------------------------------------------------------------------ D174: používatelia zariadení, predchodca
@app.get("/internal/device_users")
async def device_users():
    with dbc() as c:
        rows = c.execute("select u.name, u.added_at, u.added_by, (select count(*) from devices d where d.owner=u.name "
                         "and d.status='active') n from device_users u order by u.name")
        users = [{"name": r["name"], "added_at": iso(r["added_at"]), "added_by": r["added_by"], "devices": r["n"]} for r in rows]
        counts = {r["owner"]: r["n"] for r in c.execute("select owner, count(*) n from devices where status='active' "
                                                          "and owner<>'' group by owner")}
        return {"users": users, "active_devices_by_owner": counts}


@app.post("/internal/device_users/{name}")
async def set_device_user(name: str, req: Request):
    """enabled=true pridá, false odoberie – odobrať nejde, kým má priradené aktívne telefóny (409 has_devices)."""
    j = await jbody(req)
    actor = str(j.get("actor", ""))[:64]
    if not actor or not OWNER_RE.match(name) or not isinstance(j.get("enabled"), bool):
        return JSONResponse({"error": "bad_request"}, status_code=400)
    with _lock, dbc() as c:
        have = c.execute("select 1 from device_users where name=?", (name,)).fetchone() is not None
        if j["enabled"]:
            if not have:
                c.execute("insert into device_users (name, added_at, added_by) values (?,?,?)", (name, now_ms(), actor))
                audit(c, actor, "device_user_add", role=role_of(j), user=name)
            return {"ok": True}
        devs = [r["name"] for r in c.execute("select name from devices where owner=? and status='active'", (name,))]
        if devs:
            return JSONResponse({"error": "has_devices", "devices": devs}, status_code=409)
        if have:
            c.execute("delete from device_users where name=?", (name,))
            audit(c, actor, "device_user_remove", role=role_of(j), user=name)
    return {"ok": True}


@app.post("/internal/devices/{dev}/link")
async def link_predecessor(dev: str, req: Request):
    """Potvrdenie „ten istý telefón pred vymazaním“ (superadmin); assign=true priradí vlastníka predchodcu."""
    j = await jbody(req)
    actor, pred = str(j.get("actor", ""))[:64], str(j.get("predecessor", ""))
    if not actor or not HEX32.match(pred):
        return JSONResponse({"error": "bad_request"}, status_code=400)
    with _lock, dbc() as c:
        d = c.execute("select * from devices where id=?", (dev,)).fetchone()
        p = c.execute("select * from devices where id=?", (pred,)).fetchone()
        if not d or not p:
            return JSONResponse({"error": "unknown_device"}, status_code=404)
        cand = link_candidate(c, d)
        if not cand or cand["id"] != pred:
            return JSONResponse({"error": "not_candidate"}, status_code=409)
        c.execute("update devices set predecessor_id=? where id=?", (pred, dev))
        audit(c, actor, "link", dev, role=role_of(j), predecessor=pred, predecessor_name=p["name"])
        if j.get("assign") is True and p["owner"] and p["owner"] != d["owner"]:
            c.execute("update devices set owner=? where id=?", (p["owner"], dev))
            audit(c, actor, "assign", dev, role=role_of(j), old=d["owner"], new=p["owner"])
    return {"ok": True}


@app.post("/internal/devices/{dev}/link_reject")
async def link_reject(dev: str, req: Request):
    j = await jbody(req)
    actor, cand = str(j.get("actor", ""))[:64], str(j.get("candidate", ""))
    if not actor or not HEX32.match(cand):
        return JSONResponse({"error": "bad_request"}, status_code=400)
    with _lock, dbc() as c:
        d = c.execute("select link_rejected from devices where id=?", (dev,)).fetchone()
        if not d:
            return JSONResponse({"error": "unknown_device"}, status_code=404)
        rej = sorted(set(json.loads(d["link_rejected"] or "[]")) | {cand})
        c.execute("update devices set link_rejected=? where id=?", (json.dumps(rej), dev))
        audit(c, actor, "link_rejected", dev, role=role_of(j), candidate=cand)
    return {"ok": True}


@app.post("/internal/audit")
async def audit_add(req: Request):
    """Záznam od správcu (napr. výsledok testu mazania naostro)."""
    j = await jbody(req)
    actor, action = str(j.get("actor", ""))[:64], str(j.get("action", ""))[:64]
    if not actor or not re.match(r"^[a-z_]+$", action):
        return JSONResponse({"error": "actor_action"}, status_code=400)
    with dbc() as c:
        dev = str(j.get("device") or "")[:32] or None
        audit(c, actor, action, dev, role=role_of(j), note=str(j.get("note", ""))[:500])
    return {"ok": True}


@app.get("/healthz")
async def healthz():
    server_key()
    with dbc() as c:
        c.execute("select 1").fetchone()
    return PlainTextResponse("ok")


async def _housekeeping():
    while True:
        try:
            with dbc() as c:
                c.execute("delete from nonces where ts<?", (now_ms() - NONCE_KEEP_MS,))
            backup_snapshot()
        except Exception as e:   # noqa: BLE001 – ďalší pokus o hodinu
            print("housekeeping:", e, flush=True)
        await asyncio.sleep(3600)


@app.on_event("startup")
async def _start():
    init_db()
    server_key()
    asyncio.create_task(_housekeeping())
