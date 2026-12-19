#!/usr/bin/env python3
"""gSec (geopot.eu): rebrand of the gsec iOS client — name, bundle ids, domains. Idempotent.

Same rules as gsec/rebrand.py in the Android fork (georgonr/gsec-android, branch gsec): only what the user sees and
where the app connects changes. The brand (icon, colours, accent #38BDF8, graphics, dark theme) stays exactly as gsec.
Protocol identifiers other clients or the LoRa boards parse stay as they are: event types eu.geopot.gsec.*, the
"📡 gsec LoRa" card prefix, the gSecCore- BLE name prefix, internal keys (gsec.voip.token, …) and module names.

  python3 gsec/rebrand.py            # from the repository root
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
CHANGED = []
SKIP_DIRS = {".git", "build", ".build", "DerivedData", "compound-ios"}


def files(*patterns):
    for pat in patterns:
        for f in ROOT.rglob(pat):
            if SKIP_DIRS.intersection(f.relative_to(ROOT).parts):
                continue
            yield f


def save(p, old, new):
    if new != old:
        p.write_text(new, encoding="utf-8")
        CHANGED.append(str(p.relative_to(ROOT)))


def edit(path, pairs):
    p = ROOT / path
    s = old = p.read_text(encoding="utf-8")
    for a, b in pairs:
        s = s.replace(a, b)
    save(p, old, s)


# ---------------------------------------------------------------- identifiers (app.yml drives every target.yml)
edit("app.yml", [
    ("APP_DISPLAY_NAME: gsec", "APP_DISPLAY_NAME: gSec"),
    ("PRODUCTION_APP_NAME: gsec", "PRODUCTION_APP_NAME: gSec"),
    ("APP_GROUP_IDENTIFIER: group.eu.geopot.gsec", "APP_GROUP_IDENTIFIER: group.eu.geopot.gsec"),
    ("BASE_BUNDLE_IDENTIFIER: eu.geopot.gsec", "BASE_BUNDLE_IDENTIFIER: eu.geopot.gsec"),
])

# background task identifiers must start with the bundle id (target.yml and AppSettings must agree)
TASKS = [("eu.geopot.gsec.background.refresh", "eu.geopot.gsec.background.refresh"),
         ("eu.geopot.gsec.background.search-backfill", "eu.geopot.gsec.background.search-backfill")]
# OAuth (MAS) private-use redirect scheme = reversed client_uri host (app.geopot.eu -> eu.geopot.app), as on Android
OAUTH = [("eu.geopot.gsec.app", "eu.geopot.app")]

edit("ElementX/SupportingFiles/target.yml", TASKS + OAUTH + [
    ("- applinks:app.geopot.eu", "- applinks:app.geopot.eu"),
    ("- applinks:geopot.eu", "- applinks:geopot.eu"),
])
edit("ElementX/Sources/Application/Settings/AppSettings.swift", TASKS + OAUTH)

# ---------------------------------------------------------------- domains in Swift (sources and tests, consistently)
DOMAIN_PAIRS = [
    ("mailto:info@geopot.eu", "mailto:info@geopot.eu"),
    ("info@geopot.eu", "info@geopot.eu"),
    ("https://app.geopot.eu/download/", "https://geopot.eu/download/"),
    ("app.geopot.eu/download", "geopot.eu/download"),
    ("chat.geopot.eu", "chat.geopot.eu"),
    ("app.geopot.eu", "app.geopot.eu"),
    ("www.geopot.eu", "www.geopot.eu"),
    ("gsec\\\\.pro", "geopot\\\\.eu"),      # Swift regex literal gsec\\.pro
    ("gsec\\.pro", "geopot\\.eu"),          # Swift Regex /…gsec\.pro…/
    ("geopot.eu", "geopot.eu"),
]
for f in files("*.swift"):
    s = f.read_text(encoding="utf-8")
    if "geopot.eu" in s or "gsec\\.pro" in s:
        n = s
        for a, b in DOMAIN_PAIRS:
            n = n.replace(a, b)
        save(f, s, n)

# ---------------------------------------------------------------- visible strings (en + sk .strings / .stringsdict)
WORD = re.compile(r'(?<![\w./@:-])gsec(?![\w@-]|\.[a-z])')
RES_PAIRS = [("info@geopot.eu", "info@geopot.eu"), ("app.geopot.eu/download", "geopot.eu/download"),
             ("chat.geopot.eu", "chat.geopot.eu"), ("app.geopot.eu", "app.geopot.eu"), ("www.geopot.eu", "www.geopot.eu"),
             ("geopot.eu", "geopot.eu"), ("gSecCore", "gSecCore")]


def visible_text(t):
    if "📡 gsec LoRa" in t:          # protocol card prefix shown as-is (parsed by the boards / other clients)
        return t
    for a, b in RES_PAIRS:
        t = t.replace(a, b)
    return WORD.sub("gSec", t)


STRINGS_VALUE = re.compile(r'^(\s*"(?:[^"\\]|\\.)*"\s*=\s*")((?:[^"\\]|\\.)*)(";)', re.M)
DICT_VALUE = re.compile(r'(<string>)(.*?)(</string>)', re.S)
for f in files("*.strings", "*.stringsdict"):
    if f.parent.name not in ("en.lproj", "Base.lproj"):
        continue
    if any(part.endswith("Tests") or part == "Tests" for part in f.relative_to(ROOT).parts):
        continue
    s = f.read_text(encoding="utf-8")
    if "gsec" not in s:
        continue
    rx = STRINGS_VALUE if f.suffix == ".strings" else DICT_VALUE
    save(f, s, rx.sub(lambda m: m.group(1) + visible_text(m.group(2)) + m.group(3), s))

for c in sorted(set(CHANGED)):
    print("changed", c)
print(f"{len(set(CHANGED))} files", file=sys.stderr)
