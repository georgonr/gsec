#!/usr/bin/env python3
"""gSec download page https://<APP_DOMAIN>/download — server side (DECISIONS D59).

Runs as the dedicated user `gsec-dl`, either as the forced command of its SSH key (CI and local build scripts):

    ssh gsec-dl@<server> put <platform> <file name> <sha256> <build> <YYYYMMDD> <note-base64>  < file
    ssh gsec-dl@<server> signed macos <build> <sha256>     (D69: build is Developer ID-signed + notarized)
    ssh gsec-dl@<server> clear-test                   (D136: empty the test channel, files to archive/)
    ssh gsec-dl@<server> status
    ssh gsec-dl@<server> render

or directly on the server: `sudo -u gsec-dl scripts/downloads.py render`, and once (R-2701-UX):
`sudo -u gsec-dl scripts/downloads.py seed-history android:59=26.11.2 android:61=26.12.0 …` (see cmd_seed_history).

put: stores the file only if the SHA-256 of what was received matches, refuses an older build, then atomically
updates latest.json and index.html and moves the previous file of that platform to archive/ (D119: the two most
recent older builds per platform are kept, plus every file listed in history.json).

Older versions (R-2701-UX): history.json next to latest.json is the only source of the collapsed "Older
versions" section — per stable platform key the last build of up to 3 previous versions, newest first, each
{version, build, date, file, path: "archive/<file>", size, sha256}. When put replaces the current stable build, the
replaced build enters history if its version differs from the newest history entry, else it replaces that entry.
Files listed in history.json are never pruned; nginx serves /download/archive/ read-only (not listed).

Channels (D119): stable = android, android-armv7, android-x86_64, android-aab, windows, macos (latest.json);
test = test-android, test-android-armv7, test-android-x86_64 (latest-test.json) — test builds of gSec itself (same
app id eu.geopot.gsec, versionName marked "-test", D120), files gsec-test-android-<YYYYMMDD>-b<N>-<abi>.apk.
"""
import datetime as dt
import hashlib
import html
import json
import os
import re
import shlex
import sys
import tempfile
import base64

ROOT = os.environ.get("GSEC_DOWNLOADS", os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "downloads"))
ROOT = os.path.abspath(ROOT)
FILES = os.path.join(ROOT, "files")
STATE = os.path.join(ROOT, "latest.json")
STATE_TEST = os.path.join(ROOT, "latest-test.json")     # D119/D120: test channel (test builds of gSec)
ARCHIVE = os.path.join(ROOT, "archive")                  # D119: previous builds, not listed on the page
ARCHIVE_KEEP = 2
HISTORY = os.path.join(ROOT, "history.json")              # R-2701-UX: older stable versions (collapsed section)
HISTORY_KEEP = 3
APP_DOMAIN = os.environ.get("APP_DOMAIN", "app.geopot.eu")
WEB_DOMAIN = os.environ.get("WEB_DOMAIN") or os.environ.get("SERVER_NAME") or "geopot.eu"   # /privacy, /terms (D87)
PLATFORMS = {
    "android": {"name": "Android", "ext": "apk", "pattern": r"gsec-android-(\d{8})-b(\d+)-arm64\.apk"},
    # D87: the same Android build for older 32-bit phones and as App Bundle (the file uploaded to Google Play)
    "android-armv7": {"name": "Android 32-bit (armv7)", "ext": "apk", "pattern": r"gsec-android-(\d{8})-b(\d+)-armv7\.apk"},
    "android-aab": {"name": "Android App Bundle (AAB)", "ext": "aab", "pattern": r"gsec-android-(\d{8})-b(\d+)\.aab"},
    # D119: x86_64 APK (emulators, x86 tablets / Chromebooks); D120: test channel = test builds of gSec (same app id)
    "android-x86_64": {"name": "Android x86_64", "ext": "apk", "pattern": r"gsec-android-(\d{8})-b(\d+)-x86_64\.apk"},
    "test-android": {"name": "gSec test (Android)", "ext": "apk", "pattern": r"gsec-test-android-(\d{8})-b(\d+)-arm64\.apk"},
    "test-android-armv7": {"name": "gSec test armv7", "ext": "apk", "pattern": r"gsec-test-android-(\d{8})-b(\d+)-armv7\.apk"},
    "test-android-x86_64": {"name": "gSec test x86_64", "ext": "apk", "pattern": r"gsec-test-android-(\d{8})-b(\d+)-x86_64\.apk"},
    # R-2701-UX: per-user NSIS installer gsec-windows-<date>-b<N>-setup.exe; b38–b42 were per-machine MSIs
    "windows": {"name": "Windows", "ext": "exe", "pattern": r"gsec-windows-(\d{8})-b(\d+)(?:-setup\.exe|\.msi)"},
    "macos": {"name": "macOS", "ext": "dmg", "pattern": r"gsec-macos-(\d{8})-b(\d+)\.dmg"},
}
MAX_SIZE = 1024 * 1024 * 1024


def die(msg, code=1):
    print("ERROR: " + msg, file=sys.stderr)
    sys.exit(code)


def load(path=STATE):
    try:
        with open(path) as f:
            return json.load(f)
    except FileNotFoundError:
        return {}


def state_path(platform):
    return STATE_TEST if platform.startswith("test-") else STATE


def write_atomic(path, data: bytes, mode=0o644):
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".tmp-")
    with os.fdopen(fd, "wb") as f:
        f.write(data)
    os.chmod(tmp, mode)
    os.replace(tmp, path)


def human(n):
    if n >= 1024 * 1024:
        return f"{n / 1024 / 1024:.1f} MB"
    return f"{n / 1024:.0f} KB"


# ------------------------------------------------------------------ stores (D118)
# gSec (geopot.eu): no store links yet (App Store / Google Play are not published) — STORES = False hides the badges,
# the Google Play recommendation and the trademark line.
STORES = os.environ.get("DOWNLOAD_STORES", "0") == "1"
APP_STORE = "https://apps.apple.com/app/id6836805351"
GOOGLE_PLAY = "https://play.google.com/store/apps/details?id=eu.geopot.gsec"
BADGES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "www", "assets", "badges")


def badge(name, mime):
    """Official store badge, unmodified (www/assets/badges/README.md), inlined as data: (CSP of /download allows
    img-src 'self' data:, the badge files live on the web domain)."""
    with open(os.path.join(BADGES, name), "rb") as f:
        return f"data:{mime};base64,{base64.b64encode(f.read()).decode()}"


def store_badge(store):
    if store == "app-store":
        return (f'<a class="store" href="{APP_STORE}" rel="noopener"><img class="as" src="{badge("app-store-en.svg", "image/svg+xml")}" '
                'alt="Download on the App Store" width="144" height="48"></a>')
    return (f'<a class="store" href="{GOOGLE_PLAY}" rel="noopener"><img class="gp" src="{badge("google-play-en.png", "image/png")}" '
            'alt="Get it on Google Play" width="646" height="250"></a>')


GOOGLE_PLAY_NOTE = ('<div class="how"><b>Recommended:</b> install gSec from Google Play — it then updates automatically. '
                    'The APK below is for phones without Google Play.</div>')
TRADEMARKS = ("Apple, the Apple logo and App Store are trademarks of Apple Inc., registered in the U.S. and other "
              "countries. Google Play and the Google Play logo are trademarks of Google LLC.")


# ------------------------------------------------------------------ page
LOGO = ('<svg viewBox="0 0 64 64" width="44" height="44" aria-hidden="true"><rect width="64" height="64" rx="14" fill="#0b0f17"/>'
        '<rect x="12" y="14" width="7" height="36" rx="3.5" fill="#1aa3e0"/><rect x="23" y="20" width="7" height="24" rx="3.5" fill="#e6e8eb"/>'
        '<rect x="34" y="25" width="7" height="14" rx="3.5" fill="#8a919c"/><rect x="45" y="29" width="7" height="6" rx="3" fill="#5b616b"/></svg>')

HOWTO = {
    "android": ("Open the downloaded file. If Android asks, allow your browser to <b>install unknown apps</b> "
                "(Settings → Apps → Special access → Install unknown apps), then tap <b>Install</b>. "
                "New versions install over the old one; your chats stay."),
    # R-2701-UX: per-user installer, no admin rights, no restart of Windows
    "windows": ("Run the installer. It installs gSec for your Windows user only, without administrator rights and "
                "without restarting Windows; a running gSec is closed and started again. If an older gSec (MSI) is "
                "installed, the installer removes it — Windows asks for permission once. Your chats stay. "
                "If Windows SmartScreen shows <i>“Windows protected your PC”</i>, click "
                "<b>More info</b> → <b>Run anyway</b>."),
    "windows-msi": ("Run the installer. If Windows SmartScreen shows <i>“Windows protected your PC”</i>, click "
                    "<b>More info</b> → <b>Run anyway</b>."),
    # signed + notarized build (CI ran `signed macos …` after notarization and stapling were verified)
    "macos": "Open the DMG and drag <b>gSec</b> to Applications, then open it from Applications.",
}

# D83: dialogs a new member can meet when installing the APK from the browser (Chrome / Samsung Internet, Android 14).
# gSec declares no SMS, notification-listener or accessibility access (checked in CI), so Play Protect does not block it.
ANDROID_STEPS = """<div class="warn"><b>Installing on Android – messages you may see</b>
<ol><li><i>“This type of file can harm your device”</i> (browser) → <b>Download anyway</b>.</li>
<li><i>“For your security, your phone is not allowed to install unknown apps from this source”</i> → <b>Settings</b> →
turn on <b>Allow from this source</b> → back.</li>
<li><i>“Scan app with Play Protect?”</i> or <i>“Send app for a security check?”</i> → <b>Scan app</b> / <b>Send</b>,
then <b>Install</b>. Play Protect may not know gSec yet – that is fine.</li>
<li>Samsung: <i>“Blocked by Auto Blocker”</i> → Settings → Security and privacy → turn <b>Auto Blocker</b> off for the
install, then back on.</li>
<li>If you see <i>“App blocked to protect your device”</i>, tap <b>OK</b>, keep Play Protect on and tell the
administrator.</li></ol></div>"""

# D69: until the macOS build is signed with a Developer ID certificate and notarized by Apple, Gatekeeper blocks it
# ("Move to Trash"). Shown only while latest.json has no "signed": true for macOS — the next signed build removes it.
MACOS_UNSIGNED = """<div class="warn"><b>This macOS version is not yet signed or notarized by Apple</b>, so macOS
blocks it the first time you open it (message <i>“gSec” cannot be opened</i> with a <i>Move to Trash</i> button).
The app is fine — you can check it against the SHA-256 above. To open it:
<ol><li>Open the downloaded DMG and drag <b>gSec</b> to the <b>Applications</b> folder.</li>
<li>Open gSec from Applications. When the message appears, click <b>Done</b> (not <i>Move to Trash</i>).</li>
<li>Open <b>System Settings → Privacy &amp; Security</b>, scroll down to <b>Security</b> and next to
<i>“gSec” was blocked…</i> click <b>Open Anyway</b>. Confirm with your password or Touch ID.</li>
<li>Open gSec again and choose <b>Open</b>. From then on it opens normally.</li></ol>
On macOS 14 and older you can instead Control-click gSec → <b>Open</b> → <b>Open</b>; on macOS 15 and newer this no
longer works, use System Settings. After downloading a new version you may need to repeat this. Once the app is
signed, these steps go away.</div>"""

CSS = """
:root{--bg:#f5f7fa;--card:#fff;--fg:#11151c;--mut:#5f6773;--acc:#0f86c6;--accfg:#fff;--bd:#e2e6eb;--code:#eef1f5}
@media (prefers-color-scheme:dark){:root{--bg:#0b0f17;--card:#141a24;--fg:#e8ebef;--mut:#9aa3ae;--acc:#1aa3e0;--accfg:#04121b;--bd:#232b37;--code:#0f141c}}
*{box-sizing:border-box}html{-webkit-text-size-adjust:100%}
body{margin:0;background:var(--bg);color:var(--fg);font:16px/1.55 system-ui,-apple-system,"Segoe UI",Roboto,Inter,sans-serif}
.wrap{max-width:980px;margin:0 auto;padding:28px 16px 48px}
header{display:flex;align-items:center;gap:14px;margin-bottom:8px}header h1{font-size:28px;margin:0;letter-spacing:-.02em}
.lead{color:var(--mut);margin:4px 0 26px}
.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(280px,1fr));gap:16px}
.card{background:var(--card);border:1px solid var(--bd);border-radius:16px;padding:20px;display:flex;flex-direction:column;gap:10px}
.card h2{margin:0;font-size:20px}.meta{color:var(--mut);font-size:14px}
.btn{display:inline-block;text-align:center;background:var(--acc);color:var(--accfg);text-decoration:none;font-weight:600;
padding:12px 16px;border-radius:12px}.btn:hover{filter:brightness(1.07)}
.sha{font:12px ui-monospace,SFMono-Regular,Menlo,monospace;background:var(--code);padding:8px;border-radius:8px;word-break:break-all;color:var(--mut)}
.how{font-size:14px;color:var(--fg)}.soon{color:var(--mut);font-weight:600}
.warn{font-size:14px;background:var(--code);border-left:4px solid #d08a00;padding:10px 12px;border-radius:8px}
.warn ol{margin:6px 0;padding-left:20px}.warn li{margin:3px 0}
ul.more{margin:6px 0;padding-left:18px}ul.more li{margin:4px 0}
footer{margin-top:28px;color:var(--mut);font-size:14px}a{color:var(--acc)}
.store{display:inline-flex;align-self:flex-start;line-height:0;border-radius:9px}.store img{display:block}
.store .as{height:48px;width:auto}
.store .gp{height:71.43px;width:auto;margin:-11.71px}
.tm{font-size:12px;opacity:.85}
.grid.one{grid-template-columns:1fr;margin-top:16px}.card.test{border-style:dashed}
.btn.lab{background:#d08a00;color:#1a1100}
details.older{margin-top:16px}details.older>summary{cursor:pointer;font-weight:600;font-size:18px;padding:6px 0}
.older h3{margin:14px 0 4px;font-size:16px}.older ul{margin:4px 0;padding-left:18px}.older li{margin:8px 0}
"""


def shown_version(e):
    """D122: "26.12.0" is shown as "26.12"; builds uploaded before D122 have no version."""
    v = e.get("version")
    if not v:
        return ""
    return (v[:-2] if v.endswith(".0") else v) + " · "


def file_list(state, build, items):
    """Files of the same build as small links with SHA-256 (D87, D119)."""
    rows = []
    for key, what in items:
        e = state.get(key)
        if not e or e["build"] != build:
            continue
        rows.append(f'<li><a href="files/{html.escape(e["file"])}" download>{what}</a> · {human(e["size"])}'
                    f'<div class="sha" title="SHA-256">{html.escape(e["file"])} · SHA-256: {e["sha256"]}</div></li>')
    return f'<ul class="more">{"".join(rows)}</ul>' if rows else ""


ANDROID_MORE = (("android-armv7", "APK for older 32-bit phones (armv7)"),
                ("android-x86_64", "APK x86_64 (emulators, x86 tablets)"),
                ("android-aab", "App Bundle (AAB)"))
TEST_MORE = (("test-android-armv7", "APK armv7"), ("test-android-x86_64", "APK x86_64"))

TEST_WARN = """<div class="warn"><b>It installs as an update over gSec. Going back to an older release version is only
possible by uninstalling (this deletes the conversations on the phone).</b> The test version is for people who try new
features before release – it is the same gSec app, just an earlier build, and it may contain bugs. For everyday use,
install the release version of gSec.</div>"""


def android_card(e, state):
    d = e["date"]
    return (f'<section class="card" id="android"><h2>Android</h2>' + (store_badge("google-play") + GOOGLE_PLAY_NOTE if STORES else "")
            + f'<div class="meta"><b>Current version</b>: {shown_version(e)}build <b>b{e["build"]}</b> · '
            f'{d[:4]}-{d[4:6]}-{d[6:]} · {human(e["size"])}</div>'
            f'<a class="btn" href="files/{html.escape(e["file"])}" download>Download APK</a>'
            f'<div class="meta">{html.escape(e["file"])} (arm64, most phones)</div>'
            f'<div class="sha" title="SHA-256">SHA-256: {e["sha256"]}</div>'
            f'<div class="how">{HOWTO["android"]}</div>'
            + (f'<div class="how"><b>Other files of b{e["build"]}:</b>'
               f'{file_list(state, e["build"], ANDROID_MORE)}</div>' if file_list(state, e["build"], ANDROID_MORE) else "")
            + ANDROID_STEPS + '</section>')


def test_card(test):
    e = test.get("test-android")
    head = '<section class="card test" id="android-test"><h2>Test version (Android)</h2>'
    if not e:
        return (head + '<p class="soon">No test version yet.</p>'
                + TEST_WARN + '</section>')
    d = e["date"]
    return (head + f'<div class="meta">Test build {shown_version(e)}<b>b{e["build"]}</b> · {d[:4]}-{d[4:6]}-{d[6:]} · {human(e["size"])}</div>'
            + TEST_WARN
            + f'<a class="btn lab" href="files/{html.escape(e["file"])}" download>Download the test version (APK)</a>'
            f'<div class="meta">{html.escape(e["file"])}</div><div class="sha" title="SHA-256">SHA-256: {e["sha256"]}</div>'
            + file_list(test, e["build"], TEST_MORE)
            + (f'<div class="how">{html.escape(e["note"])}</div>' if e.get("note") else "") + '</section>')


# ------------------------------------------------------------------ older versions (R-2701-UX)
OLDER_NOTE = """<div class="warn"><b>Older versions lack later fixes</b> (security fixes included) — install one only if the
current version does not work for you, and tell us. <b>Android:</b> an older version installs only after uninstalling
gSec, which deletes the conversations on the phone — back up your recovery key first (Settings → Encryption).</div>"""
OLDER_PLATFORMS = (("android", "Android", ANDROID_MORE), ("windows", "Windows", ()), ("macos", "macOS", ()))


def older_section(state, history):
    """R-2701-UX: collapsed list of the previous stable versions from history.json (only files that exist)."""
    blocks = []
    for key, name, more in OLDER_PLATFORMS:
        cur = (state.get(key) or {}).get("version")
        rows = []
        for e in history.get(key, []):
            if (cur and e.get("version") == cur) or not os.path.exists(os.path.join(ROOT, e["path"])):
                continue
            d = e["date"]
            extra = []
            for k, what in more:
                x = next((h for h in history.get(k, []) if h["build"] == e["build"]
                          and os.path.exists(os.path.join(ROOT, h["path"]))), None)
                if x:
                    extra.append(f'<li><a href="{html.escape(x["path"])}" download>{what}</a> · {human(x["size"])}'
                                 f'<div class="sha">{html.escape(x["file"])} · SHA-256: {x["sha256"]}</div></li>')
            rows.append(f'<li><a href="{html.escape(e["path"])}" download><b>{html.escape(shown_version(e).rstrip(" ·") or "?")}</b>'
                        f' · build b{e["build"]}</a> · {d[:4]}-{d[4:6]}-{d[6:]} · {human(e["size"])}'
                        f'<div class="sha">{html.escape(e["file"])} · SHA-256: {e["sha256"]}</div>'
                        + (f'<ul>{"".join(extra)}</ul>' if extra else "") + '</li>')
            if len(rows) == HISTORY_KEEP:
                break
        if rows:
            blocks.append(f'<h3>{name}</h3><ul>{"".join(rows)}</ul>')
    if not blocks:
        return ""
    return ('<details class="older card" id="older"><summary>Older versions</summary>'
            + OLDER_NOTE + "".join(blocks) + '</details>')


def render(state, test=None, history=None):
    test = test or {}
    history = load(HISTORY) if history is None else history
    cards = []
    for key in ("android", "windows", "macos"):
        p = PLATFORMS[key]
        e = state.get(key)
        if not e:
            cards.append(f'<section class="card"><h2>{p["name"]}</h2><p class="soon">Not available yet</p></section>')
            continue
        if key == "android":
            cards.append(android_card(e, state))
            continue
        d = e["date"]
        cards.append(
            f'<section class="card" id="{key}"><h2>{p["name"]}</h2>'
            f'<div class="meta">{"Version " + shown_version(e) if e.get("version") else ""}Build <b>b{e["build"]}</b> · {d[:4]}-{d[4:6]}-{d[6:]} · {human(e["size"])}</div>'
            f'<a class="btn" href="files/{html.escape(e["file"])}" download>Download for {p["name"]}</a>'
            f'<div class="meta">{html.escape(e["file"])}</div>'
            f'<div class="sha" title="SHA-256">SHA-256: {e["sha256"]}</div>'
            + (f'<div class="how">{HOWTO[key]}</div>' if key != "windows" else
               f'<div class="how">{HOWTO["windows-msi"]}</div>' if e["file"].endswith(".msi") else
               f'<div class="how">{HOWTO["windows"]}</div>')
            + (MACOS_UNSIGNED if key == "macos" and not e.get("signed") else "")
            + '</section>')
    if STORES:
        cards.insert(0, '<section class="card" id="ios"><h2>iPhone &amp; iPad</h2>' + store_badge("app-store")
                     + '<div class="how">Install gSec from the App Store; it updates automatically.</div></section>')
    else:
        cards.insert(0, '<section class="card" id="ios"><h2>iPhone &amp; iPad</h2><p class="soon">Coming soon</p></section>')
    write_sums(state, test)
    updated = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
    return f"""<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>Download gSec</title>
{'' if os.environ.get("SEO_NOINDEX", "1") == "0" else '<meta name="robots" content="noindex, nofollow">'}
<meta name="description" content="Download the gSec private messenger for iPhone, Android, Windows and macOS.">
<style>{CSS}</style></head><body><div class="wrap">
<header>{LOGO}<h1>Download gSec</h1></header>
<p class="lead">Private, end-to-end encrypted messenger. Pick your platform — always the latest version.
Prefer the browser? <a href="https://{APP_DOMAIN}/">Open gSec on the web</a>.</p>
<div class="grid">{''.join(cards)}</div>
<div class="grid one">{test_card(test)}</div>
{older_section(state, history)}
<p class="lead"><b>Account:</b> in the app choose <b>Create account</b>. Anyone aged 18 or over can create one; you find
people in gSec by their exact account name (e.g. <code>jana</code>).</p>
<p class="lead"><a href="https://{WEB_DOMAIN}/docs/en/">Documentation</a></p>
<footer>Updated {updated} · <a href="latest.json">latest.json</a> · <a href="latest-test.json">latest-test.json</a> ·
<a href="history.json">history.json</a> · <a href="SHA256SUMS">SHA256SUMS</a> ·
<a href="https://{WEB_DOMAIN}/privacy">Privacy Policy</a> · <a href="https://{WEB_DOMAIN}/terms">Terms</a> ·
<a href="https://{WEB_DOMAIN}/delete-account">Delete account</a> · <a href="mailto:info@geopot.eu">info@geopot.eu</a> ·
<a href="https://github.com/georgonr/gsec">Source code (AGPL-3.0)</a>{'<br><span class="tm">' + TRADEMARKS + '</span>' if STORES else ''}</footer>
</div></body></html>"""


def write_sums(state, test):
    """SHA256SUMS of the current files (sha256sum -c format), next to latest.json."""
    lines = sorted(f'{e["sha256"]}  files/{e["file"]}' for st in (state, test or {}) for e in st.values())
    write_atomic(os.path.join(ROOT, "SHA256SUMS"), ("\n".join(lines) + "\n" if lines else "").encode())


def save_and_render(state, test=None, path=STATE):
    """Writes the state file of one channel and re-renders the page from both channels."""
    write_atomic(path, (json.dumps(state, indent=1, sort_keys=True) + "\n").encode())
    stable = state if path == STATE else load(STATE)
    test = state if path == STATE_TEST else (test if test is not None else load(STATE_TEST))
    write_atomic(os.path.join(ROOT, "index.html"), render(stable, test).encode())


def history_files():
    return {e["file"] for lst in load(HISTORY).values() for e in lst}


def archive_old():
    """D119: files that are no longer current go to archive/ (not deleted); keep ARCHIVE_KEEP builds per file kind.
    R-2701-UX: files listed in history.json are never deleted (they are on the page under Older versions)."""
    current = {e["file"] for st in (load(STATE), load(STATE_TEST)) for e in st.values()}
    keep = history_files()
    os.makedirs(ARCHIVE, exist_ok=True)
    for f in os.listdir(FILES):
        if not f.startswith(".") and f not in current:
            os.replace(os.path.join(FILES, f), os.path.join(ARCHIVE, f))
            print(f"archived old {f}")
    groups = {}
    for f in os.listdir(ARCHIVE):
        m = re.fullmatch(r"(gsec-(?:test-)?[a-z]+)-\d{8}-b(\d+)(.*)", f)
        if m:
            groups.setdefault(m.group(1) + m.group(3), []).append((int(m.group(2)), f))
    for items in groups.values():
        for _, f in sorted(items, reverse=True)[ARCHIVE_KEEP:]:
            if f in keep:
                continue
            os.unlink(os.path.join(ARCHIVE, f))
            print(f"removed old {f}")


# ------------------------------------------------------------------ commands
def cmd_put(platform, name, sha, build, date, note_b64="", version=""):
    import base64
    if platform not in PLATFORMS:
        die(f"unknown platform {platform}")
    m = re.fullmatch(PLATFORMS[platform]["pattern"], name)
    if not m:
        die(f"file name {name} does not match {PLATFORMS[platform]['pattern']} ({platform})")
    if m.group(1) != date or m.group(2) != str(int(build)):
        die("build/date do not match the file name")
    if not re.fullmatch(r"[0-9a-f]{64}", sha):
        die("sha256 must be 64 hex chars")
    note = base64.b64decode(note_b64).decode()[:300] if note_b64 and note_b64 != "-" else ""
    # D122: one version for all platforms (VERSION file of the repo); the client checked the artifact against it
    if version and not re.fullmatch(r"\d{2}\.\d{1,2}\.\d+", version):
        die("version must look like 26.12.0")
    path = state_path(platform)
    state = load(path)
    prev = state.get(platform)
    if prev and int(build) < prev["build"]:
        die(f"b{build} is older than the published b{prev['build']}")
    os.makedirs(FILES, exist_ok=True)
    h, size = hashlib.sha256(), 0
    fd, tmp = tempfile.mkstemp(dir=FILES, prefix=".upload-")
    try:
        with os.fdopen(fd, "wb") as f:
            while True:
                chunk = sys.stdin.buffer.read(1 << 20)
                if not chunk:
                    break
                size += len(chunk)
                if size > MAX_SIZE:
                    die("file too large")
                h.update(chunk)
                f.write(chunk)
        if h.hexdigest() != sha:
            die(f"SHA-256 mismatch: received {h.hexdigest()}, expected {sha}")
        os.chmod(tmp, 0o644)
        os.replace(tmp, os.path.join(FILES, name))
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)
    state[platform] = {"file": name, "sha256": sha, "build": int(build), "date": date, "size": size, "note": note,
                       **({"version": version} if version else {}),
                       "uploaded": dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds")}
    # R-2701-UX: the replaced stable build moves into history.json (before archive_old, so it is never pruned)
    if path == STATE and prev and prev["file"] != name and prev["build"] < int(build):
        shift_history(platform, prev, version)
    # D119: other files of an older build of the same channel family (e.g. b58 armv7 after b59 arm64) stay listed
    # only while they belong to the current build — render() shows extra files only for the same build number
    save_and_render(state, path=path)
    archive_old()
    print(f"published {platform} b{build}: https://{APP_DOMAIN}/download/files/{name}")


def history_entry(e, version=None):
    return {"version": version or e.get("version") or "", "build": int(e["build"]), "date": e["date"],
            "file": e["file"], "path": "archive/" + e["file"], "size": int(e["size"]), "sha256": e["sha256"]}


def trim_history(lst, current_version):
    """At most one entry of the current version (the replaced build of the same version, not shown) and
    HISTORY_KEEP older versions, newest first."""
    same = [e for e in lst if current_version and e.get("version") == current_version][:1]
    older = [e for e in lst if not (current_version and e.get("version") == current_version)][:HISTORY_KEEP]
    return sorted(same + older, key=lambda e: e["build"], reverse=True)


def shift_history(platform, prev, current_version):
    """R-2701-UX: the replaced stable build enters history if its version differs from the newest history entry,
    else it replaces that entry (= the last build of each version is kept); 3 older versions per platform."""
    hist = load(HISTORY)
    lst = hist.get(platform, [])
    e = history_entry(prev)
    if lst and lst[0].get("version") == e["version"]:
        lst[0] = e
    else:
        lst.insert(0, e)
    hist[platform] = trim_history(lst, current_version or prev.get("version"))
    write_atomic(HISTORY, (json.dumps(hist, indent=1, sort_keys=True) + "\n").encode())
    print(f"history: {platform} b{e['build']} ({e['version'] or 'no version'}) → older versions")


def cmd_seed_history(*args):
    """R-2701-UX, once: build history.json from the files already on the server (files/ and archive/).

        seed-history [--force] <family>:<build>=<version> ...    e.g. android:59=26.11.2 windows:38=26.11.1

    family = android (covers android, android-armv7, android-x86_64, android-aab), windows, macos. Per stable key, the
    last build of each version older than the current build (and of another version than the current one) is taken,
    newest first, at most 3; SHA-256 and size are computed from the file, files still in files/ move to archive/.
    Builds without a given version are skipped."""
    force = "--force" in args
    versions = {}
    for a in args:
        if a == "--force":
            continue
        m = re.fullmatch(r"(android|windows|macos):(\d+)=(\d{2}\.\d{1,2}\.\d+)", a)
        if not m:
            die(f"bad mapping {a!r}, expected e.g. android:59=26.11.2")
        versions[(m.group(1), int(m.group(2)))] = m.group(3)
    if os.path.exists(HISTORY) and load(HISTORY) and not force:
        die("history.json exists — seed-history is a one-time command (use --force to rebuild it)")
    state = load(STATE)
    os.makedirs(ARCHIVE, exist_ok=True)
    found = {}
    for d in (FILES, ARCHIVE):
        for f in sorted(os.listdir(d)) if os.path.isdir(d) else []:
            for key, p in PLATFORMS.items():
                if key.startswith("test-"):
                    continue
                m = re.fullmatch(p["pattern"], f)
                if m:
                    found.setdefault(key, {})[f] = (d, m.group(1), int(m.group(2)))
    hist = {}
    for key, files in sorted(found.items()):
        family = key.split("-")[0]
        cur = state.get(key) or {}
        per_version = {}
        for f, (d, date, build) in files.items():
            if f == cur.get("file") or build >= cur.get("build", 1 << 30):
                continue
            v = versions.get((family, build))
            if not v:
                print(f"skip {f}: no version given for {family}:{build}")
                continue
            if v == cur.get("version"):
                continue
            if v not in per_version or build > per_version[v][2]:
                per_version[v] = (f, d, build, date)
        entries = []
        for v, (f, d, build, date) in sorted(per_version.items(), key=lambda kv: kv[1][2], reverse=True)[:HISTORY_KEEP]:
            src = os.path.join(d, f)
            if d == FILES:
                os.replace(src, os.path.join(ARCHIVE, f))
                src = os.path.join(ARCHIVE, f)
                print(f"moved {f} to archive/")
            h = hashlib.sha256()
            with open(src, "rb") as fh:
                for chunk in iter(lambda: fh.read(1 << 20), b""):
                    h.update(chunk)
            entries.append({"version": v, "build": build, "date": date, "file": f, "path": "archive/" + f,
                            "size": os.path.getsize(src), "sha256": h.hexdigest()})
            print(f"history {key}: {v} b{build} {f}")
        if entries:
            hist[key] = entries
    write_atomic(HISTORY, (json.dumps(hist, indent=1, sort_keys=True) + "\n").encode())
    save_and_render(state)
    print(f"seeded history.json: {sum(len(v) for v in hist.values())} files")


def cmd_signed(platform, build, sha):
    """D69: CI marks the published macOS build as Developer ID-signed + notarized (after verifying it), which drops
    the "how to open an unsigned app" note from the page. Only the exact published build/SHA-256 can be marked."""
    if platform != "macos":
        die("only macos builds can be marked as signed")
    state = load()
    e = state.get(platform)
    if not e or e["build"] != int(build) or e["sha256"] != sha:
        die(f"published {platform} is not b{build} with sha256 {sha}")
    e["signed"] = True
    save_and_render(state)
    print(f"marked {platform} b{build} as signed + notarized")


def cmd_clear_test():
    """D136: the test channel must never be older than stable. Empties latest-test.json (the page shows "No test
    version yet") and moves the test files to archive/ (kept like any older build)."""
    write_atomic(STATE_TEST, b"{}\n")
    save_and_render(load(STATE), test={})
    archive_old()
    print("test channel cleared")


def main(argv):
    if argv and argv[0] == "ssh":   # forced command of the upload key
        argv = shlex.split(os.environ.get("SSH_ORIGINAL_COMMAND", ""))
    if not argv:
        die("usage: put|signed|clear-test|status|render|seed-history")
    cmd, rest = argv[0], argv[1:]
    if cmd == "put" and len(rest) in (5, 6, 7):
        cmd_put(*rest)
    elif cmd == "signed" and len(rest) == 3:
        cmd_signed(*rest)
    elif cmd == "clear-test" and not rest:
        cmd_clear_test()
    elif cmd == "seed-history" and rest:
        cmd_seed_history(*rest)
    elif cmd == "status":
        print(json.dumps({"stable": load(STATE), "test": load(STATE_TEST), "history": load(HISTORY)}, indent=1,
                         sort_keys=True))
    elif cmd == "render":
        os.makedirs(FILES, exist_ok=True)
        if not os.path.exists(STATE_TEST):     # D119: the test channel exists even while it is empty
            write_atomic(STATE_TEST, b"{}\n")
        if not os.path.exists(HISTORY):        # R-2701-UX: served next to latest.json, empty until seeded
            write_atomic(HISTORY, b"{}\n")
        save_and_render(load())
        print("rendered")
    else:
        die(f"unknown command: {' '.join(argv)[:80]}")


if __name__ == "__main__":
    main(sys.argv[1:])
