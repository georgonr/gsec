#!/usr/bin/env python3
"""gSec za Caddy: úprava vyrenderovanej konfigurácie nginx (volá ./deploy.sh --behind-caddy po renderi).

   python3 geopot/edge-nginx.py <data/config> <EDGE_PROXY_IP>

Verejné domény: Caddy na hostiteľovi ukončí TLS a pošle HTTP na nginx :80 (publikované ako 10.10.10.104:8080).
 - nginx.conf: bez bloku stream (TURN/TLS na 443 sa nerobí, 443 drží Caddy); skutočná IP klienta z X-Forwarded-For,
   ale len od Caddy (EDGE_PROXY_IP).
 - vhosty: namiesto `listen 127.0.0.1:8443 ssl proxy_protocol` počúvajú na 80 (od Caddy) a na 443 ssl (len v Docker
   sieti: interní klienti cez alias nginx, certifikát internej CA). Blok ACME/presmerovania na :80 odpadá.
 - X-Forwarded-Proto je vždy https (verejne sa ide len cez HTTPS na Caddy).
Opakované spustenie nič nemení (vstupom je vždy čerstvý render).
"""
import os, re, sys

cfg, edge_ip = sys.argv[1], sys.argv[2]


def drop_block(text, start_re):
    m = re.search(start_re, text, re.M)
    if not m:
        return text
    i = m.start(); depth = 0; j = text.index("{", i)
    for k in range(j, len(text)):
        if text[k] == "{": depth += 1
        elif text[k] == "}":
            depth -= 1
            if depth == 0:
                return text[:i] + text[k + 1:].lstrip("\n")
    raise SystemExit("edge-nginx: neuzavretý blok " + start_re)


main = os.path.join(cfg, "nginx-main", "nginx.conf")
t = open(main).read()
t = drop_block(t, r"^stream \{")
old = "    set_real_ip_from 127.0.0.1;\n    real_ip_header proxy_protocol;\n"
if old in t:
    t = t.replace(old, f"    # skutočná IP klienta: X-Forwarded-For len od vstupnej brány Caddy ({edge_ip})\n"
                       f"    set_real_ip_from {edge_ip};\n    real_ip_header X-Forwarded-For;\n    real_ip_recursive on;\n")
elif "real_ip_header X-Forwarded-For" not in t:
    raise SystemExit("edge-nginx: v nginx.conf chýba real_ip blok")
open(main, "w").write(t)

for name in ("gsec.conf", "www.conf"):
    p = os.path.join(cfg, "nginx", name)
    if not os.path.exists(p):
        continue
    t = open(p).read()
    t = re.sub(r"# >>> ACME_HTTP.*?# <<< ACME_HTTP\n", "", t, flags=re.S)
    t = t.replace("listen 127.0.0.1:8443 ssl proxy_protocol default_server;", "listen 443 ssl default_server;")
    t = t.replace("listen 127.0.0.1:8443 ssl proxy_protocol;", "listen 80;\n    listen 443 ssl;")
    t = t.replace("X-Forwarded-Proto $scheme;", "X-Forwarded-Proto https;")
    if re.search(r"^\s*listen[^;#]*(8443|proxy_protocol)", t, re.M):
        raise SystemExit(f"edge-nginx: {name} ešte obsahuje 8443/proxy_protocol")
    open(p, "w").write(t)
print("edge-nginx: OK")
