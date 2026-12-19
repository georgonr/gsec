#!/usr/bin/env bash
# Stiahne GSEC Element Web distribúciu do server/app/ (servíruje ju nginx na APP_DOMAIN).
#
#   scripts/fetch-web.sh                       najnovší release: github.com/georgonr/gsec-server/releases/latest (curl; súkromný repozitár → GITHUB_TOKEN alebo GSEC_WEB_DIST_URL)
#   GSEC_WEB_DIST_URL=https://…/gsec-web.tar.gz scripts/fetch-web.sh   z inej URL (.tar.gz / .tgz / .zip)
#   GSEC_WEB_FROM_CI=1 [GSEC_WEB_RUN_ID=123] scripts/fetch-web.sh      artefakt "gsec-web-dist" z CI (gh CLI)
#
# Po stiahnutí netreba reštart — nginx servíruje súbory priamo z app/.
. "$(dirname "$0")/lib.sh"

REPO="${GSEC_WEB_REPO:-georgonr/gsec-server}"
ARTIFACT="${GSEC_WEB_ARTIFACT:-gsec-web-dist}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/dl" "$TMP/x"

if [ -z "${GSEC_WEB_FROM_CI:-}" ]; then
  GSEC_WEB_DIST_URL="${GSEC_WEB_DIST_URL:-https://github.com/${REPO}/releases/latest/download/gsec-web.tar.gz}"
fi
if [ -n "${GSEC_WEB_DIST_URL:-}" ]; then
  require_cmd curl
  log "sťahujem $GSEC_WEB_DIST_URL"
  curl -fsSL ${GITHUB_TOKEN:+-H "Authorization: Bearer $GITHUB_TOKEN"} "$GSEC_WEB_DIST_URL" -o "$TMP/dl/$(basename "${GSEC_WEB_DIST_URL%%\?*}")"
else
  require_cmd gh
  log "sťahujem artefakt $ARTIFACT z $REPO ${GSEC_WEB_RUN_ID:+(beh $GSEC_WEB_RUN_ID)}"
  gh run download ${GSEC_WEB_RUN_ID:-} -R "$REPO" -n "$ARTIFACT" -D "$TMP/dl"
fi

# rozbaľ archívy (artefakt môže obsahovať priamo súbory alebo tarball/zip)
for f in "$TMP"/dl/*; do
  case "$f" in
    *.tar.gz|*.tgz) tar -xzf "$f" -C "$TMP/x" ;;
    *.tar) tar -xf "$f" -C "$TMP/x" ;;
    *.zip) require_cmd unzip; unzip -q "$f" -d "$TMP/x" ;;
    *) cp -R "$f" "$TMP/x/" ;;
  esac
done

INDEX="$(find "$TMP/x" -maxdepth 4 -name index.html -not -path '*/node_modules/*' | awk '{ print length, $0 }' | sort -n | head -1 | cut -d' ' -f2-)"
[ -n "$INDEX" ] || die "v artefakte nie je index.html"
SRC="$(dirname "$INDEX")"
log "distribúcia nájdená v ${SRC#$TMP/x}"

# obsah sa synchronizuje DO existujúceho app/ — adresár sa nesmie nahradiť (nginx ho má pripojený
# ako bind mount; po mv by kontajner videl starý, zmazaný adresár → 404)
mkdir -p app
chmod -R a+rX "$SRC"
if command -v rsync >/dev/null 2>&1; then
  rsync -a --delete --exclude .gitkeep "$SRC"/ app/
else
  find app -mindepth 1 -maxdepth 1 ! -name .gitkeep -exec rm -rf {} +
  cp -R "$SRC"/. app/
fi
touch app/.gitkeep
log "GSEC web nasadený do server/app/ ($(du -sh app | cut -f1))"
[ -f app/config.json ] && log "používa sa config.json z distribúcie" || log "distribúcia nemá config.json → nginx servíruje serverový default"
