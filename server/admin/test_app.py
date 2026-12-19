"""Unit tests of the admin page logic that needs no server (D113, D114).

    python3 -m venv /tmp/v && /tmp/v/bin/pip install -r requirements.txt && /tmp/v/bin/python test_app.py
"""
import builtins
import datetime as dt
import io
import os
import sys
import unittest
import uuid

os.environ.update(APP_DOMAIN="app.example.org", SERVER_NAME="example.org", MAS_PUBLIC_BASE="https://chat.example.org/auth",
                  ADMIN_CLIENT_ID="01KGSECADM1N0000000000000A", ADMIN_DATA="/tmp")
_open = builtins.open
builtins.open = lambda f, *a, **k: io.StringIO("test") if str(f).startswith("/secrets/") else _open(f, *a, **k)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import app  # noqa: E402
builtins.open = _open

T0 = dt.datetime(2026, 1, 1, tzinfo=dt.timezone.utc)


def user(name, display=None, status="aktivny", admin=False, created=0, login=None):
    return {"id": name.upper(), "name": name, "display": display, "status": status, "admin": admin,
            "deactivated": status == "deaktivovany", "created": T0 + dt.timedelta(days=created),
            "login": None if login is None else T0 + dt.timedelta(days=login), "last": None,
            "search": app.fold(name) + "\n" + app.fold(display)}


ROWS = [user("jana", "J\u00e1na \u010cierna", created=1, login=5), user("peter", "Pe\u0165o", status="zablokovany", created=2),
        user("old", status="deaktivovany", created=0, login=1), user("gg", "GG", admin=True, created=3, login=9)]


def names(html):
    import re
    return re.findall(r'<td data-l="Name"><b>([^<]+)</b>', html)


class Admin(unittest.TestCase):
    def test_fold(self):
        self.assertEqual(app.fold("J\u00e1na \u010cIERNA"), "jana cierna")
        self.assertEqual(app.fold(None), "")

    def test_ulid_matches_mas(self):
        # MAS: Ulid <-> Uuid are the same 128 bits; 01KGSECADM1N0000000000000A is the admin client id (D56)
        u = uuid.UUID(int=int.from_bytes(bytes(16), "big") | 10)
        self.assertEqual(app.ulid(u), "0000000000000000000000000A")
        self.assertEqual(len(app.ulid(uuid.uuid4())), 26)

    def test_search_without_diacritics_and_case(self):
        p = app.filter_params({"q": "CIERNA"})
        self.assertEqual(names(app.members_section(ROWS, p, "x")), ["jana"])
        p = app.filter_params({"q": "@peto:example.org"})          # display name with an accent and @name:server
        self.assertEqual(names(app.members_section(ROWS, p, "x")), ["peter"])
        p = app.filter_params({"q": "pet"})
        self.assertEqual(names(app.members_section(ROWS, p, "x")), ["peter"])

    def test_status_filters(self):
        f = lambda st: names(app.members_section(ROWS, app.filter_params({"stav": st}), "x"))
        self.assertEqual(f(""), ["gg", "peter", "jana"])           # default without deactivated, newest first
        self.assertEqual(f("aktivny"), ["gg", "jana"])
        self.assertEqual(f("zablokovany"), ["peter"])
        self.assertEqual(f("deaktivovany"), ["old"])
        self.assertEqual(f("spravca"), ["gg"])
        self.assertEqual(sorted(f("vsetky")), ["gg", "jana", "old", "peter"])
        self.assertEqual(f("nezmysel"), ["gg", "peter", "jana"])

    def test_sorting(self):
        f = lambda z: names(app.members_section(ROWS, app.filter_params({"zoradit": z, "stav": "vsetky"}), "x"))
        self.assertEqual(f("registracia-najstarsie"), ["old", "jana", "peter", "gg"])
        self.assertEqual(f("prihlasenie"), ["gg", "jana", "old", "peter"])          # no sign-in last
        self.assertEqual(f("prihlasenie-najstarsie"), ["old", "jana", "gg", "peter"])

    def test_pagination_thousands(self):
        rows = [user(f"u{i:05d}", created=i) for i in range(5000)]
        html = app.members_section(rows, app.filter_params({"strana": "3"}), "x")
        self.assertEqual(len(names(html)), app.PAGE_SIZE)
        self.assertEqual(names(html)[0], "u04899")
        self.assertIn("Showing 101–150 of 5000", html)
        self.assertIn("page 3 of 100", html)
        html = app.members_section(rows, app.filter_params({"strana": "999"}), "x")   # past the end → last page
        self.assertIn("page 100 of 100", html)

    def test_lock_keeps_filter(self):
        html = app.members_section(ROWS, app.filter_params({"q": "jana", "stav": "aktivny"}), "tok")
        self.assertIn('action="/admin/users/JANA/lock"', html)
        self.assertIn('name="back" value="q=jana&amp;stav=aktivny"', html)
        self.assertEqual(app.back_url({"back": "q=jana&stav=aktivny"}), "/admin?q=jana&stav=aktivny")
        self.assertEqual(app.back_url({"back": "next=https://evil&stav=x"}), "/admin")
        # protected accounts and admins have no buttons (unchanged)
        self.assertNotIn("/admin/users/GG/", app.members_section(ROWS, app.filter_params({"stav": "spravca"}), "x"))

    def test_escaping(self):
        html = app.members_section([user("x", '<script>alert(1)</script>')], app.filter_params({"q": '"><b>'}), "x")
        self.assertNotIn("<script>alert", html)
        self.assertNotIn('"><b>', html)


class Reserved(unittest.TestCase):
    def test_normalize(self):
        n = app.reserved_normalize
        self.assertEqual(n("  Jana "), ("jana", None))
        self.assertEqual(n("@Jana:example.org"), ("jana", None))
        self.assertIsNotNone(n("j\u00e1na")[1])       # accents: MAS would reject them anyway
        self.assertIsNotNone(n("12345")[1])
        self.assertIsNotNone(n("")[1])
        self.assertIsNotNone(n("x:matrix.org")[1])
        self.assertIsNotNone(n("a" * 250)[1])

    def test_save_keeps_other_policy_data(self):
        sent = {}

        async def fake_mas(method, path, **kw):
            sent.update(method=method, path=path, body=kw.get("json"))
            return {}
        orig, app.mas = app.mas, fake_mas
        try:
            import asyncio
            asyncio.run(app.reserved_save({"other": 1, "registration": {"x": True}}, ["b", "a", "a"]))
        finally:
            app.mas = orig
        self.assertEqual(sent["path"], "/policy-data")
        self.assertEqual(sent["body"], {"data": {"other": 1, "registration": {"x": True, "banned_usernames": {"literals": ["a", "b"]}}}})

    def test_add_refuses_existing_account(self):
        import asyncio
        saved = []

        async def load():
            return {}, ["old"]

        async def save(data, names):
            saved.append(names)

        async def exists(name):
            return "active" if name == "jana" else None

        class Req:
            cookies = {"gsec_admin": "sid"}
            headers = {}
            client = None
            url = type("U", (), {"path": "/admin/reserved"})()
            def __init__(self, name): self.f = {"csrf": "tok", "name": name}
            async def form(self): return self.f
        app.SESSIONS["sid"] = {"sub": "-", "user": "t", "created": app.now(), "last": app.now(),
                               "checked": app.now() + 999, "csrf": "tok"}
        o = (app.reserved_load, app.reserved_save, app.existing_account, app.audit)
        app.reserved_load, app.reserved_save, app.existing_account = load, save, exists
        app.audit = lambda *a, **k: None
        try:
            asyncio.run(app.reserved_action(Req("Jana"), True))
            self.assertEqual(saved, [])
            self.assertIn("already has an account", app.SESSIONS["sid"]["res_flash"][1])
            asyncio.run(app.reserved_action(Req("OLD"), True))
            self.assertEqual(saved, [])                      # already reserved
            app.reserved_db = _mem
            asyncio.run(app.reserved_action(Req("Nova"), True))
            self.assertEqual(saved, [["old", "nova"]])
            asyncio.run(app.reserved_action(Req("old"), False))
            self.assertEqual(saved[-1], [])
        finally:
            app.reserved_load, app.reserved_save, app.existing_account, app.audit = o

    def test_section_escapes(self):
        app.reserved_db = lambda: _mem()
        h = app.reserved_section(["jana"], "tok", ("err", "<b>x</b>"))
        self.assertIn('name="name" value="jana"', h)
        self.assertNotIn("<b>x</b>", h)


class Backup(unittest.TestCase):
    def write(self, rec):
        import json, tempfile
        f = tempfile.NamedTemporaryFile("w", suffix=".json", delete=False)
        json.dump(rec, f); f.close()
        app.BACKUP_STATUS = f.name

    def test_ok(self):
        now = dt.datetime.now(dt.timezone.utc).isoformat()
        self.write({"finished_at": now, "ok": True, "duration_s": 33, "snapshot": "383f1aaf", "total_bytes": 1210507493,
                    "added_bytes": 873823168, "repo_bytes": 873714840, "snapshots": 1,
                    "check": {"at": now, "ok": True}})
        h = app.backup_section()
        self.assertIn('badge free">OK', h)
        self.assertIn("1.2 GB", h)
        self.assertIn("873.7 MB compressed, 1 backup", h)
        self.assertNotIn('class=err', h)

    def test_stale_is_error(self):
        old = (dt.datetime.now(dt.timezone.utc) - dt.timedelta(hours=30)).isoformat()
        self.write({"finished_at": old, "ok": True, "snapshot": "x", "total_bytes": 1})
        self.assertIn("older than 26 hours", app.backup_section())

    def test_failed_shows_error_and_last_ok(self):
        now = dt.datetime.now(dt.timezone.utc).isoformat()
        self.write({"finished_at": now, "ok": False, "error": "step \"restic backup\" failed (code 1)",
                    "last_ok": {"finished_at": now, "snapshot": "abc", "total_bytes": 5}})
        h = app.backup_section()
        self.assertIn("restic backup", h)
        self.assertIn("Last successful", h)
        self.assertIn("class=err", h)

    def test_missing(self):
        app.BACKUP_STATUS = "/nonexistent/x.json"
        self.assertIn("No backup to Backblaze B2 has run yet", app.backup_section())


class Geopot(unittest.TestCase):
    """D166: Geopot OS web installer — access only with an admin session, authz without rate limit."""

    def setUp(self):
        from fastapi.testclient import TestClient
        self.c = TestClient(app.app, base_url="https://app.example.org")
        app.HITS.clear()
        app.SESSIONS.clear()
        self.sid = "s-geopot"
        app.SESSIONS[self.sid] = {"sub": "01X", "user": "gg", "created": app.now(), "last": app.now(),
                                  "checked": app.now(), "csrf": "c"}

    def get(self, path, cookie=True, **h):
        headers = {"x-real-ip": "203.0.113.9", **h}
        if cookie:
            headers["cookie"] = f"{app.COOKIE}={self.sid}"
        return self.c.get(path, headers=headers, follow_redirects=False)

    def test_authz(self):
        self.assertEqual(self.get("/admin/geopot/authz", cookie=False).status_code, 401)
        self.assertEqual(self.get("/admin/geopot/authz", **{"x-original-uri": "/admin/geopot/files/shiba-install-1.zip"}).status_code, 204)

    def test_authz_not_rate_limited(self):
        for _ in range(200):
            r = self.get("/admin/geopot/authz")
        self.assertEqual(r.status_code, 204)
        # other admin GETs keep the 120/min limit
        for _ in range(125):
            r = self.get("/admin/geopot/static/LICENSES.txt")
        self.assertEqual(r.status_code, 429)

    def test_static(self):
        self.assertEqual(self.get("/admin/geopot/static/web-install.js", cookie=False).status_code, 401)
        r = self.get("/admin/geopot/static/web-install.js")
        self.assertEqual(r.status_code, 200)
        self.assertIn("text/javascript", r.headers["content-type"])
        self.assertIn("script-src 'self'", r.headers["content-security-policy"])
        self.assertIn("@license", r.text)
        self.assertEqual(self.get("/admin/geopot/static/fastboot/ffe7e270/vendor/z-worker-pako.js").status_code, 200)
        self.assertEqual(self.get("/admin/geopot/static/../app.py").status_code, 404)
        self.assertEqual(self.get("/admin/geopot/static/app.py").status_code, 404)

    def test_page(self):
        self.assertEqual(self.get("/admin/geopot", cookie=False).status_code, 303)
        r = self.get("/admin/geopot")
        self.assertEqual(r.status_code, 200)
        self.assertIn("usb=(self)", r.headers["permissions-policy"])
        self.assertIn("1372 382e 4aaf", r.text)
        self.assertIn('src="/admin/geopot/static/web-install.js"', r.text)
        for b in ("detect-device", "unlock-bootloader", "download-release", "flash-release", "lock-bootloader",
                  "remove-custom-key"):
            self.assertIn(f'id="{b}-button"', r.text)
            self.assertIn(f'id="{b}-status"', r.text)


def _mem():
    import sqlite3
    c = sqlite3.connect(":memory:")
    c.execute("create table reserved_names (name text primary key, by text, at text)")
    return c


class GeopotDevices(unittest.TestCase):
    """D171 + D173 + D174: Devices (Geopot Guard) – superadmin gg sees everything, a device user only their own (403/404),
    tabs, detail, audit sentences with the real initiator, neutral user view, Europe/Bratislava time."""

    DEV = "0123456789abcdef0123456789abcdef"      # gg (Fold, Guard 1.0)
    MINE = "11111111111111111111111111111111"     # jana (Pixel 8, Guard 1.1)
    WIPED = "22222222222222222222222222222222"    # gg, wiped (wipe test)
    NEW = "33333333333333333333333333333333"      # unassigned, suggested predecessor = WIPED
    OTHER = "44444444444444444444444444444444"    # peter

    def setUp(self):
        from fastapi.testclient import TestClient
        self.c = TestClient(app.app, base_url="https://app.example.org")
        app.HITS.clear()
        app.SESSIONS.clear()
        self.calls = []
        self.reply = {}
        now = dt.datetime.now(dt.timezone.utc)
        iso = lambda t: t.strftime("%Y-%m-%dT%H:%M:%SZ")
        lc_p8 = now - dt.timedelta(hours=2, minutes=10)
        self.lc_p8 = lc_p8
        base = {"product": "x", "strongbox": True, "build": "2026121516", "commands": [], "predecessor_id": None,
                "successor_id": None, "link_candidate": None, "removed_at": None, "wiped_at": None, "wipe_days_pending": False}
        self.devs = [
            {**base, "id": self.DEV, "name": "Fold <b>", "model": "Pixel 9 Pro Fold", "owner": "gg", "app_version": "1.0",
             "last_contact": iso(now - dt.timedelta(minutes=3)), "registered_at": "2026-12-15T16:09:10Z",
             "offline_minutes": 3, "offline_days": 0.0, "status": "active", "wipe_days": 14, "wipe_days_effective": 14,
             "supports_wipe_days": False, "wipe_deadline": iso(now - dt.timedelta(minutes=3) + dt.timedelta(days=14, hours=1)),
             # geopot-guard sends command times as ms (production shape – bug "'int' object has no attribute 'replace'")
             "commands": [{"id": "c0123456789abcdef", "status": "pending", "created_by": "gg", "created_at": 1797318060000,
                           "delivered_at": None, "executed_at": None, "cancelled_at": None, "cancelled_by": None}]},
            {**base, "id": self.MINE, "name": "Pixel 8 Jana", "model": "Pixel 8", "owner": "jana", "app_version": "1.1",
             "last_contact": iso(lc_p8), "registered_at": "2026-12-16T06:02:57Z", "offline_minutes": 130, "offline_days": 0.1,
             "status": "active", "wipe_days": 7, "wipe_days_effective": 14, "supports_wipe_days": True, "wipe_days_pending": True,
             "wipe_deadline": iso(lc_p8 + dt.timedelta(days=14, hours=1))},
            {**base, "id": self.WIPED, "name": "Old Fold", "model": "Pixel 9 Pro Fold", "owner": "gg", "app_version": "1.0",
             "last_contact": "2026-12-15T15:21:27Z", "registered_at": "2026-12-15T15:15:10Z", "offline_minutes": 1440,
             "offline_days": 1.0, "status": "wiped", "wiped_at": "2026-12-15T15:21:27Z", "wipe_days": 14,
             "wipe_days_effective": 14, "supports_wipe_days": False, "wipe_deadline": None, "successor_id": self.DEV,
             "commands": [{"id": "c42ad3bee3d636dd", "type": "WIPE", "status": "executed", "created_by": "claude-test-za-gg",
                           "created_at": 1797347806405, "delivered_at": 1797348087468, "executed_at": 1797348087825,
                           "cancelled_by": None, "cancelled_at": None}]},
            {**base, "id": self.NEW, "name": "Pixel 9 Pro Fold", "model": "Pixel 9 Pro Fold", "owner": "", "app_version": "1.1",
             "last_contact": iso(now - dt.timedelta(minutes=1)), "registered_at": iso(now - dt.timedelta(minutes=30)),
             "offline_minutes": 1, "offline_days": 0.0, "status": "active", "wipe_days": 14, "wipe_days_effective": 14,
             "supports_wipe_days": True, "wipe_deadline": iso(now + dt.timedelta(days=14)),
             "link_candidate": {"id": self.WIPED, "name": "Old Fold", "owner": "gg", "wiped_at": "2026-12-15T15:21:27Z"}},
            {**base, "id": self.OTHER, "name": "Peters", "model": "Pixel 8a", "owner": "peter", "app_version": "1.1",
             "last_contact": iso(now - dt.timedelta(days=11)), "registered_at": "2026-12-01T08:00:00Z",
             "offline_minutes": 11 * 1440, "offline_days": 11.0, "status": "active", "wipe_days": 14, "wipe_days_effective": 14,
             "supports_wipe_days": True, "wipe_deadline": iso(now + dt.timedelta(days=3, hours=1))},
        ]
        self.audit_rows = [
            {"id": 9, "ts": "2026-12-16T06:04:27Z", "actor": "gg", "by_role": "admin", "action": "wipe_days_set",
             "device": self.MINE, "name": "Pixel 8 Jana", "details": {"old": 14, "new": 7}},
            {"id": 8, "ts": "2026-12-16T06:03:00Z", "actor": "gg", "by_role": "admin", "action": "assign",
             "device": self.MINE, "name": "Pixel 8 Jana", "details": {"old": "", "new": "jana"}},
            {"id": 7, "ts": "2026-12-16T06:02:57Z", "actor": "device", "by_role": "device", "action": "register",
             "device": self.MINE, "name": "Pixel 8 Jana", "details": {"model": "Pixel 8", "owner": ""}},
            {"id": 6, "ts": "2026-12-15T15:21:27Z", "actor": "device", "by_role": "device", "action": "command_executed",
             "device": self.WIPED, "name": "Old Fold", "details": {"command": "c42ad3bee3d636dd"}},
            {"id": 5, "ts": "2026-12-15T15:16:46Z", "actor": "gg", "by_role": "admin", "action": "wipe_requested",
             "device": self.WIPED, "name": "Old Fold", "details": {"command": "c42ad3bee3d636dd", "name": "Old Fold"}},
            {"id": 4, "ts": "2026-12-14T10:00:00Z", "actor": "jana", "by_role": "user", "action": "wipe_requested",
             "device": self.OTHER, "name": "Peters", "details": {"command": "c9", "name": "Peters"}},
        ]
        self.marked = {"jana", "peter"}

        async def fake(method, path, **kw):
            params = kw.get("params")
            self.calls.append((method, path, kw.get("json"), params))
            if path == "/internal/devices":
                own = (params or {}).get("owner") if isinstance(params, dict) else None
                return 200, {"devices": [d for d in self.devs if own is None or d["owner"] == own]}
            if path == "/internal/audit":
                pl = list(params.items()) if isinstance(params, dict) else list(params or [])
                devs = {v for k, v in pl if k == "device"}
                arch = dict(pl).get("archived") == "1"
                rows = [] if arch else [a for a in self.audit_rows if not devs or a["device"] in devs]
                return 200, {"audit": rows, "tests_pending": 0 if arch else 2, "archived_count": 5}
            if path == "/internal/device_users" and method == "GET":
                return 200, {"users": [{"name": n, "devices": 1} for n in sorted(self.marked)],
                             "active_devices_by_owner": {"gg": 1, "jana": 1, "peter": 1}}
            return self.reply.get(path, (200, {"ok": True}))
        self._orig = app.guard_api
        self._orig_acc = app.existing_account
        self._orig_dir = app.load_directory
        app.guard_api = fake

        async def acc(name):
            return {"jana": "active", "peter": "active", "gg": "active", "marek": "active", "lucia": "locked"}.get(name)
        app.existing_account = acc

        async def directory():
            return ROWS + [user("marek", "Marek"), user("peter2", "P2")]
        app.load_directory = directory

    def tearDown(self):
        app.guard_api = self._orig
        app.existing_account = self._orig_acc
        app.load_directory = self._orig_dir

    def login(self, u, role="admin"):
        app.SESSIONS["s-" + u] = {"sub": "01X", "user": u, "created": app.now(), "last": app.now(),
                                  "checked": app.now(), "csrf": "c", "role": role}
        return {"cookie": f"{app.COOKIE}=s-{u}", "x-real-ip": "203.0.113.9", "origin": "https://app.example.org"}

    def posts(self):
        return [c for c in self.calls if c[0] == "POST"]

    def page(self, who="gg", role="admin", tab=""):
        r = self.c.get("/admin/geopot/devices" + (f"?tab={tab}" if tab else ""), headers=self.login(who, role))
        self.assertEqual(r.status_code, 200, r.text[:300])
        return r.text

    # ---------------------------------------------------------------- Europe/Bratislava time (incl. summer/winter time)
    def test_time_europe_bratislava_with_dst(self):
        u = lambda *a: dt.datetime(*a, tzinfo=dt.timezone.utc)
        self.assertEqual(app.fmt(u(2026, 12, 29, 17, 32)), "29 Dec 2026 18:32")           # winter CET +1
        self.assertEqual(app.fmt(u(2026, 7, 1, 10, 0)), "1 Jul 2026 12:00")               # summer CEST +2 (previously wrongly 11:00)
        self.assertEqual(app.fmt(u(2026, 3, 29, 0, 30)), "29 Mar 2026 01:30")             # before the switch to summer time
        self.assertEqual(app.fmt(u(2026, 3, 29, 1, 30)), "29 Mar 2026 03:30")             # after the switch (02:00 → 03:00)
        self.assertEqual(app.fmt(u(2026, 10, 25, 0, 30)), "25 Oct 2026 02:30")            # CEST, first 02:30
        self.assertEqual(app.fmt(u(2026, 10, 25, 1, 30)), "25 Oct 2026 02:30")            # CET, second 02:30
        self.assertEqual(app.fmt(1797348087825), "15 Dec 2026 16:21")                     # ms from geopot-guard
        self.assertEqual(app.fmt(app.parse_ts("2026-12-15T15:21:27Z")), "15 Dec 2026 16:21")
        # deadline across the switch to winter time: contact 20 Oct 12:00 CEST + 14 × 24 h = 3 Nov 11:00 CET
        lc = u(2026, 10, 20, 10, 0)
        d = {"status": "active", "supports_wipe_days": True, "wipe_days": 14, "wipe_days_effective": 14, "offline_minutes": 0,
             "wipe_deadline": (lc + dt.timedelta(days=14, hours=1)).strftime("%Y-%m-%dT%H:%M:%SZ")}
        self.assertEqual(app.fmt(dt.datetime.fromtimestamp(app.lapse_ms(d) / 1000, dt.timezone.utc)), "3 Nov 2026 11:00")
        ref = u(2026, 10, 20, 10, 5)
        self.assertEqual(app.when(app.lapse_ms(d), ref), "3 Nov 11:00")
        self.assertEqual(app.when(lc, ref), "today 12:00")
        self.assertEqual(app.when(u(2026, 10, 19, 22, 30), ref), "today 00:30")             # 00:30 local = today
        self.assertEqual(app.when(u(2026, 10, 19, 21, 30), ref), "yesterday 23:30")
        self.assertEqual(app.when(u(2025, 12, 31, 12, 0), ref), "31 Dec 2025 13:00")

    def test_selfwipe_text_matches_last_contact_plus_days(self):
        """Last contact 18:32 + 14 days = the deadline passes at 18:32 (not 19:32); the extra hour is only the phone's margin."""
        lc = dt.datetime(2026, 12, 15, 17, 32, tzinfo=dt.timezone.utc)          # 18:32 Bratislava
        d = {"status": "active", "supports_wipe_days": True, "wipe_days": 14, "wipe_days_effective": 14, "offline_minutes": 130,
             "wipe_deadline": (lc + dt.timedelta(days=14, hours=1)).strftime("%Y-%m-%dT%H:%M:%SZ")}
        html = app.selfwipe_html(d, int(lc.timestamp() * 1000) + 130 * 60000)
        self.assertIn("If it does not check in by 29 Dec 18:32", html)
        self.assertIn("at most about an hour later", html)
        self.assertNotIn("19:32", html)
        self.assertIn("<b>14 days</b>", html)
        old = dict(d, supports_wipe_days=False)
        self.assertIn("Fixed deadline of 14 days", app.selfwipe_html(old, int(lc.timestamp() * 1000)))
        late = app.selfwipe_html(d, int((lc + dt.timedelta(days=15)).timestamp() * 1000))
        self.assertIn("Deadline passed", late)

    # ---------------------------------------------------------------- superadmin gg
    def test_superadmin_devices_tab(self):
        t = self.page()
        for s in ("Devices", "Unassigned", "History", "Audit", "Fold &lt;b&gt;", "Pixel 8 Jana", "Peters",
                  "Online", "Offline 2 h 10 min ago", "Offline 11 days", "Fixed deadline of 14 days", "<b>7 days</b>",
                  "picks up the new deadline", "Rename", "Assign to user", "Self-wipe deadline", "Wipe phone",
                  "wipe: waiting for phone", "Cancel wipe", 'class="n hot">1<', "Times are Bratislava time"):
            self.assertIn(s, t)
        self.assertNotIn("Fold <b>", t)
        self.assertNotIn("Old Fold", t)                       # a wiped phone is in History, not in the list
        self.assertNotIn(self.NEW, t.split("<nav")[1].split("</nav>")[1].split("Online = ")[0].replace(
            f'/admin/geopot/devices/{self.NEW}', ""))         # an unassigned phone is not in Devices
        self.assertNotIn("does not support", t)                # no technical message
        self.assertNotIn("0123456789abcdef0123", t.replace(f"/admin/geopot/devices/{self.DEV}", "").replace(
            f"rn-{self.DEV}", "").replace(f"as-{self.DEV}", "").replace(f"wp-{self.DEV}", "").replace(f"wd-{self.DEV}", ""))
        self.assertIn('<option value="jana"', t)
        self.assertIn('<option value="peter"', t)
        self.assertNotIn('<option value="marek"', t)          # an unmarked member is not offered

    def test_guard10_wipe_days_button_disabled_with_hint(self):
        """Change 1: with Guard 1.0 (Fold) the button is disabled with a hint, no deadline dialog."""
        t = self.page()
        self.assertIn('disabled title="Fixed deadline of 14 days, can be changed after a system update">Self-wipe deadline</button>', t)
        self.assertIn('<span class="hint">Fixed deadline of 14 days, can be changed after a system update</span>', t)
        self.assertNotIn(f'id="wd-{self.DEV}"', t)
        self.assertIn(f'id="wd-{self.MINE}"', t)               # Guard 1.1 has the deadline dialog
        d = self.c.get(f"/admin/geopot/devices/{self.DEV}", headers=self.login("gg")).text
        self.assertIn("Fixed deadline of 14 days, can be changed after a system update", d)

    def test_wipe_dialog_requires_retyped_name(self):
        t = self.page()
        self.assertIn(f'<form method="post" action="/admin/geopot/devices/{self.MINE}/wipe" data-name="Pixel 8 Jana">', t)
        self.assertIn('<button class="red" disabled>Wipe phone</button>', t)
        self.assertIn("To confirm, type the phone name", t)
        self.assertNotIn(f'id="wp-{self.DEV}"', t)            # while a command is pending, a second one cannot be issued

    def test_unassigned_tab_and_candidate(self):
        t = self.page(tab="nepriradene")
        self.assertIn("Unassigned phones", t)
        self.assertIn(f'/admin/geopot/devices/{self.NEW}"', t)
        self.assertIn('Possibly the same phone as "Old Fold"', t)
        self.assertIn("Link and assign to gg", t)
        self.assertIn("Not the same phone", t)
        self.assertNotIn("Pixel 8 Jana", t)

    def test_history_tab_with_initiator_and_successor(self):
        t = self.page(tab="historia")
        self.assertIn("Old Fold", t)
        self.assertIn("wiped</span> 15 Dec 2026 16:21", t)
        self.assertIn("admin gg", t)                            # real initiator from the audit
        self.assertIn(f'<a href="/admin/geopot/devices/{self.DEV}">Fold &lt;b&gt;</a>', t)   # successor
        self.assertNotIn("Pixel 8 Jana", t)

    def test_audit_tab_sentences_filters_archive(self):
        t = self.page(tab="audit")
        for s in ("Self-wipe deadline of phone <b>Pixel 8 Jana</b>: <b>7 days</b> (previously 14 days).",
                  "Phone <b>Pixel 8 Jana</b> assigned to user <b>jana</b> (was unassigned).",
                  "New phone <b>Pixel 8 Jana</b> registered and is waiting in Unassigned.",
                  "Phone <b>Old Fold</b> was <b>wiped</b>.", "user themselves (jana)", "admin gg", "phone",
                  'name="zariadenie"', 'name="kto"', 'name="typ"', 'type="date" name="od"', 'type="date" name="do"',
                  "Test record archive (5)", "Move test records to the archive (2)",
                  "device ID: 11111111111111111111111111111111"):
            self.assertIn(s, t)
        self.c.get("/admin/geopot/devices?tab=audit&typ=lehota&od=2026-12-16&do=2026-12-16&zariadenie=" + self.MINE,
                   headers=self.login("gg"))
        p = dict(self.calls[-1][3])
        self.assertEqual((p["action"], p["device"], p["archived"]), ("wipe_days_set", self.MINE, "0"))
        # day in Bratislava time: 16 Dec 00:00 CET = 15 Dec 23:00 UTC
        self.assertEqual(int(p["since"]), int(dt.datetime(2026, 12, 15, 23, 0, tzinfo=dt.timezone.utc).timestamp() * 1000))
        self.assertEqual(int(p["until"]) - int(p["since"]), 86400000)
        self.c.get("/admin/geopot/devices?tab=audit&archiv=1", headers=self.login("gg"))
        self.assertEqual(dict(self.calls[-1][3])["archived"], "1")

    def test_detail_timeline_with_initiators(self):
        r = self.c.get(f"/admin/geopot/devices/{self.MINE}", headers=self.login("gg"))
        self.assertEqual(r.status_code, 200)
        for s in ("History", "admin gg", "phone", "User", "jana", "Technical details", self.MINE, "Geopot Guard 1.1"):
            self.assertIn(s, r.text)
        w = self.c.get(f"/admin/geopot/devices/{self.WIPED}", headers=self.login("gg")).text
        self.assertIn("After the wipe it continues as:", w)
        self.assertNotIn(f'action="/admin/geopot/devices/{self.WIPED}/wipe"', w)

    def test_superadmin_actions_send_role_admin(self):
        h = self.login("gg")
        r = self.c.post(f"/admin/geopot/devices/{self.MINE}/wipe_days", headers=h, follow_redirects=False,
                        data={"csrf": "c", "days": "30", "back": f"/admin/geopot/devices/{self.MINE}"})
        self.assertEqual((r.status_code, r.headers["location"]), (303, f"/admin/geopot/devices/{self.MINE}"))
        self.assertEqual(self.posts()[-1][2], {"actor": "gg", "actor_role": "admin", "days": 30})
        for bad in ("0", "91", "7.5", "-1", "", "abc"):
            self.c.post(f"/admin/geopot/devices/{self.MINE}/wipe_days", headers=h, data={"csrf": "c", "days": bad})
            self.assertEqual(self.posts()[-1][2]["days"], 30, bad)         # nothing new was sent
        self.c.post(f"/admin/geopot/devices/{self.NEW}/link", headers=h,
                    data={"csrf": "c", "predecessor": self.WIPED, "assign": "1"})
        self.assertEqual(self.posts()[-1][:3], ("POST", f"/internal/devices/{self.NEW}/link",
                                                {"actor": "gg", "actor_role": "admin", "predecessor": self.WIPED, "assign": True}))
        self.c.post("/admin/geopot/audit/archive_tests", headers=h, data={"csrf": "c"})
        self.assertEqual(self.posts()[-1][1], "/internal/audit/archive_tests")
        # back must not redirect elsewhere
        r = self.c.post(f"/admin/geopot/devices/{self.MINE}/rename", headers=h, follow_redirects=False,
                        data={"csrf": "c", "name": "X", "back": "https://evil.example/"})
        self.assertEqual(r.headers["location"], "/admin/geopot/devices")

    def test_assign_only_to_device_users(self):
        h = self.login("gg")
        n = len(self.posts())
        for who in ("marek", "lucia", "gsecadmin", "nikto", "Jana X"):
            self.c.post(f"/admin/geopot/devices/{self.NEW}/owner", headers=h, data={"csrf": "c", "owner": who})
        self.assertEqual(len(self.posts()), n)                               # nothing was sent
        self.c.post(f"/admin/geopot/devices/{self.NEW}/owner", headers=h, data={"csrf": "c", "owner": "Jana"})
        self.assertEqual(self.posts()[-1][2], {"actor": "gg", "actor_role": "admin", "owner": "jana"})

    def test_csrf_and_origin(self):
        h = self.login("gg")
        self.assertEqual(self.c.post(f"/admin/geopot/devices/{self.MINE}/wipe", headers=h,
                                     data={"csrf": "zly", "confirm_name": "Pixel 8 Jana"}).status_code, 403)
        h2 = dict(h, origin="https://evil.example")
        self.assertEqual(self.c.post(f"/admin/geopot/devices/{self.MINE}/wipe", headers=h2,
                                     data={"csrf": "c", "confirm_name": "Pixel 8 Jana"}).status_code, 403)
        self.assertEqual(self.posts(), [])

    def test_bad_ids_404(self):
        h = self.login("gg")
        for path in ("/admin/geopot/devices/xyz/wipe", "/admin/geopot/devices/../wipe", "/admin/geopot/commands/zz/cancel"):
            self.assertIn(self.c.post(path, headers=h, data={"csrf": "c"}).status_code, (404, 405))
        self.assertEqual(self.c.get("/admin/geopot/devices/" + "f" * 32, headers=h).status_code, 404)

    # ---------------------------------------------------------------- device user
    def test_user_sees_only_own_neutral(self):
        t = self.page("jana", "user")
        self.assertIn("Pixel 8 Jana", t)
        self.assertIn("My phones", t)
        for s in ("Peters", "Fold &lt;b&gt;", "Old Fold", "Unassigned", "Audit", "Assign to user",
                  "Rename", "Self-wipe deadline</button>", '<option value="'):
            self.assertNotIn(s, t)
        self.assertIn("Wipe phone", t)
        self.assertIn("<b>7 days</b>", t)                                    # sees the deadline
        self.assertNotIn("<th>User</th>", t)
        u = self.page("jana", "user", "udalosti")
        self.assertIn("Phone Pixel 8 Jana was assigned to you", u)
        self.assertIn("Self-wipe deadline of phone Pixel 8 Jana: 7 days", u)
        ev = u.split('<ul class="tl">')[1].split("</ul>")[0]
        for s in ("admin", "gg", "phone received", "Peters", "jana)", "who"):
            self.assertNotIn(s, ev)
        self.assertTrue(all(dict(c[3] if isinstance(c[3], list) else []).get("device") in (None, self.MINE)
                            for c in self.calls if c[1] == "/internal/audit"))

    def test_user_neutral_wipe_event(self):
        self.devs[2]["owner"] = "jana"
        t = self.page("jana", "user", "udalosti")
        self.assertIn("Device was wiped – Old Fold", t)
        ev = t.split('<ul class="tl">')[1].split("</ul>")[0]
        self.assertNotIn("claude", ev)
        self.assertNotIn("admin", ev)
        h = self.page("jana", "user", "historia")
        self.assertIn("Old Fold", h)
        self.assertNotIn("Started by", h)
        self.assertNotIn("admin gg", h.split("<h2>History</h2>")[1].split("</section>")[0])

    def test_user_api_and_pages_foreign_404(self):
        h = self.login("jana", "user")
        self.assertEqual([d["id"] for d in self.c.get("/admin/geopot/api/devices", headers=h).json()["devices"]], [self.MINE])
        for dev in (self.DEV, self.OTHER, self.NEW, self.WIPED):
            self.assertEqual(self.c.get(f"/admin/geopot/api/devices/{dev}", headers=h).status_code, 404)
            self.assertEqual(self.c.get(f"/admin/geopot/devices/{dev}", headers=h).status_code, 404)
            self.assertEqual(self.c.post(f"/admin/geopot/devices/{dev}/wipe", headers=h,
                                         data={"csrf": "c", "confirm_name": "x"}).status_code, 404)
        self.assertEqual(self.c.post("/admin/geopot/commands/c0123456789abcdef/cancel", headers=h, data={"csrf": "c"}).status_code, 404)
        self.assertEqual(self.c.get(f"/admin/geopot/api/devices/{self.MINE}", headers=h).status_code, 200)
        self.assertEqual(self.c.get(f"/admin/geopot/devices/{self.MINE}", headers=h).status_code, 200)
        self.assertEqual(self.posts(), [])
        self.assertEqual(self.c.get("/admin/geopot/api/devices").status_code, 401)

    def test_user_cannot_superadmin_actions_403(self):
        h = self.login("jana", "user")
        for path, data in ((f"{self.MINE}/wipe_days", {"days": "30"}), (f"{self.MINE}/owner", {"owner": "jana"}),
                           (f"{self.MINE}/rename", {"name": "X"}), (f"{self.NEW}/link", {"predecessor": self.WIPED}),
                           (f"{self.NEW}/link_reject", {"candidate": self.WIPED})):
            self.assertEqual(self.c.post(f"/admin/geopot/devices/{path}", headers=h, data={"csrf": "c", **data}).status_code, 403, path)
        self.assertEqual(self.c.post("/admin/geopot/audit/archive_tests", headers=h, data={"csrf": "c"}).status_code, 403)
        self.assertEqual(self.c.post("/admin/geopot/device_users/marek", headers=h, data={"csrf": "c", "enabled": "1"}).status_code, 403)
        self.assertEqual(self.c.get("/admin/geopot/devices?tab=audit", headers=h).status_code, 200)   # falls back to the own list
        self.assertNotIn("Started by", self.c.get("/admin/geopot/devices?tab=audit", headers=h).text)
        self.assertEqual(self.posts(), [])
        # another gsec admin (not superadmin) – also only their own
        hp = self.login("gsecadmin")
        self.assertEqual(self.c.post(f"/admin/geopot/devices/{self.MINE}/wipe_days", headers=hp, data={"csrf": "c", "days": "3"}).status_code, 403)
        self.assertEqual(self.c.get("/admin/geopot/api/devices", headers=hp).json()["devices"], [])

    def test_user_wipes_own_with_role_user(self):
        h = self.login("jana", "user")
        r = self.c.post(f"/admin/geopot/devices/{self.MINE}/wipe", headers=h, follow_redirects=False,
                        data={"csrf": "c", "confirm_name": "Pixel 8 Jana", "back": f"/admin/geopot/devices/{self.MINE}"})
        self.assertEqual(r.status_code, 303)
        self.assertEqual(self.posts()[-1][2], {"actor": "jana", "actor_role": "user", "confirm_name": "Pixel 8 Jana", "owner": "jana"})

    def test_user_session_blocked_elsewhere(self):
        h = self.login("jana", "user")
        self.assertEqual(self.c.get("/admin", headers=h, follow_redirects=False).headers["location"], "/admin/geopot/devices")
        self.assertEqual(self.c.get("/admin/geopot", headers=h).status_code, 403)
        self.assertEqual(self.c.get("/admin/geopot/authz", headers=h).status_code, 403)

    def test_login_only_marked_users(self):
        async def run(u):
            return await app.may_use_devices(u, False)
        import asyncio
        self.assertTrue(asyncio.run(run("jana")))
        self.assertFalse(asyncio.run(run("marek")))                          # unmarked regular account
        self.assertTrue(asyncio.run(app.may_use_devices("gsecadmin", True)))

        async def down(*a, **k):
            raise RuntimeError("guard down")
        app.guard_api = down
        self.assertFalse(asyncio.run(run("jana")))                           # unavailable = deny safely

    def test_recheck_revokes_unmarked_user(self):
        h = self.login("marek", "user")
        app.SESSIONS["s-marek"]["checked"] = 0
        orig = app.account_sub

        async def sub(_):
            return True, False, "marek"
        app.account_sub = sub
        try:
            r = self.c.get("/admin/geopot/devices", headers=h)
        finally:
            app.account_sub = orig
        self.assertEqual(r.status_code, 403)
        self.assertNotIn("s-marek", app.SESSIONS)

    # ---------------------------------------------------------------- member management: Device user
    def test_members_checkbox_and_unmark_blocked(self):
        h = self.login("gg")
        r = self.c.post("/admin/geopot/device_users/marek", headers=h, follow_redirects=False,
                        data={"csrf": "c", "enabled": "1", "back": "/admin?stav="})
        self.assertEqual((r.status_code, r.headers["location"]), (303, "/admin?stav=#members"))
        self.assertEqual(self.posts()[-1][1:3], ("/internal/device_users/marek", {"actor": "gg", "actor_role": "admin", "enabled": True}))
        self.reply["/internal/device_users/peter"] = (409, {"error": "has_devices", "devices": ["Peters"]})
        self.c.post("/admin/geopot/device_users/peter", headers=h, data={"csrf": "c", "enabled": "0"})
        fl = app.SESSIONS["s-gg"]["du_flash"]
        self.assertFalse(fl[0])
        self.assertIn("has assigned phones (Peters)", fl[1])
        self.assertIn("Move devices…", fl[1])
        n = len(self.posts())
        for bad in ("gg", "gsecadmin", "Jana X"):
            self.c.post(f"/admin/geopot/device_users/{bad}", headers=h, data={"csrf": "c", "enabled": "1"})
        self.c.post("/admin/geopot/device_users/lucia", headers=h, data={"csrf": "c", "enabled": "1"})   # locked
        self.assertEqual(len(self.posts()), n)
        hp = self.login("gsecadmin")                                          # another admin cannot change the flag
        self.assertEqual(self.c.post("/admin/geopot/device_users/marek", headers=hp, data={"csrf": "c", "enabled": "1"}).status_code, 403)

    def test_members_cell_render(self):
        du = ({"jana"}, {"jana": 1, "gg": 2})
        cell = app.device_user_cell(user("jana"), du, "c", "/admin?", True)
        self.assertIn('value="0"', cell)
        self.assertIn(" checked", cell)
        self.assertIn("1 device", cell)
        self.assertIn("superadmin · 2 devices", app.device_user_cell(user("gg", admin=True), du, "c", "/admin?", True))
        self.assertIn('value="1"', app.device_user_cell(user("marek"), du, "c", "/admin?", True))
        self.assertIn("disabled", app.device_user_cell(user("marek"), du, "c", "/admin?", False))
        self.assertIn("unavailable", app.device_user_cell(user("marek"), None, "c", "/admin?", True))
        html = app.members_section(ROWS, app.filter_params({}), "c", du, True, (False, "warning"))
        self.assertIn("Geopot OS devices", html)
        self.assertIn("warning", html)

    def test_guard_down_shows_unavailable(self):
        async def down(*a, **k):
            raise RuntimeError("x")
        app.guard_api = down
        t = self.c.get("/admin/geopot/devices", headers=self.login("gg")).text
        self.assertIn("The Geopot Guard service is not available", t)


if __name__ == "__main__":
    unittest.main(verbosity=1)
