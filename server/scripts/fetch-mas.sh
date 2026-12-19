#!/usr/bin/env bash
# GSEC (D91): patched mas-cli for server/mas/Dockerfile — GitHub release "mas-<tag>" of georgonr/gsec-server, checked against
# the SHA-256 pinned in git (mas/mas-cli.sha256). Idempotent: does nothing if the local binary already matches.
#   scripts/fetch-mas.sh
set -euo pipefail
cd "$(dirname "$0")/.."
TAG="$(sed -n 's/^# tag: //p' mas/mas-cli.sha256)"
[ -n "$TAG" ] || { echo "mas/mas-cli.sha256: missing '# tag:' line" >&2; exit 1; }
want="$(grep -v '^#' mas/mas-cli.sha256 | awk '{print $1}' | head -1)"
have="$( [ -f mas/mas-cli ] && sha256sum mas/mas-cli | awk '{print $1}' || true)"
if [ "$have" != "$want" ]; then
  tmp="$(mktemp)"
  # repozitár je súkromný: gh CLI (prihlásený) alebo GITHUB_TOKEN; inak binárku nahrať ručne do mas/mas-cli (hash sa overí)
  if command -v gh >/dev/null 2>&1; then
    gh release download "mas-${TAG}" -R "${GSEC_REPO:-georgonr/gsec-server}" -p mas-cli -O "$tmp" --clobber
  else
    curl -fsSL ${GITHUB_TOKEN:+-H "Authorization: Bearer $GITHUB_TOKEN"} -H "Accept: application/octet-stream" \
      "$(curl -fsSL ${GITHUB_TOKEN:+-H "Authorization: Bearer $GITHUB_TOKEN"} \
          "https://api.github.com/repos/${GSEC_REPO:-georgonr/gsec-server}/releases/tags/mas-${TAG}" \
          | python3 -c 'import json,sys; print([a["url"] for a in json.load(sys.stdin)["assets"] if a["name"]=="mas-cli"][0])')" -o "$tmp"
  fi
  [ "$(sha256sum "$tmp" | awk '{print $1}')" = "$want" ] || { rm -f "$tmp"; echo "mas-cli: SHA-256 mismatch" >&2; exit 1; }
  install -m 0755 "$tmp" mas/mas-cli; rm -f "$tmp"
fi
echo "mas-cli ${TAG} OK"
