#!/usr/bin/env python3
"""gSec (geopot.eu): rebrand of the gsec Android client — name, domains, package. Idempotent.

Changes only what the user sees and where the app connects. The brand (icon, colours, accent #38BDF8, graphics,
dark theme) stays exactly as gsec. Protocol identifiers that other clients or the LoRa boards parse stay as they
are (event types eu.geopot.gsec.*, gSecCore- BLE name prefix, "📡 gsec LoRa" card prefix, internal file names).

  python3 gsec/rebrand.py            # from the repository root
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
CHANGED = []


def edit(path, pairs, regex=False):
    p = ROOT / path
    s = old = p.read_text(encoding="utf-8")
    for a, b in pairs:
        if regex:
            s = re.sub(a, b, s)
        else:
            s = s.replace(a, b)
    if s != old:
        p.write_text(s, encoding="utf-8")
        CHANGED.append(str(path))


# ---------------------------------------------------------------- build-time configuration
edit("plugins/src/main/kotlin/config/BuildTimeConfig.kt", [
    ('GSEC_SERVER_NAME = "geopot.eu"', 'GSEC_SERVER_NAME = "geopot.eu"'),
    ('GSEC_HOMESERVER_URL = "https://chat.geopot.eu"', 'GSEC_HOMESERVER_URL = "https://chat.geopot.eu"'),
    ('APPLICATION_ID = "eu.geopot.gsec"', 'APPLICATION_ID = "eu.geopot.gsec"'),
    ('APPLICATION_NAME = "gsec"', 'APPLICATION_NAME = "gSec"'),
    ('METADATA_HOST_REVERSED: String? = "eu.geopot.gsec.app"', 'METADATA_HOST_REVERSED: String? = "eu.geopot.app"'),
    ('"https://app.geopot.eu', '"https://app.geopot.eu'),
    ('PUSHER_APP_ID_RELEASE: String? = "eu.geopot.gsec"', 'PUSHER_APP_ID_RELEASE: String? = "eu.geopot.gsec"'),
    ('PUSHER_APP_ID_DEBUG: String? = "eu.geopot.gsec.debug"', 'PUSHER_APP_ID_DEBUG: String? = "eu.geopot.gsec.debug"'),
    ('PUSHER_APP_ID_NIGHTLY: String? = "eu.geopot.gsec.nightly"', 'PUSHER_APP_ID_NIGHTLY: String? = "eu.geopot.gsec.nightly"'),
])

# ---------------------------------------------------------------- domains in Kotlin (main + tests, consistently)
DOMAIN_PAIRS = [
    ("mailto:info@geopot.eu", "mailto:info@geopot.eu"),
    ("https://app.geopot.eu/download/", "https://geopot.eu/download/"),
    ("https://app.geopot.eu/download/latest.json", "https://geopot.eu/download/latest.json"),
    ("app.geopot.eu/download", "geopot.eu/download"),
    ("chat.geopot.eu", "chat.geopot.eu"),
    ("app.geopot.eu", "app.geopot.eu"),
    ("www.geopot.eu", "www.geopot.eu"),
    ("gsec\\\\.pro", "geopot\\\\.eu"),      # Kotlin regex literal gsec\\.pro
    ("geopot.eu", "geopot.eu"),
]
for f in ROOT.rglob("*.kt"):
    if ".git" in f.parts or "build" in f.parts:
        continue
    rel = f.relative_to(ROOT)
    if "geopot.eu" in f.read_text(encoding="utf-8"):
        edit(rel, DOMAIN_PAIRS)

edit("libraries/featureflag/api/src/main/kotlin/io/element/android/libraries/featureflag/api/FeatureFlags.kt",
     [('startsWith("eu.geopot.gsec")', 'startsWith("eu.geopot.gsec")')])

# ---------------------------------------------------------------- visible strings in Kotlin
WORD = re.compile(r'(?<![\w./@:-])gsec(?![\w@-]|\.[a-z])')


def visible(path, *needles):
    """Replace the word gsec -> gSec only inside string literals on lines that contain one of the needles."""
    p = ROOT / path
    lines = p.read_text(encoding="utf-8").split("\n")
    out = []
    for line in lines:
        if any(n in line for n in needles):
            line = re.sub(r'"(?:[^"\\]|\\.)*"', lambda m: WORD.sub("gSec", m.group(0)), line)
        out.append(line)
    s = "\n".join(out)
    if s != p.read_text(encoding="utf-8"):
        p.write_text(s, encoding="utf-8")
        CHANGED.append(str(path))


visible("appconfig/src/main/kotlin/io/element/android/appconfig/ApplicationConfig.kt",
        "PRODUCTION_APPLICATION_NAME", "DESKTOP_APPLICATION_NAME")
visible("features/call/impl/src/main/kotlin/io/element/android/features/call/impl/gsec/GsecCallReadiness.kt",
        "Upozornenia na celú obrazovku", "full-screen notifications")
visible("features/call/impl/src/main/kotlin/io/element/android/features/call/impl/gsec/GsecUpdateCheck.kt",
        "Nová verzia gsec", "K dispozícii je gsec", "gsec build $available")
visible("features/lora/impl/src/main/kotlin/io/element/android/features/lora/impl/ui/LoRaScreens.kt",
        'LoRaSection(header = "gsec"')
visible("features/preferences/impl/src/main/kotlin/io/element/android/features/preferences/impl/notifications/NotificationSettingsView.kt",
        "Diagnostika upozornení (gsec)")
visible("features/rageshake/impl/src/main/kotlin/io/element/android/features/rageshake/impl/crash/VectorUncaughtExceptionHandler.kt",
        'val appName = "gsec"')
visible("libraries/matrix/impl/src/main/kotlin/io/element/android/libraries/matrix/impl/auth/RustMatrixAuthenticationService.kt",
        'initialDeviceName = "gsec Android"')
visible("libraries/push/impl/src/main/kotlin/io/element/android/libraries/push/impl/gsec/GsecNotificationDiagnosticsActivity.kt",
        "Nastavenia upozornení gsec", 'appendLine("gsec ', "Testovacia správa gsec", 'setName("gsec test")',
        'setConversationTitle("gsec test")', 'setContentTitle("gsec test")')
visible("libraries/push/impl/src/main/kotlin/io/element/android/libraries/push/impl/gsec/GsecNotificationsCallsActivity.kt",
        "The App info page for gsec", "Zapnite pre gsec", "Test zvonenia gsec", "gsec smie zobrazovať",
        "Telefón gsec neuspí", "pre gsec.", "späť do gsec.", "Come back to gsec.")
visible("libraries/push/impl/src/main/kotlin/io/element/android/libraries/push/impl/gsec/GsecVerificationWake.kt",
        "Otvorte gsec a potvrďte", "Open gsec to confirm")

# ---------------------------------------------------------------- string resources (en + sk; the app ships only these)
RES_PAIRS = [("info@geopot.eu", "info@geopot.eu"), ("app.geopot.eu/download", "geopot.eu/download"),
             ("chat.geopot.eu", "chat.geopot.eu"), ("app.geopot.eu", "app.geopot.eu"), ("www.geopot.eu", "www.geopot.eu"),
             ("geopot.eu", "geopot.eu"), ("gSecCore", "gSecCore")]


def res_text(m):
    t = m.group(2)
    for a, b in RES_PAIRS:
        t = t.replace(a, b)
    t = WORD.sub("gSec", t)
    return m.group(1) + t + m.group(3)


STRING_RE = re.compile(r'(<(?:string|item)\b[^>]*>)(.*?)(</(?:string|item)>)', re.S)
for f in ROOT.rglob("*.xml"):
    if ".git" in f.parts or "build" in f.parts:
        continue
    if f.parent.name not in ("values", "values-sk") or f.name == "firebase.xml":
        continue
    s = f.read_text(encoding="utf-8")
    if not re.search(r"gsec", s):
        continue
    new = STRING_RE.sub(res_text, s)
    if new != s:
        f.write_text(new, encoding="utf-8")
        CHANGED.append(str(f.relative_to(ROOT)))

# ---------------------------------------------------------------- manifest: App Links / web links on geopot.eu
edit("app/src/main/AndroidManifest.xml", [
    ('android:host="app.geopot.eu"', 'android:host="app.geopot.eu"'),
    ('android:host="geopot.eu"', 'android:host="geopot.eu"'),
    ('android:host="www.geopot.eu"', 'android:host="www.geopot.eu"'),
])

# activity / service labels in manifests (shown as screen titles and in system settings)
for f in ROOT.rglob("AndroidManifest.xml"):
    if ".git" in f.parts or "build" in f.parts:
        continue
    t = f.read_text(encoding="utf-8")
    n = re.sub(r'(android:(?:label|description)="[^"@]*?)(?<![\w./-])gsec(?![\w.-])', r"\1gSec", t)
    if n != t:
        f.write_text(n, encoding="utf-8")
        CHANGED.append(str(f.relative_to(ROOT)))

for c in sorted(set(CHANGED)):
    print("changed", c)
print(f"{len(set(CHANGED))} files", file=sys.stderr)
