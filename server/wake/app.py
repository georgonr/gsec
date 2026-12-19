"""GSEC verification wake-up (DECISIONS D68).

Matrix never pushes to-device messages, so a phone whose app is closed does not learn that another device of the
same user asks to be verified. nginx mirrors every
    PUT /_matrix/client/*/sendToDevice/m.key.verification.request/<txn>
to this service (the client's request itself goes to Synapse unchanged). For each mirrored request we:

  1. validate the caller's access token with Synapse (/account/whoami) → user id + requesting device,
  2. keep only targets that are the caller's own user (self-verification; never wake other people),
  3. read the user's pushers through the Synapse admin API (token stays on the server),
  4. send one high-priority push through our Sygnal to every gsec Android / gsec web (Web Push, D76) pusher except
     the requesting device, with the marker room id !gsec-verification:<domain>. The gsec Android app and the gsec
     web service worker show a "Verification request" notification for it (no message content, nothing else is fetched).

At most one wake per user per WAKE_INTERVAL seconds. Stdlib only.

R-2701-IOS2 (DECISIONS D150–D152):
  * Sygnal's APNs pushkin base64-decodes every pushkey (apnspushkin: b64decode(pushkey).hex()); the app sends its
    VoIP token in hex, so it is stored in hex and converted to base64 only when handed to Sygnal (D150).
  * Calls ring through PushKit (D151): the iPhone app registers its VoIP token (POST /_gsec/voip/register
    {"token"} / unregister). nginx mirrors every PUT of org.matrix.msc3401.call.member state here; when a member
    starts a call (non-empty membership, exactly two joined members, nobody else in the
    call yet, not the same caller within RING_DEDUP s) the other member's registered VoIP tokens get one APNs
    "voip" push (Sygnal app VOIP_APP_ID) {"gsec_voip": {"room_id","sender","caller_name","intent","expires_ms"}};
    the app reports it to CallKit at once. No message content; the caller's display name is the only personal data.
"""
import base64
import json
import logging
import os
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

SYNAPSE = os.environ.get("SYNAPSE_URL", "http://synapse:8008")
SYGNAL = os.environ.get("SYGNAL_URL", "http://sygnal:5000")
DOMAIN = os.environ["SERVER_NAME"]   # Matrix server_name (geopot.eu), not the homeserver host
APP_IDS = set(os.environ.get("WAKE_APP_IDS", "eu.geopot.gsec").split())
TOKEN_FILE = os.environ.get("ADMIN_TOKEN_FILE", "/secrets/admin_token")
WAKE_INTERVAL = int(os.environ.get("WAKE_INTERVAL", "20"))
MARKER_ROOM = f"!gsec-verification:{DOMAIN}"
MARKER_EVENT = "$gsec_verification_request_" + "0" * 17  # 43 chars like a v4 event id
VOIP_APP_ID = os.environ.get("VOIP_APP_ID", "eu.geopot.gsec.voip")
VOIP_STORE = os.environ.get("VOIP_STORE", "/data/voip-tokens.json")
VOIP_RING_SECONDS = int(os.environ.get("VOIP_RING_SECONDS", "45"))
RING_DEDUP = float(os.environ.get("RING_DEDUP", "60"))
VOIP_MARKER_EVENT = "$gsec_voip_ring_" + "0" * 28
CALL_MEMBER = "org.matrix.msc3401.call.member"
# gsec push (A-PUSH, D156): Matrix push gateway for the Android app without Google services (UnifiedPush over ntfy)
UP_BASE = os.environ.get("UP_BASE", "").rstrip("/")          # https://chat.geopot.eu/_gsec/up
NTFY_URL = os.environ.get("NTFY_URL", "http://ntfy:80").rstrip("/")
UP_TOPIC_RE = __import__("re").compile(r"^up[A-Za-z0-9]{10,64}$")

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
log = logging.getLogger("gsec-wake")
_last: dict[str, float] = {}
_lock = threading.Lock()


def _call(method, url, token=None, body=None, timeout=10):
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = token if token.startswith("Bearer ") else f"Bearer {token}"
    req = urllib.request.Request(url, method=method, headers=headers,
                                 data=json.dumps(body).encode() if body is not None else None)
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.load(r)


def wake(auth_header: str, body: bytes):
    try:
        who = _call("GET", f"{SYNAPSE}/_matrix/client/v3/account/whoami", auth_header)
    except urllib.error.HTTPError as e:
        log.info("whoami rejected (%s) — ignored", e.code)
        return
    user, req_device = who["user_id"], who.get("device_id")
    try:
        messages = json.loads(body or b"{}").get("messages", {})
    except ValueError:
        return
    targets = messages.get(user)
    if not targets:
        return  # request to another user (verifying someone else) — never wake other people
    with _lock:
        now = time.monotonic()
        if now - _last.get(user, 0) < WAKE_INTERVAL:
            log.info("wake for %s skipped (rate limit)", _short(user))
            return
        _last[user] = now
    admin = open(TOKEN_FILE).read().strip()
    pushers = _call("GET", f"{SYNAPSE}/_synapse/admin/v1/users/{urllib.parse.quote(user)}/pushers", admin).get("pushers", [])
    devices = []
    for p in pushers:
        if p.get("kind") != "http" or p.get("app_id") not in APP_IDS:
            continue
        if req_device and p.get("device_id") == req_device:
            continue
        if "*" not in targets and p.get("device_id") and p["device_id"] not in targets:
            continue
        data = dict(p.get("data") or {})   # url kept (Sygnal ignores it; _notify drops it for Sygnal)
        devices.append({"app_id": p["app_id"], "pushkey": p["pushkey"], "pushkey_ts": p.get("ts", 0), "data": data})
    if not devices:
        log.info("wake for %s: no gsec Android/web pusher", _short(user))
        return
    note = {"notification": {
        "event_id": MARKER_EVENT, "room_id": MARKER_ROOM, "type": "m.key.verification.request",
        "sender": user, "prio": "high", "counts": {"unread": 0}, "devices": devices}}
    try:
        res = _notify(note)
        log.info("wake for %s: %d device(s), rejected=%d", _short(user), len(devices), len(res.get("rejected", [])))
    except Exception as e:  # noqa: BLE001 — best effort, the verification itself is unaffected
        log.warning("wake for %s failed: %s", _short(user), e)


# --- calls ring through PushKit (R-2701-IOS2, D151) -----------------------------------------------------------------
def _b64(token_hex: str) -> str:
    """Sygnal's APNs pushkin expects base64 pushkeys (it base64-decodes them); the store keeps the app's hex."""
    return base64.b64encode(bytes.fromhex(token_hex)).decode()


def _joined(room_id: str, admin: str) -> set:
    return set(_call("GET", f"{SYNAPSE}/_synapse/admin/v1/rooms/{urllib.parse.quote(room_id)}/members", admin)
               .get("members", []))


_voip_lock = threading.Lock()
_ring_last: dict[tuple, float] = {}


def _voip_load() -> dict:
    try:
        with open(VOIP_STORE) as f:
            data = json.load(f)
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def _voip_save(data: dict) -> None:
    tmp = VOIP_STORE + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(data, f)
    os.replace(tmp, VOIP_STORE)


def voip(action: str, auth_header: str, body: bytes) -> int:
    try:
        req = json.loads(body or b"{}")
    except ValueError:
        return 400
    try:
        who = _call("GET", f"{SYNAPSE}/_matrix/client/v3/account/whoami", auth_header)
    except urllib.error.HTTPError:
        return 401
    key = f"{who['user_id']}|{who.get('device_id') or ''}"
    with _voip_lock:
        data = _voip_load()
        if action == "unregister":
            if data.pop(key, None) is not None:
                _voip_save(data)
            return 204
        token = req.get("token")
        if not isinstance(token, str) or not (16 <= len(token) <= 200) or not all(c in "0123456789abcdefABCDEF" for c in token):
            return 400
        data[key] = token.lower()
        if len(data) > 20000:
            return 507
        _voip_save(data)
    log.info("voip register %s", _short(who["user_id"]))
    return 204


def _active_member(ev: dict, now_ms: int) -> bool:
    content = ev.get("content") or {}
    if not content or content.get("application") not in (None, "m.call"):
        return False
    if "memberships" in content:   # the oldest format: a list per user
        return bool(content["memberships"])
    expires = content.get("expires", 4 * 3600 * 1000)
    created = content.get("created_ts") or ev.get("origin_server_ts") or now_ms
    return created + expires > now_ms


def call_member(auth_header: str, path: str, body: bytes) -> None:
    """Mirror of PUT /rooms/<room>/state/org.matrix.msc3401.call.member/<state_key>: rings the other member of a DM."""
    try:
        parts = urllib.parse.urlsplit(path).path.split("/")
        room_id = urllib.parse.unquote(parts[parts.index("rooms") + 1])
        content = json.loads(body or b"{}")
    except (ValueError, IndexError):
        return
    if not isinstance(content, dict) or not content or content.get("application", "m.call") != "m.call":
        return   # leaving, or not a call
    try:
        who = _call("GET", f"{SYNAPSE}/_matrix/client/v3/account/whoami", auth_header)
    except urllib.error.HTTPError:
        return
    caller = who["user_id"]
    with _voip_lock:
        now = time.monotonic()
        if now - _ring_last.get((room_id, caller), -1e9) < RING_DEDUP:
            return
        _ring_last[(room_id, caller)] = now
    admin = open(TOKEN_FILE).read().strip()
    members = _joined(room_id, admin)
    if len(members) != 2 or caller not in members:
        return   # only one-to-one calls ring (as Element Call does)
    callee = next(iter(members - {caller}))
    state = _call("GET", f"{SYNAPSE}/_synapse/admin/v1/rooms/{urllib.parse.quote(room_id)}/state", admin).get("state", [])
    now_ms = int(time.time() * 1000)
    if any(ev.get("type") == CALL_MEMBER and ev.get("sender") != caller and _active_member(ev, now_ms) for ev in state):
        log.info("call member by %s joins a running call — no ring", _short(caller))
        return
    with _voip_lock:
        tokens = {k: t for k, t in _voip_load().items() if k.split("|", 1)[0] == callee}
    if not tokens:
        return
    name = caller.split(":", 1)[0].lstrip("@")
    try:
        prof = _call("GET", f"{SYNAPSE}/_matrix/client/v3/profile/{urllib.parse.quote(caller)}/displayname", admin)
        name = prof.get("displayname") or name
    except Exception:  # noqa: BLE001
        pass
    intent = content.get("m.call.intent") if content.get("m.call.intent") in ("audio", "video") else "video"
    ring = {"room_id": room_id, "sender": caller, "caller_name": name[:64], "intent": intent, "receiver": callee,
            "call_id": f"{room_id}|{caller}|{now_ms}", "expires_ms": now_ms + VOIP_RING_SECONDS * 1000}
    devices = [{"app_id": VOIP_APP_ID, "pushkey": _b64(t), "pushkey_ts": 0,
                "data": {"format": "event_id_only", "default_payload": {"gsec_voip": ring}}} for t in tokens.values()]
    note = {"notification": {"event_id": VOIP_MARKER_EVENT, "room_id": room_id, "type": "eu.geopot.gsec.voip_ring",
                             "sender": caller, "prio": "high", "counts": {"unread": 0}, "devices": devices}}
    try:
        res = _call("POST", f"{SYGNAL}/_matrix/push/v1/notify", body=note)
        rejected = set(res.get("rejected", []))
        if rejected:
            with _voip_lock:
                data = _voip_load()
                for k in [k for k, t in data.items() if _b64(t) in rejected]:
                    data.pop(k)
                _voip_save(data)
        log.info("voip ring by %s: %d device(s), rejected=%d", _short(caller), len(devices), len(rejected))
    except Exception as e:  # noqa: BLE001 — best effort; the call itself is unaffected
        log.warning("voip ring failed: %s", e)


# --- gsec push: Matrix push gateway → ntfy (A-PUSH, D156) ---------------------------------------------------------
def _up_topic(pushkey: str):
    if not UP_BASE or not isinstance(pushkey, str) or not pushkey.startswith(UP_BASE + "/"):
        return None
    topic = pushkey[len(UP_BASE) + 1:].split("?", 1)[0]
    return topic if UP_TOPIC_RE.match(topic) else None


def _ntfy_publish(topic: str, body: bytes) -> bool:
    req = urllib.request.Request(f"{NTFY_URL}/{topic}", data=body, method="POST",
                                 headers={"Content-Type": "application/json", "X-Priority": "5"})
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            return 200 <= r.status < 300
    except Exception as e:  # noqa: BLE001
        log.warning("up publish failed: %s", e)
        return False


UP_FAKE_EVENT = "$THIS_IS_A_FAKE_EVENT_ID"   # in-app notification diagnostics (loopback test)
_up_test_last: dict = {}


def up_gateway(method: str, body: bytes, internal: bool = True):
    """POST {UP_BASE}/_matrix/push/v1/notify — the Matrix push gateway API; each device's pushkey is
    {UP_BASE}/<topic>, the whole notification goes to that ntfy topic (what a UnifiedPush gateway delivers)."""
    if method == "GET":
        return 200, {"unifiedpush": {"gateway": "matrix"}}
    try:
        note = json.loads(body or b"{}")["notification"]
        devices = note["devices"]
    except (ValueError, KeyError, TypeError):
        return 400, {"errcode": "M_BAD_JSON", "error": "notification.devices required"}
    if not internal:
        # from outside only the diagnostics test push: one device, the fake event_id, at most once per 5 s per topic
        if note.get("event_id") != UP_FAKE_EVENT or not isinstance(devices, list) or len(devices) != 1:
            return 403, {"errcode": "M_FORBIDDEN", "error": "only the notification test is allowed from outside"}
        topic = _up_topic(devices[0].get("pushkey"))
        now = time.time()
        if topic and now - _up_test_last.get(topic, 0) < 5:
            return 429, {"errcode": "M_LIMIT_EXCEEDED", "error": "slow down"}
        if topic:
            _up_test_last[topic] = now
            if len(_up_test_last) > 10000:
                _up_test_last.clear()
    rejected = []
    for d in devices if isinstance(devices, list) else []:
        topic = _up_topic(d.get("pushkey"))
        if topic is None:
            rejected.append(d.get("pushkey"))
            continue
        one = dict(note)
        one["devices"] = [d]
        _ntfy_publish(topic, json.dumps({"notification": one}).encode())
    log.info("up gateway: %d device(s), rejected=%d", len(devices), len(rejected))
    return 200, {"rejected": rejected}


def _notify(note: dict) -> dict:
    """Sends a notification built here: gsec push devices straight to ntfy, the rest through Sygnal."""
    devices = note["notification"]["devices"]
    # gsec push devices are recognised by the pushkey (UP_BASE/<topic>); the pusher's url is the gateway, which may live elsewhere
    up = [d for d in devices if UP_BASE and _up_topic(d.get("pushkey")) is not None]
    rest = [d for d in devices if d not in up]
    rejected = []
    if up:
        sub = {"notification": dict(note["notification"], devices=up)}
        rejected += up_gateway("POST", json.dumps(sub).encode())[1]["rejected"]
    if rest:
        rest = [dict(d, data={k: v for k, v in (d.get("data") or {}).items() if k != "url"}) for d in rest]
        sub = {"notification": dict(note["notification"], devices=rest)}
        rejected += _call("POST", f"{SYGNAL}/_matrix/push/v1/notify", body=sub).get("rejected", [])
    return {"rejected": rejected}


def _short(user: str) -> str:
    # logs: no full user ids
    return user[:4] + "…"


class Handler(BaseHTTPRequestHandler):
    def do_PUT(self):
        length = min(int(self.headers.get("Content-Length") or 0), 65536)
        body = self.rfile.read(length)
        auth = self.headers.get("Authorization", "")
        for prefix, handler, actions in (("/_gsec/voip/", voip, ("register", "unregister")),):
            if self.command == "POST" and self.path.startswith(prefix):
                action = self.path[len(prefix):].split("?")[0]
                code, payload = 404, None
                if action in actions and auth:
                    try:
                        result = handler(action, auth, body)
                        code, payload = result if isinstance(result, tuple) else (result, None)
                    except Exception as e:  # noqa: BLE001
                        log.warning("%s%s error: %s", prefix, action, e)
                        code = 500
                elif action in actions:
                    code = 401
                out = json.dumps(payload).encode() if payload is not None else b""
                self.send_response(code)
                if out:
                    self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(out)))
                self.end_headers()
                if out:
                    self.wfile.write(out)
                return
        if self.path.split("?")[0].endswith("/_gsec/up/_matrix/push/v1/notify"):
            code, payload = up_gateway(self.command, body, self.headers.get("X-Gsec-Internal", "1") != "0")
            out = json.dumps(payload).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(out)))
            self.end_headers()
            self.wfile.write(out)
            return
        self.send_response(204)
        self.end_headers()
        if auth and "/sendToDevice/m.key.verification.request/" in self.path:
            threading.Thread(target=self._safe, args=(wake, auth, body), daemon=True).start()
        elif auth and self.command == "PUT" and f"/state/{CALL_MEMBER}/" in self.path:
            threading.Thread(target=self._safe, args=(call_member, auth, self.path, body), daemon=True).start()

    do_POST = do_PUT

    def do_GET(self):
        if self.path.split("?")[0].endswith("/_gsec/up/_matrix/push/v1/notify"):
            return self.do_PUT()
        self.send_response(200 if self.path == "/healthz" else 404)
        self.end_headers()

    @staticmethod
    def _safe(fn, *args):
        try:
            fn(*args)
        except Exception as e:  # noqa: BLE001
            log.warning("%s error: %s", fn.__name__, e)

    def log_message(self, *a):
        pass


if __name__ == "__main__":
    log.info("gsec-wake listening on :8080 (apps: %s)", " ".join(sorted(APP_IDS)))
    ThreadingHTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
