#!/usr/bin/env bash
# GSEC server — nasadenie jedným príkazom (idempotentné: prvé nasadenie aj aktualizácia).
#
#   sudo ./deploy.sh <IP_SERVERA> <EMAIL_PRE_LETS_ENCRYPT|none> [voľby]
#
#   Voľby:
#     --apple-team-id <ID>  Apple Developer Team ID (iOS push cez Sygnal, universal links)
#     --contact/--hosting   už sa nepoužívajú (D87: prevádzkovateľ a kontakt sú v server/www/legal.py); prijmú sa kvôli
#                           starým príkazom a ignorujú sa
#     --staging             certifikát z Let's Encrypt staging (skúška, nie dôveryhodný)
#     --skip-harden         nemeniť systém (SSH, UFW, fail2ban, aktualizácie, cron)
#     --skip-preflight      preskočiť pre-flight kontrolu (neodporúča sa)
#     --no-pull             nesťahovať nové image
#     --local-test          lokálny test (CI/vývoj): bez Let's Encrypt, bez DNS/hardeningu,
#                           self-signed certifikát, compose.test.yml; IP = 127.0.0.1
#     --behind-caddy        gSec na geohube (VM za vstupnou bránou Caddy, compose.geopot.yml): nginx len HTTP na
#                           HTTP_BIND (10.10.10.104:8080), TLS robí Caddy; interná CA pre služby v Docker sieti;
#                           coturn 3478 + LiveKit za NAT (external-ip/node_ip = <IP_SERVERA>); bez Let's Encrypt
#     --prebuilt            image sú už vo Dockeri (prenesené z ubuntu-tt): nič sa nesťahuje ani neprestavuje
#                           (okrem tenkej vrstvy gsec-admin nad gsec-admin:local)
#
# Čo robí (každý krok je bezpečné spustiť znova):
#   0. pre-flight: Docker (doinštaluje na Debian/Ubuntu), DNS všetkých subdomén → IP, voľné porty, miesto
#   1. hardening systému (scripts/harden.sh): SSH len kľúčom, bez root loginu, UFW, fail2ban, auto-updates
#   2. server/.env + secrets/ (náhodné tajomstvá len prvýkrát; existujúce hodnoty nemení)
#   3. vyrenderuje konfigurácie z templates/ do data/config/
#   4. stiahne GSEC web (ak app/ je prázdne)
#   5. docker compose up, databáza pre MAS, čakanie na healthchecky
#   6. certifikát Let's Encrypt pre všetky subdomény
#   7. denné šifrované zálohy (cron) + healthcheck
#
# Push: Android = FCM cez vlastný Sygnal → JSON kľúč service accountu Firebase do secrets/fcm/service-account.json;
#       iOS = APNs → AuthKey_<KEY_ID>.p8 do secrets/apns/ (+ --apple-team-id). Potom deploy.sh znova.
set -euo pipefail
. "$(dirname "$0")/scripts/lib.sh"

usage() { sed -n '2,25p' "$0"; exit "${1:-0}"; }

SERVER_IP=""; LE_EMAIL=""; TEAM_ID=""; CONTACT=""; HOSTING=""
LETSENCRYPT=1; PULL=1; HARDEN=1; PREFLIGHT=1; LOCAL_TEST=0; STAGING=0; EDGE=""; PREBUILT=0
POSITIONAL=()
while [ $# -gt 0 ]; do
  case "$1" in
    --apple-team-id) TEAM_ID="${2:?chýba hodnota pre --apple-team-id}"; shift ;;
    --contact) CONTACT="${2:?chýba hodnota pre --contact}"; shift ;;
    --hosting) HOSTING="${2:?chýba hodnota pre --hosting}"; shift ;;
    --staging) STAGING=1 ;;
    --skip-harden) HARDEN=0 ;;
    --skip-preflight) PREFLIGHT=0 ;;
    --no-pull) PULL=0 ;;
    --local-test) LOCAL_TEST=1; LETSENCRYPT=0; HARDEN=0; PREFLIGHT=0 ;;
    --behind-caddy) EDGE=caddy; LETSENCRYPT=0; HARDEN=0 ;;   # VM za hostiteľom: UFW/SSH/aktualizácie spravuje správca VM, nie harden.sh
    --prebuilt) PREBUILT=1; PULL=0 ;;
    -h|--help) usage 0 ;;
    -*) die "neznámy prepínač: $1 (./deploy.sh --help)" ;;
    *) POSITIONAL+=("$1") ;;
  esac
  shift
done
SERVER_IP="${POSITIONAL[0]:-}"; LE_EMAIL="${POSITIONAL[1]:-}"

if [ "$LOCAL_TEST" = 1 ]; then
  SERVER_IP="${SERVER_IP:-127.0.0.1}"
  export COMPOSE_FILE="compose.yml:compose.test.yml"
else
  [ -n "$SERVER_IP" ] && [ -n "$LE_EMAIL" ] || { warn "chýba IP servera alebo e-mail"; usage 1; }
  [[ "$SERVER_IP" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || die "IP servera musí byť IPv4 adresa (napr. 203.0.113.10)"
  [[ "$LE_EMAIL" == *@*.* ]] || [ "$LE_EMAIL" = none ] || die "neplatný e-mail: $LE_EMAIL (alebo none = Let's Encrypt bez e-mailu)"
fi

# ----------------------------------------------------------------- domény
# Hodnoty z existujúceho .env majú prednosť (server_name sa po prvom spustení NESMIE meniť).
if [ -f .env ]; then for k in SERVER_NAME MATRIX_DOMAIN APP_DOMAIN CALL_DOMAIN AUTH_DOMAIN AUTH_PREFIX TURN_DOMAIN WEB_DOMAIN WWW_DOMAIN; do
  v="$(sed -n "s/^${k}=//p" .env | tail -1)"; [ -n "${!k+x}" ] || { grep -q "^${k}=" .env && printf -v "$k" '%s' "$v"; } || true
done; fi
# D85: Matrix server_name = geopot.eu (ID @meno:geopot.eu), homeserver + MAS na chat.geopot.eu, web na app.geopot.eu,
# hovory + TURN/TLS na call.geopot.eu, úvodná stránka + .well-known na geopot.eu (www. len presmeruje).
SERVER_NAME="${SERVER_NAME:-geopot.eu}"
MATRIX_DOMAIN="${MATRIX_DOMAIN:-chat.${SERVER_NAME}}"
APP_DOMAIN="${APP_DOMAIN:-app.${SERVER_NAME}}"
CALL_DOMAIN="${CALL_DOMAIN:-call.${SERVER_NAME}}"
# úvodná stránka: na server_name, ak sa líši od homeservera (inak vypnutá, ak ju .env nezapne)
if [ -z "${WEB_DOMAIN+x}" ]; then if [ "$SERVER_NAME" != "$MATRIX_DOMAIN" ]; then WEB_DOMAIN="$SERVER_NAME"; else WEB_DOMAIN=""; fi; fi
if [ -z "${WWW_DOMAIN+x}" ]; then if [ -n "$WEB_DOMAIN" ]; then WWW_DOMAIN="www.${WEB_DOMAIN}"; else WWW_DOMAIN=""; fi; fi
# Produkcia má DNS len pre geopot.eu, www, chat, app, call (DECISIONS D42, D85):
#  - MAS beží na ceste https://<MATRIX_DOMAIN>/auth/ (AUTH_PREFIX), nie na vlastnej subdoméne
#  - TURN/TLS zdieľa :443 s <CALL_DOMAIN> — nginx ho rozlíši podľa ALPN (TURN klient neposiela h2/http/1.1)
# Samostatné subdomény sa dajú zapnúť cez .env (AUTH_DOMAIN=auth.… AUTH_PREFIX= TURN_DOMAIN=turn.…).
AUTH_DOMAIN="${AUTH_DOMAIN:-${MATRIX_DOMAIN}}"
if [ -z "${AUTH_PREFIX+x}" ]; then
  if [ "$AUTH_DOMAIN" = "$MATRIX_DOMAIN" ]; then AUTH_PREFIX=/auth; else AUTH_PREFIX=""; fi
fi
TURN_DOMAIN="${TURN_DOMAIN:-${CALL_DOMAIN}}"
all_domains() { printf '%s\n' "$MATRIX_DOMAIN" "$APP_DOMAIN" "$CALL_DOMAIN" "$AUTH_DOMAIN" "$TURN_DOMAIN" "${WEB_DOMAIN:-}" "${WWW_DOMAIN:-}" | awk 'NF && !s[$0]++' | tr '\n' ' '; }
ALL_DOMAINS="$(all_domains)"
ALL_DOMAINS="${ALL_DOMAINS% }"
NGINX_IP=172.30.0.250   # pevná IP mimo dynamicky prideľovaných nízkych adries (kolízia pri prvom štarte)
DOCKER_GW=172.30.0.1   # brána Docker siete "gsec" (coturn v host sieti počúva aj tu pre nginx)

# ----------------------------------------------------------------- 0. pre-flight
if [ "$PREFLIGHT" = 1 ]; then
  log "pre-flight kontrola"
  [ "$(uname -s)" = Linux ] || die "nasadenie je určené pre Linux server (Debian 12/13 alebo Ubuntu 22.04/24.04)"
  [ "$(id -u)" = 0 ] || die "spustite cez sudo (hardening a inštalácia Dockeru potrebujú root)"
  export DEBIAN_FRONTEND=noninteractive
  if ! command -v docker >/dev/null 2>&1 || ! docker compose version >/dev/null 2>&1; then
    [ -f /etc/debian_version ] || die "Docker chýba a automatická inštalácia podporuje len Debian/Ubuntu"
    log "inštalujem Docker Engine + compose plugin (oficiálny repozitár docker.com)"
    apt-get update -qq && apt-get install -y -qq ca-certificates curl >/dev/null
    curl -fsSL https://get.docker.com | sh >/dev/null
    systemctl enable --now docker >/dev/null
  fi
  docker info >/dev/null 2>&1 || die "Docker daemon nebeží"
  for c in openssl curl dig ss rsync; do
    command -v "$c" >/dev/null || apt-get install -y -qq openssl curl dnsutils iproute2 rsync python3 >/dev/null 2>&1 || true
  done

  FAIL=0
  for d in $ALL_DOMAINS; do
    got="$(dig +short A "$d" @1.1.1.1 2>/dev/null | grep -E '^[0-9.]+$' | sort -u | tr '\n' ' ' || true)"
    [ -z "$got" ] && got="$(getent ahostsv4 "$d" 2>/dev/null | awk '{print $1}' | sort -u | tr '\n' ' ' || true)"
    got="$(echo $got)"
    if [ "$got" = "$SERVER_IP" ]; then log "  DNS  $d → $SERVER_IP  OK"
    else warn "  DNS  $d → '${got:-nič}' (očakávané $SERVER_IP)"; FAIL=1; fi
  done
  if ip -4 addr 2>/dev/null | grep -q "inet ${SERVER_IP}/"; then log "  IP   $SERVER_IP je na tomto serveri  OK"
  else warn "  IP   $SERVER_IP nie je na sieťovom rozhraní (NAT v cloude?) — pokračujem, LiveKit ju ohlási ako node_ip"; fi
  # porty: obsadené smú byť len naším stackom (docker-proxy, alebo dockerd pri userland-proxy=false; coturn)
  for p in 80/tcp 443/tcp 7881/tcp 7882/udp 3478/udp; do
    proto="${p#*/}"; port="${p%/*}"; flag=-ltnpH; [ "$proto" = udp ] && flag=-lunpH
    owner="$(ss $flag "sport = :$port" 2>/dev/null | awk '{print $NF}' | head -1)"
    if [ -z "$owner" ] || echo "$owner" | grep -qE 'docker-proxy|dockerd|turnserver'; then log "  port $p voľný/náš  OK"
    else warn "  port $p obsadený: $owner"; FAIL=1; fi
  done
  free_gb=$(df -BG --output=avail . | tail -1 | tr -dc 0-9)
  if [ "$free_gb" -ge 20 ]; then log "  disk ${free_gb} GB voľných  OK"
  else warn "  disk len ${free_gb} GB voľných (minimum 20 GB)"; FAIL=1; fi
  mem_mb=$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo)
  if [ "$mem_mb" -ge 3500 ]; then log "  RAM ${mem_mb} MB  OK"; else warn "  RAM ${mem_mb} MB (odporúčané 4 GB+)"; fi
  [ "$FAIL" = 0 ] || die "pre-flight zlyhal — opravte DNS/porty/miesto podľa server/DEPLOY-CHECKLIST.md a spustite znova"
else
  require_cmd docker openssl sed
  docker compose version >/dev/null 2>&1 || die "potrebný je Docker Compose v2 (docker compose)"
fi

# ----------------------------------------------------------------- 1. hardening
if [ "$HARDEN" = 1 ]; then
  log "hardening systému"
  bash scripts/harden.sh
fi

# ----------------------------------------------------------------- 2. .env + secrets
ENV_KEYS="SERVER_NAME MATRIX_DOMAIN APP_DOMAIN CALL_DOMAIN AUTH_DOMAIN AUTH_PREFIX TURN_DOMAIN WEB_DOMAIN WWW_DOMAIN SERVER_IP LETSENCRYPT_EMAIL LIVEKIT_USE_EXTERNAL_IP LIVEKIT_NODE_IP LIVEKIT_API_KEY LIVEKIT_API_SECRET POSTGRES_PASSWORD SYNAPSE_MACAROON_SECRET_KEY SYNAPSE_FORM_SECRET LK_JWT_AS_TOKEN LK_JWT_HS_TOKEN TURN_SECRET ANDROID_CERT_SHA256 APPLE_TEAM_ID ADMIN_CLIENT_ID"
default_for() {
  case "$1" in
    SERVER_NAME|MATRIX_DOMAIN|APP_DOMAIN|CALL_DOMAIN|AUTH_DOMAIN|AUTH_PREFIX|TURN_DOMAIN|WEB_DOMAIN|WWW_DOMAIN) eval "echo \$$1" ;;
    SERVER_IP|LIVEKIT_NODE_IP) echo "$SERVER_IP" ;;
    LETSENCRYPT_EMAIL) echo "$LE_EMAIL" ;;
    LIVEKIT_USE_EXTERNAL_IP) echo false ;;   # node_ip = IP servera (zadaná pri nasadení)
    LIVEKIT_API_KEY) echo "gsec$(gen_secret 6)" ;;
    POSTGRES_PASSWORD) gen_secret 24 ;;
    # odtlačok release certifikátu z ~/geopot-keys (verejný údaj) — Android App Links
    ANDROID_CERT_SHA256) echo "3A:64:28:CF:51:EE:8F:5E:10:E8:4F:AC:5C:A8:A6:B3:C3:B8:C3:4D:26:74:DB:0F:22:24:D1:D0:09:7D:38:99" ;;
    APPLE_TEAM_ID) echo "$TEAM_ID" ;;
    ADMIN_CLIENT_ID) echo "01KGSECADM1N0000000000000A" ;;   # ULID statického MAS klienta administrácie (D56)
    *) gen_secret 32 ;;
  esac
}
set_env() { # set_env KEY VALUE — prepíše/doplní hodnotu v .env
  if grep -q "^$1=" .env; then
    awk -v k="$1" -v v="$2" 'BEGIN{FS=OFS="="} $1==k{print k"="v; next} {print}' .env > .env.new && mv .env.new .env
  else printf '%s=%s\n' "$1" "$2" >> .env; fi
}
umask 077
mkdir -p data secrets secrets/mas secrets/apns secrets/fcm secrets/admin downloads/files   # downloads/ before compose up (bind mount would be created as root)
[ -f .env ] || { log "vytváram server/.env s novými tajomstvami"; printf '# GSEC server — vygenerované %s. NECOMMITOVAŤ. Zálohovať!\n' "$(date -u +%FT%TZ)" > .env; }
for k in $ENV_KEYS; do grep -q "^${k}=" .env || printf '%s=%s\n' "$k" "$(default_for "$k")" >> .env; done
# hodnoty z príkazového riadka majú prednosť (zmena IP/e-mailu/Team ID pri opakovanom nasadení)
if [ "$LOCAL_TEST" = 0 ]; then set_env SERVER_IP "$SERVER_IP"; set_env LIVEKIT_NODE_IP "$SERVER_IP"; set_env LETSENCRYPT_EMAIL "$LE_EMAIL"; fi
[ -n "$TEAM_ID" ] && set_env APPLE_TEAM_ID "$TEAM_ID"
# skripty (members/backup/healthcheck) musia používať rovnaké compose súbory
if [ "$LOCAL_TEST" = 1 ]; then set_env COMPOSE_FILE "compose.yml:compose.test.yml"
elif [ "$EDGE" = caddy ]; then set_env COMPOSE_FILE "compose.yml:compose.geopot.yml"
else set_env COMPOSE_FILE "compose.yml"; fi
# gSec za Caddy (compose.geopot.yml): kam sa publikuje HTTP a LiveKit, odkiaľ smie prísť X-Forwarded-For, dáta Geopot OS
if [ "$EDGE" = caddy ]; then
  PRIV_IP="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src") print $(i+1)}' | head -1)"
  [ -n "$PRIV_IP" ] || die "--behind-caddy: nezistená vlastná IP (ip route get)"
  set_env EDGE_MODE caddy
  grep -q '^HTTP_BIND=' .env || set_env HTTP_BIND "${PRIV_IP}:8080"
  grep -q '^LIVEKIT_BIND_IP=' .env || set_env LIVEKIT_BIND_IP "$PRIV_IP"
  grep -q '^EDGE_PROXY_IP=' .env || set_env EDGE_PROXY_IP "$(ip -4 route show default | awk '{print $3; exit}')"
  grep -q '^GEOPOT_DIR=' .env || set_env GEOPOT_DIR /opt/app/srv-geopot
fi
chmod 600 .env
load_env
# odvodené hodnoty (po načítaní .env)
MAS_PUBLIC_BASE="https://${AUTH_DOMAIN}${AUTH_PREFIX}/"
TURN_DOMAIN_RE_SED="$(printf "%s" "$TURN_DOMAIN" | sed "s/\\./\\\\\\\\./g")"   # call\\.gsec\\.pro pre sed → call\.gsec\.pro v nginx
ALL_DOMAINS="$(all_domains)"; ALL_DOMAINS="${ALL_DOMAINS% }"

# MAS: šifrovací kľúč, podpisové kľúče (RSA + EC), zdieľané tajomstvo so Synapse
[ -s secrets/mas/encryption ] || openssl rand -hex 32 | tr -d "\n" > secrets/mas/encryption
[ -s secrets/mas/rsa.pem ] || openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out secrets/mas/rsa.pem 2>/dev/null
[ -s secrets/mas/ec.pem ] || openssl ecparam -name prime256v1 -genkey -noout -out secrets/mas/ec.pem 2>/dev/null
# Web Push (D76): VAPID kľúč (P-256) vzniká len tu na serveri; verejná časť ide webu cez /gsec-push.json
mkdir -p secrets/webpush
[ -s secrets/webpush/vapid_private.pem ] || openssl ecparam -name prime256v1 -genkey -noout -out secrets/webpush/vapid_private.pem 2>/dev/null
VAPID_PUBLIC_KEY="$(openssl ec -in secrets/webpush/vapid_private.pem -pubout -outform DER 2>/dev/null | tail -c 65 | base64 | tr '+/' '-_' | tr -d '=\n')"
[ "${#VAPID_PUBLIC_KEY}" = 87 ] || die "secrets/webpush/vapid_private.pem: neplatný VAPID kľúč"
[ -s secrets/mas/mas_shared_secret ] || openssl rand -hex 32 | tr -d "\n" > secrets/mas/mas_shared_secret
# administrácia (D56): tajomstvo MAS klienta + heslo read-only DB roly gsec_admin_ro
[ -s secrets/admin/client_secret ] || openssl rand -hex 32 | tr -d "\n" > secrets/admin/client_secret
[ -s secrets/admin/db_password ] || openssl rand -hex 24 | tr -d "\n" > secrets/admin/db_password
ADMIN_CLIENT_SECRET="$(cat secrets/admin/client_secret)"
# hCaptcha pri registrácii (D88): kľúče z účtu hCaptcha uloží správca do secrets/mas/hcaptcha_site_key a
# secrets/mas/hcaptcha_secret (nie do gitu). Bez nich by bola registrácia otvorená bez ochrany → deploy skončí.
# Lokálny test (--local-test) používa verejné testovacie kľúče hCaptcha (token 10000000-aaaa-bbbb-cccc-000000000001).
if [ -s secrets/mas/hcaptcha_site_key ] && [ -s secrets/mas/hcaptcha_secret ]; then
  HCAPTCHA_SITE_KEY="$(tr -d ' \n' < secrets/mas/hcaptcha_site_key)"; HCAPTCHA_SECRET="$(tr -d ' \n' < secrets/mas/hcaptcha_secret)"
elif [ "$LOCAL_TEST" = 1 ]; then
  HCAPTCHA_SITE_KEY="10000000-ffff-ffff-ffff-000000000001"; HCAPTCHA_SECRET="0x0000000000000000000000000000000000000000"
else
  die "chýbajú kľúče hCaptcha: secrets/mas/hcaptcha_site_key a secrets/mas/hcaptcha_secret (registrácia je otvorená, D88)"
fi
# heslo pre šifrované zálohy (BEZ NEHO SA ZÁLOHA NEDÁ OBNOVIŤ — uložte ho aj mimo servera)
NEW_BACKUP_PASS=0
[ -s secrets/backup.pass ] || { openssl rand -base64 48 | tr -d '\n' > secrets/backup.pass; NEW_BACKUP_PASS=1; }
# MAS beží v kontajneri ako UID 65532 (distroless nonroot)
if [ "$(id -u)" = 0 ]; then chmod 700 secrets/mas; chmod 600 secrets/mas/*; chown -R 65532:65532 secrets/mas
else chmod 755 secrets/mas; chmod 644 secrets/mas/*; fi   # lokálny test (colima/virtiofs)
umask 022

# ----------------------------------------------------------------- 3. render
mkdir -p data/config/coturn data/config/synapse data/config/livekit data/config/nginx data/config/nginx-main \
         data/config/element-call data/config/app-default data/config/mas \
         data/config/sygnal data/config/ntfy data/ntfy data/synapse data/postgres data/certbot/conf data/certbot/www \

chmod 700 data

render() { # render <template> <output>
  sed -e "s|__MATRIX_DOMAIN__|${MATRIX_DOMAIN}|g" -e "s|__APP_DOMAIN__|${APP_DOMAIN}|g" \
      -e "s|__CALL_DOMAIN__|${CALL_DOMAIN}|g" -e "s|__AUTH_DOMAIN__|${AUTH_DOMAIN}|g" \
      -e "s|__SERVER_NAME__|${SERVER_NAME}|g" -e "s|__TURN_DOMAIN__|${TURN_DOMAIN}|g" \
      -e "s|__WWW_DOMAIN__|${WWW_DOMAIN:-}|g" \
      -e "s|__ALL_DOMAINS__|${ALL_DOMAINS}|g" \
      -e "s|__AUTH_PREFIX__|${AUTH_PREFIX}|g" -e "s|__MAS_PUBLIC_BASE__|${MAS_PUBLIC_BASE}|g" \
      -e "s|__TURN_DOMAIN_RE__|${TURN_DOMAIN_RE_SED}|g" \
      -e "s|__NGINX_IP__|${NGINX_IP}|g" -e "s|__SERVER_IP__|${SERVER_IP}|g" \
      -e "s|__DOCKER_GW__|${DOCKER_GW}|g" -e "s|__TURN_SECRET__|${TURN_SECRET}|g" \
      -e "s|__POSTGRES_PASSWORD__|${POSTGRES_PASSWORD}|g" \
      -e "s|__SYNAPSE_MACAROON_SECRET_KEY__|${SYNAPSE_MACAROON_SECRET_KEY}|g" \
      -e "s|__SYNAPSE_FORM_SECRET__|${SYNAPSE_FORM_SECRET}|g" \
      -e "s|__LK_JWT_AS_TOKEN__|${LK_JWT_AS_TOKEN}|g" -e "s|__LK_JWT_HS_TOKEN__|${LK_JWT_HS_TOKEN}|g" \
      -e "s|__LIVEKIT_API_KEY__|${LIVEKIT_API_KEY}|g" -e "s|__LIVEKIT_API_SECRET__|${LIVEKIT_API_SECRET}|g" \
      -e "s|__LIVEKIT_USE_EXTERNAL_IP__|${LIVEKIT_USE_EXTERNAL_IP}|g" \
      -e "s|__LIVEKIT_NODE_IP_LINE__|  node_ip: ${LIVEKIT_NODE_IP}|g" \
      -e "s|__ANDROID_CERT_SHA256__|${ANDROID_CERT_SHA256:-}|g" -e "s|__ANDROID_PACKAGE__|${ANDROID_PACKAGE:-eu.geopot.gsec}|g" -e "s|__APPLE_TEAM_ID__|${APPLE_TEAM_ID:-TEAMID}|g" \
      -e "s|__WEB_DOMAIN__|${WEB_DOMAIN:-}|g" \
      -e "s|__ADMIN_CLIENT_ID__|${ADMIN_CLIENT_ID}|g" -e "s|__ADMIN_CLIENT_SECRET__|${ADMIN_CLIENT_SECRET}|g" \
      -e "s|__HCAPTCHA_SITE_KEY__|${HCAPTCHA_SITE_KEY:-}|g" -e "s|__HCAPTCHA_SECRET__|${HCAPTCHA_SECRET:-}|g" \
      "$1" > "$2.tmp"
  if grep -q '__[A-Z_]*__' "$2.tmp"; then die "nevyplnený placeholder v $2: $(grep -o '__[A-Z_]*__' "$2.tmp" | sort -u | tr '\n' ' ')"; fi
  # zapisovať NA MIESTE (nie mv): jednotlivé súbory sú v kontajneroch bind-mountované a mv by vytvoril nový
  # inode — bežiaci kontajner by naďalej videl starú verziu (napr. nginx.conf)
  if [ -f "$2" ]; then cat "$2.tmp" > "$2"; rm -f "$2.tmp"; else mv "$2.tmp" "$2"; fi
}
cfg_sums() { (cd data/config 2>/dev/null && find . -type f -exec cksum {} + 2>/dev/null | sort -k3) || true; }
CFG_BEFORE="$(cfg_sums)"
log "renderujem konfigurácie do data/config/"
render templates/synapse/homeserver.yaml        data/config/synapse/homeserver.yaml
render templates/synapse/log.config             data/config/synapse/log.config
render templates/synapse/lk-jwt-appservice.yaml data/config/synapse/lk-jwt-appservice.yaml
cat secrets/mas/mas_shared_secret > data/config/synapse/mas_shared_secret
chmod 644 data/config/synapse/mas_shared_secret
render templates/mas/config.yaml                data/config/mas/config.yaml
# MAS na vlastnej subdoméne → bez prefixu (MAS nepovoľuje prázdny prefix)
[ -n "$AUTH_PREFIX" ] || sed -i.bak '/^      prefix: ""/d' data/config/mas/config.yaml && rm -f data/config/mas/config.yaml.bak
if [ "$LOCAL_TEST" = 1 ]; then
  # lokálne prichádzajú všetci testovací klienti z jednej IP → voľnejšie limity MAS (blok zo šablóny nahradiť)
  awk '/^rate_limiting:/{skip=1;next} skip && /^[^ ]/{skip=0} !skip' data/config/mas/config.yaml > data/config/mas/config.yaml.rl
  cat data/config/mas/config.yaml.rl > data/config/mas/config.yaml; rm -f data/config/mas/config.yaml.rl
  cat >> data/config/mas/config.yaml <<'YAML'

# LEN lokálny test (--local-test)
rate_limiting:
  login:
    per_ip: {burst: 1000, per_second: 100}
    per_account: {burst: 1000, per_second: 100}
  registration: {burst: 1000, per_second: 100}
YAML
fi
# odchádzajúca pošta (MAS + Synapse): len ak je v .env SMTP_HOST a heslo v secrets/smtp_password, inak blackhole
if [ -n "${SMTP_HOST:-}" ] && [ -s secrets/smtp_password ]; then
  SMTP_HOST="$SMTP_HOST" SMTP_PORT="${SMTP_PORT:-587}" SMTP_USER="${SMTP_USER:?SMTP_USER v .env}" \
    SMTP_FROM="${SMTP_FROM:-}" SMTP_FROM_NAME="${SMTP_FROM_NAME:-}" SMTP_MODE="${SMTP_MODE:-}" \
    WEB_CLIENT_URL="https://${APP_DOMAIN}" python3 geopot/smtp.py data/config secrets/smtp_password
fi
render templates/livekit/livekit.yaml           data/config/livekit/livekit.yaml
if [ "$EDGE" = caddy ]; then   # TURN/TLS na 443 sa nerobí → klienti dostanú coturn na 3478 (udp aj tcp)
  python3 - data/config/livekit/livekit.yaml "$TURN_DOMAIN" <<'PY'
import re, sys
p, host = sys.argv[1], sys.argv[2]
t = open(p).read()
m = re.search(r"  turn_servers:\n(    - host: .*\n(      .*\n)+)", t)
secret = re.search(r"      secret: (.*)\n", m.group(1)).group(1)
new = "  turn_servers:\n" + "".join(
    f"    - host: {host}\n      port: 3478\n      protocol: {pr}\n      secret: {secret}\n      ttl: 14400\n" for pr in ("udp", "tcp"))
open(p, "w").write(t[:m.start()] + new + t[m.end():])
PY
fi
# coturn: na ktorých IP počúva, z ktorej robí relay a kam smie relay posielať (len na vlastnú SFU)
if [ "$EDGE" = caddy ]; then
  # VM za NAT hostiteľa: TURN 3478 tcp+udp na vlastnej IP (DNAT z verejnej IP), relay na vlastnej IP, klientom sa
  # ohlási verejná IP; relay smie len na vlastnú SFU (verejná IP = hairpin DNAT vo VM, vlastná IP)
  TURN_LISTEN="listening-ip=${PRIV_IP}\nrelay-ip=${PRIV_IP}\nexternal-ip=${SERVER_IP}/${PRIV_IP}"
  TURN_PEERS="allowed-peer-ip=${SERVER_IP}\nallowed-peer-ip=${PRIV_IP}"
elif [ "$LOCAL_TEST" = 1 ]; then
  TURN_LISTEN="listening-ip=${DOCKER_GW}\nlistening-ip=127.0.0.1\nrelay-ip=127.0.0.1"
  TURN_PEERS="allowed-peer-ip=127.0.0.1\nallow-loopback-peers"   # SFU je lokálne na 127.0.0.1
else
  PRIV_IP="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src") print $(i+1)}' | head -1)"
  if [ -z "$PRIV_IP" ] || [ "$PRIV_IP" = "$SERVER_IP" ]; then
    TURN_LISTEN="listening-ip=${DOCKER_GW}\nrelay-ip=${SERVER_IP}"   # len TLS cez nginx (UDP 3478 sa nepublikuje)
    TURN_PEERS="allowed-peer-ip=${SERVER_IP}"
  else   # cloud s 1:1 NAT (verejná IP nie je na rozhraní)
    TURN_LISTEN="listening-ip=${DOCKER_GW}\nrelay-ip=${PRIV_IP}\nexternal-ip=${SERVER_IP}/${PRIV_IP}"
    TURN_PEERS="allowed-peer-ip=${SERVER_IP}\nallowed-peer-ip=${PRIV_IP}"
  fi
fi
mkdir -p data/config/coturn
awk -v L="$TURN_LISTEN" -v P="$TURN_PEERS" '
  /^__TURN_LISTEN_LINES__$/ { gsub(/\\n/, "\n", L); print L; next }
  /^__TURN_ALLOWED_PEER_LINES__$/ { gsub(/\\n/, "\n", P); print P; next }
  { print }' templates/coturn/turnserver.conf > data/config/coturn/turnserver.tpl
render data/config/coturn/turnserver.tpl data/config/coturn/turnserver.conf
# gSec: relay rozsah max. 100 UDP portov (DNAT na hostiteľovi geohub)
[ "$EDGE" = caddy ] && sed -i -e 's/^min-port=.*/min-port=49160/' -e 's/^max-port=.*/max-port=49259/' data/config/coturn/turnserver.conf
rm -f data/config/coturn/turnserver.tpl
chmod 644 data/config/coturn/turnserver.conf
# Geopot OS (D166): statický server pre /srv/geopot (bez placeholderov)
GEOPOT_DIR="${GEOPOT_DIR:-/srv/geopot}"
mkdir -p data/config/geopot "$GEOPOT_DIR/ota" "$GEOPOT_DIR/factory" 2>/dev/null || mkdir -p data/config/geopot
cat templates/geopot/default.conf > data/config/geopot/default.conf
render templates/nginx/nginx.conf               data/config/nginx-main/nginx.conf
render templates/nginx/gsec.conf                data/config/nginx/gsec.conf
# MAS: buď cesta na MATRIX_DOMAIN (MAS_PATH), alebo samostatný vhost (AUTH_VHOST) — nikdy oboje
if [ -n "$AUTH_PREFIX" ] && [ "$AUTH_DOMAIN" = "$MATRIX_DOMAIN" ]; then
  sed -i.bak '/# >>> AUTH_VHOST/,/# <<< AUTH_VHOST/d' data/config/nginx/gsec.conf
else
  sed -i.bak '/# >>> MAS_PATH/,/# <<< MAS_PATH/d' data/config/nginx/gsec.conf
fi
rm -f data/config/nginx/gsec.conf.bak
render templates/element-call/config.json       data/config/element-call/config.json
render templates/app/config.json                data/config/app-default/config.json
render templates/app/index.html                 data/config/app-default/index.html
# Podmienky/Súkromie/Zmazanie účtu sú od D87 na úvodnej stránke (WEB_DOMAIN: /terms, /privacy, /delete-account,
# server/www/legal.py — prevádzkovateľ a kontakt sú tam). Staré adresy na APP_DOMAIN presmeruje nginx (gsec.conf).
rm -rf data/config/app-default/legal
mkdir -p data/config/app-default/.well-known
render templates/app/well-known/assetlinks.json data/config/app-default/.well-known/assetlinks.json
render templates/app/well-known/apple-app-site-association data/config/app-default/.well-known/apple-app-site-association
# úvodná stránka WEB_DOMAIN (D82, D85): statické súbory z www/ do už pripojeného /srv/app-default/www
# (na APP_DOMAIN nie je dosiahnuteľná — tam sa z app-default servíruje len config.json, .well-known a legal).
# Je v spoločnom certifikáte "gsec"; vhost nesie aj .well-known/matrix pre server_name.
if [ -n "${WEB_DOMAIN:-}" ]; then
  SITE="https://${WEB_DOMAIN}" DOWNLOAD="https://${APP_DOMAIN}/download/" LOGIN="https://${APP_DOMAIN}/" python3 www/build.py >/dev/null
  rsync -a --delete --chmod=D755,F644 --exclude build.py --exclude legal.py --exclude __pycache__ www/ data/config/app-default/www/
  render templates/nginx/www.conf data/config/nginx/www.conf
else
  rm -rf data/config/app-default/www data/config/nginx/www.conf
fi
# gSec za Caddy: vhosty na HTTP :80 (+ interné 443), bez stream/TURN-TLS, X-Forwarded-For len od Caddy
[ "$EDGE" = caddy ] && python3 geopot/edge-nginx.py data/config "${EDGE_PROXY_IP:?}" >/dev/null
# SEO_NOINDEX (predvolene 1): vyhľadávače nič neindexujú — X-Robots-Tag "noindex, nofollow, noarchive" a robots.txt
# „Disallow: /“ na všetkých vhostoch. Pred ostrým spustením webu: SEO_NOINDEX=0 v .env (docs/geopot/NASADENIE.md).
if [ "${SEO_NOINDEX:-1}" = 1 ]; then
  python3 geopot/seo-noindex.py data/config >/dev/null || die "seo-noindex zlyhal"
  log "SEO_NOINDEX=1: weby sa neindexujú (robots.txt Disallow: /, X-Robots-Tag)"
fi

# gsec push (A-PUSH, D156): ntfy pre Android bez Google služieb (statická konfigurácia, bez tajomstiev)
install -m 644 templates/ntfy/server.yml data/config/ntfy/server.yml

# Sygnal (vlastná push brána): Android cez FCM HTTP v1, iOS cez APNs — každé len ak je nahraný kľúč
APNS_KEY="$(ls secrets/apns/AuthKey_*.p8 2>/dev/null | head -1 || true)"
FCM_KEY="secrets/fcm/service-account.json"
PROFILES=""; SYG_APPS=""
if [ -s "$FCM_KEY" ]; then
  FCM_PROJECT="$(sed -n 's/.*"project_id": *"\([^"]*\)".*/\1/p' "$FCM_KEY" | head -1)"
  [ -n "$FCM_PROJECT" ] || die "$FCM_KEY: chýba project_id (je to JSON kľúč service accountu Firebase?)"
  # app_id = pusher app_id Android appky (BuildTimeConfig.PUSHER_APP_ID_RELEASE)
  for app_id in ${ANDROID_PUSH_APP_IDS:-eu.geopot.gsec}; do
    SYG_APPS+="$(printf '  %s:\n    type: gcm\n    api_version: v1\n    project_id: %s\n    service_account_file: /fcm/service-account.json\n ' "$app_id" "$FCM_PROJECT")"$'\n'
  done
  log "Android push: Sygnal → FCM HTTP v1 (Firebase projekt $FCM_PROJECT)"
else
  log "Android push: vypnutý (JSON kľúč service accountu Firebase do $FCM_KEY a spustite znova)"
fi
if [ -n "$APNS_KEY" ] && [ -n "${APPLE_TEAM_ID:-}" ]; then
  KEY_ID="$(basename "$APNS_KEY" .p8)"; KEY_ID="${KEY_ID#AuthKey_}"
  # app_id podľa iOS appky: eu.geopot.gsec.ios.prod (Release, APNs production), .dev (Debug, sandbox)
  for app_id in ${IOS_PUSH_APP_IDS:-eu.geopot.gsec.ios.prod eu.geopot.gsec.ios.dev}; do
    platform=production; case "$app_id" in *.dev) platform=sandbox ;; esac
    SYG_APPS+="$(printf '  %s:\n    type: apns\n    keyfile: /apns/%s\n    key_id: %s\n    team_id: %s\n    topic: eu.geopot.gsec\n    platform: %s\n ' \
      "$app_id" "$(basename "$APNS_KEY")" "$KEY_ID" "$APPLE_TEAM_ID" "$platform")"$'\n'
  done
  # hovory (R-2701-IOS2, D151): PushKit VoIP — topic <bundle>.voip, push type voip, len production
  SYG_APPS+="$(printf '  %s:\n    type: apns\n    keyfile: /apns/%s\n    key_id: %s\n    team_id: %s\n    topic: eu.geopot.gsec.voip\n    push_type: voip\n    platform: production\n ' \
    "eu.geopot.gsec.voip" "$(basename "$APNS_KEY")" "$KEY_ID" "$APPLE_TEAM_ID")"$'\n'
  log "iOS push: Sygnal → APNs (kľúč $KEY_ID, tím $APPLE_TEAM_ID; hovory eu.geopot.gsec.voip)"
else
  [ -n "$APNS_KEY" ] && warn "APNs kľúč je nahraný, ale chýba --apple-team-id → iOS push vypnutý"
  log "iOS push: vypnutý (secrets/apns/AuthKey_<KEY_ID>.p8 + --apple-team-id)"
fi
# Web Push (D76): gsec web v prehliadači (Chrome/Edge/Firefox/Safari) cez Sygnal webpush + VAPID kľúč zo
# secrets/webpush. allowed_endpoints: Sygnal posiela len známym push službám prehliadačov (nie na ľubovoľné URL).
WEB_PUSH_APP_ID="${WEB_PUSH_APP_ID:-eu.geopot.gsec.web}"
SYG_APPS+="$(printf '  %s:\n    type: webpush\n    vapid_private_key: /webpush/vapid_private.pem\n    vapid_contact_email: %s\n    ttl: 3600\n    allowed_endpoints:\n      - "fcm.googleapis.com"\n      - "*.push.services.mozilla.com"\n      - "*.notify.windows.com"\n      - "web.push.apple.com"\n ' \
  "$WEB_PUSH_APP_ID" "$( [ "${LETSENCRYPT_EMAIL:-none}" = none ] && echo "admin@${SERVER_NAME}" || echo "$LETSENCRYPT_EMAIL")")"$'\n'
printf '{\n    "app_id": "%s",\n    "vapid_public_key": "%s",\n    "gateway_url": "https://%s/_matrix/push/v1/notify"\n}\n' \
  "$WEB_PUSH_APP_ID" "$VAPID_PUBLIC_KEY" "$MATRIX_DOMAIN" > data/config/app-default/gsec-push.json.tmp
if [ -f data/config/app-default/gsec-push.json ]; then cat data/config/app-default/gsec-push.json.tmp > data/config/app-default/gsec-push.json; rm -f data/config/app-default/gsec-push.json.tmp
else mv data/config/app-default/gsec-push.json.tmp data/config/app-default/gsec-push.json; fi
chmod 644 data/config/app-default/gsec-push.json
log "Web push: Sygnal webpush ($WEB_PUSH_APP_ID), verejný VAPID kľúč na https://$APP_DOMAIN/gsec-push.json"
if [ -n "$SYG_APPS" ]; then
  { sed '/__SYGNAL_APPS__/,$d' templates/sygnal/sygnal.yaml; printf '%s' "$SYG_APPS" | sed 's/^ $//'; } > data/config/sygnal/sygnal.tmp
  install -m 644 data/config/sygnal/sygnal.tmp data/config/sygnal/sygnal.yaml; rm -f data/config/sygnal/sygnal.tmp
  # Sygnal beží v kontajneri ako root → na serveri ostávajú kľúče 600 root; len lokálny test (Mac) potrebuje 644
  if [ "$(id -u)" = 0 ]; then
    [ -s "$FCM_KEY" ] && { chown root:root "$FCM_KEY"; chmod 600 "$FCM_KEY"; }
    [ -n "$APNS_KEY" ] && { chown root:root "$APNS_KEY"; chmod 600 "$APNS_KEY"; }
    chown -R root:root secrets/webpush; chmod 700 secrets/webpush; chmod 600 secrets/webpush/vapid_private.pem
  else
    [ -s "$FCM_KEY" ] && chmod 644 "$FCM_KEY"
    [ -n "$APNS_KEY" ] && chmod 644 "$APNS_KEY"
    chmod 755 secrets/webpush; chmod 644 secrets/webpush/vapid_private.pem
  fi
  PROFILES="sygnal"
fi
export COMPOSE_PROFILES="$PROFILES"
# zapamätať profily pre ostatné skripty (members.sh, backup.sh, healthcheck.sh)
set_env COMPOSE_PROFILES "$PROFILES"

# ----------------------------------------------------------------- 4. GSEC web
if [ ! -f app/index.html ] || grep -q 'gsec-placeholder' app/index.html 2>/dev/null; then
  if bash scripts/fetch-web.sh >/dev/null 2>&1; then log "GSEC web stiahnutý do app/"
  else warn "GSEC web sa nepodarilo stiahnuť — dávam dočasnú stránku (neskôr: scripts/fetch-web.sh)"
       cp data/config/app-default/index.html app/index.html; fi
fi

# ----------------------------------------------------------------- 5. certifikát (dočasný) + štart
CERT_DIR=data/certbot/conf/live/gsec
SAN="$(for d in $ALL_DOMAINS; do printf 'DNS:%s,' "$d"; done)"; SAN="${SAN%,}"
make_selfsigned() {
  mkdir -p "$CERT_DIR"
  openssl req -x509 -nodes -newkey rsa:2048 -days 30 -keyout "$CERT_DIR/privkey.pem" -out "$CERT_DIR/fullchain.pem" \
    -subj "/CN=${MATRIX_DOMAIN}" -addext "subjectAltName=${SAN}" 2>/dev/null
  chmod 644 "$CERT_DIR/fullchain.pem"
  touch "$CERT_DIR/.gsec-dummy"
}
# dočasný certifikát aj keď sa zmenili domény (certifikát nepokrýva všetky z ALL_DOMAINS) → potom nový LE (krok 6)
cert_covers_all() { local t; t="$(openssl x509 -in "$CERT_DIR/fullchain.pem" -noout -ext subjectAltName 2>/dev/null)" || return 1
  for d in $ALL_DOMAINS; do printf '%s' "$t" | grep -q "DNS:${d}\(,\|\$\)" || return 1; done; }
# gSec za Caddy: verejné certifikáty má Caddy; nginx:443/8448 v Docker sieti používa certifikát internej CA, ktorej
# dôverujú Synapse a lk-jwt-service (SSL_CERT_FILE = systémové CA + interná CA, compose.geopot.yml)
if [ "$EDGE" = caddy ]; then
  CA_DIR=secrets/internal-ca; mkdir -p "$CA_DIR" "$CERT_DIR" data/config/internal-ca; chmod 700 "$CA_DIR"
  if [ ! -s "$CA_DIR/ca.key" ]; then
    openssl ecparam -name prime256v1 -genkey -noout -out "$CA_DIR/ca.key" 2>/dev/null
    openssl req -x509 -new -key "$CA_DIR/ca.key" -sha256 -days 3650 -subj "/CN=gSec internal CA" \
      -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign" -out "$CA_DIR/ca.pem" 2>/dev/null
    chmod 600 "$CA_DIR/ca.key"
  fi
  if ! cert_covers_all 2>/dev/null || ! openssl verify -CAfile "$CA_DIR/ca.pem" "$CERT_DIR/fullchain.pem" >/dev/null 2>&1; then
    log "interná CA: certifikát nginx pre $ALL_DOMAINS"
    openssl ecparam -name prime256v1 -genkey -noout -out "$CERT_DIR/privkey.pem" 2>/dev/null
    openssl req -new -key "$CERT_DIR/privkey.pem" -subj "/CN=${MATRIX_DOMAIN}" -out "$CA_DIR/leaf.csr" 2>/dev/null
    printf 'subjectAltName=%s\nbasicConstraints=CA:FALSE\nkeyUsage=digitalSignature\nextendedKeyUsage=serverAuth\n' "$SAN" > "$CA_DIR/leaf.ext"
    openssl x509 -req -in "$CA_DIR/leaf.csr" -CA "$CA_DIR/ca.pem" -CAkey "$CA_DIR/ca.key" -CAcreateserial -days 3650 \
      -sha256 -extfile "$CA_DIR/leaf.ext" -out "$CERT_DIR/fullchain.pem" 2>/dev/null
    rm -f "$CA_DIR/leaf.csr" "$CERT_DIR/.gsec-dummy"; chmod 600 "$CERT_DIR/privkey.pem"; chmod 644 "$CERT_DIR/fullchain.pem"
  fi
  cat /etc/ssl/certs/ca-certificates.crt "$CA_DIR/ca.pem" > data/config/internal-ca/bundle.pem
  chmod 644 data/config/internal-ca/bundle.pem
fi
if [ -f "$CERT_DIR/fullchain.pem" ] && [ ! -f "$CERT_DIR/.gsec-dummy" ] && ! cert_covers_all; then
  log "certifikát nepokrýva všetky domény ($ALL_DOMAINS) → nový"
  rm -f "$CERT_DIR/fullchain.pem"
fi
if [ ! -f "$CERT_DIR/fullchain.pem" ] || { [ -f "$CERT_DIR/.gsec-dummy" ] && ! cert_covers_all; }; then
  log "vytváram dočasný self-signed certifikát pre: $ALL_DOMAINS"
  make_selfsigned
fi

if [ "$PULL" = 1 ]; then log "sťahujem image"; compose pull --ignore-buildable --quiet 2>/dev/null || compose pull --ignore-buildable; fi   # gsec-admin sa zostavuje lokálne

log "štartujem PostgreSQL"
compose run --rm --no-deps -T --entrypoint sh postgres -c \
  '[ "$(stat -c %U /var/lib/postgresql)" = postgres ] || chown -R postgres:postgres /var/lib/postgresql' >/dev/null
compose up -d postgres
wait_healthy postgres 120 || die "PostgreSQL nenaštartoval"
# databáza pre MAS (idempotentne)
if ! compose exec -T postgres psql -U synapse -d synapse -tAc "SELECT 1 FROM pg_database WHERE datname='mas'" | grep -q 1; then
  log "vytváram databázu mas"
  compose exec -T postgres psql -U synapse -d synapse -qc "CREATE DATABASE mas ENCODING 'UTF8' LC_COLLATE 'C' LC_CTYPE 'C' TEMPLATE template0" >/dev/null
fi
compose run --rm --no-deps -T --entrypoint sh synapse -c '[ "$(stat -c %u /data)" = 991 ] || chown -R 991:991 /data' >/dev/null

# MAS: text povinného políčka pri registrácii „mám aspoň 18 rokov a súhlasím s Podmienkami“ (D88) a značka gsec
# (titulok, tmavá téma, favicon, logo — D89): assets, šablóny a preklady z práve stiahnutého image upraví
# scripts/mas-assets.py → data/config/mas-ui (read-only mount)
# upstream image (mas/Dockerfile builds FROM it; templates/translations/assets come from it unchanged)
MAS_IMAGE="ghcr.io/element-hq/matrix-authentication-service:$(sed -n 's/^ARG MAS_VERSION=//p' mas/Dockerfile)"
docker image inspect "$MAS_IMAGE" >/dev/null 2>&1 || docker pull -q "$MAS_IMAGE" >/dev/null
MAS_TMP="$(mktemp -d)"
if docker create --name gsec-mas-assets "$MAS_IMAGE" >/dev/null 2>&1 \
   && docker cp gsec-mas-assets:/usr/local/share/mas-cli/assets "$MAS_TMP/assets" >/dev/null \
   && docker cp gsec-mas-assets:/usr/local/share/mas-cli/manifest.json "$MAS_TMP/manifest.json" >/dev/null \
   && docker cp gsec-mas-assets:/usr/local/share/mas-cli/templates "$MAS_TMP/templates" >/dev/null \
   && docker cp gsec-mas-assets:/usr/local/share/mas-cli/translations "$MAS_TMP/translations" >/dev/null \
   && python3 scripts/mas-assets.py "$MAS_TMP" data/config/mas-ui >/dev/null; then :
else die "MAS: úprava textov a značky zlyhala (scripts/mas-assets.py, image $MAS_IMAGE)"; fi
docker rm -f gsec-mas-assets >/dev/null 2>&1 || true; rm -rf "$MAS_TMP"

admin_secrets
geopot_guard_secrets   # Geopot Guard (D171): kópie tajomstiev pre UID 10002, token pre admin
log "zostavujem gsec-admin"
compose build -q admin
# D91: MAS s opraveným mas-cli (CAPTCHA hostname) — binárka z GitHub release, SHA-256 pripnutý v gite
if [ "$PREBUILT" = 1 ]; then
  docker image inspect gsec-mas:1.29.0-gsec2 >/dev/null 2>&1 || die "--prebuilt: chýba image gsec-mas:1.29.0-gsec2"
else
  bash scripts/fetch-mas.sh >/dev/null || die "MAS: patched mas-cli sa nepodarilo stiahnuť/overiť (scripts/fetch-mas.sh)"
  compose build -q mas
fi

log "štartujem celý stack"
if [ "$PREBUILT" = 1 ]; then compose up -d --no-build --remove-orphans; else compose up -d --build --remove-orphans; fi
# služby, ktorých konfigurácia sa pri tomto behu zmenila, reštartovať (compose up -d zmenu obsahu nevidí)
if [ -n "$CFG_BEFORE" ]; then
  CHANGED="$(diff <(printf '%s\n' "$CFG_BEFORE") <(cfg_sums) | awk '/^[<>]/{print $4}' | cut -d/ -f2 | sort -u || true)"
  RESTART=""
  for d in $CHANGED; do
    case "$d" in
      nginx|nginx-main|app-default) RESTART+=" nginx" ;;
      synapse) RESTART+=" synapse lk-jwt-service" ;;
      mas-ui) RESTART+=" mas" ;;
      livekit|mas|coturn|element-call|sygnal|ntfy) RESTART+=" $d" ;;
      geopot) RESTART+=" geopot" ;;
    esac
  done
  RESTART="$(printf '%s\n' $RESTART | sort -u | tr '\n' ' ')"
  if [ -n "${RESTART// }" ]; then
    log "zmenená konfigurácia → reštartujem:$RESTART"
    for svc in $RESTART; do
      compose ps --status running --services 2>/dev/null | grep -qx "$svc" || continue
      # nginx: overiť a graceful reload (bežiace spojenia vrátane TURN/TLS a hovorov sa neprerušia); reštart len keď test zlyhá
      if [ "$svc" = nginx ] && compose exec -T nginx nginx -t >/dev/null 2>&1; then compose exec -T nginx nginx -s reload >/dev/null; continue; fi
      compose restart "$svc" >/dev/null
    done
  fi
fi
wait_healthy synapse 300 || { compose logs --tail=80 synapse mas; die "Synapse nenaštartoval"; }
wait_healthy nginx 90 || { compose logs --tail=80 nginx; die "nginx nenaštartoval"; }
# stránka na stiahnutie appiek https://<APP_DOMAIN>/download (D59): používateľ gsec-dl smie cez SSH len
# scripts/downloads.py (forced command) — CI a build skripty nahrávajú nové verzie, staré sa mažú
if [ "$(id -u)" = 0 ] && [ "$LOCAL_TEST" = 0 ]; then
  id gsec-dl >/dev/null 2>&1 || useradd --system --home-dir /var/lib/gsec-dl --create-home --shell /bin/sh gsec-dl
  install -d -o gsec-dl -g gsec-dl -m 755 downloads downloads/files
  if [ -s secrets/download_upload.pub ]; then
    install -d -o gsec-dl -g gsec-dl -m 700 /var/lib/gsec-dl/.ssh
    printf 'command="env APP_DOMAIN=%s GSEC_DOWNLOADS=%s /usr/bin/python3 %s ssh",no-pty,no-port-forwarding,no-agent-forwarding,no-X11-forwarding,no-user-rc %s\n' \
      "$APP_DOMAIN" "$PWD/downloads" "$PWD/scripts/downloads.py" "$(cat secrets/download_upload.pub)" > /var/lib/gsec-dl/.ssh/authorized_keys
    chown gsec-dl:gsec-dl /var/lib/gsec-dl/.ssh/authorized_keys; chmod 600 /var/lib/gsec-dl/.ssh/authorized_keys
    HC=/etc/ssh/sshd_config.d/00-hardening.conf
    if [ -f "$HC" ] && grep -q '^AllowUsers' "$HC" && ! grep -q '^AllowUsers.*gsec-dl' "$HC"; then
      cp "$HC" "$HC.bak"; sed -i 's/^AllowUsers .*/& gsec-dl/' "$HC"
      if sshd -t; then systemctl reload ssh 2>/dev/null || systemctl reload sshd; else cp "$HC.bak" "$HC"; warn "sshd -t zlyhal, AllowUsers vrátené"; fi
    fi
  else
    warn "secrets/download_upload.pub chýba → nahrávanie na stránku /download vypnuté"
  fi
  sudo -u gsec-dl env APP_DOMAIN="$APP_DOMAIN" GSEC_DOWNLOADS="$PWD/downloads" python3 scripts/downloads.py render >/dev/null
else
  # (lokálny test / bez roota) nginx v kontajneri musí stránku čítať — umask 077 z vrchu skriptu by ju skryl
  mkdir -p downloads/files; chmod 755 downloads downloads/files
  (umask 022; GSEC_DOWNLOADS="$PWD/downloads" APP_DOMAIN="$APP_DOMAIN" WEB_DOMAIN="${WEB_DOMAIN:-$SERVER_NAME}" python3 scripts/downloads.py render >/dev/null) || true
  chmod -R a+rX downloads
fi
# administrácia: rola gsec_admin_ro (nahlásenia v DB synapse) + Synapse admin token. Pozvánky zrušené (D88) →
# prístup k tabuľkám registrácií MAS sa odoberá. Zoznam členov a počty (D113): len stĺpce účtov a časy relácií
# (žiadne heslá, tokeny, e-maily, IP ani user agent).
compose exec -T postgres psql -U synapse -d mas -v ON_ERROR_STOP=1 -q >/dev/null <<SQL || warn "DB rola gsec_admin_ro: zlyhalo"
DO \$\$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'gsec_admin_ro') THEN CREATE ROLE gsec_admin_ro LOGIN; END IF;
END \$\$;
ALTER ROLE gsec_admin_ro WITH LOGIN PASSWORD '$(cat secrets/admin/db_password)' NOSUPERUSER NOCREATEDB NOCREATEROLE;
REVOKE ALL ON user_registrations, user_registration_tokens FROM gsec_admin_ro;
GRANT CONNECT ON DATABASE mas TO gsec_admin_ro;
GRANT USAGE ON SCHEMA public TO gsec_admin_ro;
GRANT SELECT (user_id, username, created_at, locked_at, deactivated_at, can_request_admin, is_guest) ON users TO gsec_admin_ro;
GRANT SELECT (user_session_id, user_id) ON user_sessions TO gsec_admin_ro;
GRANT SELECT (user_session_id, created_at) ON user_session_authentications TO gsec_admin_ro;
GRANT SELECT (user_id, created_at, finished_at, last_active_at) ON oauth2_sessions TO gsec_admin_ro;
GRANT SELECT (user_id, created_at, finished_at, last_active_at) ON compat_sessions TO gsec_admin_ro;
SQL
# Nahlásenia (D87): len tabuľky nahlásení a stĺpce metadát (kto, kde, kedy, typ) — nikdy obsah udalostí
compose exec -T postgres psql -U synapse -d synapse -v ON_ERROR_STOP=1 -q >/dev/null <<SQL || warn "DB rola gsec_admin_ro (synapse): zlyhalo"
GRANT CONNECT ON DATABASE synapse TO gsec_admin_ro;
GRANT USAGE ON SCHEMA public TO gsec_admin_ro;
GRANT SELECT ON event_reports, room_reports, user_reports TO gsec_admin_ro;
GRANT SELECT (event_id, room_id, sender, type, origin_server_ts) ON events TO gsec_admin_ro;
GRANT SELECT (event_id, redacts) ON redactions TO gsec_admin_ro;
GRANT SELECT (room_id, name, encryption, join_rules, room_type) ON room_stats_state TO gsec_admin_ro;
GRANT SELECT (room_id, creator) ON rooms TO gsec_admin_ro;
GRANT SELECT (full_user_id, displayname) ON profiles TO gsec_admin_ro;
GRANT SELECT (user_id, last_seen, hidden) ON devices TO gsec_admin_ro;
SQL
[ -s secrets/admin_token ] || GSEC_QUIET=1 scripts/members.sh list >/dev/null 2>&1 || warn "Synapse admin token sa nepodarilo vydať"
ADM_BEFORE="$(cat secrets/admin-run/* 2>/dev/null | cksum)"
geopot_guard_secrets
admin_secrets
# reštart admina len pri zmene jeho tajomstiev (inak by každé nasadenie znamenalo výpadok /admin)
compose up -d admin >/dev/null && { [ "$ADM_BEFORE" = "$(cat secrets/admin-run/* 2>/dev/null | cksum)" ] || compose restart admin >/dev/null; }
compose exec -T nginx nginx -s reload >/dev/null 2>&1 || true

# ----------------------------------------------------------------- 6. Let's Encrypt
LE_EMAIL_ARGS="--email ${LETSENCRYPT_EMAIL:-}"; [ "${LETSENCRYPT_EMAIL:-none}" = none ] && LE_EMAIL_ARGS="--register-unsafely-without-email"
if [ "$LETSENCRYPT" = 1 ] && [ -f "$CERT_DIR/.gsec-dummy" ]; then
  log "žiadam certifikát Let's Encrypt pre: $ALL_DOMAINS"
  STAGING_ARG=""; [ "$STAGING" = 1 ] && STAGING_ARG="--staging"
  DOMAIN_ARGS=""; for d in $ALL_DOMAINS; do DOMAIN_ARGS+=" -d $d"; done
  compose run --rm --no-deps -T --entrypoint sh certbot -c \
    'rm -rf /etc/letsencrypt/live/gsec /etc/letsencrypt/archive/gsec /etc/letsencrypt/renewal/gsec.conf'
  # shellcheck disable=SC2086
  if compose run --rm --no-deps -T --entrypoint certbot certbot certonly --webroot -w /var/www/certbot --cert-name gsec $DOMAIN_ARGS \
       $LE_EMAIL_ARGS --agree-tos --no-eff-email --non-interactive --key-type ecdsa $STAGING_ARG; then
    compose exec -T nginx nginx -s reload
    log "certifikát Let's Encrypt nainštalovaný"
  else
    make_selfsigned; compose exec -T nginx nginx -s reload || true
    die "Let's Encrypt zlyhal (DNS záznamy? port 80 v cloud firewalle?) — opravte a spustite ./deploy.sh znova"
  fi
fi
# kontaktný e-mail ACME účtu (D87): pri existujúcom certifikáte sa e-mail len doplní/zmení na účte, certifikát ostáva
if [ "$LETSENCRYPT" = 1 ] && [ ! -f "$CERT_DIR/.gsec-dummy" ] && [ "${LETSENCRYPT_EMAIL:-none}" != none ] \
   && [ "$(cat data/certbot/conf/.gsec-account-email 2>/dev/null)" != "$LETSENCRYPT_EMAIL" ]; then
  if compose run --rm --no-deps -T --entrypoint certbot certbot update_account --email "$LETSENCRYPT_EMAIL" \
       --no-eff-email --agree-tos --non-interactive >/dev/null 2>&1; then
    printf '%s' "$LETSENCRYPT_EMAIL" > data/certbot/conf/.gsec-account-email
    log "Let's Encrypt: kontaktný e-mail účtu nastavený na $LETSENCRYPT_EMAIL"
  else
    warn "Let's Encrypt: kontaktný e-mail sa nepodarilo nastaviť (certifikát platí ďalej)"
  fi
fi

# ----------------------------------------------------------------- 7. zálohy + healthcheck
# cron aj pri --skip-harden (systém zabezpečený inak) — len nie pri lokálnom teste
if [ "$LOCAL_TEST" = 0 ] && [ "$(id -u)" = 0 ]; then
  SERVER_DIR="$(pwd)"
  cat > /etc/cron.d/gsec <<CRON
# GSEC — spravuje server/deploy.sh
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
# denná šifrovaná záloha 03:17 (rotácia 7 denných / 4 týždenné / 6 mesačných)
17 3 * * * root cd ${SERVER_DIR} && scripts/backup.sh >> /var/log/gsec-backup.log 2>&1
# healthcheck každých 10 minút
*/10 * * * * root cd ${SERVER_DIR} && scripts/healthcheck.sh --quiet >> /var/log/gsec-health.log 2>&1
CRON
  chmod 644 /etc/cron.d/gsec
  log "cron: denné zálohy a healthcheck (/etc/cron.d/gsec)"
  # záloha mimo servera (D116): len ak majiteľ uložil prístupy k B2 do /etc/gsec-backup (nikdy v gite)
  if [ -s /etc/gsec-backup/b2.env ] && [ -s /etc/gsec-backup/restic.pass ] && command -v restic >/dev/null; then
    scripts/offsite-setup.sh >/dev/null && log "záloha na Backblaze B2: systemd timer gsec-offsite-backup (03:30)"
  else
    warn "záloha mimo servera (B2) nie je nastavená — docs/OBNOVA.md, scripts/offsite-setup.sh"
  fi
fi

# pomalšie služby (prvý štart MAS robí migrácie DB)
wait_healthy element-call 90 || true
for _ in $(seq 60); do
  compose exec -T nginx wget -q -O /dev/null http://mas:8080/.well-known/openid-configuration 2>/dev/null && break; sleep 2
done
compose ps
log "spúšťam healthcheck"
bash scripts/healthcheck.sh || warn "healthcheck hlási problém (viď vyššie)"
echo
log "HOTOVO. Ďalší krok: prvý admin (registrácia je otvorená: appka → Create account, hCaptcha, D88)"
echo "    sudo scripts/members.sh admin <meno>          # admin účet @<meno>:${SERVER_NAME} (vypíše heslo)"
if [ "$NEW_BACKUP_PASS" = 1 ]; then
  echo
  warn "Heslo k zálohám je v server/secrets/backup.pass — SKOPÍRUJTE SI HO mimo servera (bez neho sa záloha nedá obnoviť):"
  echo "    sudo cat $(pwd)/secrets/backup.pass"
fi
