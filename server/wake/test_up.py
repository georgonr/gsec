"""gsec push (A-PUSH, D156): Matrix push gateway → ntfy, and routing of gsec-built pushes."""
import json, os, tempfile
d = tempfile.mkdtemp(); open(d + "/admin", "w").write("adm")
os.environ.update(SERVER_NAME="example.org", UP_BASE="https://chat.example.org/_gsec/up", VOIP_STORE=d + "/v.json", ADMIN_TOKEN_FILE=d + "/admin")
import app
pub = []; syg = []
app._ntfy_publish = lambda topic, body: pub.append((topic, json.loads(body))) or True
app._call = lambda m, url, body=None, **k: syg.append(body) or {"rejected": []}
B = "https://chat.example.org/_gsec/up/"
T = "upAbCdEfGh1234567890abcdefghijXY"
assert app.up_gateway("GET", b"") == (200, {"unifiedpush": {"gateway": "matrix"}})
assert app.up_gateway("POST", b"nope")[0] == 400
note = {"notification": {"event_id": "$e", "room_id": "!r", "counts": {"unread": 1}, "devices": [
    {"app_id": "eu.geopot.gsec", "pushkey": B + T},
    {"app_id": "eu.geopot.gsec", "pushkey": "https://evil.example/" + T},
    {"app_id": "eu.geopot.gsec", "pushkey": B + "bad/../x"}]}}
code, res = app.up_gateway("POST", json.dumps(note).encode())
assert code == 200 and res["rejected"] == ["https://evil.example/" + T, B + "bad/../x"], res
assert len(pub) == 1 and pub[0][0] == T and pub[0][1]["notification"]["event_id"] == "$e"
assert pub[0][1]["notification"]["devices"] == [{"app_id": "eu.geopot.gsec", "pushkey": B + T}]
# gsec-built pushes: UP devices straight to ntfy, the rest to Sygnal without "url"
pub.clear()
r = app._notify({"notification": {"type": "x", "devices": [
    {"app_id": "eu.geopot.gsec", "pushkey": B + T, "data": {"url": "https://example.org/_matrix/push/v1/notify"}},
    {"app_id": "eu.geopot.gsec", "pushkey": "fcm", "data": {"url": "https://chat.example.org/_matrix/push/v1/notify", "format": "event_id_only"}}]}})
assert r == {"rejected": []} and len(pub) == 1 and len(syg) == 1
assert syg[0]["notification"]["devices"] == [{"app_id": "eu.geopot.gsec", "pushkey": "fcm", "data": {"format": "event_id_only"}}]
print("all ok")
# zvonka len testovací push diagnostiky, s limitom
pub.clear()
fake = {"notification": {"event_id": "$THIS_IS_A_FAKE_EVENT_ID", "room_id": "!x", "devices": [{"app_id": "eu.geopot.gsec", "pushkey": B + T}]}}
assert app.up_gateway("POST", json.dumps(note).encode(), internal=False)[0] == 403
assert app.up_gateway("POST", json.dumps(fake).encode(), internal=False) == (200, {"rejected": []}) and len(pub) == 1
assert app.up_gateway("POST", json.dumps(fake).encode(), internal=False)[0] == 429 and len(pub) == 1
print("external ok")
