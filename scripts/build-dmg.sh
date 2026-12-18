#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="/tmp/mail-barvy-radku-dist"
APP="$DIST/Mail barvy řádku.app"
export LANG=en_US.UTF-8
export LC_ALL=en_US.UTF-8
if [[ -f "$ROOT/scripts/notary.env" ]]; then
  # shellcheck disable=SC1091
  source "$ROOT/scripts/notary.env"
fi
IDENTITY="$(security find-identity -v -p codesigning | sed -n 's/^ *[0-9]*) \([A-F0-9][A-F0-9]*\) "Developer ID Application:.*/\1/p' | head -1)"
if [[ -z "$IDENTITY" ]]; then
  echo "V Keychainu neni Developer ID Application." >&2
  exit 1
fi
echo "Podpis: $IDENTITY"
KEY="${NOTARY_KEY_PATH:-}"
KEY_ID="${NOTARY_KEY_ID:-}"
ISSUER="${NOTARY_ISSUER:-}"
if [[ -z "$KEY" || -z "$KEY_ID" || -z "$ISSUER" ]]; then
  echo "Chybí notářské údaje. Doplň scripts/notary.env nebo proměnné NOTARY_KEY_PATH, NOTARY_KEY_ID a NOTARY_ISSUER." >&2
  exit 1
fi

rm -rf "$DIST"
mkdir -p "$DIST/icon.iconset" "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Library/LaunchAgents"

SWIFT_SRC=("$ROOT/src/main.swift" "$ROOT/src/UpdateChecker.swift" "$ROOT/src/GitHubAnonymousReleases.swift")
swiftc -O -target arm64-apple-macosx13.0 -o "$DIST/bin-arm64" "${SWIFT_SRC[@]}"
swiftc -O -target x86_64-apple-macosx13.0 -o "$DIST/bin-x64" "${SWIFT_SRC[@]}"
lipo -create "$DIST/bin-arm64" "$DIST/bin-x64" -output "$APP/Contents/MacOS/MailBarvyRadku"

cp "$ROOT/build/Info.plist" "$APP/Contents/Info.plist"
if [[ -n "${RELEASE_VERSION:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${RELEASE_VERSION}" "$APP/Contents/Info.plist"
fi
cp "$ROOT/build/cz.samekt.mail-barvy-radku.watch.plist" "$APP/Contents/Library/LaunchAgents/"
cp "$ROOT/Resources/"*.applescript "$APP/Contents/Resources/"
cp "$ROOT/Resources/aktualizace.sh" "$APP/Contents/Resources/"
cp "$ROOT/scripts/safe-unzip.py" "$APP/Contents/Resources/"
chmod +x "$APP/Contents/Resources/aktualizace.sh"
printf 'APPL????' > "$APP/Contents/PkgInfo"

ICON_SRC="$ROOT/Resources/AppIcon-source.png"
if [[ -f "$ICON_SRC" ]]; then
  while IFS=: read -r size name; do
    sips -z "$size" "$size" "$ICON_SRC" --out "$DIST/icon.iconset/$name" >/dev/null
  done <<'SIZES'
16:icon_16x16.png
32:icon_16x16@2x.png
32:icon_32x32.png
64:icon_32x32@2x.png
128:icon_128x128.png
256:icon_128x128@2x.png
256:icon_256x256.png
512:icon_256x256@2x.png
512:icon_512x512.png
1024:icon_512x512@2x.png
SIZES
else
  swift "$ROOT/scripts/make-icon.swift" "$DIST/icon.iconset"
fi
iconutil -c icns "$DIST/icon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"

xattr -cr "$APP"
codesign --force --options runtime --timestamp \
  --entitlements "$ROOT/build/entitlements.plist" \
  --sign "$IDENTITY" \
  "$APP"

ZIP="$DIST/Mail-barvy-radku.zip"
ditto -c -k --keepParent "$APP" "$ZIP"
xcrun notarytool submit "$ZIP" \
  --key "$KEY" \
  --key-id "$KEY_ID" \
  --issuer "$ISSUER" \
  --wait
xcrun stapler staple "$APP"
spctl --assess --verbose=4 --type execute "$APP"

DMG_ROOT="$DIST/dmg"
mkdir -p "$DMG_ROOT"
cp -R "$APP" "$DMG_ROOT/"
ln -s /Applications "$DMG_ROOT/Applications"
DMG="$DIST/Mail-barvy-radku.dmg"
hdiutil create -volname "Mail barvy radku" -srcfolder "$DMG_ROOT" -ov -format UDZO "$DMG"
codesign --force --timestamp --sign "$IDENTITY" "$DMG"
xcrun notarytool submit "$DMG" \
  --key "$KEY" \
  --key-id "$KEY_ID" \
  --issuer "$ISSUER" \
  --wait
xcrun stapler staple "$DMG"
spctl --assess --verbose=4 --type open --context context:primary-signature "$DMG" || true

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
MACZIP="$DIST/Mail-barvy-radku-${VERSION}-mac.zip"
ditto -c -k --keepParent "$APP" "$MACZIP"
mkdir -p "$ROOT/dist"
cp "$DMG" "$ROOT/dist/Mail-barvy-radku.dmg"
cp "$MACZIP" "$ROOT/dist/Mail-barvy-radku-${VERSION}-mac.zip"
SUMS="$ROOT/dist/SHA256SUMS"
{
  shasum -a 256 "$ROOT/dist/Mail-barvy-radku.dmg" | awk '{print $1 "  Mail-barvy-radku.dmg"}'
  shasum -a 256 "$ROOT/dist/Mail-barvy-radku-${VERSION}-mac.zip" | awk -v n="Mail-barvy-radku-${VERSION}-mac.zip" '{print $1 "  " n}'
} > "$SUMS"
echo "DMG=$ROOT/dist/Mail-barvy-radku.dmg"
echo "UPDATE_ZIP=$ROOT/dist/Mail-barvy-radku-${VERSION}-mac.zip"
echo "SHA256SUMS=$SUMS"
