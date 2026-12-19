#!/usr/bin/env bash
# GSEC (D114): patched mas-cli on this Mac (x86_64, colima/Docker) instead of GitHub Actions — same steps as
# .github/workflows/mas-build.yml: MAS v1.29.0 + server/mas/*.patch, upstream Dockerfile, linux/amd64.
#   server/scripts/build-mas-local.sh <tag> <out-dir>        e.g. 1.29.0-gsec2 /tmp/mas-out
# Then: sha256 into server/mas/mas-cli.sha256 ("# tag: <tag>"), gh release create mas-<tag> (mas-cli + mas-cli.sha256).
set -euo pipefail
TAG="${1:?tag, e.g. 1.29.0-gsec2}"; OUT="${2:?out dir}"
HERE="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$(mktemp -d)"; trap 'rm -rf "$SRC"' EXIT
git clone -q --depth 1 --branch v1.29.0 https://github.com/element-hq/matrix-authentication-service "$SRC/mas"
cd "$SRC/mas"
for p in gsec-captcha-hostname gsec-username-reserved; do
  git apply --check "$HERE/mas/$p.patch" && git apply "$HERE/mas/$p.patch"
done
printf '\nFROM scratch AS gsec-binary\nCOPY --from=builder /usr/local/bin/mas-cli /mas-cli\n' >> Dockerfile
docker buildx build --platform linux/amd64 --target gsec-binary --build-arg VERGEN_GIT_DESCRIBE="v$TAG" \
  --output type=local,dest="$OUT" .
cd "$OUT" && shasum -a 256 mas-cli | tee mas-cli.sha256
