#!/usr/bin/env bash
# GSEC (D116): skúška obnovy zálohy z Backblaze B2 — ostrú databázu ani služby NEMENÍ.
#   sudo scripts/offsite-restore-test.sh [snapshot=latest]          čiastočná obnova (~desiatky MB): dumpy DB,
#                                                                 podpisové kľúče, secrets/mas, .env
#   sudo scripts/offsite-restore-test.sh --full [snapshot=latest]   celý snapshot (aj media store, downloads …)
# Celá obnova stiahne z B2 celý snapshot (GB) – pri dennom limite sťahovania v účte B2 („Caps & Alerts“) ju
# spúšťať len výnimočne, inak ďalšie zálohy v ten deň padnú na 403 Access Denied (stalo sa 18. 12. 2026).
# 1. restic restore snapshotu do /var/tmp/gsec-restore-test-<čas> (root 700)
# 2. dočasný kontajner PostgreSQL (rovnaký image ako ostrý, bez siete) ← globals.sql + synapse.dump + mas.dump
# 3. porovná počty (používatelia, miestnosti, udalosti, účty MAS, rezervované mená) s ostrou DB (len SELECT),
#    podpisový kľúč Synapse a počet súborov v media store
# 4. zmaže dočasný kontajner aj priečinok (aj pri chybe). Exit 0 = obnova sedí.
set -Eeuo pipefail
SERVER_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$SERVER_DIR"
[ "$(id -u)" = 0 ] || { echo "spustite ako root" >&2; exit 1; }
FULL=0; [ "${1:-}" = "--full" ] && { FULL=1; shift; }
SNAP="${1:-latest}"
CONF="${GSEC_BACKUP_CONF:-/etc/gsec-backup}"
set -a; . "$CONF/b2.env"; set +a
export RESTIC_PASSWORD_FILE="$CONF/restic.pass" RESTIC_CACHE_DIR=/var/cache/restic-gsec
TMP="/var/tmp/gsec-restore-test-$(date -u +%Y%m%dT%H%M%SZ)"
CT="gsec-restore-test"
IMAGE="$(docker compose config --images postgres 2>/dev/null | head -1)"
IMAGE="${IMAGE:-$(sed -n 's/^ *image: *\(docker.io\/library\/postgres:[^ ]*\).*/\1/p' compose.yml | head -1)}"
cleanup() { docker rm -f "$CT" >/dev/null 2>&1 || true; rm -rf "$TMP"; }
trap cleanup EXIT
FAIL=0
cmp_line() {  # cmp_line <popis> <obnovené> <ostré>
  local ok="OK"; [ "$2" = "$3" ] || { ok="ROZDIEL"; FAIL=1; }
  printf '  %-34s obnovené %-10s ostré %-10s %s\n' "$1" "$2" "$3" "$ok"
}

install -d -m 700 "$TMP"
if [ "$FULL" = 1 ]; then
  echo "1. restic restore $SNAP (celý) → $TMP"
  restic restore "$SNAP" --target "$TMP" >/dev/null
else
  echo "1. restic restore $SNAP (čiastočne: dumpy, kľúče, secrets/mas, .env) → $TMP"
  restic restore "$SNAP" --target "$TMP" --include /var/tmp/gsec-offsite --include "$SERVER_DIR/data/synapse/*.signing.key" \
    --include "$SERVER_DIR/secrets/mas" --include "$SERVER_DIR/.env" >/dev/null
fi
R="$TMP/var/tmp/gsec-offsite"; O="$TMP$SERVER_DIR"
for f in synapse.dump mas.dump globals.sql; do [ -s "$R/$f" ] || { echo "v zálohe chýba $f" >&2; exit 1; }; done
echo "   $(du -sh "$TMP" | cut -f1), $(find "$TMP" -type f | wc -l) súborov"

echo "2. dočasný PostgreSQL ($IMAGE, --network none)"
docker run -d --name "$CT" --network none -e POSTGRES_PASSWORD="$(openssl rand -hex 16)" -e POSTGRES_USER=postgres "$IMAGE" >/dev/null
for i in $(seq 1 60); do docker exec "$CT" pg_isready -U postgres -q 2>/dev/null && break; sleep 1; done
sleep 2; docker exec "$CT" pg_isready -U postgres -q
docker cp "$R/." "$CT:/restore/"
q() { docker exec -i "$CT" psql -U postgres -v ON_ERROR_STOP=1 -qtA "$@"; }
q -d postgres -f /restore/globals.sql >/dev/null 2>&1 || true       # roly (ak už existujú, nevadí)
for db in synapse mas; do
  q -d postgres -c "CREATE DATABASE $db ENCODING 'UTF8' LC_COLLATE 'C' LC_CTYPE 'C' TEMPLATE template0"
  docker exec "$CT" pg_restore -U postgres -d "$db" --no-owner --no-acl --exit-on-error "/restore/$db.dump"
done

echo "3. porovnanie s ostrým serverom (ostrá DB len SELECT)"
live() { docker compose exec -T postgres psql -U synapse -qtA -d "$1" -c "$2" </dev/null; }
rest() { q -d "$1" -c "$2" </dev/null; }
SNAP_TIME="$(restic snapshots "$SNAP" --json | python3 -c 'import json,sys;print(json.load(sys.stdin)[-1]["time"][:19])')"
echo "   snapshot z $SNAP_TIME UTC (ostré čísla sú teraz — po zálohe mohli pribudnúť udalosti)"
for pair in \
  "Synapse používatelia|synapse|select count(*) from users" \
  "Synapse aktívni používatelia|synapse|select count(*) from users where deactivated = 0" \
  "Synapse miestnosti|synapse|select count(*) from rooms" \
  "MAS účty|mas|select count(*) from users" \
  "MAS aktívne účty|mas|select count(*) from users where deactivated_at is null" \
  "rezervované mená (policy_data)|mas|select coalesce((select jsonb_array_length(data->'registration'->'banned_usernames'->'literals') from policy_data order by created_at desc limit 1),0)"; do
  IFS='|' read -r label db sql <<<"$pair"
  cmp_line "$label" "$(rest "$db" "$sql")" "$(live "$db" "$sql")"
done
EV_R="$(rest synapse "select count(*) from events")"; EV_L="$(live synapse "select count(*) from events where stream_ordering <= (select max(stream_ordering) from events where to_timestamp(received_ts/1000) <= '$SNAP_TIME+00')")"
cmp_line "Synapse udalosti (do času zálohy)" "$EV_R" "$EV_L"
K_R="$(sha256sum "$O/data/synapse/"*.signing.key | cut -c1-12)"; K_L="$(sha256sum data/synapse/*.signing.key | cut -c1-12)"
cmp_line "podpisový kľúč Synapse (sha256)" "$K_R" "$K_L"
if [ "$FULL" = 1 ]; then
  M_R="$(find "$O/data/synapse/media_store" -type f | wc -l)"; M_L="$(find data/synapse/media_store -type f -newermt "$SNAP_TIME UTC" -prune -o -type f -print | wc -l)"
  cmp_line "súbory v media store" "$M_R" "$M_L"
fi
for f in secrets/mas/rsa.pem secrets/mas/ec.pem secrets/mas/encryption .env; do
  cmp_line "$f (sha256)" "$(sha256sum "$O/$f" | cut -c1-12)" "$(sha256sum "$f" | cut -c1-12)"
done

echo "4. upratovanie: dočasný kontajner a $TMP"
cleanup; trap - EXIT
docker ps -a --format '{{.Names}}' | grep -qx "$CT" && { echo "kontajner ostal!" >&2; FAIL=1; }
[ -e "$TMP" ] && { echo "priečinok ostal!" >&2; FAIL=1; }
[ "$FAIL" = 0 ] && echo "VÝSLEDOK: obnova sedí" || echo "VÝSLEDOK: ROZDIEL — pozri riadky vyššie"
exit "$FAIL"
