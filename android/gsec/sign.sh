#!/usr/bin/env bash
# gSec: sign the unsigned release APKs + AAB with the gSec upload key (~/geopot-keys/android, never leaves the Mac).
#
#   gsec/sign.sh <out-dir>
#
# Input: app/build/outputs/apk/gplay/release/*-unsigned.apk and app/build/outputs/bundle/gplayRelease/*.aab
# Output: <out-dir>/gsec-android-<YYYYMMDD>-b<N>-{arm64,armv7,x86_64}.apk, gsec-android-<YYYYMMDD>-b<N>.aab, SHA256SUMS
# Same steps as the gsec signing (scripts/android/sign-release.sh): zipalign -P 16 4, apksigner (v2/v3), jarsigner
# SHA-256 for the AAB, certificate check against the keystore. Passwords only in env variables, never printed.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:?usage: gsec/sign.sh <out-dir>}"
KEYS="${GSEC_KEYS_DIR:-$HOME/geopot-keys/android}"
BT="${ANDROID_HOME:-$HOME/Library/Android/sdk}/build-tools/37.0.0"
JAVA_HOME="${JAVA_HOME:-$HOME/Library/Java/JavaVirtualMachines/temurin-21.jdk/Contents/Home}"
export JAVA_HOME PATH="$JAVA_HOME/bin:$PATH"
die() { echo "ERROR: $*" >&2; exit 1; }
PROPS="$KEYS/keystore.properties"
[ "$(stat -f '%Lp' "$PROPS")" = 600 ] || die "$PROPS must be chmod 600"
prop() { grep -E "^$1=" "$PROPS" | head -1 | cut -d= -f2-; }
KS="$(prop storeFile)"; ALIAS="$(prop keyAlias)"
GSEC_STORE_PASS="$(prop storePassword)"; GSEC_KEY_PASS="$(prop keyPassword)"; export GSEC_STORE_PASS GSEC_KEY_PASS
WANT="$(keytool -list -v -keystore "$KS" -storepass:env GSEC_STORE_PASS -alias "$ALIAS" 2>/dev/null \
  | awk '/SHA256:/ {print $2; exit}' | tr -d ':' | tr 'A-F' 'a-f')"
[ -n "$WANT" ] || die "cannot read certificate of alias $ALIAS"
echo "gSec certificate SHA-256: $WANT"
mkdir -p "$OUT"
BUILD=""; DATE=""
for apk in "$ROOT"/app/build/outputs/apk/gplay/release/*-unsigned.apk; do
  pkg="$("$BT/aapt2" dump packagename "$apk")"
  [ "$pkg" = eu.geopot.gsec ] || die "$apk is $pkg, expected eu.geopot.gsec"
  ver="$("$BT/aapt2" dump badging "$apk" | sed -n "s/^package: .*versionName='\([^']*\)'.*/\1/p")"
  BUILD="$(echo "$ver" | sed -nE 's/.*-b([0-9]+)\+([0-9]{4})-([0-9]{2})-([0-9]{2}).*/\1/p')"
  DATE="$(echo "$ver" | sed -nE 's/.*-b([0-9]+)\+([0-9]{4})-([0-9]{2})-([0-9]{2}).*/\2\3\4/p')"
  [ -n "$BUILD" ] || die "$apk: versionName '$ver' has no build number"
  abi="$(basename "$apk" | sed -E 's/^app-[a-z]+-(.*)-release-unsigned\.apk$/\1/')"
  case "$abi" in arm64-v8a) abi=arm64;; armeabi-v7a) abi=armv7;; esac
  out="$OUT/gsec-android-$DATE-b$BUILD-$abi.apk"
  tmp="$(mktemp -t gsec-aligned).apk"
  "$BT/zipalign" -P 16 -f 4 "$apk" "$tmp"
  "$BT/apksigner" sign --ks "$KS" --ks-key-alias "$ALIAS" --ks-pass env:GSEC_STORE_PASS --key-pass env:GSEC_KEY_PASS \
    --out "$out" "$tmp"
  rm -f "$tmp" "$out.idsig"
  "$BT/zipalign" -c -P 16 4 "$out" >/dev/null || die "zipalign check failed: $out"
  got="$("$BT/apksigner" verify --print-certs -v "$out" | awk -F'digest: ' '/certificate SHA-256 digest/ {print $2}' | sort -u)"
  [ "$got" = "$WANT" ] || die "certificate mismatch: $out"
  echo "signed $(basename "$out") ($ver)"
done
for aab in "$ROOT"/app/build/outputs/bundle/gplayRelease/*.aab; do
  [ -e "$aab" ] || continue
  out="$OUT/gsec-android-$DATE-b$BUILD.aab"
  jarsigner -keystore "$KS" -storepass:env GSEC_STORE_PASS -keypass:env GSEC_KEY_PASS \
    -sigalg SHA256withRSA -digestalg SHA-256 -signedjar "$out" "$aab" "$ALIAS" >/dev/null
  got="$(keytool -printcert -jarfile "$out" | awk '/SHA256:/ {print $2; exit}' | tr -d ':' | tr 'A-F' 'a-f')"
  [ "$got" = "$WANT" ] || die "certificate mismatch: $out"
  echo "signed $(basename "$out")"
done
unset GSEC_STORE_PASS GSEC_KEY_PASS
(cd "$OUT" && shasum -a 256 gsec-android-* > SHA256SUMS-android && cat SHA256SUMS-android)
