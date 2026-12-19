#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Odchádzajúca pošta (SMTP) pre MAS a Synapse — volá deploy.sh po vyrenderovaní konfigurácie.

Použitie: smtp.py <data/config> <súbor s heslom>
Z prostredia (.env): SMTP_HOST, SMTP_PORT (587), SMTP_USER, SMTP_FROM (default SMTP_USER), SMTP_FROM_NAME (gSec),
SMTP_MODE (starttls | tls), WEB_CLIENT_URL (odkazy v e-mailoch Synapse).

- MAS: blok `email:` (transport blackhole zo šablóny) → transport smtp. Registrácia ani obnova hesla e-mail
  naďalej nevyžadujú (account.* sa nemení); MAS posiela len overovacie kódy pri pridaní e-mailu k účtu.
- Synapse: blok `email:` s rovnakým serverom; enable_notifs: false = bez e-mailových notifikácií (ako doteraz).
Heslo sa nikam nevypisuje; výsledné súbory majú práva 600 a vlastníka podľa kontajnera (MAS 65532, Synapse 991).
"""
import json
import os
import re
import sys

cfg, pwfile = sys.argv[1], sys.argv[2]
env = os.environ
host = env["SMTP_HOST"]
port = int(env.get("SMTP_PORT") or 587)
user = env["SMTP_USER"]
sender = env.get("SMTP_FROM") or user
name = env.get("SMTP_FROM_NAME") or "gSec"
mode = env.get("SMTP_MODE") or ("tls" if port == 465 else "starttls")
password = open(pwfile).read().strip()
if not password:
    sys.exit("smtp.py: prázdne heslo")
q = json.dumps  # JSON reťazec = platný YAML reťazec v úvodzovkách


def write(path, text, uid):
    # na mieste (bind mount, rovnaký inode), potom práva 600 pre používateľa kontajnera
    with open(path, "r+") as f:
        f.seek(0)
        f.write(text)
        f.truncate()
    os.chmod(path, 0o600)
    if os.geteuid() == 0:
        os.chown(path, uid, uid)


# --- MAS
p = os.path.join(cfg, "mas/config.yaml")
t = open(p).read()
block = (
    "# Odchádzajúca pošta (geopot/smtp.py): len overovacie kódy pri pridaní e-mailu k účtu\n"
    "email:\n"
    f"  from: {q(f'{name} <{sender}>')}\n"
    f"  reply_to: {q(f'{name} <{sender}>')}\n"
    "  transport: smtp\n"
    f"  mode: {mode}\n"
    f"  hostname: {q(host)}\n"
    f"  port: {port}\n"
    f"  username: {q(user)}\n"
    f"  password: {q(password)}\n"
)
t, n = re.subn(r"(?m)^(#[^\n]*\n)?email:\n(?:[ \t]+[^\n]*\n|\n(?=[ \t]))*", lambda _m: block, t, count=1)
if n != 1:
    sys.exit("smtp.py: v MAS config.yaml chýba blok email:")
write(p, t, 65532)

# --- Synapse
p = os.path.join(cfg, "synapse/homeserver.yaml")
t = open(p).read()
if re.search(r"(?m)^email:", t):
    sys.exit("smtp.py: homeserver.yaml už obsahuje email:")
web = env.get("WEB_CLIENT_URL") or ""
t = t.rstrip("\n") + "\n\n" + (
    "# Odchádzajúca pošta (geopot/smtp.py). Prihlásenie a e-maily účtov rieši MAS; e-mailové notifikácie sú vypnuté.\n"
    "email:\n"
    f"  smtp_host: {q(host)}\n"
    f"  smtp_port: {port}\n"
    f"  smtp_user: {q(user)}\n"
    f"  smtp_pass: {q(password)}\n"
    f"  force_tls: {'true' if mode == 'tls' else 'false'}\n"
    "  require_transport_security: true\n"
    "  enable_tls: true\n"
    f"  notif_from: {q(f'{name} <{sender}>')}\n"
    f"  app_name: {q(name)}\n"
    "  enable_notifs: false\n"
    + (f"  client_base_url: {q(web)}\n" if web else "")
)
write(p, t, 991)
print(f"SMTP: MAS a Synapse → {host}:{port} ({mode}), odosielateľ {sender}")
