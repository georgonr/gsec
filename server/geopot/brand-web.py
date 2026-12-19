#!/usr/bin/env python3
"""gSec: značka v statickom webovom klientovi (server/app = build gsec web, fork Element).

   python3 geopot/brand-web.py <adresár app/>

Prepíše zobrazované texty a domény (rebrand.py) v config.json, index.html, manifest.json, i18n/*.json, statických
HTML stránkach, sw.js a JS bundloch (bez .map). Nápis gsec v logu nahradí wordmark gSec (geopot/brand/). Grafika,
farby a CSS triedy (.gsec-*) ostávajú. Opakované spustenie nič nemení.
"""
import glob, os, shutil, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from rebrand import rebrand

app = sys.argv[1]
pats = ["config.json", "index.html", "manifest.json", "i18n/*.json", "static/*.html", "mobile_guide/index.html",
        "sw.js", "bundles/*/*.js", "version"]
total = 0
for pat in pats:
    for p in glob.glob(os.path.join(app, pat)):
        src = open(p, encoding="utf-8").read()
        out, n = rebrand(src)
        if n:
            open(p, "w", encoding="utf-8").write(out); total += n
            print(f"{n:5d} {os.path.relpath(p, app)}")
wm = os.path.join(os.path.dirname(os.path.abspath(__file__)), "brand", "gsec-wordmark.svg")
for dst in glob.glob(os.path.join(app, "themes/*/img/gsec/gsec-wordmark.svg")):
    shutil.copyfile(wm, dst); print("    1", os.path.relpath(dst, app), "(wordmark gSec)")
print("spolu", total)
