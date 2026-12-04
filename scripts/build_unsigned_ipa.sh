#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/build"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$OUT"
xcodebuild -project "$ROOT/BebrisEnglish.xcodeproj" -target BebrisEnglish \
  -configuration Release -sdk iphoneos \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  BEBRIS_BRIDGE_TOKEN= CONFIGURATION_BUILD_DIR="$TMP/products" build
APP="$TMP/products/BebrisEnglish.app"
test -f "$APP/Info.plist"
TOKEN="$(/usr/libexec/PlistBuddy -c 'Print :BebrisBridgeToken' "$APP/Info.plist" 2>/dev/null || true)"
if [[ -n "$TOKEN" ]]; then
  echo "Refusing to package a build containing a personal cloud token." >&2
  exit 1
fi
mkdir -p "$TMP/Payload"
ditto "$APP" "$TMP/Payload/BebrisEnglish.app"
rm -f "$OUT/BebrisEnglish-unsigned.ipa"
(cd "$TMP" && ditto -c -k --keepParent Payload "$OUT/BebrisEnglish-unsigned.ipa")
unzip -tq "$OUT/BebrisEnglish-unsigned.ipa"
echo "Unsigned IPA: $OUT/BebrisEnglish-unsigned.ipa (requires signing before installation)"
