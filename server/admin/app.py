"""gSec admin — member and report management at https://<APP_DOMAIN>/admin (DECISIONS D56, D87, D88).

- sign-in only via MAS (OIDC authorization code + PKCE), access only for accounts with the admin right in MAS
- registration is open (MAS + hCaptcha, D88) — no invites or registration tokens any more
- locking = MAS lock/unlock (+ locked flag in Synapse, like scripts/members.sh)
- new password = MAS admin API set-password, a random temporary password is shown once (D70); member sessions stay
- admin tokens/secrets only in the container (files from server/secrets), never in the browser
- reports (D87): messages/rooms/users from Synapse tables (read-only, no message content), resolved state,
  actions lock member and delete content (Synapse admin API), everything into the audit log
- server-side session (cookie is only a random ID), CSRF token, rate limiting, audit log (JSON lines)
"""
import asyncio
import base64
import datetime as dt
import hashlib
import html
import json
import os
import re
import secrets
import sqlite3
import time
import unicodedata
import urllib.parse
from collections import defaultdict, deque
from zoneinfo import ZoneInfo

import asyncpg
import httpx
from fastapi import FastAPI, Request
from fastapi.responses import HTMLResponse, JSONResponse, PlainTextResponse, RedirectResponse, Response

APP_DOMAIN = os.environ["APP_DOMAIN"]
SERVER_NAME = os.environ["SERVER_NAME"]   # Matrix server_name: user IDs are @name:<SERVER_NAME>
MAS_PUBLIC = os.environ["MAS_PUBLIC_BASE"].rstrip("/")          # https://chat.geopot.eu/auth
MAS_INTERNAL = os.environ.get("MAS_INTERNAL", "http://mas:8080").rstrip("/") + os.environ.get("AUTH_PREFIX", "")
MAS_ADMIN = os.environ.get("MAS_ADMIN_API", "http://mas:8081/api/admin/v1")
SYNAPSE = os.environ.get("SYNAPSE_INTERNAL", "http://synapse:8008")
CLIENT_ID = os.environ["ADMIN_CLIENT_ID"]
CLIENT_SECRET = open("/secrets/admin_client_secret").read().strip()
SYNAPSE_ADMIN_TOKEN_FILE = "/secrets/admin_token"
# Reports (D87): the read-only role sees only report tables and metadata columns in the synapse DB (deploy.sh), no content
_DB_PW = open("/secrets/admin_db_password").read().strip()
SYN_DSN = "postgresql://gsec_admin_ro:{}@postgres/synapse".format(_DB_PW)
# Member list, counts and last sign-in (D113): the same role sees only account columns and session times in the mas DB
# (deploy.sh), never passwords, tokens or e-mails
MAS_DSN = "postgresql://gsec_admin_ro:{}@postgres/mas".format(_DB_PW)
DATA = os.environ.get("ADMIN_DATA", "/data")
PROTECTED = {u.strip() for u in os.environ.get("ADMIN_PROTECTED_USERS", "gg,geo,gsecadmin").split(",") if u.strip()}
SERVICE_USERS = {"gsecadmin"}
REDIRECT_URI = f"https://{APP_DOMAIN}/admin/callback"
SESSION_TTL = 30 * 60        # absolute session lifetime
SESSION_IDLE = 15 * 60       # idle timeout
ADMIN_RECHECK = 5 * 60       # re-check admin right
COOKIE = "gsec_admin"

app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)
SESSIONS: dict[str, dict] = {}
PENDING: dict[str, dict] = {}   # OIDC state -> {verifier, nonce, ts}
HITS: dict[str, deque] = defaultdict(deque)
_admin_token = {"value": None, "exp": 0}
_syn_pool = None
_mas_pool = None


# ------------------------------------------------------------------ infra
def now() -> float:
    return time.time()


def audit(user: str, ip: str, action: str, **details):
    rec = {"ts": dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds"), "user": user, "ip": ip,
           "action": action, **details}
    with open(os.path.join(DATA, "audit.log"), "a") as f:
        f.write(json.dumps(rec, ensure_ascii=False) + "\n")


def notes_db():
    c = sqlite3.connect(os.path.join(DATA, "notes.sqlite"))
    c.execute("create table if not exists notes (token_id text primary key, note text, created_by text, created_at text)")
    # report state (D87): Synapse has no state → resolved/unresolved + last admin action
    c.execute("create table if not exists report_state (kind text, rid integer, status text, by text, at text, "
              "action text, primary key (kind, rid))")
    return c


def client_ip(req: Request) -> str:
    return req.headers.get("x-real-ip") or (req.client.host if req.client else "?")


def rate_limited(key: str, limit: int, window: int = 60) -> bool:
    q = HITS[key]
    t = now()
    while q and q[0] < t - window:
        q.popleft()
    if len(q) >= limit:
        return True
    q.append(t)
    return False


async def syn_pool():
    global _syn_pool
    if _syn_pool is None:
        _syn_pool = await asyncpg.create_pool(SYN_DSN, min_size=1, max_size=2)
    return _syn_pool


async def mas_pool():
    global _mas_pool
    if _mas_pool is None:
        _mas_pool = await asyncpg.create_pool(MAS_DSN, min_size=1, max_size=2)
    return _mas_pool


async def mas_admin_token() -> str:
    if _admin_token["value"] and _admin_token["exp"] > now() + 30:
        return _admin_token["value"]
    async with httpx.AsyncClient(timeout=15) as c:
        r = await c.post(f"{MAS_INTERNAL}/oauth2/token", auth=(CLIENT_ID, CLIENT_SECRET),
                         data={"grant_type": "client_credentials", "scope": "urn:mas:admin"})
        r.raise_for_status()
        j = r.json()
    _admin_token.update(value=j["access_token"], exp=now() + int(j.get("expires_in", 300)))
    return _admin_token["value"]


async def mas(method: str, path: str, **kw):
    tok = await mas_admin_token()
    async with httpx.AsyncClient(timeout=20) as c:
        r = await c.request(method, MAS_ADMIN + path, headers={"Authorization": f"Bearer {tok}"}, **kw)
    if r.status_code >= 400:
        raise RuntimeError(f"MAS {method} {path}: {r.status_code} {r.text[:300]}")
    return r.json() if r.content else {}


async def synapse_admin(method: str, path: str, **kw):
    tok = open(SYNAPSE_ADMIN_TOKEN_FILE).read().strip()
    async with httpx.AsyncClient(timeout=20) as c:
        r = await c.request(method, SYNAPSE + path, headers={"Authorization": f"Bearer {tok}"}, **kw)
    r.raise_for_status()
    return r.json() if r.content else {}


# ------------------------------------------------------------------ session / security
def get_session(req: Request, touch: bool = True):
    sid = req.cookies.get(COOKIE)
    s = SESSIONS.get(sid or "")
    if not s:
        return None
    t = now()
    if t - s["created"] > SESSION_TTL or t - s["last"] > SESSION_IDLE:
        SESSIONS.pop(sid, None)
        return None
    if touch:   # automatic count refresh (every 30 s) does not extend idle time
        s["last"] = t
    return s


def set_cookie(resp: Response, value: str, max_age: int, path="/admin"):
    resp.set_cookie(COOKIE, value, max_age=max_age, path=path, secure=True, httponly=True, samesite="strict")


SECURITY_HEADERS = {
    "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; "
                               "form-action 'self' " + MAS_PUBLIC.split("/auth")[0] + "; frame-ancestors 'none'; base-uri 'none'",
    "X-Frame-Options": "DENY",
    "Cache-Control": "no-store",
    "Referrer-Policy": "same-origin",   # with "no-referrer" the browser sends Origin: null for forms
    "X-Content-Type-Options": "nosniff",
}


@app.middleware("http")
async def guard(req: Request, call_next):
    ip = client_ip(req)
    limit = 20 if req.method == "POST" else 120
    # Geopot OS (D166): the installer file access check is called only by nginx (auth_request, 404 from outside) —
    # the image download must not hit the admin rate limit
    if req.url.path == "/admin/geopot/authz" and req.method == "GET":
        return await call_next(req)
    if rate_limited(f"{ip}:{req.method}", limit) or (req.url.path.endswith(("/login", "/callback")) and rate_limited(f"{ip}:login", 10)):
        audit("-", ip, "rate_limited", path=req.url.path)
        return PlainTextResponse("Too many requests, try again in a minute.", status_code=429, headers=SECURITY_HEADERS)
    if req.method == "POST":
        origin = req.headers.get("origin") or ""
        if origin != f"https://{APP_DOMAIN}":
            audit("-", ip, "csrf_origin_rejected", origin=origin, path=req.url.path)
            return PlainTextResponse("Invalid request origin.", status_code=403, headers=SECURITY_HEADERS)
    resp = await call_next(req)
    for k, v in SECURITY_HEADERS.items():
        resp.headers.setdefault(k, v)
    return resp


async def account_sub(sub: str) -> tuple[bool, bool, str]:
    """(active regular account, admin, name). Service, locked and deactivated accounts are neither."""
    u = (await mas("GET", f"/users/{sub}"))["data"]["attributes"]
    active = not u.get("locked_at") and not u.get("deactivated_at") and u["username"] not in SERVICE_USERS
    return active, active and bool(u.get("admin")), u["username"]


async def is_admin_sub(sub: str) -> tuple[bool, str]:
    _, admin, name = await account_sub(sub)
    return admin, name


def is_admin_session(s: dict) -> bool:
    """D173: a regular user's session (role user) may only use Geopot → Devices (their own devices)."""
    return s.get("role", "admin") == "admin"


async def require_admin(req: Request, touch: bool = True):
    s = get_session(req, touch)
    if not s:
        return None, RedirectResponse("/admin/login", status_code=303)
    if not is_admin_session(s):
        return None, deny_user(req, s["user"])
    if now() - s["checked"] > ADMIN_RECHECK:
        ok, _ = await is_admin_sub(s["sub"])
        if not ok:
            SESSIONS.pop(req.cookies.get(COOKIE), None)
            return None, deny(req, s["user"])
        s["checked"] = now()
    return s, None


def deny_user(req: Request, user: str):
    audit(user, client_ip(req), "forbidden", path=req.url.path)
    return HTMLResponse(page("Access denied", f"<p>The account <b>{esc(user)}</b> has no access to gSec admin. "
                             'Your Geopot OS phones are under <a href="/admin/geopot/devices">Devices</a>.</p>'),
                        status_code=403)


def deny(req: Request, user: str):
    audit(user, client_ip(req), "forbidden", path=req.url.path)
    return HTMLResponse(page("Access denied", f"<p>The account <b>{esc(user)}</b> has no access to gSec admin.</p>"
                             f'<p><a href="https://{APP_DOMAIN}/">Back to gSec</a></p>'), status_code=403)


async def check_csrf(req: Request, s: dict) -> dict | None:
    form = dict(await req.form())
    if not secrets.compare_digest(form.get("csrf", ""), s["csrf"]):
        audit(s["user"], client_ip(req), "csrf_token_rejected", path=req.url.path)
        return None
    return form


# ------------------------------------------------------------------ OIDC login (MAS)
@app.get("/admin/login")
async def login(req: Request):
    state, nonce, verifier = (secrets.token_urlsafe(32) for _ in range(3))
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
    for k in [k for k, v in PENDING.items() if now() - v["ts"] > 600]:
        PENDING.pop(k, None)
    PENDING[state] = {"verifier": verifier, "nonce": nonce, "ts": now()}
    q = urllib.parse.urlencode({"response_type": "code", "client_id": CLIENT_ID, "redirect_uri": REDIRECT_URI,
                                "scope": "openid", "state": state, "nonce": nonce,
                                "code_challenge": challenge, "code_challenge_method": "S256"})
    return RedirectResponse(f"{MAS_PUBLIC}/authorize?{q}", status_code=303)


@app.get("/admin/callback")
async def callback(req: Request, code: str = "", state: str = "", error: str = ""):
    ip = client_ip(req)
    p = PENDING.pop(state, None)
    if error or not code or not p or now() - p["ts"] > 600:
        audit("-", ip, "login_failed", reason=error or "invalid_state")
        return HTMLResponse(page("Sign-in failed", '<p>Sign-in failed. <a href="/admin/login">Try again</a></p>'), status_code=400)
    async with httpx.AsyncClient(timeout=15) as c:
        r = await c.post(f"{MAS_INTERNAL}/oauth2/token", auth=(CLIENT_ID, CLIENT_SECRET),
                         data={"grant_type": "authorization_code", "code": code, "redirect_uri": REDIRECT_URI,
                               "code_verifier": p["verifier"]})
    if r.status_code != 200:
        audit("-", ip, "login_failed", reason=f"token {r.status_code}")
        return HTMLResponse(page("Sign-in failed", '<p><a href="/admin/login">Try again</a></p>'), status_code=400)
    tok = r.json()
    # id_token came straight from MAS (server-to-server, authenticated client) → checking the claims is enough
    claims = json.loads(base64.urlsafe_b64decode(tok["id_token"].split(".")[1] + "=="))
    if claims.get("nonce") != p["nonce"] or claims.get("aud") not in (CLIENT_ID, [CLIENT_ID]) or claims.get("exp", 0) < now():
        audit("-", ip, "login_failed", reason="id_token claims")
        return HTMLResponse(page("Sign-in failed", '<p><a href="/admin/login">Try again</a></p>'), status_code=400)
    active, ok, username = await account_sub(claims["sub"])
    # we do not need the client access token — revoke it right away
    async with httpx.AsyncClient(timeout=10) as c:
        await c.post(f"{MAS_INTERNAL}/oauth2/revoke", auth=(CLIENT_ID, CLIENT_SECRET), data={"token": tok["access_token"]})
    if not active:
        return deny(req, username)
    # D174: a regular gSec account may sign in only if marked as a device user (member management)
    if not ok and not await may_use_devices(username, False):
        audit(username, ip, "login_refused", reason="not_device_user")
        return deny(req, username)
    # D173: a device user gets a session only for Geopot → Devices (role user)
    role = "admin" if ok else "user"
    sid = secrets.token_urlsafe(32)
    SESSIONS[sid] = {"sub": claims["sub"], "user": username, "created": now(), "last": now(), "checked": now(),
                     "csrf": secrets.token_urlsafe(32), "role": role}
    audit(username, ip, "login", role=role)
    resp = RedirectResponse("/admin" if ok else "/admin/geopot/devices", status_code=303)
    set_cookie(resp, sid, SESSION_TTL)
    return resp


@app.post("/admin/logout")
async def logout(req: Request):
    s = get_session(req)
    if s and await check_csrf(req, s) is not None:
        audit(s["user"], client_ip(req), "logout")
        SESSIONS.pop(req.cookies.get(COOKIE), None)
    resp = HTMLResponse(page("Signed out", '<p>You have been signed out. <a href="/admin/login">Sign in again</a></p>'))
    set_cookie(resp, "", 0)
    return resp


# ------------------------------------------------------------------ data
def parse_ts(v):
    """ISO 8601 (devices, audit) or ms since epoch (command times from geopot-guard – D173 fix)."""
    if v is None or v == "":
        return None
    if isinstance(v, (int, float)):
        return dt.datetime.fromtimestamp(v / 1000, dt.timezone.utc)
    return dt.datetime.fromisoformat(v.replace("Z", "+00:00"))


LOCAL_TZ = ZoneInfo("Europe/Bratislava")   # D174: all times in admin, including daylight saving time (previously fixed CET)


def fmt(ts, with_time=True):
    if not ts:
        return "—"
    if isinstance(ts, (int, float)):
        ts = dt.datetime.fromtimestamp(ts / 1000, dt.timezone.utc)
    loc = ts.astimezone(LOCAL_TZ)
    return loc.strftime("%-d %b %Y %H:%M" if with_time else "%-d %b %Y")


def esc(v) -> str:
    return html.escape(str(v), quote=True)


CSS = """
:root{--bg:#f6f7f9;--card:#fff;--fg:#1b1d22;--mut:#6b7280;--acc:#0b7cc1;--bd:#e3e6ea;--red:#c0392b;--grn:#1e8e3e}
@media (prefers-color-scheme:dark){:root{--bg:#101215;--card:#1a1d22;--fg:#e8eaed;--mut:#9aa0a6;--acc:#4fb3f0;--bd:#2c3036;--red:#ef6b5e;--grn:#5bc27a}}
*{box-sizing:border-box}body{margin:0;font:15px/1.45 system-ui,-apple-system,Segoe UI,Roboto,sans-serif;background:var(--bg);color:var(--fg)}
header{display:flex;justify-content:space-between;align-items:center;padding:12px 16px;background:var(--card);border-bottom:1px solid var(--bd)}
header b{font-size:17px}main{max-width:1100px;margin:0 auto;padding:16px}
section{background:var(--card);border:1px solid var(--bd);border-radius:12px;padding:16px;margin-bottom:16px}
h2{margin:0 0 12px;font-size:18px}label{display:block;font-size:13px;color:var(--mut);margin-bottom:4px}
.row{display:flex;gap:12px;flex-wrap:wrap;align-items:flex-end}.row>div{flex:1 1 140px}
input{width:100%;padding:9px 10px;border:1px solid var(--bd);border-radius:8px;background:var(--bg);color:var(--fg);font:inherit}
button{padding:9px 14px;border:0;border-radius:8px;background:var(--acc);color:#fff;font:inherit;cursor:pointer}
button.sec{background:transparent;color:var(--acc);border:1px solid var(--acc)}button.danger{background:transparent;color:var(--red);border:1px solid var(--red)}
.tbl{overflow-x:auto}table{width:100%;border-collapse:collapse;font-size:14px}th,td{text-align:left;padding:8px 6px;border-bottom:1px solid var(--bd);vertical-align:top}
th{color:var(--mut);font-weight:600;font-size:12px;text-transform:uppercase}code{font:600 15px ui-monospace,Menlo,monospace}
.badge{display:inline-block;padding:2px 8px;border-radius:99px;font-size:12px;border:1px solid var(--bd)}
.free{color:var(--grn);border-color:var(--grn)}.used{color:var(--mut)}.expired,.revoked,.locked{color:var(--red);border-color:var(--red)}
.ok{border-left:4px solid var(--grn)}.msg{white-space:pre-wrap;background:var(--bg);padding:10px;border-radius:8px;border:1px solid var(--bd)}
.mut{color:var(--mut);font-size:13px}form.inline{display:inline}
details summary{cursor:pointer;color:var(--mut);margin-top:10px}
select{width:100%;padding:9px 10px;border:1px solid var(--bd);border-radius:8px;background:var(--bg);color:var(--fg);font:inherit}
.filters{margin-bottom:12px}.pager{display:flex;gap:12px;flex-wrap:wrap;align-items:center}
.tiles{display:flex;gap:12px;flex-wrap:wrap}.tile{flex:1 1 160px;border:1px solid var(--bd);border-radius:10px;padding:12px}
.tile .num{font:700 28px/1.1 system-ui,sans-serif}.tile .lbl{font-weight:600}
.err{border-left:4px solid var(--red)}
table.kv th{width:190px;text-transform:none;font-size:13px}
@media (max-width:640px){.tbl table,.tbl tbody,.tbl tr,.tbl td{display:block;width:100%}.tbl tr:first-child{display:none}
.tbl tr{border:1px solid var(--bd);border-radius:10px;padding:8px 10px;margin-bottom:10px}
.tbl td{border:0;padding:3px 0;display:flex;gap:10px}.tbl td::before{content:attr(data-l);color:var(--mut);font-size:12px;min-width:92px}
.tbl td:empty{display:none}.hide-sm{display:none!important}}
"""


def page(title, body, user=None, csrf=None):
    top = ""
    if user:
        top = (f'<form class="inline" method="post" action="/admin/logout"><input type="hidden" name="csrf" value="{esc(csrf)}">'
               f'<span class="mut">{esc(user)}</span> <button class="sec">Sign out</button></form>')
    return (f'<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'
            f'<meta name="robots" content="noindex"><title>{esc(title)} · gSec admin</title><style>{CSS}</style></head><body>'
            f'<header><b>gSec · admin</b>{top}</header><main>{body}</main></body></html>')


# ------------------------------------------------------------------ members: filters, counts (D113)
CROCKFORD = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
PAGE_SIZE = 50
ONLINE_WINDOW = 5 * 60       # "online now": a device active in the last 5 minutes
DIR_TTL = 15                 # the account list is cached between requests for at most 15 s
_dir_cache = {"at": 0.0, "rows": None}
STATUS_FILTERS = {           # URL value → (label, condition)
    "": ("All except deactivated", lambda u: not u["deactivated"]),
    "aktivny": ("Active", lambda u: u["status"] == "aktivny"),
    "zablokovany": ("Locked", lambda u: u["status"] == "zablokovany"),
    "deaktivovany": ("Deactivated", lambda u: u["deactivated"]),
    "spravca": ("Admins", lambda u: u["admin"]),
    "vsetky": ("All", lambda u: True),
}
SORTS = {                    # URL value → (label, key, descending)
    "": ("Registered (newest)", "created", True),
    "registracia-najstarsie": ("Registered (oldest)", "created", False),
    "prihlasenie": ("Last sign-in (newest)", "login", True),
    "prihlasenie-najstarsie": ("Last sign-in (oldest)", "login", False),
}
STATUS_BADGE = {"aktivny": ("active", "free"), "zablokovany": ("locked", "locked"),
                "deaktivovany": ("deactivated", "revoked")}


def ulid(u) -> str:
    """UUID from the MAS DB → ULID used by the MAS admin API (same 128 bits)."""
    n = u.int
    return "".join(CROCKFORD[(n >> (5 * i)) & 31] for i in range(25, -1, -1))


def fold(v: str | None) -> str:
    """For search: accent- and case-insensitive (accented letters match their plain form)."""
    v = unicodedata.normalize("NFKD", v or "")
    return "".join(ch for ch in v if not unicodedata.combining(ch)).casefold()


def _ms(ts):
    return ts.timestamp() * 1000 if ts else None


async def load_directory() -> list[dict]:
    """All MAS accounts + display name and last activity from Synapse. With thousands of accounts this is a few thousand
    rows (a few MB of memory, tens of ms) — filtered and paged in memory, the result is cached for DIR_TTL seconds."""
    if _dir_cache["rows"] is not None and now() - _dir_cache["at"] < DIR_TTL:
        return _dir_cache["rows"]
    async with (await mas_pool()).acquire() as c:
        users = await c.fetch(
            "select user_id, username, created_at, locked_at, deactivated_at, can_request_admin from users "
            "where not is_guest")
        # last sign-in = password entry in MAS or sign-in of a new device (OAuth / legacy login)
        logins = await c.fetch(
            "select user_id, max(ts) as ts from ("
            " select s.user_id, a.created_at as ts from user_session_authentications a"
            "  join user_sessions s using (user_session_id)"
            " union all select user_id, created_at from oauth2_sessions where user_id is not null"
            " union all select user_id, created_at from compat_sessions) x group by user_id")
        active = await c.fetch(
            "select user_id, max(ts) as ts from ("
            " select user_id, last_active_at as ts from oauth2_sessions where user_id is not null"
            " union all select user_id, last_active_at from compat_sessions) x group by user_id")
    async with (await syn_pool()).acquire() as c:
        names = {r["full_user_id"]: r["displayname"] for r in await c.fetch(
            "select full_user_id, displayname from profiles where displayname is not null and full_user_id is not null")}
        seen = {r["user_id"]: r["ts"] for r in await c.fetch(
            "select user_id, max(last_seen) as ts from devices where not hidden group by user_id")}
    login = {r["user_id"]: r["ts"] for r in logins}
    act = {r["user_id"]: r["ts"] for r in active}
    rows = []
    for u in users:
        name = u["username"]
        if name in SERVICE_USERS:
            continue
        mxid = f"@{name}:{SERVER_NAME}"
        status = "deaktivovany" if u["deactivated_at"] else "zablokovany" if u["locked_at"] else "aktivny"
        last = max([x for x in (_ms(act.get(u["user_id"])), seen.get(mxid)) if x] or [None])
        dn = names.get(mxid)
        rows.append({"id": ulid(u["user_id"]), "name": name, "display": dn, "created": u["created_at"],
                     "login": login.get(u["user_id"]), "last": last, "status": status,
                     "deactivated": bool(u["deactivated_at"]), "admin": bool(u["can_request_admin"]),
                     "search": fold(name) + "\n" + fold(dn)})
    _dir_cache.update(at=now(), rows=rows)
    return rows


async def stats() -> dict:
    """Counts at the top: accounts without deactivated ones, deactivated separately, "online now" = distinct accounts with
    at least one device active in the last 5 minutes (MAS: last session activity; Synapse: devices).
    Not presence — apps do not send it reliably and it can be turned off."""
    async with (await mas_pool()).acquire() as c:
        row = await c.fetchrow(
            "select count(*) filter (where deactivated_at is null) as total, "
            "count(*) filter (where deactivated_at is not null) as deactivated from users "
            "where not is_guest and not (username = any($1::text[]))", list(SERVICE_USERS))
        mas_online = {r["username"] for r in await c.fetch(
            "select distinct u.username from users u join ("
            " select user_id from oauth2_sessions where finished_at is null and last_active_at > now() - make_interval(secs => $1)"
            " union select user_id from compat_sessions where finished_at is null and last_active_at > now() - make_interval(secs => $1)"
            ") s using (user_id) where u.deactivated_at is null", float(ONLINE_WINDOW))}
        live = {r["username"] for r in await c.fetch(
            "select username from users where deactivated_at is null and not is_guest")}
    async with (await syn_pool()).acquire() as c:
        syn_online = {local_name(r["user_id"]) for r in await c.fetch(
            "select distinct user_id from devices where not hidden and last_seen > $1",
            int((now() - ONLINE_WINDOW) * 1000))}
    online = ((mas_online | syn_online) & live) - SERVICE_USERS
    return {"total": row["total"], "deactivated": row["deactivated"], "online": len(online),
            "at": dt.datetime.now(dt.timezone(dt.timedelta(hours=1))).strftime("%H:%M:%S")}


def stats_section(st: dict) -> str:
    def tile(label, key, hint=""):
        return (f'<div class="tile"><div class="num" id="st-{key}">{st[key]}</div><div class="lbl">{label}</div>'
                f'{f"<div class=mut>{hint}</div>" if hint else ""}</div>')
    return ('<section id="stats"><div class="tiles">'
            + tile("users", "total", "excluding deactivated")
            + tile("online now", "online", "device active in the last 5 minutes")
            + tile("deactivated", "deactivated")
            + f'</div><p class="mut">Updated <span id="st-at">{st["at"]}</span> · refreshes every 30 seconds.</p></section>'
            + """<script>(()=>{const ids=['total','online','deactivated','at'];let fails=0;
const t=setInterval(async()=>{try{const r=await fetch('/admin/stats.json',{credentials:'same-origin',cache:'no-store',redirect:'error'});
if(!r.ok)throw 0;const j=await r.json();ids.forEach(k=>{document.getElementById('st-'+k).textContent=j[k]});fails=0}
catch(e){if(++fails>=3){clearInterval(t);document.getElementById('st-at').textContent+=' (refresh stopped, reload the page)'}}},30000)})()</script>""")


FILTER_KEYS = ("q", "stav", "zoradit", "strana")


def filter_params(src) -> dict:
    p = {k: str(src.get(k, "") or "").strip()[:100] for k in FILTER_KEYS}
    if p["stav"] not in STATUS_FILTERS:
        p["stav"] = ""
    if p["zoradit"] not in SORTS:
        p["zoradit"] = ""
    p["strana"] = str(max(1, int(p["strana"]))) if p["strana"].isdigit() else "1"
    return p


def filter_qs(p: dict, **over) -> str:
    d = {**p, **over}
    return urllib.parse.urlencode({k: v for k, v in d.items() if v and not (k == "strana" and v == "1")})


def back_url(form: dict) -> str:
    """After an action (lock, unlock, new password) back to the same filter and page."""
    qs = filter_qs(filter_params(dict(urllib.parse.parse_qsl(str(form.get("back", ""))))))
    return "/admin" + (f"?{qs}" if qs else "")


def members_section(rows: list[dict], p: dict, csrf: str, du=None, can_edit: bool = False, flash=None) -> str:
    q = fold(p["q"]).lstrip("@")
    if q.endswith(":" + SERVER_NAME):
        q = q[: -len(SERVER_NAME) - 1]
    cond = STATUS_FILTERS[p["stav"]][1]
    hits = [u for u in rows if cond(u) and (not q or q in u["search"])]
    _, key, desc = SORTS[p["zoradit"]]
    ts = (lambda u: u[key].timestamp() if u[key] else None)
    have = sorted((u for u in hits if ts(u) is not None), key=ts, reverse=desc)
    hits = have + sorted((u for u in hits if ts(u) is None), key=lambda u: u["name"])   # rows without a value always last
    pages = max(1, -(-len(hits) // PAGE_SIZE))
    page_no = min(int(p["strana"]), pages)
    shown = hits[(page_no - 1) * PAGE_SIZE: page_no * PAGE_SIZE]
    back = esc(filter_qs(p, strana=str(page_no)))
    hidden = f'<input type="hidden" name="csrf" value="{esc(csrf)}"><input type="hidden" name="back" value="{back}">'
    body = []
    for u in shown:
        name = u["name"]
        st, cls = STATUS_BADGE[u["status"]]
        btn = ""
        if name not in PROTECTED and not u["admin"] and not u["deactivated"]:
            btn = (f'<form class="inline" method="post" action="/admin/users/{esc(u["id"])}/password" '
                   f'onsubmit="return confirm(\'Set a new password for {esc(name)}? The current password will stop working, signed-in devices stay signed in.\')">'
                   f'{hidden}<button class="sec">Set new password</button></form> ')
            if u["status"] == "zablokovany":
                btn += (f'<form class="inline" method="post" action="/admin/users/{esc(u["id"])}/unlock">{hidden}'
                        f'<button class="sec">Unlock</button></form>')
            else:
                btn += (f'<form class="inline" method="post" action="/admin/users/{esc(u["id"])}/lock" onsubmit="return confirm(\'Lock {esc(name)}?\')">'
                        f'{hidden}<button class="danger">Lock</button></form>')
        dn = f'<br><span class="mut">{esc(u["display"])}</span>' if u["display"] and u["display"] != name else ""
        body.append(
            f'<tr><td data-l="Name"><b>{esc(name)}</b>{" <span class=mut>(admin)</span>" if u["admin"] else ""}{dn}</td>'
            f'<td data-l="Registered">{fmt(u["created"])}</td><td data-l="Last sign-in">{fmt(u["login"])}</td>'
            f'<td data-l="Last activity">{fmt(u["last"])}</td>'
            f'<td data-l="Status"><span class="badge {cls}">{st}</span></td>'
            f'<td data-l="Geopot OS devices" style="min-width:210px">{device_user_cell(u, du, csrf, "/admin?" + back.replace("&amp;", "&"), can_edit)}</td>'
            f'<td>{btn}</td></tr>')
    head = ('<tr><th>Name</th><th>Registered</th><th>Last sign-in</th><th>Last activity</th>'
            '<th>Status</th><th>Geopot OS devices</th><th></th></tr>')
    opts = lambda d, cur: "".join(f'<option value="{esc(k)}"{" selected" if k == cur else ""}>{esc(v[0])}</option>' for k, v in d.items())
    form = (f'<form method="get" action="/admin" class="row filters" role="search">'
            f'<div style="flex:3 1 220px"><label for="f-q">Search (@username or display name)</label>'
            f'<input id="f-q" name="q" value="{esc(p["q"])}" placeholder="e.g. jana or Jan" autocomplete="off"></div>'
            f'<div><label for="f-stav">Status</label><select id="f-stav" name="stav">{opts(STATUS_FILTERS, p["stav"])}</select></div>'
            f'<div><label for="f-sort">Sort</label><select id="f-sort" name="zoradit">{opts(SORTS, p["zoradit"])}</select></div>'
            f'<div style="flex:0 0 auto"><button>Filter</button> <a class="mut" href="/admin#members">Clear</a></div></form>')
    first = (page_no - 1) * PAGE_SIZE + 1 if hits else 0
    nav = [f'<span class="mut">Showing {first}–{(page_no - 1) * PAGE_SIZE + len(shown)} of {len(hits)}</span>']
    if page_no > 1:
        nav.append(f'<a href="/admin?{esc(filter_qs(p, strana=str(page_no - 1)))}#members">← Previous</a>')
    if pages > 1:
        nav.append(f'<span class="mut">page {page_no} of {pages}</span>')
    if page_no < pages:
        nav.append(f'<a href="/admin?{esc(filter_qs(p, strana=str(page_no + 1)))}#members">Next →</a>')
    table = (f'<div class="tbl"><table>{head}{"".join(body)}</table></div>' if shown
             else '<p class="mut">No account matches the filter.</p>')
    fl = f'<div class="{"ok" if flash[0] else "err"}" style="padding:8px 12px;margin-bottom:10px">{flash[1]}</div>' if flash else ""
    return (f'<section id="members"><h2>Members</h2>{fl}{form}{table}<p class="pager">{" · ".join(nav)}</p>'
            '<p class="mut">Search matches part of the text, ignoring accents and case. Locking is reversible: '
            'the account cannot be used or signed in to, messages and rooms stay. New password: a temporary password is '
            'generated and shown once; the member\'s signed-in devices stay signed in. "Device user": only members marked '
            'this way are offered when assigning Geopot OS phones and can sign in to device admin, where they see '
            'only their own phones; it does not affect the gSec account. It can be unmarked only after their phones are moved.</p></section>'
            '<style>.chk{display:flex;align-items:center;gap:8px;font-size:14px;margin:0}.chk input{width:18px;height:18px}'
            '.hint{font-size:12px;color:var(--mut);display:block;margin-top:2px}button.s{padding:6px 10px;font-size:13px}</style>')


@app.get("/admin/stats.json")
async def stats_json(req: Request):
    s, r = await require_admin(req, touch=False)
    if r:
        return PlainTextResponse("Not signed in.", status_code=401)
    return Response(json.dumps(await stats()), media_type="application/json")


@app.get("/admin", response_class=HTMLResponse)
@app.get("/admin/", response_class=HTMLResponse)
async def index(req: Request):
    s0 = get_session(req, touch=False)
    if s0 and not is_admin_session(s0):
        return RedirectResponse("/admin/geopot/devices", status_code=303)
    s, r = await require_admin(req)
    if r:
        return r
    p = filter_params(req.query_params)
    out = []
    try:
        out.append(stats_section(await stats()))
    except Exception as e:  # noqa: BLE001
        audit(s["user"], client_ip(req), "stats_failed", error=str(e)[:300])
    out.append(backup_section())
    out.append(GEOPOT_LINK.replace(
        "</p></section>", ' · <a href="/admin/geopot/devices">Devices (Geopot Guard)</a></p></section>'))
    flash = s.pop("pw_flash", None)   # new password: shown only once, never stored
    if flash:
        out.append(f'<section class="ok" id="pwreset"><h2>New password for {esc(flash["name"])}</h2>'
                   f'<p>Temporary password: <code id="newpw">{esc(flash["pw"])}</code> '
                   f'<button class="sec" onclick="cp(\'newpw\',this)">Copy</button></p>'
                   f'<p>The password is shown <b>only now</b> — after reloading the page you will not see it again. Give it to the member securely '
                   f'(in person or by phone, not in a public room). After signing in they should change it right away in account Settings '
                   f'(<a href="{esc(MAS_PUBLIC)}/account">{esc(MAS_PUBLIC.split("://", 1)[-1])}/account</a>).</p>'
                   f'<p class="mut">The previous password no longer works. Devices the member is signed in on stay signed in.</p></section>')
    try:
        out.append(reports_section(await load_reports(), s["csrf"]))
    except Exception as e:  # noqa: BLE001
        audit(s["user"], client_ip(req), "reports_load_failed", error=str(e)[:300])
        out.append('<section id="reports"><h2>Reports</h2><p class="mut">Could not load reports.</p></section>')
    try:
        du = await device_user_info()
    except Exception as e:  # noqa: BLE001
        audit(s["user"], client_ip(req), "device_users_failed", error=str(e)[:300])
        du = None
    out.append(members_section(await load_directory(), p, s["csrf"], du, s["user"] in GEOPOT_DEVICES_ADMINS,
                               s.pop("du_flash", None)))
    try:
        out.append(reserved_section((await reserved_load())[1], s["csrf"], s.pop("res_flash", None)))
    except Exception as e:  # noqa: BLE001
        audit(s["user"], client_ip(req), "reserved_load_failed", error=str(e)[:300])
        out.append('<section id="reserved"><h2>Reserved names</h2><p class="mut">Could not load the list.</p></section>')
    out.append("""<script>function cp(id,b){navigator.clipboard.writeText(document.getElementById(id).innerText).then(()=>{const t=b.innerText;b.innerText='Copied';setTimeout(()=>b.innerText=t,1500)})}</script>""")
    return HTMLResponse(page("Admin", "".join(out), s["user"], s["csrf"]))


# ------------------------------------------------------------------ Geopot OS: web installer (D166)
# The /admin/geopot page is the GrapheneOS web installer (MIT, static/js/web-install.js) with our own texts
# and Geopot OS releases. Release files are served by the geopot container via nginx /admin/geopot/files/ (auth_request
# to /admin/geopot/authz = the same session as the rest of /admin); the app does not serve them, so no rate limit applies.
GEOPOT_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "geopot")
GEOPOT_STATIC = {   # URL path → (file in admin/geopot, MIME)
    "web-install.js": ("web-install.js", "text/javascript"),
    "fastboot/ffe7e270/fastboot.min.mjs": ("fastboot/ffe7e270/fastboot.min.mjs", "text/javascript"),
    "fastboot/ffe7e270/vendor/z-worker-pako.js": ("fastboot/ffe7e270/vendor/z-worker-pako.js", "text/javascript"),
    "fastboot/ffe7e270/vendor/pako_inflate.min.js": ("fastboot/ffe7e270/vendor/pako_inflate.min.js", "text/javascript"),
    "geopot-os-logo.svg": ("geopot-os-logo.svg", "image/svg+xml"),
    "LICENSES.txt": ("LICENSES.txt", "text/plain; charset=utf-8"),
}
GEOPOT_AVB_ID = "1372382e4aaf93301dc15caa105ac4cace97c3251d9e743cbb913d69b4db566f"   # sha256(avb_pkmd.bin) Geopot OS
GEOPOT_STATIC_HEADERS = {   # scripts and workers (the zip.js worker calls importScripts) — only from our own domain
    "Content-Security-Policy": "default-src 'none'; script-src 'self'; connect-src 'self'; frame-ancestors 'none'",
    "Cross-Origin-Resource-Policy": "same-origin",
}
GEOPOT_PAGE_HEADERS = {
    "Content-Security-Policy": "default-src 'none'; script-src 'self'; style-src 'unsafe-inline'; img-src 'self'; "
                               "connect-src 'self'; worker-src 'self'; child-src 'self'; form-action 'self'; "
                               "frame-ancestors 'none'; base-uri 'none'",
    "Permissions-Policy": "usb=(self), screen-wake-lock=(self), camera=(), microphone=(), geolocation=()",
    "Cross-Origin-Resource-Policy": "same-origin",
}
GEOPOT_LINK = ('<section id="geopot"><h2>Geopot OS</h2><p>Geopot OS web installer for Pixel 8 (WebUSB in Chrome or Edge): '
               '<a href="/admin/geopot">open installer</a>.</p></section>')
GEOPOT_CSS = """
.gband{background:#000;border-radius:12px;padding:22px 16px;margin-bottom:16px;text-align:center}
.gband img{width:min(420px,80%);height:auto}
.gband p{color:#cbd5e1;margin:10px 0 0;font-size:13px}
.error-text{color:var(--red)}.warning-text{color:#b45309}
progress{width:100%;height:14px;margin-top:8px}
.kid{font:600 15px ui-monospace,Menlo,monospace;word-break:break-all;background:var(--bg);border:1px solid var(--bd);border-radius:8px;padding:10px}
pre{white-space:pre-wrap;word-break:break-all;font:12px ui-monospace,Menlo,monospace}
section h3{margin:14px 0 6px;font-size:16px}
ol li,ul li{margin-bottom:4px}
"""


def geopot_kid(h: str) -> str:
    return " ".join(h[i:i + 4] for i in range(0, len(h), 4))


def geopot_page() -> str:
    return f"""<style>{GEOPOT_CSS}</style>
<div class="gband"><img src="/admin/geopot/static/geopot-os-logo.svg" alt="Geopot OS by gSec">
<p>Web installer · Pixel 8 (shiba) · based on GrapheneOS</p></div>

<section id="vydanie"><h2>Release</h2>
<p id="release-info" class="mut">Loading release info…</p>
<details id="release-sums-container" hidden><summary>SHA-256 checksums</summary><pre id="release-sums"></pre></details>
<p class="mut">The installation image is available only to a signed-in admin. Updates after installation arrive
through the system Updater app from https://geopot.eu/geopot/.</p></section>

<section id="predpoklady"><h2>Prerequisites</h2>
<p>You need a computer with at least 2 GB of free memory, 32 GB of free disk space and a USB cable. If possible,
use the high-quality USB-C cable that came with the phone. If the computer has no USB-C port, use a high-quality
USB-C to USB-A cable. Do not use a USB hub (or the front panel of a desktop computer) – connect the phone directly to
a rear port of the desktop or to a laptop port. Faulty cables and hubs are the most common cause of
installation problems.</p>
<p>Installing from an operating system in a virtual machine is not recommended (USB passthrough is often unreliable).</p>
<p>Supported systems: Windows 10 and 11, macOS 15 and later, current Linux distributions (Arch, Debian 12/13, Ubuntu 22.04 and
later), ChromeOS, Android 14 and later. Both the system and the browser should be up to date.</p>
<p>Supported browsers: <b>Google Chrome</b>, <b>Microsoft Edge</b>, Chromium (not the Ubuntu Snap package),
Brave (with Shields off). Do not use Flatpak or Snap packages and do not use incognito or private windows –
the browser would not have enough space to store the image. On Android, turn off desktop mode in the browser.</p>
<p>Device: <b>Pixel 8 (shiba)</b>. Avoid carrier variants – they may have bootloader unlocking disabled.
Updating the original system before installation is recommended (latest firmware for connecting and the first stage
of installation); Geopot OS updates the firmware at the start of installation anyway.</p>
<p><strong id="quota-warning-text" class="warning-text" hidden>Warning: the browser reports little storage
space, the image may not fit.</strong></p></section>

<section id="povolenie-odomknutia"><h2>Enabling OEM unlocking</h2>
<p>Unlocking must be enabled in the phone's own system. Turn on developer options: open <b>Settings › About
phone</b> and tap <b>Build number</b> repeatedly until developer mode is enabled. Then open
<b>Settings › System › Developer options</b> and turn on <b>OEM unlocking</b>. On models
that may be sold locked by carriers, enabling it requires an internet connection.</p></section>

<section id="linux"><h2>Linux: non-root access and fwupd</h2>
<p>On traditional Linux distributions you need udev rules: the <code>android-udev</code> package on Arch Linux,
<code>android-sdk-platform-tools-common</code> on Debian and Ubuntu. The fwupd service sometimes connects to a device
in fastboot mode and blocks it (error "device already in use") – stop it temporarily with
<code>sudo systemctl stop fwupd.service</code>.</p></section>

<section id="bootloader"><h2>Booting into the bootloader interface</h2>
<p>The phone must be booted into the bootloader interface: hold the <b>volume down</b> button during startup.
The easiest way is to restart the phone and hold volume down until the bootloader appears; or turn it off
and turn it on while holding volume down.</p>
<p>This step is done when the phone shows a red warning triangle and the text <b>"Fastboot Mode"</b>. Do not press
the power button on the "Start" item – the phone must stay in fastboot mode so the installer can connect to it.</p></section>

<section id="pripojenie"><h2>Connecting the device</h2>
<p>Connect the phone to the computer (on Linux reconnect it if you connected it before setting up the udev rules). Current
Windows 10 and 11 include a generic fastboot driver; older versions need the driver from Windows Update
(optional updates, shown as "LeMobile Android Device") or Google's driver for Pixels.</p>
<p>Check that the browser sees the right device (read-only, nothing is written):</p>
<button id="detect-device-button" disabled>Detect device</button>
<p id="detect-device-status-container" hidden><strong id="detect-device-status"></strong>
<progress id="detect-device-progress" hidden max="1" value="0"></progress></p></section>

<section id="odomknutie"><h2>Unlocking the bootloader</h2>
<p>The button below unlocks the bootloader, which allows writing the system and firmware:</p>
<button id="unlock-bootloader-button" disabled>Unlock bootloader</button>
<p>The command must be confirmed on the phone and <b>erases all data</b>. Use the volume buttons to select the
confirmation and confirm with the power button.</p>
<p id="unlock-bootloader-status-container" hidden><strong id="unlock-bootloader-status"></strong>
<progress id="unlock-bootloader-progress" hidden max="1" value="0"></progress></p></section>

<section id="stiahnutie"><h2>Downloading the installation image</h2>
<p>Download the Geopot OS installation image for the connected device:</p>
<button id="download-release-button" disabled>Download release</button>
<p id="download-release-status-container" hidden><strong id="download-release-status"></strong>
<progress id="download-release-progress" hidden max="1" value="0"></progress></p></section>

<section id="instalacia"><h2>Installation (flashing images)</h2>
<p>The first installation flashes the images from the installation package. <b>It replaces the original system and erases all data.</b></p>
<button id="flash-release-button" disabled>Install release</button>
<p>Wait for it to finish. The installer flashes the firmware, reboots the phone into the bootloader, flashes the system and
the <b>Geopot OS verified boot key</b> (avb_custom_key). Do not touch the phone until the installation has finished.
Then lock the bootloader – only use the phone after that, because locking erases the data again.</p>
<p id="flash-release-status-container" hidden><strong id="flash-release-status"></strong>
<progress id="flash-release-progress" hidden max="1" value="0"></progress>
<button id="flash-reconnect-button" hidden><strong>Reconnect device</strong></button></p></section>

<section id="zamknutie"><h2>Locking the bootloader</h2>
<p>Locking the bootloader is important: it enables full verified boot and prevents writing, formatting or erasing
partitions via fastboot. Verified boot detects a change to any system partition and
refuses to read modified or corrupted data.</p>
<button id="lock-bootloader-button" disabled>Lock bootloader</button>
<p>The command must be confirmed on the phone and <b>erases all data</b>. Use the volume buttons to select the
confirmation and confirm with the power button.</p>
<p id="lock-bootloader-status-container" hidden><strong id="lock-bootloader-status"></strong>
<progress id="lock-bootloader-progress" hidden max="1" value="0"></progress></p></section>

<section id="po-instalacii"><h2>After installation</h2>
<h3>Booting</h3>
<p>Geopot OS is installed. Press the power button on the default "Start" item in the bootloader to boot the system.</p>
<h3>Disabling OEM unlocking</h3>
<p>The last screen of the initial setup has an OEM unlocking toggle that is checked by default – leave it checked,
this disables OEM unlocking (recommended). It can be changed later in developer options.</p>
<h3>Verifying the installation</h3>
<p>On every boot a Pixel 8 with a locked bootloader shows a yellow notice that it is booting a different operating system
and the <b>verified boot key ID</b>. For Geopot OS the ID must be exactly:</p>
<p class="kid">{geopot_kid(GEOPOT_AVB_ID)}</p>
<p>If the ID differs (for example it starts with <code>cd74 7965</code> – that is official GrapheneOS – or is completely different),
the phone is not running Geopot OS signed with our keys: do not use it and repeat the installation. After booting,
check the build number in Settings › About phone (same as the release above) and the build type
"release-keys".</p>
<h3>Returning to the original system</h3>
<p>Installing the original Google system works similarly (Google's web flashing tool). Before that, the custom
verified boot key must be erased in the unlocked bootloader:</p>
<button id="remove-custom-key-button" disabled>Remove custom key</button>
<p id="remove-custom-key-status-container" hidden><strong id="remove-custom-key-status"></strong>
<progress id="remove-custom-key-progress" hidden max="1" value="0"></progress></p></section>

<section id="licencie"><h2>Licenses</h2>
<p class="mut">The installer is based on the GrapheneOS web installer (© 2014-2026 GrapheneOS, MIT license) and uses
the fastboot.js (MIT), zip.js (BSD 3-Clause) and pako (MIT and Zlib) libraries. Geopot OS is based on GrapheneOS; it is not
an official GrapheneOS release. Full license texts: <a href="/admin/geopot/static/LICENSES.txt">LICENSES.txt</a>.</p></section>
<script type="module" src="/admin/geopot/static/web-install.js"></script>"""


@app.get("/admin/geopot", response_class=HTMLResponse)
async def geopot_index(req: Request):
    s, r = await require_admin(req)
    if r:
        return r
    audit(s["user"], client_ip(req), "geopot_installer_open")
    body = '<p><a href="/admin">← Back to admin</a></p>' + geopot_page()
    return HTMLResponse(page("Geopot OS – web installer", body, s["user"], s["csrf"]), headers=GEOPOT_PAGE_HEADERS)


@app.get("/admin/geopot/static/{path:path}")
async def geopot_static(req: Request, path: str):
    s, r = await require_admin(req, touch=False)
    if r:
        return PlainTextResponse("Not signed in.", status_code=401)
    f = GEOPOT_STATIC.get(path)
    if not f:
        return PlainTextResponse("Not found.", status_code=404)
    with open(os.path.join(GEOPOT_DIR, f[0]), "rb") as fh:
        data = fh.read()
    return Response(data, media_type=f[1], headers=GEOPOT_STATIC_HEADERS)


@app.get("/admin/geopot/authz")
async def geopot_authz(req: Request):
    """auth_request from nginx for /admin/geopot/files/: 204 = admin, 401 = not signed in, 403 = no permission."""
    sid = req.cookies.get(COOKIE)
    s = get_session(req)
    if not s:
        return Response(status_code=401)
    if not is_admin_session(s):
        audit(s["user"], client_ip(req), "forbidden", path="/admin/geopot/files/")
        return Response(status_code=403)
    if now() - s["checked"] > ADMIN_RECHECK:
        ok, _ = await is_admin_sub(s["sub"])
        if not ok:
            SESSIONS.pop(sid, None)
            audit(s["user"], client_ip(req), "forbidden", path="/admin/geopot/files/")
            return Response(status_code=403)
        s["checked"] = now()
    uri = req.headers.get("x-original-uri", "")
    if uri.endswith(".zip"):
        audit(s["user"], client_ip(req), "geopot_download", file=uri.rsplit("/", 1)[-1][:100])
    return Response(status_code=204)


# ------------------------------------------------------------------ Geopot Guard: devices (D171, D173, D174)
# List of Geopot OS phones and remote wipe; everything goes to the audit (here and in the geopot-guard DB). The app calls
# the internal API of the geopot-guard container (gSec network, Bearer token); geopot-guard signs WIPE and the deadline (Ed25519).
# Roles (D173, D174):
#   superadmin (gSec admin in GEOPOT_DEVICES_ADMINS, default gg): all devices, tabs Devices ·
#     Unassigned · History · Audit, assignment (only to device users), deadline 1–90 days, rename, wipe,
#     link to predecessor, "Device user" flag in member management;
#   device user (marked in member management, device_users table in geopot-guard; also a gSec admin who is not
#     superadmin): ONLY their own assigned devices – list, history, neutral events (no initiator), wipe
#     (type the name) and cancelling a pending command. Someone else's device = 404 (also via JSON API), superadmin actions 403.
#   An unmarked regular gSec account cannot sign in to admin at all.
# The internal audit always shows the real initiator (by_role: admin / user / device). Times: Europe/Bratislava.
GUARD_API = os.environ.get("GEOPOT_GUARD_INTERNAL", "http://geopot-guard:8090").rstrip("/")
GUARD_TOKEN_FILE = "/secrets/geopot_guard_token"
GEOPOT_DEVICES_ADMINS = {u.strip() for u in os.environ.get("GEOPOT_DEVICES_ADMINS", "gg").split(",") if u.strip()}
WIPE_DAYS_MIN, WIPE_DAYS_MAX = 1, 90
ONLINE_MINUTES = 15            # Guard checks in every 5–10 min
GRACE_MS = 3600 * 1000         # after the deadline the phone waits one more hour (geopot-os G21), then wipes
DEV_ID_RE = re.compile(r"^[0-9a-f]{32}$")
CMD_ID_RE = re.compile(r"^c[0-9a-f]{16}$")
OWNER_RE = re.compile(r"^[a-z0-9._=/-]{1,64}$")
CMD_STATUS = {"pending": ("waiting for phone", "used"), "delivered": ("phone received the command", "free"),
              "executed": ("executed – phone is wiping", "locked"), "cancelled": ("cancelled", "used"),
              "expired": ("expired (not received within 24 h)", "expired")}
EVENT_TYPES = {   # audit filter: URL value → (label, actions)
    "": ("All", None),
    "registracia": ("Registration", "register,reregister"),
    "priradenie": ("Assignment", "assign,link,link_rejected"),
    "lehota": ("Deadline", "wipe_days_set"),
    "mazanie": ("Wipe", "wipe_requested,wipe_cancelled,command_delivered,command_executed,wipe_confirm_mismatch,wipe_test_result"),
    "premenovanie": ("Rename", "rename"),
    "odstranenie": ("Removal from list", "remove"),
    "pouzivatelia": ("Device users", "device_user_add,device_user_remove"),
}
DEVICES_CSS = """
.tabs{display:flex;gap:4px;border-bottom:1px solid var(--bd);margin:0 0 16px;flex-wrap:wrap}
.tabs a{padding:10px 14px;color:var(--mut);text-decoration:none;border-bottom:3px solid transparent;font-weight:600}
.tabs a.on{color:var(--fg);border-color:var(--acc)}
.tabs .n{display:inline-block;min-width:20px;padding:0 6px;margin-left:6px;border-radius:99px;background:var(--bg);border:1px solid var(--bd);font-size:12px;text-align:center}
.tabs .n.hot{background:var(--acc);color:#fff;border-color:var(--acc)}
a{color:var(--acc)}td a{text-decoration:none}td.nm{white-space:nowrap}
button.s{padding:6px 10px;font-size:13px}.acts{display:flex;gap:6px;flex-wrap:wrap;align-items:center}
.dot{display:inline-block;width:9px;height:9px;border-radius:50%;margin-right:6px;vertical-align:1px}
.dot.on{background:var(--grn)}.dot.off{background:#b0b6be}.dot.warn{background:#d97706}.warnt{color:#b45309}
dialog{border:0;border-radius:14px;box-shadow:0 20px 60px rgba(0,0,0,.35);padding:20px;width:min(520px,92vw);background:var(--card);color:var(--fg)}
dialog::backdrop{background:rgba(15,18,22,.45)}dialog h3{margin:0 0 8px;font-size:18px}
dialog .btns{display:flex;justify-content:flex-end;gap:8px;margin-top:16px}
dialog .box{background:var(--bg);border:1px solid var(--bd);border-radius:8px;padding:10px;margin:10px 0}
button.red{background:var(--red);color:#fff}button[disabled]{opacity:.45;cursor:not-allowed}
.tl{list-style:none;margin:0;padding:0 0 0 18px;border-left:2px solid var(--bd)}
.tl li{position:relative;padding:0 0 14px 10px}
.tl li::before{content:"";position:absolute;left:-25px;top:5px;width:12px;height:12px;border-radius:50%;background:var(--card);border:2px solid var(--acc)}
.tl li.red::before{border-color:var(--red)}.tl li.grn::before{border-color:var(--grn)}
.tl .t{color:var(--mut);font-size:13px;white-space:nowrap}
.who{font-size:12px;color:var(--mut);border:1px solid var(--bd);border-radius:99px;padding:1px 7px;margin-left:6px;white-space:nowrap}
.link{border:1px dashed var(--acc);border-radius:10px;padding:10px 12px;margin-top:10px}
details.ev summary{list-style:none;cursor:pointer;margin-top:0;color:var(--fg)}td[data-l="Status"] span{white-space:nowrap}details.ev summary::-webkit-details-marker{display:none}
details.ev .raw{margin-top:6px;font:12px ui-monospace,Menlo,monospace;color:var(--mut);background:var(--bg);border-radius:8px;padding:8px;white-space:pre-wrap;word-break:break-all}
.note{font-size:13px;background:#fff8e6;border:1px solid #f0d58c;border-radius:8px;padding:8px 10px;margin-top:6px;color:#1b1d22}
.chk{display:flex;align-items:center;gap:8px;font-size:14px;color:var(--fg);margin:0}.chk input{width:18px;height:18px}
.hint{font-size:12px;color:var(--mut);display:block;margin-top:2px}
"""
DEVICES_JS = """<script>
function gd(id){const d=document.getElementById(id);if(d&&d.showModal)d.showModal();return false}
function gclose(b){b.closest('dialog').close();return false}
function gmatch(i){const f=i.form;f.querySelector('button.red').disabled=(i.value!==f.dataset.name)}
const gfmt=new Intl.DateTimeFormat('en-GB',{timeZone:'Europe/Bratislava',day:'numeric',month:'short',hour:'2-digit',minute:'2-digit'});
function gdays(i){const f=i.form,o=f.querySelector('.calc'),d=parseInt(i.value,10),lc=parseInt(f.dataset.lc,10);
 if(!o)return;if(!(d>=1&&d<=90)||String(d)!==i.value.trim()){o.textContent='Enter a whole number 1–90.';return}
 if(!lc){o.textContent='';return}
 o.textContent='With a deadline of '+d+' '+(d===1?'day':'days')+' the phone wipes itself if it does not check in by '+gfmt.format(new Date(lc+d*864e5))+' (then at most about one more hour).'}
</script>"""


async def guard_api(method: str, path: str, **kw):
    with open(GUARD_TOKEN_FILE) as fh:
        tok = fh.read().strip()
    async with httpx.AsyncClient(timeout=10) as c:
        r = await c.request(method, GUARD_API + path, headers={"Authorization": "Bearer " + tok}, **kw)
    try:
        data = r.json()
    except ValueError:
        data = {}
    return r.status_code, data


def is_superadmin(s: dict) -> bool:
    return is_admin_session(s) and s["user"] in GEOPOT_DEVICES_ADMINS


async def device_user_info() -> tuple[set[str], dict[str, int]]:
    """(marked device users, number of active devices per owner) from geopot-guard."""
    _, du = await guard_api("GET", "/internal/device_users")
    return {u["name"] for u in du.get("users", [])}, du.get("active_devices_by_owner", {})


async def may_use_devices(user: str, admin: bool) -> bool:
    """D174: device admin is open to the superadmin, gSec admins and marked device users."""
    if admin:
        return True
    try:
        return user in (await device_user_info())[0]
    except Exception:  # noqa: BLE001 – geopot-guard unavailable = deny safely
        return False


async def require_devices_user(req: Request, touch: bool = True):
    """Signed-in admin or device user (active account and flag are re-checked every 5 min)."""
    s = get_session(req, touch)
    if not s:
        return None, RedirectResponse("/admin/login", status_code=303)
    if now() - s["checked"] > ADMIN_RECHECK:
        active, admin, _ = await account_sub(s["sub"])
        if not active or (is_admin_session(s) and not admin) or not await may_use_devices(s["user"], is_admin_session(s)):
            SESSIONS.pop(req.cookies.get(COOKIE), None)
            return None, deny(req, s["user"])
        s["checked"] = now()
    return s, None


async def all_devices() -> list[dict]:
    _, dv = await guard_api("GET", "/internal/devices")
    return dv.get("devices", [])


async def visible_devices(s: dict) -> list[dict]:
    """Superadmin sees all, others only their own (geopot-guard filters, the owner is checked once more here)."""
    if is_superadmin(s):
        return await all_devices()
    _, dv = await guard_api("GET", "/internal/devices", params={"owner": s["user"]})
    return [d for d in dv.get("devices", []) if d.get("owner") == s["user"]]


# ---------------------------------------------------------------- texts
def days_word(n: int) -> str:
    return f"{n} day" if n == 1 else f"{n} days"


def when(ts, ref: dt.datetime | None = None) -> str:
    """Short time in Europe/Bratislava: today 20:41 · yesterday 09:15 · 29 Dec 18:32 · 3 Jan 2027 18:32."""
    if isinstance(ts, str) or isinstance(ts, (int, float)):
        ts = parse_ts(ts)
    if not ts:
        return "—"
    loc = ts.astimezone(LOCAL_TZ)
    today = (ref or dt.datetime.now(dt.timezone.utc)).astimezone(LOCAL_TZ).date()
    if loc.date() == today:
        return loc.strftime("today %H:%M")
    if loc.date() == today - dt.timedelta(days=1):
        return loc.strftime("yesterday %H:%M")
    return loc.strftime("%-d %b %H:%M" if loc.year == today.year else "%-d %b %Y %H:%M")


def ago(minutes: int) -> str:
    if minutes < 60:
        return f"{minutes} min"
    if minutes < 48 * 60:
        h, m = divmod(minutes, 60)
        return f"{h} h {m} min" if m else f"{h} h"
    return days_word(minutes // 1440)


def lapse_ms(d: dict) -> int | None:
    """When the deadline passes (last contact + effective deadline); the phone wipes within an hour after that."""
    dl = parse_ts(d.get("wipe_deadline"))
    return int(dl.timestamp() * 1000) - GRACE_MS if dl else None


def state_html(d: dict) -> str:
    if d.get("status") == "wiped":
        return '<span class="badge locked">wiped</span>'
    if d.get("status") == "removed":
        return '<span class="badge used">removed</span>'
    m = d.get("offline_minutes")
    if m is None:
        return '<span class="dot off"></span>no contact'
    if m < ONLINE_MINUTES:
        return '<span class="dot on"></span>Online'
    eff = int(d.get("wipe_days_effective") or 14)
    cls = "warn" if m >= eff * 1440 / 2 else "off"
    return f'<span class="dot {cls}"></span>Offline {esc(ago(m))}{" ago" if m < 48 * 60 else ""}'


def selfwipe_html(d: dict, ref_ms: int | None = None) -> str:
    """Self-wipe in plain words. The deadline passes at lapse; the phone then waits one more hour before wiping."""
    if d.get("status") != "active":
        return "—"
    head = (f'<b>{esc(days_word(int(d.get("wipe_days") or 14)))}</b>' if d.get("supports_wipe_days")
            else "<b>Fixed deadline of 14 days</b>")
    lp = lapse_ms(d)
    if lp is None:
        return head
    now_ms = ref_ms if ref_ms is not None else int(time.time() * 1000)
    m = d.get("offline_minutes") or 0
    eff = int(d.get("wipe_days_effective") or 14)
    if lp <= now_ms:
        line = f'<span class="warnt">Deadline passed {esc(when(lp))} – the phone has probably wiped itself</span>'
    else:
        cls = "warnt" if m >= eff * 1440 / 2 else "mut"
        left = (lp - now_ms) // 86400000
        rest = f" (in {days_word(int(left))})" if cls == "warnt" and left >= 1 else ""
        line = f'<span class="{cls}">If it does not check in by {esc(when(lp))}{rest}, it wipes itself (at most about an hour later)</span>'
    pend = ""
    if d.get("supports_wipe_days") and d.get("wipe_days_pending"):
        pend = (f'<span class="hint">The phone still uses {esc(days_word(eff))}, it picks up the new deadline on its next '
                'connection.</span>')
    return f"{head}<br>{line}{pend}"


def actor_label(a: dict) -> str:
    """Real initiator for the internal audit (never shown in the regular user's view)."""
    actor, role = a.get("actor") or "?", a.get("by_role")
    if actor == "device" or role == "device":
        return "phone"
    if role == "auto":
        return "automatically"
    if role == "user":
        return f"user themselves ({actor})"
    return f"admin {actor}"


def dev_name(a: dict) -> str:
    return a.get("name") or (a.get("details") or {}).get("model") or a.get("model") or "unknown phone"


def sentence(a: dict) -> str:
    """Internal audit (superadmin): a plain sentence, no hash codes (those are in the details)."""
    det, act, n = a.get("details") or {}, a.get("action"), f"<b>{esc(dev_name(a))}</b>"
    if act == "register":
        return f"New phone {n} registered" + (" and is waiting in Unassigned." if det.get("owner") == "" else ".")
    if act == "reregister":
        return f"Phone {n} registered again" + (" (it had been removed from the list)." if det.get("was_removed") else ".")
    if act == "assign":
        old = f" (previously {esc(det['old'])})" if det.get("old") else " (was unassigned)"
        return f"Phone {n} assigned to user <b>{esc(det.get('new'))}</b>{old}."
    if act == "wipe_days_set":
        return (f"Self-wipe deadline of phone {n}: <b>{esc(days_word(int(det.get('new') or 0)))}</b> "
                f"(previously {esc(days_word(int(det.get('old') or 0)))}).")
    if act == "wipe_requested":
        return f"<b>Wipe</b> of phone {n} started."
    if act == "wipe_cancelled":
        return f"Wipe of phone {n} cancelled."
    if act == "command_delivered":
        return f"Phone {n} received the Wipe command."
    if act == "command_executed":
        return f"Phone {n} was <b>wiped</b>."
    if act == "wipe_confirm_mismatch":
        return f"Wrong name typed when wiping phone {n} – nothing was done."
    if act == "rename":
        return f"Phone renamed from <b>{esc(det.get('old'))}</b> to <b>{esc(det.get('new'))}</b>."
    if act == "remove":
        return f"Phone {n} removed from the list (stays in History)."
    if act == "link":
        return f"Phone {n} linked to previous installation <b>{esc(det.get('predecessor_name'))}</b>."
    if act == "link_rejected":
        return f"Suggested previous installation for phone {n} rejected."
    if act == "device_user_add":
        return f"Member <b>{esc(det.get('user'))}</b> marked as device user."
    if act == "device_user_remove":
        return f"Member <b>{esc(det.get('user'))}</b> is no longer a device user."
    if act == "archive_tests":
        return f"Test records ({esc(det.get('count'))}) moved to the archive."
    if act == "wipe_test_result":
        return f"Wipe test result for phone {n}: {esc(det.get('note'))}"
    if act == "bad_signature":
        return f"Request with an invalid signature for phone {n} rejected."
    if act == "ack_unknown_command":
        return f"Phone {n} acknowledged an unknown command – ignored."
    if act == "register_conflict":
        return f"Attempt to register a different key under the ID of phone {n} rejected."
    return f"{esc(act)} – {n}"


def neutral_sentence(a: dict, me: str) -> tuple[str, str] | None:
    """Device user view: neutral, no initiator; other events are not shown. (text, dot colour)"""
    det, act, n = a.get("details") or {}, a.get("action"), esc(dev_name(a))
    if act == "register":
        return f"Phone {n} registered", "grn"
    if act == "assign" and det.get("new") == me:
        return f"Phone {n} was assigned to you", "grn"
    if act == "wipe_days_set":
        return f"Self-wipe deadline of phone {n}: {esc(days_word(int(det.get('new') or 0)))}", ""
    if act == "wipe_requested":
        return f"A wipe command for phone {n} was issued", ""
    if act == "wipe_cancelled":
        return f"The wipe command for phone {n} was cancelled", ""
    if act == "command_executed":
        return f"Device was wiped – {n}", "red"
    if act == "rename":
        return f"Phone renamed to {esc(det.get('new'))}", ""
    return None


def tech_details(a: dict) -> str:
    det = a.get("details") or {}
    parts = [f"event: {a.get('action')}", f"who: {a.get('actor')} ({a.get('by_role') or 'admin'})"]
    if a.get("device"):
        parts.append(f"device ID: {a['device']}")
    parts += [f"{k}: {v}" for k, v in det.items()]
    return esc("\n".join(parts))


# ---------------------------------------------------------------- building blocks
def tabs_html(active: str, sup: bool, counts: dict) -> str:
    items = [("zariadenia", "Devices", counts.get("zariadenia"), False)]
    if sup:
        items.append(("nepriradene", "Unassigned", counts.get("nepriradene"), bool(counts.get("nepriradene"))))
    items.append(("historia", "History", counts.get("historia"), False))
    items.append(("audit", "Audit", None, False) if sup else ("udalosti", "Events", None, False))
    out = []
    for key, label, n, hot in items:
        badge = f'<span class="n{" hot" if hot else ""}">{n}</span>' if n is not None else ""
        out.append(f'<a href="/admin/geopot/devices?tab={key}" class="{"on" if key == active else ""}">{label}{badge}</a>')
    return '<nav class="tabs">' + "".join(out) + "</nav>"


def hidden(csrf: str, back: str) -> str:
    return f'<input type="hidden" name="csrf" value="{esc(csrf)}"><input type="hidden" name="back" value="{esc(back)}">'


def open_command(d: dict) -> dict | None:
    cmd = (d.get("commands") or [None])[0]
    return cmd if cmd and cmd.get("status") in ("pending", "delivered") else None


def actions_html(d: dict, sup: bool, csrf: str, back: str, choices: list[tuple[str, str]]) -> tuple[str, str]:
    """(buttons, dialogs) for an active device."""
    did, name = d["id"], d["name"]
    btn, dlg = [], []
    h = hidden(csrf, back)
    if sup:
        btn.append(f'<button class="sec s" type="button" onclick="return gd(\'rn-{did}\')">Rename</button>')
        dlg.append(f'<dialog id="rn-{did}"><form method="post" action="/admin/geopot/devices/{did}/rename">{h}'
                   f'<h3>Rename "{esc(name)}"</h3><label>New name</label>'
                   f'<input name="name" maxlength="60" value="{esc(name)}" required>'
                   '<div class="btns"><button class="sec" type="button" onclick="return gclose(this)">Cancel</button>'
                   '<button>Save</button></div></form></dialog>')
        opts = "".join(f'<option value="{esc(v)}"{" selected" if v == d.get("owner") else ""}>{esc(t)}</option>'
                       for v, t in choices)
        btn.append(f'<button class="sec s" type="button" onclick="return gd(\'as-{did}\')">Assign to user</button>')
        dlg.append(f'<dialog id="as-{did}"><form method="post" action="/admin/geopot/devices/{did}/owner">{h}'
                   f'<h3>Assign "{esc(name)}" to a user</h3><label>Device user</label>'
                   f'<select name="owner" required>{opts}</select>'
                   '<p class="mut">Only members marked as "Device user" in member management are offered. The new '
                   'user sees the phone in their list right away, the previous one no longer sees it. The change is written to the audit.</p>'
                   '<div class="btns"><button class="sec" type="button" onclick="return gclose(this)">Cancel</button>'
                   '<button>Assign</button></div></form></dialog>')
        if d.get("supports_wipe_days"):
            lc = parse_ts(d.get("last_contact"))
            lc_ms = int(lc.timestamp() * 1000) if lc else 0
            btn.append(f'<button class="sec s" type="button" onclick="return gd(\'wd-{did}\')">Self-wipe deadline</button>')
            dlg.append(f'<dialog id="wd-{did}"><form method="post" action="/admin/geopot/devices/{did}/wipe_days" '
                       f'data-lc="{lc_ms}">{h}<h3>Self-wipe deadline for "{esc(name)}"</h3>'
                       f'<label>Number of days (1–90)</label><input name="days" inputmode="numeric" pattern="[0-9]{{1,2}}" '
                       f'value="{esc(d.get("wipe_days") or 14)}" required oninput="gdays(this)">'
                       '<p class="mut calc"></p>'
                       '<p class="mut">The new deadline counts from the last contact; the phone picks it up on its next connection. '
                       'Warnings on the phone: with 14 days on day 10, 12 and 13, proportionally for other deadlines. It cannot be turned off.</p>'
                       '<div class="btns"><button class="sec" type="button" onclick="return gclose(this)">Cancel</button>'
                       '<button>Save deadline</button></div></form></dialog>')
        else:
            btn.append('<span><button class="sec s" type="button" disabled title="Fixed deadline of 14 days, can be changed after a system '
                       'update">Self-wipe deadline</button><span class="hint">Fixed deadline of 14 days, can be changed after a system '
                       'update</span></span>')
    cmd = open_command(d)
    if cmd and cmd["status"] == "pending":
        btn.append(f'<form class="inline" method="post" action="/admin/geopot/commands/{esc(cmd["id"])}/cancel">{h}'
                   '<button class="sec s">Cancel wipe</button></form>')
    elif not cmd:
        off = f'{esc(ago(d["offline_minutes"]))}' if d.get("offline_minutes") is not None else "—"
        owner = f'<span class="mut">User</span> {esc(d.get("owner") or "unassigned")} · ' if sup else ""
        btn.append(f'<button class="danger s" type="button" onclick="return gd(\'wp-{did}\')">Wipe phone</button>')
        dlg.append(f'<dialog id="wp-{did}"><form method="post" action="/admin/geopot/devices/{did}/wipe" data-name="{esc(name)}">{h}'
                   f'<h3>Wipe phone "{esc(name)}"?</h3>'
                   '<p>The phone will be <b>reset to factory state</b> on its next connection to the server (usually within '
                   '10 minutes). All data on it will be permanently lost. It can be cancelled until the phone receives the command.</p>'
                   f'<div class="box">{owner}<span class="mut">Model</span> {esc(d.get("model"))} · '
                   f'<span class="mut">Last contact</span> {esc(when(d.get("last_contact")))} ({off})</div>'
                   f'<label>To confirm, type the phone name: <b>{esc(name)}</b></label>'
                   '<input name="confirm_name" autocomplete="off" required oninput="gmatch(this)">'
                   '<p class="mut">The button unlocks only when the name matches exactly.</p>'
                   '<div class="btns"><button class="sec" type="button" onclick="return gclose(this)">Cancel</button>'
                   '<button class="red" disabled>Wipe phone</button></div></form></dialog>')
    return '<div class="acts">' + "".join(btn) + "</div>", "".join(dlg)


def cmd_badge(d: dict) -> str:
    cmd = open_command(d)
    if not cmd:
        return ""
    label, cls = CMD_STATUS.get(cmd["status"], (cmd["status"], "used"))
    return f'<br><span class="badge {cls}">wipe: {esc(label)}</span>'


def device_table(devs: list[dict], sup: bool, csrf: str, back: str, choices, ref_ms=None) -> str:
    rows, dialogs = [], []
    for d in devs:
        acts, dlg = actions_html(d, sup, csrf, back, choices)
        dialogs.append(dlg)
        rows.append(f'<tr><td data-l="Name" class="nm"><a href="/admin/geopot/devices/{d["id"]}"><b>{esc(d["name"])}</b></a></td>'
                    + (f'<td data-l="User">{esc(d.get("owner") or "—")}</td>' if sup else "")
                    + f'<td data-l="Model">{esc(d.get("model"))}</td><td data-l="Status"><span>{state_html(d)}{cmd_badge(d)}</span></td>'
                    f'<td data-l="Last contact">{esc(when(d.get("last_contact")))}</td>'
                    f'<td data-l="Self-wipe"><div>{selfwipe_html(d, ref_ms)}</div></td><td data-l="Actions">{acts}</td></tr>')
    head = ('<tr><th>Name</th>' + ("<th>User</th>" if sup else "") +
            '<th>Model</th><th>Status</th><th>Last contact</th><th>Self-wipe</th><th>Actions</th></tr>')
    return f'<div class="tbl"><table>{head}{"".join(rows)}</table></div>' + "".join(dialogs)


def initiator_of_wipe(d: dict, aud: list[dict], sup: bool) -> str:
    """Who started the wipe / removal (superadmin internal view only)."""
    if not sup:
        return ""
    if d.get("status") == "removed":
        a = next((x for x in aud if x.get("device") == d["id"] and x["action"] == "remove"), None)
        return actor_label(a) if a else "—"
    cmd = next((c for c in (d.get("commands") or []) if c.get("status") == "executed"), None)
    if not cmd:
        return "—"
    a = next((x for x in aud if x.get("device") == d["id"] and x["action"] == "wipe_requested"
              and (x.get("details") or {}).get("command") == cmd["id"]), None)
    return actor_label(a) if a else actor_label({"actor": cmd.get("created_by")})


def history_table(devs: list[dict], by_id: dict, aud: list[dict], sup: bool) -> str:
    if not devs:
        return '<p class="mut">No wiped or removed phones yet.</p>'
    rows = []
    for d in devs:
        res = (f'<span class="badge locked">wiped</span> {esc(fmt(parse_ts(d.get("wiped_at"))))}' if d["status"] == "wiped"
               else f'<span class="badge used">removed</span> {esc(fmt(parse_ts(d.get("removed_at"))))}')
        succ = by_id.get(d.get("successor_id") or "")
        nxt = (f'<a href="/admin/geopot/devices/{succ["id"]}">{esc(succ["name"])}</a> '
               f'<span class="mut">(registered {esc(when(succ.get("registered_at")))})</span>') if succ else ""
        rows.append(f'<tr><td data-l="Name" class="nm"><a href="/admin/geopot/devices/{d["id"]}"><b>{esc(d["name"])}</b></a></td>'
                    + (f'<td data-l="User">{esc(d.get("owner") or "—")}</td>' if sup else "")
                    + f'<td data-l="Model">{esc(d.get("model"))}</td><td data-l="Result">{res}</td>'
                    + (f'<td data-l="Started by">{esc(initiator_of_wipe(d, aud, sup))}</td><td data-l="Successor">{nxt}</td>' if sup else "")
                    + "</tr>")
    head = ("<tr><th>Name</th>" + ("<th>User</th>" if sup else "") + "<th>Model</th><th>Result</th>"
            + ("<th>Started by</th><th>Successor</th>" if sup else "") + "</tr>")
    return f'<div class="tbl"><table>{head}{"".join(rows)}</table></div>'


def candidate_html(d: dict, csrf: str, back: str) -> str:
    c = d.get("link_candidate")
    if not c:
        return ""
    h = hidden(csrf, back)
    assign = (f'<form class="inline" method="post" action="/admin/geopot/devices/{d["id"]}/link">{h}'
              f'<input type="hidden" name="predecessor" value="{esc(c["id"])}"><input type="hidden" name="assign" value="1">'
              f'<button class="s">Link{" and assign to " + esc(c["owner"]) if c.get("owner") else ""}</button></form>')
    reject = (f'<form class="inline" method="post" action="/admin/geopot/devices/{d["id"]}/link_reject">{h}'
              f'<input type="hidden" name="candidate" value="{esc(c["id"])}"><button class="sec s">Not the same phone</button></form>')
    return (f'<div class="link"><b>Possibly the same phone as "{esc(c["name"])}"</b> (wiped {esc(when(c.get("wiped_at")))}'
            f'{", user " + esc(c["owner"]) if c.get("owner") else ""}). The model matches and the phone registered '
            f'after the wipe. <div class="acts" style="margin-top:8px">{assign}{reject}</div>'
            '<p class="mut" style="margin:6px 0 0">After a wipe the phone gets a new identity (new key), so this is only a suggestion '
            'based on model and time. The superadmin confirms the link.</p></div>')


def timeline(entries: list[dict], sup: bool, me: str) -> str:
    items = []
    for a in entries:
        if sup:
            red = a["action"] in ("command_executed", "wipe_requested")
            grn = a["action"] in ("register", "reregister")
            items.append(f'<li class="{"red" if red else "grn" if grn else ""}">{sentence(a)}'
                         f'<span class="who">{esc(actor_label(a))}</span> <span class="t">{esc(fmt(parse_ts(a.get("ts"))))}</span></li>')
        else:
            n = neutral_sentence(a, me)
            if n:
                items.append(f'<li class="{n[1]}"><b>{n[0]}</b> <span class="t">{esc(fmt(parse_ts(a.get("ts"))))}</span></li>')
    return f'<ul class="tl">{"".join(items)}</ul>' if items else '<p class="mut">No events yet.</p>'


def local_day_ms(v: str, end: bool = False) -> int:
    """'2026-12-15' (day in Europe/Bratislava) → ms at the start of the day (end = start of the next day)."""
    try:
        d = dt.date.fromisoformat(v)
    except ValueError:
        return 0
    if end:
        d += dt.timedelta(days=1)
    return int(dt.datetime(d.year, d.month, d.day, tzinfo=LOCAL_TZ).timestamp() * 1000)


async def assign_choices() -> list[tuple[str, str]]:
    """Device users + superadmins, only active gSec accounts (value, label)."""
    marked, _ = await device_user_info()
    try:
        rows = {u["name"]: u for u in await load_directory()}
    except Exception:  # noqa: BLE001
        rows = {}
    out = []
    for n in sorted(marked | GEOPOT_DEVICES_ADMINS):
        u = rows.get(n)
        if rows and (not u or u["status"] != "aktivny"):
            continue
        label = n + (f" ({u['display']})" if u and u.get("display") and u["display"] != n else "")
        out.append((n, label + (" – superadmin" if n in GEOPOT_DEVICES_ADMINS else "")))
    return out


def safe_back(v: str) -> str:
    return v if re.match(r"^/admin/geopot/devices(/[0-9a-f]{32})?(\?[a-z0-9=&%._-]*)?$", v or "") else "/admin/geopot/devices"


# ---------------------------------------------------------------- pages
@app.get("/admin/geopot/devices", response_class=HTMLResponse)
async def geopot_devices(req: Request):
    s, r = await require_devices_user(req)
    if r:
        return r
    sup = is_superadmin(s)
    q = req.query_params
    tab = q.get("tab", "zariadenia")
    if tab not in (("zariadenia", "nepriradene", "historia", "audit") if sup else ("zariadenia", "historia", "udalosti")):
        tab = "zariadenia"
    back = safe_back(str(req.url.path) + ("?" + str(req.url.query) if req.url.query else ""))
    out = ['<p class="mut"><a href="/admin">← Admin</a> · Geopot Guard · <a href="/admin/geopot">Web installer</a></p>'
           if is_admin_session(s) else
           '<section class="ok"><b>My phones</b><p class="mut" style="margin:4px 0 0">Here you see the phones an admin '
           'assigned to you. The self-wipe deadline is set by the admin.</p></section>']
    flash = s.pop("guard_flash", None)
    if flash:
        out.append(f'<section class="{"ok" if flash[0] else "err"}"><p>{flash[1]}</p></section>')
    try:
        devs = await visible_devices(s)
        active = [d for d in devs if d["status"] == "active" and (d.get("owner") or not sup)]
        unassigned = [d for d in devs if d["status"] == "active" and not d.get("owner")] if sup else []
        hist = sorted((d for d in devs if d["status"] in ("wiped", "removed")),
                      key=lambda d: d.get("wiped_at") or d.get("removed_at") or "", reverse=True)
        out.append(tabs_html(tab, sup, {"zariadenia": len(active), "nepriradene": len(unassigned), "historia": len(hist)}))
        if tab == "zariadenia":
            out.append(await tab_devices(active, sup, s, q, back))
        elif tab == "nepriradene":
            out.append(await tab_unassigned(unassigned, s, back))
        elif tab == "historia":
            aud = []
            if sup and hist:
                _, au = await guard_api("GET", "/internal/audit", params={"action": "wipe_requested,remove", "limit": 1000})
                aud = au.get("audit", [])
            out.append('<section><h2>History</h2><p class="mut">Wiped and removed phones. They stay here permanently for '
                       'traceability; no commands are sent to them.</p>'
                       + history_table(hist, {d["id"]: d for d in devs}, aud, sup) + "</section>")
        elif tab == "audit":
            out.append(await tab_audit(devs, q, s["csrf"]))
        else:
            ids = [d["id"] for d in devs]
            ents = []
            if ids:
                _, au = await guard_api("GET", "/internal/audit", params=[("device", i) for i in ids] + [("limit", "300")])
                ents = au.get("audit", [])
            out.append('<section><h2>Events</h2>' + timeline(ents, False, s["user"]) + "</section>")
    except Exception as e:  # noqa: BLE001
        audit(s["user"], client_ip(req), "geopot_devices_failed", error=str(e)[:300])
        out.append('<section class="err"><h2>Devices</h2><p>The Geopot Guard service is not available.</p></section>')
    out.append(f"<style>{DEVICES_CSS}</style>{DEVICES_JS}")
    return HTMLResponse(page("Geopot OS – devices", "".join(out), s["user"], s["csrf"]))


async def tab_devices(active: list[dict], sup: bool, s: dict, q, back: str) -> str:
    if not active:
        msg = ("No assigned phones yet. New phones wait in the Unassigned tab." if sup
               else "You have no assigned phones. An admin assigns them.")
        return f'<section><h2>Devices</h2><p class="mut">{msg}</p></section>'
    shown, form = active, ""
    if sup:
        text, who, st = fold(q.get("q", "")), q.get("pouzivatel", ""), q.get("stav", "")
        owners = sorted({d.get("owner") for d in active if d.get("owner")})

        def keep(d):
            if text and text not in fold(f'{d["name"]} {d.get("owner")} {d.get("model")}'):
                return False
            if who and d.get("owner") != who:
                return False
            m = d.get("offline_minutes")
            if st == "online" and not (m is not None and m < ONLINE_MINUTES):
                return False
            if st == "offline" and (m is not None and m < ONLINE_MINUTES):
                return False
            if st == "blizko" and not (m is not None and m >= (d.get("wipe_days_effective") or 14) * 1440 / 2):
                return False
            return True
        shown = [d for d in active if keep(d)]
        sel = lambda opts, cur: "".join(f'<option value="{esc(k)}"{" selected" if k == cur else ""}>{esc(v)}</option>' for k, v in opts)
        form = ('<form method="get" action="/admin/geopot/devices" class="row filters"><input type="hidden" name="tab" value="zariadenia">'
                f'<div style="flex:3 1 220px"><label>Search (name, user, model)</label><input name="q" value="{esc(q.get("q", ""))}" '
                'placeholder="e.g. jana or Pixel 8"></div>'
                f'<div><label>User</label><select name="pouzivatel">{sel([("", "All")] + [(o, o) for o in owners], who)}</select></div>'
                f'<div><label>Status</label><select name="stav">{sel([("", "All"), ("online", "Online"), ("offline", "Offline"), ("blizko", "Self-wipe approaching")], st)}</select></div>'
                '<div style="flex:0 0 auto"><button>Filter</button></div></form>')
    choices = await assign_choices() if sup else []
    body = device_table(shown, sup, s["csrf"], back, choices) if shown else '<p class="mut">No phone matches the filter.</p>'
    return ('<section><h2>Devices</h2>' + form + body +
            f'<p class="mut">Online = the phone checked in within the last {ONLINE_MINUTES} minutes (it checks every 5–10 minutes). '
            'Self-wipe: if the phone does not check in by the time shown, it wipes itself even without a command – after the deadline '
            'it waits at most about one more hour for a connection. Times are Bratislava time. Wiped and removed phones are in the '
            'History tab.</p></section>')


async def tab_unassigned(devs: list[dict], s: dict, back: str) -> str:
    head = ('<section><h2>Unassigned phones</h2><p class="mut">A new phone registers itself after the first Geopot OS boot '
            'and appears here. Until you assign it, only the superadmin sees it and its self-wipe deadline is 14 days.</p>')
    if not devs:
        return head + '<p class="mut">No phone is waiting to be assigned.</p></section>'
    choices = await assign_choices()
    parts = []
    for d in devs:
        parts.append(device_table([d], True, s["csrf"], back, choices) + candidate_html(d, s["csrf"], back))
    return head + "".join(parts) + "</section>"


async def tab_audit(devs: list[dict], q, csrf: str) -> str:
    arch = q.get("archiv") == "1"
    dev, who, typ = q.get("zariadenie", ""), q.get("kto", ""), q.get("typ", "")
    od, do = q.get("od", ""), q.get("do", "")
    params = [("limit", "500"), ("archived", "1" if arch else "0")]
    if DEV_ID_RE.match(dev):
        params.append(("device", dev))
    if who and len(who) <= 64:
        params.append(("actor", who))
    if typ in EVENT_TYPES and EVENT_TYPES[typ][1]:
        params.append(("action", EVENT_TYPES[typ][1]))
    if local_day_ms(od):
        params.append(("since", str(local_day_ms(od))))
    if local_day_ms(do):
        params.append(("until", str(local_day_ms(do, end=True))))
    _, au = await guard_api("GET", "/internal/audit", params=params)
    ents = [a for a in au.get("audit", []) if a.get("action") != "command_delivered" or typ == "mazanie"]
    sel = lambda opts, cur: "".join(f'<option value="{esc(k)}"{" selected" if k == cur else ""}>{esc(v)}</option>' for k, v in opts)
    dev_opts = [("", "All")] + [(d["id"], f'{d["name"]} ({d.get("model")}' + (", wiped)" if d["status"] == "wiped" else ")"))
                                   for d in devs]
    actors = sorted({a["actor"] for a in au.get("audit", [])} | ({who} if who else set()))
    form = ('<form method="get" action="/admin/geopot/devices" class="row filters"><input type="hidden" name="tab" value="audit">'
            + ('<input type="hidden" name="archiv" value="1">' if arch else "") +
            f'<div><label>Device</label><select name="zariadenie">{sel(dev_opts, dev)}</select></div>'
            f'<div><label>Who</label><select name="kto">{sel([("", "All")] + [(a, "phone" if a == "device" else a) for a in actors], who)}</select></div>'
            f'<div><label>Event type</label><select name="typ">{sel([(k, v[0]) for k, v in EVENT_TYPES.items()], typ)}</select></div>'
            f'<div><label>From</label><input type="date" name="od" value="{esc(od)}"></div>'
            f'<div><label>To</label><input type="date" name="do" value="{esc(do)}"></div>'
            '<div style="flex:0 0 auto"><button>Filter</button> <a class="mut" href="/admin/geopot/devices?tab=audit'
            + ('&archiv=1' if arch else '') + '">Clear</a></div></form>')
    rows = "".join(
        f'<tr><td data-l="When" style="white-space:nowrap">{esc(fmt(parse_ts(a.get("ts"))))}</td>'
        f'<td data-l="Event"><details class="ev"><summary>{sentence(a)} <span class="mut">▸</span></summary>'
        f'<div class="raw">{tech_details(a)}</div></details></td><td data-l="Started by">{esc(actor_label(a))}</td></tr>'
        for a in ents)
    table = (f'<div class="tbl"><table><tr><th>When</th><th>Event</th><th>Started by</th></tr>{rows}</table></div>'
             if ents else '<p class="mut">No event matches the filter.</p>')
    tail = []
    if arch:
        tail.append('<a href="/admin/geopot/devices?tab=audit">← Back to audit</a>')
    else:
        tail.append(f'<a href="/admin/geopot/devices?tab=audit&archiv=1">Test record archive ({int(au.get("archived_count") or 0)})</a>')
        if au.get("tests_pending"):
            tail.append(f'<form class="inline" method="post" action="/admin/geopot/audit/archive_tests">'
                        f'{hidden(csrf, "/admin/geopot/devices?tab=audit")}'
                        f'<button class="sec s">Move test records to the archive ({int(au["tests_pending"])})</button></form>')
    title = "Test record archive" if arch else "Audit"
    return (f'<section><h2>{title}</h2>{form}{table}<p class="mut">Click an event to see technical details '
            '(device ID, command ID). Test records (claude-test…, Geopot probe) are moved to the archive, not deleted. '
            f'Times are Bratislava time.</p><p class="acts">{" ".join(tail)}</p></section>')


@app.get("/admin/geopot/devices/{dev}", response_class=HTMLResponse)
async def geopot_device_detail(req: Request, dev: str):
    s, r = await require_devices_user(req)
    if r:
        return r
    sup = is_superadmin(s)
    if not DEV_ID_RE.match(dev):
        return PlainTextResponse("Not found.", status_code=404)
    try:
        devs = await visible_devices(s)
    except Exception as e:  # noqa: BLE001
        audit(s["user"], client_ip(req), "geopot_devices_failed", error=str(e)[:300])
        return HTMLResponse(page("Geopot OS – device", '<section class="err"><p>The Geopot Guard service is not available.</p></section>',
                                 s["user"], s["csrf"]), status_code=503)
    by_id = {d["id"]: d for d in devs}
    d = by_id.get(dev)
    if not d:
        audit(s["user"], client_ip(req), "forbidden", path=req.url.path)
        return PlainTextResponse("Not found.", status_code=404)
    back = f"/admin/geopot/devices/{dev}"
    _, au = await guard_api("GET", "/internal/audit", params=[("device", dev), ("limit", "300")])
    ents = au.get("audit", [])
    acts, dlg = ("", "")
    if d["status"] == "active":
        acts, dlg = actions_html(d, sup, s["csrf"], back, await assign_choices() if sup else [])
    kv = []
    if sup:
        kv.append(("User", esc(d.get("owner") or "unassigned")))
    kv += [("Model", esc(d.get("model"))),
           ("Status", f'{state_html(d)}{cmd_badge(d)} · last contact {esc(fmt(parse_ts(d.get("last_contact"))))}')]
    if d["status"] == "active":
        note = ("" if d.get("supports_wipe_days") else
                '<div class="note">Fixed deadline of 14 days, can be changed after a system update.</div>')
        kv.append(("Self-wipe", selfwipe_html(d) + note))
    elif d["status"] == "wiped":
        kv.append(("Wiped", esc(fmt(parse_ts(d.get("wiped_at"))))))
    else:
        kv.append(("Removed from list", esc(fmt(parse_ts(d.get("removed_at"))))))
    kv += [("System", f'Geopot OS {esc(d.get("build") or "—")} · Geopot Guard {esc(d.get("app_version") or "—")}'),
           ("Registered", esc(fmt(parse_ts(d.get("registered_at")))))]
    rel = []
    pred, succ = by_id.get(d.get("predecessor_id") or ""), by_id.get(d.get("successor_id") or "")
    if pred:
        rel.append(f'<div class="link"><b>The same phone before the wipe:</b> <a href="/admin/geopot/devices/{pred["id"]}">'
                   f'{esc(pred["name"])}</a><br><span class="mut">registered {esc(fmt(parse_ts(pred.get("registered_at"))))}'
                   f', wiped {esc(fmt(parse_ts(pred.get("wiped_at"))))}</span></div>')
    if succ:
        rel.append(f'<div class="link"><b>After the wipe it continues as:</b> <a href="/admin/geopot/devices/{succ["id"]}">'
                   f'{esc(succ["name"])}</a><br><span class="mut">registered {esc(fmt(parse_ts(succ.get("registered_at"))))}</span></div>')
    if sup and d["status"] == "active":
        rel.append(candidate_html(d, s["csrf"], back))
    tech = ""
    if sup:
        tech = (f'<details class="ev"><summary class="mut">Technical details ▸</summary><div class="raw">device ID {esc(d["id"])}\n'
                f'product {esc(d.get("product") or "—")} · StrongBox {"yes" if d.get("strongbox") else "no"}\n'
                f'build {esc(d.get("build") or "—")} · Guard {esc(d.get("app_version") or "—")}</div></details>')
    flash = s.pop("guard_flash", None)
    body = ([f'<section class="{"ok" if flash[0] else "err"}"><p>{flash[1]}</p></section>'] if flash else []) + [
        f'<section><p class="mut" style="margin:0 0 6px"><a href="/admin/geopot/devices?tab='
        f'{"historia" if d["status"] != "active" else "zariadenia" if d.get("owner") or not sup else "nepriradene"}">← Back</a></p>'
        f'<h2>{esc(d["name"])}</h2>{acts}'
        '<div class="row" style="align-items:flex-start;gap:24px;margin-top:14px"><div style="flex:1 1 380px">'
        f'<table class="kv">{"".join(f"<tr><th>{k}</th><td>{v}</td></tr>" for k, v in kv)}</table>{tech}{"".join(rel)}</div>'
        f'<div style="flex:1 1 380px"><h3 style="margin:0 0 10px;font-size:16px">History</h3>{timeline(ents, sup, s["user"])}'
        + ('<p class="mut">Each event shows who started it: <i>user themselves</i>, <i>admin &lt;name&gt;</i>, '
           '<i>phone</i> or <i>automatically</i>.</p>' if sup else "")
        + f'</div></div></section>{dlg}<style>{DEVICES_CSS}</style>{DEVICES_JS}']
    return HTMLResponse(page(f"{d['name']} – device", "".join(body), s["user"], s["csrf"]))


@app.get("/admin/geopot/api/devices")
async def geopot_api_devices(req: Request):
    """JSON: devices the signed-in user may see (superadmin all, otherwise only their own)."""
    s, r = await require_devices_user(req, touch=False)
    if r:
        return JSONResponse({"error": "unauthorized"}, status_code=401 if r.status_code == 303 else 403)
    return {"devices": await visible_devices(s)}


@app.get("/admin/geopot/api/devices/{dev}")
async def geopot_api_device(req: Request, dev: str):
    s, r = await require_devices_user(req, touch=False)
    if r:
        return JSONResponse({"error": "unauthorized"}, status_code=401 if r.status_code == 303 else 403)
    d = [x for x in await visible_devices(s) if x["id"] == dev] if DEV_ID_RE.match(dev) else []
    if not d:
        return JSONResponse({"error": "not_found"}, status_code=404)
    return d[0]


# ---------------------------------------------------------------- actions
async def _guard_action(req: Request, method_path: str, payload: dict, action: str, ok_msg: str, errors: dict,
                        superadmin_only: bool = True, device: str | None = None, command: str | None = None,
                        extra: dict | None = None, form: dict | None = None, **adetails):
    s, r = await require_devices_user(req)
    if r:
        return r
    sup = is_superadmin(s)
    if superadmin_only and not sup:
        return deny(req, s["user"]) if is_admin_session(s) else deny_user(req, s["user"])
    if form is None:
        form = await check_csrf(req, s)
        if form is None:
            return PlainTextResponse("Invalid form.", status_code=403)
    back = safe_back(str(form.get("back", "")))
    body = {"actor": s["user"], "actor_role": "admin" if sup else "user",
            **{k: " ".join(str(form.get(v, "")).split()) for k, v in payload.items()}, **(extra or {})}
    if not sup:
        # device user: only their own device / a command of their own device (otherwise 404, nothing is sent)
        mine = await visible_devices(s)
        ok = any(d["id"] == device for d in mine) if device else any(
            c.get("id") == command for d in mine for c in (d.get("commands") or []))
        if not ok:
            audit(s["user"], client_ip(req), "forbidden", path=req.url.path)
            return PlainTextResponse("Not found.", status_code=404)
        body["owner"] = s["user"]
    try:
        code, data = await guard_api("POST", method_path, json=body)
    except Exception as e:  # noqa: BLE001
        code, data = 0, {"error": str(e)[:200]}
    good = code == 200
    audit(s["user"], client_ip(req), action, ok=good, status=code, error=data.get("error"), **adetails)
    msg = ok_msg if good else errors.get(data.get("error"), f"Action failed ({data.get('error') or code}).")
    s["guard_flash"] = (good, esc(msg) if not callable(msg) else msg(data))
    return RedirectResponse(back, status_code=303)


async def _sup_form(req: Request):
    """Superadmin form with verified CSRF; otherwise (None, response)."""
    s, r = await require_devices_user(req)
    if r:
        return None, None, r
    if not is_superadmin(s):
        return None, None, deny(req, s["user"]) if is_admin_session(s) else deny_user(req, s["user"])
    form = await check_csrf(req, s)
    if form is None:
        return None, None, PlainTextResponse("Invalid form.", status_code=403)
    return s, form, None


@app.post("/admin/geopot/devices/{dev}/wipe")
async def geopot_wipe(req: Request, dev: str):
    if not DEV_ID_RE.match(dev):
        return PlainTextResponse("Not found.", status_code=404)
    return await _guard_action(req, f"/internal/devices/{dev}/wipe", {"confirm_name": "confirm_name"}, "geopot_wipe_requested",
                               "The Wipe command has been issued. The phone will receive it at its next check-in (within 10 minutes).",
                               {"confirm_name": "The phone name does not match – the command was NOT issued.",
                                "command_exists": "Another command is already waiting for this phone.",
                                "not_active": "The phone is already wiped.",
                                "unknown_device": "The phone does not exist."},
                               superadmin_only=False, device=dev)


@app.post("/admin/geopot/commands/{cid}/cancel")
async def geopot_cancel(req: Request, cid: str):
    if not CMD_ID_RE.match(cid):
        return PlainTextResponse("Not found.", status_code=404)
    return await _guard_action(req, f"/internal/commands/{cid}/cancel", {}, "geopot_wipe_cancelled",
                               "The wipe has been cancelled.",
                               {"not_pending": "The wipe can no longer be cancelled – the phone has received the command (or it is no longer valid)."},
                               superadmin_only=False, command=cid)


@app.post("/admin/geopot/devices/{dev}/rename")
async def geopot_rename(req: Request, dev: str):
    if not DEV_ID_RE.match(dev):
        return PlainTextResponse("Not found.", status_code=404)
    return await _guard_action(req, f"/internal/devices/{dev}/rename", {"name": "name"}, "geopot_rename",
                               "Name saved.", {"name": "The name must not be empty."}, device=dev)


@app.post("/admin/geopot/devices/{dev}/wipe_days")
async def geopot_wipe_days(req: Request, dev: str):
    if not DEV_ID_RE.match(dev):
        return PlainTextResponse("Not found.", status_code=404)
    s, form, r = await _sup_form(req)
    if r:
        return r
    raw = str(form.get("days", "")).strip()
    days = int(raw) if raw.isdigit() and WIPE_DAYS_MIN <= int(raw) <= WIPE_DAYS_MAX else None
    if days is None:
        s["guard_flash"] = (False, "The deadline must be a whole number of 1–90 days – nothing was changed.")
        return RedirectResponse(safe_back(str(form.get("back", ""))), status_code=303)
    return await _guard_action(req, f"/internal/devices/{dev}/wipe_days", {}, "geopot_wipe_days",
                               "Deadline saved. The phone will pick it up at its next check-in (within 10 minutes).",
                               {"days": "The deadline must be a whole number of 1–90 days."}, device=dev, extra={"days": days},
                               form=form, days=days)


@app.post("/admin/geopot/devices/{dev}/owner")
async def geopot_owner(req: Request, dev: str):
    if not DEV_ID_RE.match(dev):
        return PlainTextResponse("Not found.", status_code=404)
    s, form, r = await _sup_form(req)
    if r:
        return r
    owner = str(form.get("owner", "")).strip().lower()
    allowed = {v for v, _ in await assign_choices()}
    state = None
    if OWNER_RE.match(owner) and owner not in SERVICE_USERS and owner in allowed:
        try:
            state = await existing_account(owner)
        except Exception:  # noqa: BLE001
            state = None
    if state != "active":
        s["guard_flash"] = (False, esc(f'"{owner}" is not an active device user – the assignment was not changed. '
                                       'First mark them as "Device user" in member management.'))
        return RedirectResponse(safe_back(str(form.get("back", ""))), status_code=303)
    return await _guard_action(req, f"/internal/devices/{dev}/owner", {}, "geopot_assign",
                               f"The phone is assigned to user {owner}.", {"owner": "Invalid account."},
                               device=dev, extra={"owner": owner}, form=form, owner=owner)


@app.post("/admin/geopot/devices/{dev}/link")
async def geopot_link(req: Request, dev: str):
    if not DEV_ID_RE.match(dev):
        return PlainTextResponse("Not found.", status_code=404)
    s, form, r = await _sup_form(req)
    if r:
        return r
    pred = str(form.get("predecessor", ""))
    if not DEV_ID_RE.match(pred):
        return PlainTextResponse("Invalid form.", status_code=400)
    return await _guard_action(req, f"/internal/devices/{dev}/link", {}, "geopot_link",
                               "The phone is linked to the previous installation.",
                               {"not_candidate": "This suggestion is no longer valid – nothing was changed."}, device=dev,
                               extra={"predecessor": pred, "assign": form.get("assign") == "1"}, form=form, predecessor=pred)


@app.post("/admin/geopot/devices/{dev}/link_reject")
async def geopot_link_reject(req: Request, dev: str):
    if not DEV_ID_RE.match(dev):
        return PlainTextResponse("Not found.", status_code=404)
    s, form, r = await _sup_form(req)
    if r:
        return r
    cand = str(form.get("candidate", ""))
    if not DEV_ID_RE.match(cand):
        return PlainTextResponse("Invalid form.", status_code=400)
    return await _guard_action(req, f"/internal/devices/{dev}/link_reject", {}, "geopot_link_reject",
                               "Suggestion rejected.", {}, device=dev, extra={"candidate": cand}, form=form, candidate=cand)


@app.post("/admin/geopot/audit/archive_tests")
async def geopot_archive_tests(req: Request):
    s, form, r = await _sup_form(req)
    if r:
        return r
    return await _guard_action(req, "/internal/audit/archive_tests", {}, "geopot_archive_tests",
                               "Test records moved to the archive (nothing was deleted).", {}, form=form)


@app.post("/admin/geopot/device_users/{name}")
async def geopot_device_user(req: Request, name: str):
    """Member management: "Device user" (superadmin only). Unmarking is not possible while the member has assigned phones."""
    s, form, r = await _sup_form(req)
    if r:
        return r
    back = str(form.get("back", ""))
    back = back if back.startswith("/admin?") or back == "/admin" else "/admin"
    enabled = form.get("enabled") == "1"
    if not OWNER_RE.match(name) or name in SERVICE_USERS or name in GEOPOT_DEVICES_ADMINS:
        s["du_flash"] = (False, esc(f"The account {name} cannot be marked."))
        return RedirectResponse(back + "#members", status_code=303)
    if enabled:
        try:
            state = await existing_account(name)
        except Exception:  # noqa: BLE001
            state = None
        if state != "active":
            s["du_flash"] = (False, esc(f"The account {name} is not active – it cannot be marked."))
            return RedirectResponse(back + "#members", status_code=303)
    try:
        code, data = await guard_api("POST", f"/internal/device_users/{name}",
                                     json={"actor": s["user"], "actor_role": "admin", "enabled": enabled})
    except Exception as e:  # noqa: BLE001
        code, data = 0, {"error": str(e)[:200]}
    audit(s["user"], client_ip(req), "geopot_device_user", target=name, enabled=enabled, ok=code == 200, status=code)
    if code == 200:
        s["du_flash"] = (True, esc(f"{name} is now a device user." if enabled else f"{name} is no longer a device user."))
    elif data.get("error") == "has_devices":
        devs = ", ".join(data.get("devices") or [])
        s["du_flash"] = (False, esc(f"{name} has assigned phones ({devs}). The flag can be removed only after they are moved to "
                                    "another user. ") + f'<a href="/admin/geopot/devices?tab=zariadenia&pouzivatel='
                         f'{urllib.parse.quote(name)}">Move devices…</a>')
    else:
        s["du_flash"] = (False, esc(f"The change failed ({data.get('error') or code})."))
    return RedirectResponse(back + "#members", status_code=303)


def device_user_cell(u: dict, du: tuple | None, csrf: str, back: str, can_edit: bool) -> str:
    """The "Geopot devices" column in member management (D174)."""
    if du is None:
        return '<span class="mut">unavailable</span>'
    marked, counts = du
    name, n = u["name"], counts.get(u["name"], 0)
    word = f'{n} {"device" if n == 1 else "devices"}' if n else ""
    cnt = f'<span class="hint">{word}</span>' if n else ""
    if name in GEOPOT_DEVICES_ADMINS:
        return ('<label class="chk"><input type="checkbox" checked disabled> Device user</label>'
                f'<span class="hint">superadmin{" · " + word if n else ""}</span>')
    on = name in marked
    if not can_edit or name in SERVICE_USERS or u["deactivated"]:
        return f'<label class="chk"><input type="checkbox"{" checked" if on else ""} disabled> Device user</label>{cnt}'
    return (f'<form method="post" action="/admin/geopot/device_users/{esc(name)}" style="margin:0">'
            f'<input type="hidden" name="csrf" value="{esc(csrf)}"><input type="hidden" name="back" value="{esc(back)}">'
            f'<input type="hidden" name="enabled" value="{"0" if on else "1"}">'
            f'<label class="chk"><input type="checkbox"{" checked" if on else ""} onchange="this.form.submit()"> Device user'
            f'</label><noscript><button class="sec s">{"Unmark" if on else "Mark"}</button></noscript>{cnt}</form>')


# ------------------------------------------------------------------ off-site backup (D116)
BACKUP_STATUS = os.path.join(DATA, "offsite-backup.json")   # written by server/scripts/offsite-backup.sh (root)
BACKUP_MAX_AGE = 26 * 3600                                   # daily backup 03:30–03:45 + margin


def human_bytes(n) -> str:
    n = float(n or 0)
    for unit in ("B", "kB", "MB", "GB", "TB"):
        if n < 1000 or unit == "TB":
            return f"{n:.0f} {unit}" if unit in ("B", "kB") else f"{n:.1f} {unit}"
        n /= 1000


def backup_section() -> str:
    try:
        st = json.load(open(BACKUP_STATUS))
    except FileNotFoundError:
        return ('<section id="backup" class="err"><h2>Off-site backup</h2>'
                '<p>No backup to Backblaze B2 has run yet.</p></section>')
    except Exception:  # noqa: BLE001
        return '<section id="backup" class="err"><h2>Off-site backup</h2><p>Cannot read the backup status.</p></section>'
    at = parse_ts(st.get("finished_at"))
    age = (dt.datetime.now(dt.timezone.utc) - at).total_seconds() if at else None
    ok = bool(st.get("ok")) and age is not None and age < BACKUP_MAX_AGE
    if ok:
        badge = '<span class="badge free">OK</span>'
    elif st.get("ok"):
        badge = '<span class="badge revoked">error: the last backup is older than 26 hours</span>'
    else:
        badge = f'<span class="badge revoked">error</span> <span class="mut">{esc(st.get("error") or "")}</span>'
    rows = [("Status", badge), ("Last run", f'{fmt(at)} <span class="mut">({int(st.get("duration_s") or 0)} s)</span>')]
    last = st if st.get("ok") else (st.get("last_ok") or {})
    if last.get("snapshot"):
        if not st.get("ok"):
            rows.append(("Last successful", fmt(parse_ts(last.get("finished_at")))))
        rows.append(("Backup size", f'{human_bytes(last.get("total_bytes"))} '
                     f'<span class="mut">(new in this backup {human_bytes(last.get("added_bytes"))}, snapshot {esc(last["snapshot"])})</span>'))
    if st.get("repo_bytes") is not None:
        n = int(st.get("snapshots") or 0)
        word = "backup" if n == 1 else "backups"
        rows.append(("B2 storage", f'{human_bytes(st["repo_bytes"])} compressed, {n} {word}'))
    chk = st.get("check") or {}
    if chk:
        rows.append(("Storage check", f'{"OK" if chk.get("ok") else "error"} · {fmt(parse_ts(chk.get("at")))}'))
    body = "".join(f'<tr><th>{k}</th><td>{v}</td></tr>' for k, v in rows)
    return (f'<section id="backup"{"" if ok else " class=err"}><h2>Off-site backup</h2>'
            f'<div class="tbl"><table class="kv">{body}</table></div>'
            '<p class="mut">Daily at 03:30 (+ up to 15 min) encrypted backup (restic) to Backblaze B2: Synapse and MAS databases, '
            'media, signing keys, configuration, admin. 10 daily and 4 weekly backups are kept, storage check '
            'once a week. Restore: docs/OBNOVA.md.</p></section>')


# ------------------------------------------------------------------ reserved names (D114)
# The list lives in the MAS policy dynamic data (admin API /policy-data, policy_data table in the mas DB): key
# registration.banned_usernames.literals. MAS adds it to the static list from config.yaml (arrays are merged),
# switches the policy right on save and survives a restart (loads it at start and checks every minute). Registering
# a reserved name gets the same answer as a taken name in the patched MAS (1.29.0-gsec2). No account is created,
# nothing is burned in Synapse — after unblocking, the name can be registered normally.
USERNAME_RE = re.compile(r"^[a-z0-9.=_/+-]+$")   # same rule as the MAS policy (register.rego)
_reserved_lock = asyncio.Lock()


def reserved_db():
    c = notes_db()
    c.execute("create table if not exists reserved_names (name text primary key, by text, at text)")
    return c


async def reserved_load() -> tuple[dict, list[str]]:
    try:
        data = (await mas("GET", "/policy-data/latest"))["data"]["attributes"]["data"] or {}
    except RuntimeError as e:
        if ": 404 " not in str(e):
            raise
        data = {}
    lit = ((data.get("registration") or {}).get("banned_usernames") or {}).get("literals") or []
    return data, sorted({str(x) for x in lit})


async def reserved_save(data: dict, names: list[str]):
    data = json.loads(json.dumps(data))          # other dynamic data keys are kept
    data.setdefault("registration", {}).setdefault("banned_usernames", {})["literals"] = sorted(set(names))
    await mas("POST", "/policy-data", json={"data": data})


def reserved_normalize(raw: str) -> tuple[str, str | None]:
    """Returns (name, error). Case-insensitive: MAS trims and lowercases the name on registration."""
    n = (raw or "").strip().lower()
    if n.startswith("@"):
        n = n[1:]
    if n.endswith(":" + SERVER_NAME):
        n = n[: -len(SERVER_NAME) - 1]
    if not n:
        return n, "Enter a username."
    if not USERNAME_RE.match(n):
        return n, "The username may contain only lowercase letters without accents, digits and the characters . _ - + / ="
    if n.isdigit():
        return n, "The username must contain at least one character that is not a digit."
    if len(f"@{n}:{SERVER_NAME}") > 255:
        return n, "The username is too long."
    return n, None


async def existing_account(name: str) -> str | None:
    """Account status if the name already belongs to an account in MAS or Synapse (even deactivated), otherwise None."""
    async with (await mas_pool()).acquire() as c:
        row = await c.fetchrow("select locked_at, deactivated_at from users where lower(username) = $1", name)
    if row:
        return "deactivated" if row["deactivated_at"] else "locked" if row["locked_at"] else "active"
    try:
        await synapse_admin("GET", f"/_synapse/admin/v2/users/{urllib.parse.quote(f'@{name}:{SERVER_NAME}')}")
        return "exists in Synapse"
    except httpx.HTTPStatusError as e:
        if e.response.status_code == 404:
            return None
        raise


def reserved_section(names: list[str], csrf: str, flash) -> str:
    with reserved_db() as db:
        meta = {n: (by, at) for n, by, at in db.execute("select name, by, at from reserved_names").fetchall()}
    hidden = f'<input type="hidden" name="csrf" value="{esc(csrf)}">'
    rows = []
    for n in names:
        by, at = meta.get(n, (None, None))
        rows.append(f'<tr><td data-l="Name"><b>{esc(n)}</b></td><td data-l="Reserved by">{esc(by or "—")}</td>'
                    f'<td data-l="When">{fmt(parse_ts(at))}</td><td>'
                    f'<form class="inline" method="post" action="/admin/reserved/remove" '
                    f'onsubmit="return confirm(\'Unblock the name {esc(n)}? Anyone will then be able to register it.\')">'
                    f'{hidden}<input type="hidden" name="name" value="{esc(n)}"><button class="sec">Unblock</button></form></td></tr>')
    msg = ""
    if flash:
        kind, text = flash
        msg = f'<p class="msg {"ok" if kind == "ok" else "err"}">{esc(text)}</p>'
    table = (f'<div class="tbl"><table><tr><th>Name</th><th>Reserved by</th><th>When</th><th></th></tr>{"".join(rows)}</table></div>'
             if rows else '<p class="mut">No reserved names.</p>')
    return (f'<section id="reserved"><h2>Reserved names{f" ({len(names)})" if names else ""}</h2>{msg}'
            f'<form method="post" action="/admin/reserved" class="row filters">{hidden}'
            f'<div style="flex:3 1 220px"><label for="r-name">Username without an account</label>'
            f'<input id="r-name" name="name" placeholder="e.g. jana" autocomplete="off" required maxlength="200"></div>'
            f'<div style="flex:0 0 auto"><button>Reserve</button></div></form>{table}'
            '<p class="mut">Nobody can register a reserved name (regardless of case). Registration shows '
            'the same message as for a taken name, so it cannot be detected that the name is reserved. The change applies immediately, '
            'without a restart. After unblocking, the name can be registered normally. A name that already has an account cannot be reserved — '
            'use Lock for that. System names (e.g. admin, support) are permanently blocked by the server configuration.</p></section>')


async def reserved_action(req: Request, add: bool):
    s, r = await require_admin(req)
    if r:
        return r
    form = await check_csrf(req, s)
    if form is None:
        return PlainTextResponse("Invalid CSRF token.", status_code=403)
    ip = client_ip(req)
    name, err = reserved_normalize(str(form.get("name", "")))
    async with _reserved_lock:
        data, names = await reserved_load()
        if add:
            if not err and name in names:
                err = f'The name "{name}" is already reserved.'
            if not err:
                state = await existing_account(name)
                if state:
                    err = (f'The name "{name}" already has an account (status: {state}), so it was not reserved. '
                           "You can lock the existing account in the member list.")
                    audit(s["user"], ip, "reserved_add_refused", name=name, reason="account exists")
            if not err:
                await reserved_save(data, names + [name])
                with reserved_db() as db:
                    db.execute("insert or replace into reserved_names values (?,?,?)",
                               (name, s["user"], dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds")))
                audit(s["user"], ip, "reserved_add", name=name)
                s["res_flash"] = ("ok", f'The name "{name}" is reserved. Registering this name will now fail.')
        else:
            if not err and name not in names:
                err = f'The name "{name}" is not in the reserved list.'
            if not err:
                await reserved_save(data, [n for n in names if n != name])
                with reserved_db() as db:
                    db.execute("delete from reserved_names where name = ?", (name,))
                audit(s["user"], ip, "reserved_remove", name=name)
                s["res_flash"] = ("ok", f'The name "{name}" is unblocked and can be registered normally.')
    if err:
        s["res_flash"] = ("err", err)
    return RedirectResponse("/admin#reserved", status_code=303)


@app.post("/admin/reserved")
async def reserved_add(req: Request):
    return await reserved_action(req, True)


@app.post("/admin/reserved/remove")
async def reserved_remove(req: Request):
    return await reserved_action(req, False)


# ------------------------------------------------------------------ reports (D87)
# Source: Synapse tables event_reports (message), room_reports (room), user_reports (user). The admin sees only
# who, whom/what, when and the reason the reporter wrote — the content of encrypted (or any other) messages is never read.
KIND_LABEL = {"event": "message", "room": "room", "user": "user"}
REDACT_REASON = "Removed by the gSec administrator after a report"


def local_name(mxid: str | None) -> str | None:
    if mxid and mxid.startswith("@") and mxid.endswith(":" + SERVER_NAME):
        return mxid[1:].rsplit(":", 1)[0]
    return None


def report_reason(row) -> str:
    reason = (row["reason"] or "").strip()
    if not reason and row.get("content"):
        try:
            reason = str(json.loads(row["content"]).get("reason") or "").strip()
        except Exception:  # noqa: BLE001
            pass
    return reason[:1000]


async def load_reports() -> list[dict]:
    q = await syn_pool()
    async with q.acquire() as c:
        ev = await c.fetch(
            "select r.id, r.received_ts, r.room_id, r.event_id, r.user_id, r.reason, r.content, "
            "e.sender, e.type as etype, e.origin_server_ts, s.name as room_name, s.encryption, "
            "(select count(*) from redactions x where x.redacts = r.event_id) as redacted "
            "from event_reports r left join events e using (event_id) left join room_stats_state s on s.room_id = r.room_id "
            "order by r.received_ts desc limit 500")
        rr = await c.fetch(
            "select r.id, r.received_ts, r.room_id, r.user_id, r.reason, s.name as room_name, s.encryption, k.creator, "
            "(k.room_id is not null) as room_exists "
            "from room_reports r left join room_stats_state s on s.room_id = r.room_id left join rooms k on k.room_id = r.room_id "
            "order by r.received_ts desc limit 500")
        ur = await c.fetch("select id, received_ts, target_user_id, user_id, reason from user_reports "
                           "order by received_ts desc limit 500")
    out = []
    for r in ev:
        r = dict(r)
        out.append({"kind": "event", "id": r["id"], "ts": r["received_ts"], "reporter": r["user_id"],
                    "reason": report_reason(r), "room_id": r["room_id"], "room_name": r["room_name"],
                    "event_id": r["event_id"], "target": r["sender"], "etype": r["etype"],
                    "encrypted": r["etype"] == "m.room.encrypted" or bool(r["encryption"]),
                    "gone": r["sender"] is None or bool(r["redacted"])})
    for r in rr:
        r = dict(r)
        out.append({"kind": "room", "id": r["id"], "ts": r["received_ts"], "reporter": r["user_id"],
                    "reason": report_reason(r), "room_id": r["room_id"], "room_name": r["room_name"],
                    "target": r["creator"], "encrypted": bool(r["encryption"]), "gone": not r["room_exists"]})
    for r in ur:
        r = dict(r)
        out.append({"kind": "user", "id": r["id"], "ts": r["received_ts"], "reporter": r["user_id"],
                    "reason": report_reason(r), "target": r["target_user_id"], "gone": False})
    with notes_db() as db:
        st = {(k, i): (status, by, at, action) for k, i, status, by, at, action in
              db.execute("select kind, rid, status, by, at, action from report_state").fetchall()}
    for r in out:
        status, by, at, action = st.get((r["kind"], r["id"]), ("open", None, None, None))
        r.update(status=status, by=by, at=at, action=action)
    out.sort(key=lambda r: (r["status"] != "open", -r["ts"]))
    return out


async def find_report(kind: str, rid: int) -> dict | None:
    return next((r for r in await load_reports() if r["kind"] == kind and r["id"] == rid), None)


def set_report_state(kind, rid, status, user, action=None):
    with notes_db() as db:
        prev = db.execute("select action from report_state where kind=? and rid=?", (kind, rid)).fetchone()
        acts = "; ".join(x for x in [prev[0] if prev else None, action] if x) or None
        db.execute("insert or replace into report_state values (?,?,?,?,?,?)",
                   (kind, rid, status, user, dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds"), acts))


def who(mxid: str | None) -> str:
    if not mxid:
        return "—"
    n = local_name(mxid)
    return esc(n) if n else esc(mxid)


def reports_section(reports: list[dict], csrf: str) -> str:
    open_n = sum(1 for r in reports if r["status"] == "open")
    rows, done = [], []
    for r in reports:
        k = r["kind"]
        if k == "event":
            what = (f'message from <b>{who(r["target"])}</b> in room {esc(r["room_name"] or r["room_id"])}'
                    f'<br><span class="mut">{"encrypted — content not visible" if r["encrypted"] else "unencrypted room"}'
                    f'{" · already deleted" if r["gone"] else ""}</span>')
        elif k == "room":
            what = (f'room <b>{esc(r["room_name"] or "(no name)")}</b><br><span class="mut">{esc(r["room_id"])}'
                    f'{" · creator " + who(r["target"]) if r["target"] else ""}{" · already deleted" if r["gone"] else ""}</span>')
        else:
            what = f'user <b>{who(r["target"])}</b>'
        hidden = (f'<input type="hidden" name="csrf" value="{esc(csrf)}">')
        base = f'/admin/reports/{k}/{r["id"]}'
        btn = []
        tname = local_name(r["target"])
        if tname and tname not in PROTECTED and tname not in SERVICE_USERS:
            btn.append(f'<form class="inline" method="post" action="{base}/block" onsubmit="return confirm(\'Lock {esc(tname)}?\')">'
                       f'{hidden}<button class="danger">Lock {"creator" if k == "room" else "member"}</button></form>')
        if not r["gone"]:
            label = {"event": "Delete message", "room": "Delete room", "user": "Delete their messages"}[k]
            warn_txt = {"event": "Delete the reported message for everyone?",
                        "room": "Delete the room with its entire history? All members will be removed from it.",
                        "user": "Delete ALL messages of this member in all their rooms?"}[k]
            if k != "user" or (tname and tname not in PROTECTED):
                btn.append(f'<form class="inline" method="post" action="{base}/delete" onsubmit="return confirm(\'{warn_txt}\')">'
                           f'{hidden}<button class="danger">{label}</button></form>')
        if r["status"] == "open":
            btn.append(f'<form class="inline" method="post" action="{base}/resolve">{hidden}<button class="sec">Resolved</button></form>')
        else:
            btn.append(f'<form class="inline" method="post" action="{base}/reopen">{hidden}<button class="sec">Reopen</button></form>')
        state = ('<span class="badge revoked">open</span>' if r["status"] == "open" else
                 f'<span class="badge free">resolved</span><br><span class="mut">{esc(r["by"] or "")} {fmt(parse_ts(r["at"]))}</span>')
        if r["action"]:
            state += f'<br><span class="mut">{esc(r["action"])}</span>'
        row = (f'<tr><td data-l="When">{fmt(r["ts"])}</td><td data-l="Type">{KIND_LABEL[k]}</td>'
               f'<td data-l="Reported by">{who(r["reporter"])}</td><td data-l="Whom / what">{what}</td>'
               f'<td data-l="Reason">{esc(r["reason"]) or "<span class=mut>(no reason)</span>"}</td>'
               f'<td data-l="Status">{state}</td><td>{" ".join(btn)}</td></tr>')
        (rows if r["status"] == "open" else done).append(row)
    head = '<tr><th>When</th><th>Type</th><th>Reported by</th><th>Whom / what</th><th>Reason</th><th>Status</th><th></th></tr>'
    body = (f'<div class="tbl"><table>{head}{"".join(rows)}</table></div>' if rows else '<p class="mut">No open reports.</p>')
    folded = (f'<details><summary>Resolved ({len(done)})</summary><div class="tbl"><table>{head}{"".join(done)}</table></div></details>'
              if done else "")
    return (f'<section id="reports"><h2>Reports{f" ({open_n} open)" if open_n else ""}</h2>{body}{folded}'
            '<p class="mut">Messages, rooms and users reported from the apps. The admin cannot see the content of encrypted messages, '
            'only the reason the reporter wrote. Deleting a message posts a "removed by the admin" marker in the room; '
            'deleting a room removes it with its history. Every action is written to the audit log.</p></section>')


async def report_action(req: Request, kind: str, rid: int, what: str):
    s, r = await require_admin(req)
    if r:
        return r
    if await check_csrf(req, s) is None:
        return PlainTextResponse("Invalid CSRF token.", status_code=403)
    if kind not in KIND_LABEL:
        return PlainTextResponse("Unknown type.", status_code=404)
    rep = await find_report(kind, rid)
    if not rep:
        return PlainTextResponse("The report does not exist.", status_code=404)
    ip = client_ip(req)
    detail = {"report": f"{kind}/{rid}", "reporter": rep["reporter"], "target": rep.get("target"),
              "room_id": rep.get("room_id"), "event_id": rep.get("event_id")}
    if what == "resolve":
        set_report_state(kind, rid, "done", s["user"])
        audit(s["user"], ip, "report_resolve", **detail)
    elif what == "reopen":
        set_report_state(kind, rid, "open", s["user"])
        audit(s["user"], ip, "report_reopen", **detail)
    elif what == "block":
        name = local_name(rep.get("target"))
        if not name or name in PROTECTED or name in SERVICE_USERS or name == s["user"]:
            audit(s["user"], ip, "report_block_refused", **detail)
            return PlainTextResponse("This account cannot be locked.", status_code=403)
        u = (await mas("GET", f"/users/by-username/{urllib.parse.quote(name)}"))["data"]
        if u["attributes"].get("admin"):
            audit(s["user"], ip, "report_block_refused", **detail)
            return PlainTextResponse("An admin account cannot be locked.", status_code=403)
        await mas("POST", f"/users/{u['id']}/lock")
        try:
            await synapse_admin("PUT", f"/_synapse/admin/v2/users/@{name}:{SERVER_NAME}", json={"locked": True})
        except Exception as e:  # noqa: BLE001
            audit(s["user"], ip, "synapse_lock_failed", target=name, error=str(e)[:200])
        set_report_state(kind, rid, "done", s["user"], f"locked {name}")
        audit(s["user"], ip, "report_block", **detail)
    elif what == "delete":
        if kind == "event":
            sender, room, ts = rep["target"], rep["room_id"], None
            async with (await syn_pool()).acquire() as c:
                row = await c.fetchrow("select origin_server_ts from events where event_id = $1", rep["event_id"])
                ts = row["origin_server_ts"] if row else None
                same = await c.fetchval(
                    "select count(*) from events where sender = $1 and room_id = $2 and origin_server_ts = $3 "
                    "and type in ('m.room.message', 'm.room.encrypted')", sender, room, ts) if ts else 0
            if not sender or not ts or not local_name(sender):
                return PlainTextResponse("The message no longer exists or is not from this server.", status_code=409)
            if same != 1:
                audit(s["user"], ip, "report_delete_ambiguous", **detail)
                return PlainTextResponse("Could not identify the message unambiguously; nothing was deleted.", status_code=409)
            # Synapse admin API: redact the sender's events in the room at the exact time (limit 1 = only this message)
            j = await synapse_admin("POST", f"/_synapse/admin/v1/user/{urllib.parse.quote(sender)}/redact",
                                    json={"rooms": [room], "before_ts": ts, "after_ts": ts, "limit": 1, "reason": REDACT_REASON})
            status = await wait_redaction(j.get("redact_id"))
            act = "message deleted" if status == "complete" else f"message deletion: {status}"
        elif kind == "room":
            await synapse_admin("DELETE", f"/_synapse/admin/v2/rooms/{urllib.parse.quote(rep['room_id'])}",
                                json={"block": False, "purge": True, "message": REDACT_REASON})
            act = "room deleted"
        else:
            name = local_name(rep["target"])
            if not name or name in PROTECTED or name in SERVICE_USERS:
                return PlainTextResponse("This account's messages cannot be deleted this way.", status_code=403)
            j = await synapse_admin("POST", f"/_synapse/admin/v1/user/{urllib.parse.quote(rep['target'])}/redact",
                                    json={"rooms": [], "reason": REDACT_REASON})
            status = await wait_redaction(j.get("redact_id"))
            act = f"messages of {name} deleted" if status == "complete" else f"deleting messages of {name}: {status}"
        set_report_state(kind, rid, "done", s["user"], act)
        audit(s["user"], ip, f"report_delete_{kind}", result=act, **detail)
    else:
        return PlainTextResponse("Unknown action.", status_code=404)
    return RedirectResponse("/admin#reports", status_code=303)


async def wait_redaction(redact_id: str | None, seconds: int = 20) -> str:
    if not redact_id:
        return "unknown status"
    for _ in range(seconds * 2):
        j = await synapse_admin("GET", f"/_synapse/admin/v1/user/redact_status/{urllib.parse.quote(redact_id)}")
        if j.get("status") == "complete":
            return "complete" if not j.get("failed_redactions") else "partially failed"
        if j.get("status") == "failed":
            return "failed"
        await asyncio.sleep(0.5)
    return "running in the background"


@app.post("/admin/reports/{kind}/{rid}/{what}")
async def report_post(req: Request, kind: str, rid: int, what: str):
    if what not in ("resolve", "reopen", "block", "delete"):
        return PlainTextResponse("Unknown action.", status_code=404)
    return await report_action(req, kind, rid, what)


async def set_lock(req: Request, uid: str, lock: bool):
    s, r = await require_admin(req)
    if r:
        return r
    form = await check_csrf(req, s)
    if form is None:
        return PlainTextResponse("Invalid CSRF token.", status_code=403)
    u = (await mas("GET", f"/users/{uid}"))["data"]["attributes"]
    name = u["username"]
    if name in PROTECTED or u.get("admin") or name == s["user"]:
        audit(s["user"], client_ip(req), "lock_refused", target=name)
        return PlainTextResponse(f"The account {name} cannot be locked.", status_code=403)
    await mas("POST", f"/users/{uid}/{'lock' if lock else 'unlock'}")
    try:  # like scripts/members.sh: locked flag in Synapse too
        await synapse_admin("PUT", f"/_synapse/admin/v2/users/@{name}:{SERVER_NAME}", json={"locked": lock})
    except Exception as e:  # noqa: BLE001
        audit(s["user"], client_ip(req), "synapse_lock_failed", target=name, error=str(e)[:200])
    audit(s["user"], client_ip(req), "user_lock" if lock else "user_unlock", target=name)
    _dir_cache["rows"] = None
    return RedirectResponse(back_url(form) + "#members", status_code=303)


@app.post("/admin/users/{uid}/lock")
async def lock_user(req: Request, uid: str):
    return await set_lock(req, uid, True)


@app.post("/admin/users/{uid}/unlock")
async def unlock_user(req: Request, uid: str):
    return await set_lock(req, uid, False)


PW_ALPHABET = "abcdefghjkmnpqrstuvwxyz23456789"   # no l/1/o/0/i — readable on a phone too


def temp_password() -> str:
    # 4 groups of 4 characters from 31 ≈ 79 bits of randomness, e.g. "k7mq-x3pr-9tbn-w4hz"
    return "-".join("".join(secrets.choice(PW_ALPHABET) for _ in range(4)) for _ in range(4))


@app.post("/admin/users/{uid}/password")
async def reset_password(req: Request, uid: str):
    s, r = await require_admin(req)
    if r:
        return r
    if await check_csrf(req, s) is None:
        return PlainTextResponse("Invalid CSRF token.", status_code=403)
    u = (await mas("GET", f"/users/{uid}"))["data"]["attributes"]
    name = u["username"]
    # same rules as for locking: not for protected accounts, admins (including the service one) or your own account
    if name in PROTECTED or name in SERVICE_USERS or u.get("admin") or name == s["user"] or u.get("deactivated_at"):
        audit(s["user"], client_ip(req), "password_reset_refused", target=name)
        return PlainTextResponse(f"Cannot set a new password for the account {name}.", status_code=403)
    pw = temp_password()
    # member sessions are intentionally not ended (D70) — MAS set-password keeps them valid
    await mas("POST", f"/users/{uid}/set-password", json={"password": pw, "skip_password_check": True})
    audit(s["user"], client_ip(req), "user_password_reset", target=name)   # never the password itself
    s["pw_flash"] = {"name": name, "pw": pw}
    return RedirectResponse("/admin#pwreset", status_code=303)


@app.get("/admin/healthz")
async def healthz():
    return PlainTextResponse("ok")


@app.exception_handler(Exception)
async def oops(req: Request, exc: Exception):
    audit("-", client_ip(req), "error", path=req.url.path, error=str(exc)[:300])
    return HTMLResponse(page("Error", '<p>Something went wrong. Try again in a moment. <a href="/admin">Back</a></p>'), status_code=500)


async def _gc():
    while True:
        await asyncio.sleep(60)
        t = now()
        for k in [k for k, v in SESSIONS.items() if t - v["created"] > SESSION_TTL or t - v["last"] > SESSION_IDLE]:
            SESSIONS.pop(k, None)
        for k in [k for k, q in HITS.items() if not q or q[-1] < t - 120]:
            HITS.pop(k, None)


@app.on_event("startup")
async def _start():
    os.makedirs(DATA, exist_ok=True)
    asyncio.create_task(_gc())
