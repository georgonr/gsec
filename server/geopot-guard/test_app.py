"""Testy API Geopot Guard vrátane útokov (D171).

    python3 -m venv /tmp/gv && /tmp/gv/bin/pip install -r requirements.txt httpx && /tmp/gv/bin/python test_app.py
"""
import base64
import os
import secrets
import sys
import tempfile
import time
import unittest

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec, ed25519

TMP = tempfile.mkdtemp()
SERVER = ed25519.Ed25519PrivateKey.generate()
with open(os.path.join(TMP, "key.pem"), "wb") as f:
    f.write(SERVER.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()))
with open(os.path.join(TMP, "token"), "w") as f:
    f.write("t0k3n")
os.environ.update(GUARD_DATA=TMP, GUARD_KEY=os.path.join(TMP, "key.pem"), GUARD_ADMIN_TOKEN=os.path.join(TMP, "token"))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import app  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402

ADM = {"Authorization": "Bearer t0k3n"}


class Phone:
    def __init__(self, dev=None):
        self.key = ec.generate_private_key(ec.SECP256R1())
        self.dev = dev or secrets.token_hex(16)
        self.pub = base64.b64encode(self.key.public_key().public_bytes(
            serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo)).decode()

    def body(self, op, **extra):
        f = {"v": "1", "op": op, "device": self.dev, "ts": str(int(time.time() * 1000)), "nonce": secrets.token_hex(16)}
        f.update(extra)
        return app.wire_encode(f).encode(), f

    def sign(self, body, key=None):
        return base64.b64encode((key or self.key).sign(body, ec.ECDSA(hashes.SHA256()))).decode()


def verify_server(resp_bytes):
    text = resp_bytes.decode()
    start = text.rindex("\n", 0, len(text) - 1) + 1
    payload, last = text[:start], text[start:-1]
    assert last.startswith("sig=")
    SERVER.public_key().verify(base64.b64decode(last[4:]), payload.encode())
    return app.wire_parse(payload)


class GuardApi(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.c = TestClient(app.app)
        cls.c.__enter__()

    def setUp(self):
        app._last_check.clear()
        app._registrations.clear()

    def post(self, op, phone, body, sig=None):
        return self.c.post(f"/geopot/guard/v1/{op}", content=body,
                           headers={"X-Guard-Sig": sig if sig is not None else phone.sign(body)})

    def register(self, phone):
        body, f = phone.body("register", pub=phone.pub, model="Pixel 9 Pro Fold", product="comet", build="2026121500",
                             strongbox="1", app_version="1.0")
        r = self.post("register", phone, body)
        self.assertEqual(r.status_code, 200, r.text)
        p = verify_server(r.content)
        self.assertEqual((p["op"], p["device"], p["req_nonce"]), ("register", phone.dev, f["nonce"]))
        return p

    def check(self, phone):
        body, f = phone.body("check", build="2026121500")
        r = self.post("check", phone, body)
        self.assertEqual(r.status_code, 200, r.text)
        p = verify_server(r.content)
        self.assertEqual(p["req_nonce"], f["nonce"])
        return p

    def wipe(self, phone, name="Pixel 9 Pro Fold"):
        return self.c.post(f"/internal/devices/{phone.dev}/wipe", json={"actor": "gg", "confirm_name": name}, headers=ADM)

    # ---------------------------------------------------------------- registrácia
    def test_register_and_check(self):
        ph = Phone()
        self.register(ph)
        p = self.check(ph)
        self.assertNotIn("cmd_id", p)
        devs = self.c.get("/internal/devices", headers=ADM).json()["devices"]
        d = [x for x in devs if x["id"] == ph.dev][0]
        self.assertEqual((d["name"], d["product"], d["strongbox"]), ("Pixel 9 Pro Fold", "comet", True))
        self.assertLess(d["offline_minutes"], 1)

    def test_register_bad_signature(self):
        ph, other = Phone(), Phone()
        body, _ = ph.body("register", pub=ph.pub, model="x")
        self.assertEqual(self.post("register", ph, body, sig=ph.sign(body, other.key)).status_code, 401)

    def test_register_hijack_existing_id(self):
        ph = Phone()
        self.register(ph)
        thief = Phone(dev=ph.dev)            # rovnaké ID, iný kľúč
        body, _ = thief.body("register", pub=thief.pub, model="x")
        self.assertEqual(self.post("register", thief, body).status_code, 409)

    def test_register_replay(self):
        ph = Phone()
        body, _ = ph.body("register", pub=ph.pub, model="x")
        sig = ph.sign(body)
        self.assertEqual(self.post("register", ph, body, sig).status_code, 200)
        self.assertEqual(self.post("register", ph, body, sig).status_code, 409)

    # ---------------------------------------------------------------- kontrola a útoky
    def test_check_unknown_device(self):
        ph = Phone()
        body, _ = ph.body("check")
        self.assertEqual(self.post("check", ph, body).status_code, 410)

    def test_check_foreign_device_key(self):
        victim, attacker = Phone(), Phone()
        self.register(victim)
        self.register(attacker)
        body, _ = victim.body("check")                     # požiadavka za obeť podpísaná kľúčom útočníka
        self.assertEqual(self.post("check", victim, body, sig=victim.sign(body, attacker.key)).status_code, 401)

    def test_check_replay(self):
        ph = Phone()
        self.register(ph)
        body, _ = ph.body("check")
        sig = ph.sign(body)
        self.assertEqual(self.post("check", ph, body, sig).status_code, 200)
        app._last_check.clear()
        self.assertEqual(self.post("check", ph, body, sig).status_code, 409)

    def test_check_tampered_body(self):
        ph = Phone()
        self.register(ph)
        body, _ = ph.body("check", build="1")
        sig = ph.sign(body)
        self.assertEqual(self.post("check", ph, body.replace(b"build=1", b"build=2"), sig).status_code, 401)

    def test_old_timestamp(self):
        ph = Phone()
        self.register(ph)
        body, _ = ph.body("check")
        body = body.replace(body.split(b"ts=")[1].split(b"\n")[0], str(int(time.time() * 1000) - 40 * 86400000).encode())
        self.assertEqual(self.post("check", ph, body).status_code, 400)

    def test_unsigned_and_malformed(self):
        ph = Phone()
        body, _ = ph.body("check")
        self.assertEqual(self.c.post("/geopot/guard/v1/check", content=body).status_code, 401)
        self.assertEqual(self.post("check", ph, b"nonsense").status_code, 400)
        body2, _ = ph.body("register")
        self.assertEqual(self.post("check", ph, body2).status_code, 400)      # op v tele != cesta

    def test_rate_limit(self):
        ph = Phone()
        self.register(ph)
        self.check(ph)
        body, _ = ph.body("check")
        self.assertEqual(self.post("check", ph, body).status_code, 429)

    # ---------------------------------------------------------------- príkaz WIPE
    def test_wipe_flow(self):
        ph = Phone()
        self.register(ph)
        self.assertEqual(self.wipe(ph, "zlé meno").status_code, 400)
        r = self.wipe(ph)
        self.assertEqual(r.status_code, 200)
        cid = r.json()["command"]
        self.assertEqual(self.wipe(ph).status_code, 409)                    # druhý otvorený príkaz nie
        p = self.check(ph)
        self.assertEqual((p["cmd_id"], p["cmd_type"], p["cmd_device"]), (cid, "WIPE", ph.dev))
        self.assertLessEqual(int(p["cmd_expires"]) - int(p["cmd_issued"]), 24 * 3600 * 1000)
        self.assertEqual(self.c.post(f"/internal/commands/{cid}/cancel", json={"actor": "gg"}, headers=ADM).status_code, 409)
        # potvrdenie so zlým nonce príkazu
        body, _ = ph.body("ack", cmd=cid, cmd_nonce="0" * 32, status="executing")
        self.assertEqual(self.post("ack", ph, body).status_code, 404)
        # cudzie zariadenie nemôže potvrdiť
        other = Phone()
        self.register(other)
        body, _ = other.body("ack", cmd=cid, cmd_nonce=p["cmd_nonce"], status="executing")
        self.assertEqual(self.post("ack", other, body).status_code, 404)
        body, _ = ph.body("ack", cmd=cid, cmd_nonce=p["cmd_nonce"], status="executing")
        r = self.post("ack", ph, body)
        self.assertEqual(r.status_code, 200)
        verify_server(r.content)
        d = [x for x in self.c.get("/internal/devices", headers=ADM).json()["devices"] if x["id"] == ph.dev][0]
        self.assertEqual((d["status"], d["commands"][0]["status"]), ("wiped", "executed"))
        actions = [a["action"] for a in self.c.get("/internal/audit", headers=ADM).json()["audit"] if a["device"] == ph.dev]
        for a in ("register", "wipe_requested", "command_delivered", "command_executed"):
            self.assertIn(a, actions)

    def test_cancel_before_delivery(self):
        ph = Phone()
        self.register(ph)
        cid = self.wipe(ph).json()["command"]
        self.assertEqual(self.c.post(f"/internal/commands/{cid}/cancel", json={"actor": "gg"}, headers=ADM).status_code, 200)
        self.assertNotIn("cmd_id", self.check(ph))

    def test_expired_command_not_delivered(self):
        ph = Phone()
        self.register(ph)
        cid = self.wipe(ph).json()["command"]
        with app.dbc() as c:
            c.execute("update commands set expires=? where id=?", (app.now_ms() - 1, cid))
        self.assertNotIn("cmd_id", self.check(ph))

    def test_internal_requires_token(self):
        self.assertEqual(self.c.get("/internal/devices").status_code, 401)
        self.assertEqual(self.c.get("/internal/devices", headers={"Authorization": "Bearer zle"}).status_code, 401)

    def test_rename_and_remove(self):
        ph = Phone()
        self.register(ph)
        self.assertEqual(self.c.post(f"/internal/devices/{ph.dev}/rename", json={"actor": "gg", "name": " Fold  Geo "},
                                     headers=ADM).status_code, 200)
        self.assertEqual(self.wipe(ph, "Fold Geo").status_code, 200)
        self.assertEqual(self.c.post(f"/internal/devices/{ph.dev}/remove", json={"actor": "gg"}, headers=ADM).status_code, 409)

    # ---------------------------------------------------------------- D173: lehota, vlastník, kompatibilita
    def dev(self, phone):
        return [x for x in self.c.get("/internal/devices", headers=ADM).json()["devices"] if x["id"] == phone.dev][0]

    def check_new(self, phone, days="14"):
        body, f = phone.body("check", build="2026121600", caps="wipe_days", wipe_days=days)
        r = self.post("check", phone, body)
        self.assertEqual(r.status_code, 200, r.text)
        p = verify_server(r.content)                    # lehota je v podpísanej časti
        self.assertEqual(p["req_nonce"], f["nonce"])
        return p

    def test_policy_in_signed_response_default_14(self):
        ph = Phone()
        p = self.register(ph)
        self.assertEqual((p["wipe_days"], p["wipe_days_device"]), ("14", ph.dev))
        self.assertTrue(p["wipe_days_issued"].isdigit())
        d = self.dev(ph)
        self.assertEqual((d["owner"], d["wipe_days"], d["supports_wipe_days"], d["wipe_days_effective"]), ("", 14, False, 14))

    def test_old_guard_compat(self):
        """Fold (Guard 1.0) neposiela caps: dostane polia navyše (ignoruje ich), ostáva „pevne 14 dní“."""
        ph = Phone()
        self.register(ph)
        self.assertEqual(self.c.post(f"/internal/devices/{ph.dev}/wipe_days", json={"actor": "gg", "days": 3},
                                     headers=ADM).status_code, 200)
        p = self.check(ph)
        self.assertEqual(p["wipe_days"], "3")
        d = self.dev(ph)
        self.assertEqual((d["supports_wipe_days"], d["wipe_days"], d["wipe_days_effective"]), (False, 3, 14))
        self.assertIsNotNone(d["wipe_deadline"])
        # príkaz WIPE funguje ako predtým
        self.assertEqual(self.wipe(ph).status_code, 200)
        app._last_check.clear()
        self.assertIn("cmd_id", self.check(ph))

    def test_set_wipe_days_validation_and_audit(self):
        ph = Phone()
        self.register(ph)
        for bad in (0, 91, -1, 14.5, "x", None, True, "7a", ""):
            self.assertEqual(self.c.post(f"/internal/devices/{ph.dev}/wipe_days", json={"actor": "gg", "days": bad},
                                         headers=ADM).status_code, 400, bad)
        self.assertEqual(self.c.post(f"/internal/devices/{ph.dev}/wipe_days", json={"days": 7}, headers=ADM).status_code, 400)
        self.assertEqual(self.c.post(f"/internal/devices/{'f' * 32}/wipe_days", json={"actor": "gg", "days": 7},
                                     headers=ADM).status_code, 404)
        for good in (1, 90, "30"):
            self.assertEqual(self.c.post(f"/internal/devices/{ph.dev}/wipe_days", json={"actor": "gg", "days": good},
                                         headers=ADM).status_code, 200)
        self.assertEqual(self.c.post(f"/internal/devices/{ph.dev}/wipe_days", json={"actor": "gg", "days": 7}).status_code, 401)
        aud = [a for a in self.c.get("/internal/audit", headers=ADM).json()["audit"] if a["device"] == ph.dev and a["action"] == "wipe_days_set"]
        self.assertEqual([(a["details"]["old"], a["details"]["new"]) for a in reversed(aud)], [(14, 1), (1, 90), (90, 30)])

    def test_new_guard_takes_policy(self):
        ph = Phone()
        self.register(ph)
        self.check_new(ph, "14")
        d = self.dev(ph)
        self.assertEqual((d["supports_wipe_days"], d["reported_wipe_days"], d["wipe_days_pending"]), (True, 14, False))
        self.c.post(f"/internal/devices/{ph.dev}/wipe_days", json={"actor": "gg", "days": 5}, headers=ADM)
        self.assertTrue(self.dev(ph)["wipe_days_pending"])
        app._last_check.clear()
        p = self.check_new(ph, "14")
        self.assertEqual((p["wipe_days"], p["wipe_days_device"]), ("5", ph.dev))
        d = self.dev(ph)
        self.assertEqual((d["wipe_days_effective"], d["wipe_days_pending"]), (5, False))
        app._last_check.clear()
        self.check_new(ph, "5")
        self.assertEqual(self.dev(ph)["reported_wipe_days"], 5)
        self.assertTrue(d["wipe_deadline"] > d["last_contact"])         # posledný kontakt + 5 dní + hodina

    def test_policy_issued_increases(self):
        ph = Phone()
        p1 = self.register(ph)
        time.sleep(0.005)
        self.c.post(f"/internal/devices/{ph.dev}/wipe_days", json={"actor": "gg", "days": 9}, headers=ADM)
        p2 = self.check_new(ph)
        self.assertGreater(int(p2["wipe_days_issued"]), int(p1["wipe_days_issued"]))

    def test_owner_assign_and_filter(self):
        a, b = Phone(), Phone()
        self.register(a); self.register(b)
        self.assertEqual(self.c.post(f"/internal/devices/{a.dev}/owner", json={"actor": "gg", "owner": "zuzana"},
                                     headers=ADM).status_code, 200)
        for bad in ("", "Jana", "a b", "x" * 65, "@jana:example.org"):
            self.assertEqual(self.c.post(f"/internal/devices/{a.dev}/owner", json={"actor": "gg", "owner": bad},
                                         headers=ADM).status_code, 400, bad)
        mine = [d["id"] for d in self.c.get("/internal/devices?owner=zuzana", headers=ADM).json()["devices"]]
        self.assertEqual(mine, [a.dev])
        self.assertNotIn(b.dev, mine)
        aud = [x for x in self.c.get("/internal/audit", headers=ADM).json()["audit"] if x["device"] == a.dev and x["action"] == "assign"]
        self.assertEqual((aud[0]["details"]["old"], aud[0]["details"]["new"]), ("", "zuzana"))   # D174: nový = nepriradený

    def test_owner_scoped_wipe_and_cancel(self):
        a, b = Phone(), Phone()
        self.register(a); self.register(b)
        self.c.post(f"/internal/devices/{a.dev}/owner", json={"actor": "gg", "owner": "jana"}, headers=ADM)
        # jana nemôže zmazať cudzie zariadenie b (404), svoje a áno
        r = self.c.post(f"/internal/devices/{b.dev}/wipe", json={"actor": "jana", "owner": "jana", "confirm_name": "Pixel 9 Pro Fold"}, headers=ADM)
        self.assertEqual(r.status_code, 404)
        cb = self.wipe(b).json()["command"]
        self.assertEqual(self.c.post(f"/internal/commands/{cb}/cancel", json={"actor": "jana", "owner": "jana"}, headers=ADM).status_code, 404)
        r = self.c.post(f"/internal/devices/{a.dev}/wipe", json={"actor": "jana", "owner": "jana", "confirm_name": "Pixel 9 Pro Fold"}, headers=ADM)
        self.assertEqual(r.status_code, 200)

    def test_wiped_stays_listed_with_date(self):
        ph = Phone()
        self.register(ph)
        cid = self.wipe(ph).json()["command"]
        p = self.check(ph)
        body, _ = ph.body("ack", cmd=cid, cmd_nonce=p["cmd_nonce"], status="executing")
        self.assertEqual(self.post("ack", ph, body).status_code, 200)
        d = self.dev(ph)
        self.assertEqual(d["status"], "wiped")
        self.assertIsNotNone(d["wiped_at"])
        self.assertIsNone(d["wipe_deadline"])
        self.assertEqual(self.wipe(ph).status_code, 409)                   # zmazané sa znova nemaže

    def test_migration_from_d171_db(self):
        """Existujúca DB bez nových stĺpcov (Fold) – migrácia iba pridá stĺpce, zachová dáta, wiped_at z príkazu."""
        import sqlite3
        path = os.path.join(TMP, "old.sqlite")
        c = sqlite3.connect(path)
        c.executescript("""
        create table devices (id text primary key, pubkey text not null, name text not null, model text, product text,
            build text, fingerprint text, sdk text, strongbox integer, app_version text, attestation text,
            registered_at integer not null, last_contact integer, status text not null default 'active');
        create table commands (id text primary key, device_id text not null references devices(id) on delete cascade,
            type text not null, nonce text not null, issued integer not null, expires integer not null,
            status text not null, created_by text not null, created_at integer not null,
            delivered_at integer, executed_at integer, cancelled_by text, cancelled_at integer);
        insert into devices values ('2e41be72247b20f07126d915acde8b49','pk','Pixel 9 Pro Fold','Pixel 9 Pro Fold','comet',
            '2026121511','fp','37',1,'1.0','',1797347710000,1797348087000,'wiped');
        insert into commands values ('c42ad3bee3d636ddc','2e41be72247b20f07126d915acde8b49','WIPE','n',1,2,'executed',
            'claude-test-za-gg',1,1797348087468,1797348087825,null,null);
        """)
        c.commit(); c.close()
        old = app.DB_PATH
        app.DB_PATH = path
        try:
            app.init_db()
            app.init_db()                                                   # idempotentné
            with app.dbc() as c:
                d = c.execute("select * from devices").fetchone()
                self.assertEqual((d["owner"], d["wipe_days"], d["supports_wipe_days"], d["wiped_at"], d["name"]),
                                 ("gg", 14, 0, 1797348087825, "Pixel 9 Pro Fold"))
                v = app.device_view(c, d)
                self.assertEqual((v["status"], v["supports_wipe_days"], v["wipe_days_effective"]), ("wiped", False, 14))
        finally:
            app.DB_PATH = old

    # ---------------------------------------------------------------- D174
    def jpost(self, path, **j):
        return self.c.post(path, json=j, headers=ADM)

    def finish_wipe(self, ph, name="Pixel 9 Pro Fold"):
        cid = self.wipe(ph, name).json()["command"]
        p = self.check(ph)
        body, _ = ph.body("ack", cmd=cid, cmd_nonce=p["cmd_nonce"], status="executing")
        self.assertEqual(self.post("ack", ph, body).status_code, 200)

    def test_new_device_unassigned(self):
        ph = Phone()
        self.register(ph)
        self.assertEqual(self.dev(ph)["owner"], "")
        reg = [x for x in self.c.get(f"/internal/audit?device={ph.dev}", headers=ADM).json()["audit"] if x["action"] == "register"]
        self.assertEqual((reg[0]["by_role"], reg[0]["details"]["owner"]), ("device", ""))

    def test_device_users_and_unmark_blocked(self):
        self.assertEqual(self.jpost("/internal/device_users/peter", actor="gg", actor_role="admin", enabled=True).status_code, 200)
        self.assertEqual(self.jpost("/internal/device_users/peter", actor="gg", enabled=True).status_code, 200)   # idempotentné
        for bad in ({"actor": "gg", "enabled": "yes"}, {"enabled": True}):
            self.assertEqual(self.c.post("/internal/device_users/peter", json=bad, headers=ADM).status_code, 400)
        self.assertEqual(self.jpost("/internal/device_users/Peter X", actor="gg", enabled=True).status_code, 400)
        ph = Phone()
        self.register(ph)
        self.jpost(f"/internal/devices/{ph.dev}/owner", actor="gg", owner="peter")
        r = self.jpost("/internal/device_users/peter", actor="gg", enabled=False)
        self.assertEqual((r.status_code, r.json()["error"], r.json()["devices"]), (409, "has_devices", ["Pixel 9 Pro Fold"]))
        users = {u["name"]: u for u in self.c.get("/internal/device_users", headers=ADM).json()["users"]}
        self.assertEqual(users["peter"]["devices"], 1)
        self.jpost(f"/internal/devices/{ph.dev}/owner", actor="gg", owner="jana")          # presun → odznačiť už ide
        self.assertEqual(self.jpost("/internal/device_users/peter", actor="gg", actor_role="admin", enabled=False).status_code, 200)
        self.assertNotIn("peter", {u["name"] for u in self.c.get("/internal/device_users", headers=ADM).json()["users"]})
        acts = [(x["action"], x["by_role"]) for x in self.c.get("/internal/audit?action=device_user_add,device_user_remove",
                                                                  headers=ADM).json()["audit"] if x["details"].get("user") == "peter"]
        self.assertEqual(acts, [("device_user_remove", "admin"), ("device_user_add", "admin")])

    def test_remove_is_soft_and_device_can_return(self):
        ph = Phone()
        self.register(ph)
        self.assertEqual(self.jpost(f"/internal/devices/{ph.dev}/remove", actor="gg", actor_role="admin").status_code, 200)
        d = self.dev(ph)
        self.assertEqual(d["status"], "removed"); self.assertIsNotNone(d["removed_at"])
        body, _ = ph.body("check")
        self.assertEqual(self.post("check", ph, body).status_code, 410)                    # odstránený = neznámy
        self.assertEqual(self.wipe(ph).status_code, 409)
        self.assertEqual(self.jpost(f"/internal/devices/{ph.dev}/remove", actor="gg").status_code, 404)
        self.register(ph)                                                                   # ozval sa znova → aktívny
        self.assertEqual(self.dev(ph)["status"], "active")

    def test_role_recorded_user_vs_admin(self):
        ph = Phone()
        self.register(ph)
        self.jpost(f"/internal/devices/{ph.dev}/owner", actor="gg", actor_role="admin", owner="jana")
        cid = self.c.post(f"/internal/devices/{ph.dev}/wipe", headers=ADM, json={"actor": "jana", "actor_role": "user",
                          "owner": "jana", "confirm_name": "Pixel 9 Pro Fold"}).json()["command"]
        self.jpost(f"/internal/commands/{cid}/cancel", actor="gg", actor_role="admin")
        self.jpost(f"/internal/devices/{ph.dev}/rename", actor="gg", actor_role="bogus", name="X")   # neznáma rola = None
        a = {x["action"]: x["by_role"] for x in self.c.get(f"/internal/audit?device={ph.dev}", headers=ADM).json()["audit"]}
        self.assertEqual((a["assign"], a["wipe_requested"], a["wipe_cancelled"], a["rename"], a["register"]),
                         ("admin", "user", "admin", None, "device"))

    def test_audit_filters(self):
        a, b = Phone(), Phone()
        self.register(a); self.register(b)
        t0 = app.now_ms()
        self.jpost(f"/internal/devices/{a.dev}/rename", actor="gg", name="A")
        got = self.c.get(f"/internal/audit?device={a.dev}&action=rename&actor=gg&since={t0}", headers=ADM).json()["audit"]
        self.assertEqual([(x["action"], x["device"]) for x in got], [("rename", a.dev)])
        self.assertEqual(self.c.get(f"/internal/audit?device={a.dev}&until={t0 - 600000}", headers=ADM).json()["audit"], [])
        two = {x["device"] for x in self.c.get(f"/internal/audit?device={a.dev}&device={b.dev}", headers=ADM).json()["audit"]}
        self.assertEqual(two, {a.dev, b.dev})
        self.assertEqual(self.c.get("/internal/audit?device=xyz", headers=ADM).json()["audit"], [])   # zlé ID = nič

    def test_archive_tests_moves_not_deletes(self):
        probe = Phone()
        body, _ = probe.body("register", pub=probe.pub, model="Geopot probe (test)", build="0")
        self.assertEqual(self.post("register", probe, body).status_code, 200)
        self.jpost("/internal/audit", actor="claude-test-za-gg", action="wipe_test_result", note="x")
        keep = self.jpost("/internal/audit", actor="gg", action="manual_note", note="real")
        self.assertEqual(keep.status_code, 200)
        before = self.c.get("/internal/audit?limit=1000", headers=ADM).json()
        self.assertGreaterEqual(before["tests_pending"], 2)
        n = self.jpost("/internal/audit/archive_tests", actor="gg", actor_role="admin").json()["archived"]
        self.assertGreaterEqual(n, 2)
        after = self.c.get("/internal/audit?limit=1000", headers=ADM).json()
        self.assertEqual(after["tests_pending"], 0)
        live = [x for x in after["audit"]]
        self.assertFalse(any(x["actor"].startswith("claude-test") or x["device"] == probe.dev for x in live))
        self.assertTrue(any(x["action"] == "manual_note" for x in live))
        self.assertTrue(any(x["action"] == "archive_tests" and x["details"]["count"] == n for x in live))
        arch = self.c.get("/internal/audit?archived=1&limit=1000", headers=ADM).json()["audit"]
        self.assertTrue(any(x["device"] == probe.dev for x in arch))
        self.assertTrue(any(x["actor"] == "claude-test-za-gg" for x in arch))
        self.assertEqual(self.jpost("/internal/audit/archive_tests", actor="gg").json()["archived"], 0)

    def test_predecessor_candidate_link_and_reject(self):
        old = Phone()
        self.register(old)
        self.jpost(f"/internal/devices/{old.dev}/owner", actor="gg", owner="jana")
        self.finish_wipe(old)
        new = Phone()
        self.register(new)
        cand = self.dev(new)["link_candidate"]
        self.assertEqual((cand["id"], cand["owner"]), (old.dev, "jana"))
        other = Phone()
        self.assertEqual(self.jpost(f"/internal/devices/{new.dev}/link", actor="gg", predecessor=other.dev).status_code, 404)
        self.assertEqual(self.jpost(f"/internal/devices/{new.dev}/link", actor="gg", predecessor=old.dev, assign=True,
                                    actor_role="admin").status_code, 200)
        d = self.dev(new)
        self.assertEqual((d["predecessor_id"], d["owner"], d["link_candidate"]), (old.dev, "jana", None))
        self.assertEqual(self.dev(old)["successor_id"], new.dev)
        third = Phone()
        self.register(third)
        self.assertIsNone(self.dev(third)["link_candidate"])        # predchodca už má nasledovníka
        # odmietnutie: ďalší zmazaný kandidát sa po odmietnutí neponúka
        x = Phone(); self.register(x); self.finish_wipe(x)
        y = Phone(); self.register(y)
        self.assertEqual(self.dev(y)["link_candidate"]["id"], x.dev)
        self.assertEqual(self.jpost(f"/internal/devices/{y.dev}/link_reject", actor="gg", candidate=x.dev).status_code, 200)
        self.assertIsNone(self.dev(y)["link_candidate"])
        self.assertEqual(self.jpost(f"/internal/devices/{y.dev}/link", actor="gg", predecessor=x.dev).status_code, 409)

    def test_predecessor_not_suggested_for_other_model_or_old_wipe(self):
        old = Phone(); self.register(old); self.finish_wipe(old)
        with app.dbc() as c:                                          # zmazaný pred 31 dňami → mimo okna
            c.execute("update devices set wiped_at=wiped_at-? where id=?", (31 * 86400000, old.dev))
        new = Phone(); self.register(new)
        self.assertNotEqual((self.dev(new)["link_candidate"] or {}).get("id"), old.dev)
        p8 = Phone()
        body, _ = p8.body("register", pub=p8.pub, model="Pixel 8", build="1")
        self.post("register", p8, body)
        self.assertIsNone(self.dev(p8)["link_candidate"])

    def test_migration_d174_columns(self):
        with app.dbc() as c:
            dev_cols = {r["name"] for r in c.execute("pragma table_info(devices)")}
            aud_cols = {r["name"] for r in c.execute("pragma table_info(audit)")}
            self.assertTrue({"predecessor_id", "removed_at", "link_rejected"} <= dev_cols)
            self.assertTrue({"by_role", "archived"} <= aud_cols)
            c.execute("select * from device_users").fetchall()

    def test_backup_snapshot(self):
        app.backup_snapshot()
        self.assertTrue(os.path.getsize(os.path.join(TMP, "guard-backup.sqlite")) > 0)


if __name__ == "__main__":
    unittest.main(verbosity=2)
