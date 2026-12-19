#!/usr/bin/env python3
"""gSec (geopot.eu): prepis značky gsec → gSec v textoch, ktoré vidí používateľ.

   python3 server/geopot/rebrand.py [--dry] <súbory…>

Mení len zobrazované texty a domény; technické identifikátory ostávajú (app ID eu.geopot.gsec*, schéma eu.geopot.gsec.app,
cesty /_gsec/…, názvy služieb gsec-wake, gsec-dl, DB roly gsec_*, CSS triedy .gsec-*, hlavičky X-Gsec-*, súbory gsec.conf).
Poradie pravidiel je dôležité (najprv domény a celé frázy, potom samostatné slovo).
"""
import re, sys

RULES = [
    # vlastná téma webu: názov témy sa mení na gSec, preto aj default_theme (inak web spadne na zelenú svetlú)
    (re.compile(r'"custom-gsec"'), '"custom-gSec"'),
    # domény
    (re.compile(r'gsec@gsec\.pro'), 'info@geopot.eu'),
    (re.compile(r'gsec@geopot\.eu'), 'info@geopot.eu'),
    # zdrojový kód: verejný repozitár gSec (snapshot bez histórie)
    (re.compile(r'github\.com/georgonr/gsec-server(?:-(?:web|android|ios))?(?![A-Za-z0-9_.-])'), 'github.com/georgonr/gsec-server'),
    (re.compile(r'\bgCore\b'), 'gSecCore'),
    (re.compile(r'(?<![A-Za-z0-9-])gsec\.pro\b'), 'geopot.eu'),
    # celé frázy
    (re.compile(r'\bgsec secure chat\b', re.I), 'gSec Secure Chat'),
    (re.compile(r'\bby gsec Secure Group\b'), 'by gSec'),
    (re.compile(r'\bgsec Secure Group\b'), 'gSec'),
    (re.compile(r'Powered by GEOPOT'), 'by gSec'),
    (re.compile(r'© (\d{4}) GEOPOT'), r'© \1 gSec'),
    (re.compile(r'\bGeopot OS\b'), 'Geopot OS'),
    (re.compile(r'\bGEOPOT OS\b'), 'GEOPOT OS'),
    (re.compile(r'\bgsec firmware\b'), 'gSecCore firmware'),
    (re.compile(r'\bfirmvérom gsec\b'), 'firmvérom gSecCore'),
    # samostatné slovo gsec / GSEC / Gsec (nie časť identifikátora, cesty, domény ani súboru)
    (re.compile(r'(?<![A-Za-z0-9_./\\$@#:=|-])(?:gsec|GSEC|Gsec)(?![A-Za-z0-9_/=|-])(?!\.[A-Za-z0-9])(?!:[A-Za-z])'), 'gSec'),
]

def rebrand(text):
    n = 0
    for rx, rep in RULES:
        text, k = rx.subn(rep, text); n += k
    return text, n

if __name__ == "__main__":
    dry = "--dry" in sys.argv
    total = 0
    for p in [a for a in sys.argv[1:] if a != "--dry"]:
        src = open(p, encoding="utf-8").read()
        out, n = rebrand(src)
        if n:
            total += n; print(f"{n:5d} {p}")
            if not dry: open(p, "w", encoding="utf-8").write(out)
    print("spolu", total)
