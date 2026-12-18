#!/bin/bash
# ZASTARALÉ: kanonická instalace je přes notarizované DMG z GitHub Releases
# (viz README). Tento skript zkompiluje legacy AppleScript app s ad-hoc podpisem
# a proto se ve výchozím stavu odmítne spustit.
set -euo pipefail

echo "Tento instaluj.command je zastaralý a nebezpečný (ad-hoc codesign)." >&2
echo "Nainstaluj aplikaci z notarizovaného DMG: dist/Mail-barvy-radku.dmg" >&2
echo "nebo z GitHub Releases." >&2
echo >&2
echo "Pro vývojáře: LEGACY_ADHOC_INSTALL=1 otevře starý postup (nedoporučeno)." >&2

if [[ "${LEGACY_ADHOC_INSTALL:-}" != "1" ]]; then
  exit 1
fi

DIR="$(cd "$(dirname "$0")" && pwd)"
APP="$HOME/Applications/Mail barvy radku.app"
SCRIPT_DST="$HOME/Library/Scripts/mail-barvy-radku.applescript"
PLIST="$HOME/Library/LaunchAgents/local.mail-barvy-radku.plist"
UID_NUM="$(id -u)"

echo "POZOR: instaluji legacy AppleScript build s ad-hoc podpisem." >&2

mkdir -p "$HOME/Library/Scripts" "$HOME/Applications" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
cp "$DIR/mail-barvy-radku.applescript" "$SCRIPT_DST"

osascript -e 'tell application "Mail barvy radku" to quit' >/dev/null 2>&1 || true
sleep 1
rm -rf "$APP"
osacompile -s -o "$APP" "$SCRIPT_DST"
/usr/libexec/PlistBuddy -c "Add :LSUIElement bool true" "$APP/Contents/Info.plist" 2>/dev/null || \
  /usr/libexec/PlistBuddy -c "Set :LSUIElement true" "$APP/Contents/Info.plist"
# Preferuj Developer ID z Keychainu; ad-hoc jen jako nouzový fallback.
IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/^ *[0-9]*) \([A-F0-9][A-F0-9]*\) "Developer ID Application:.*/\1/p' | head -1 || true)"
if [[ -n "$IDENTITY" ]]; then
  codesign --force --deep --options runtime --sign "$IDENTITY" "$APP"
else
  echo "Developer ID nenalezen — použiji ad-hoc podpis (Gatekeeper nebude důvěřovat)." >&2
  codesign --force --deep --sign - "$APP"
fi

# XML-escapuj cestu do plist (ochrana proti speciálním znakům).
APP_XML="${APP//&/&amp;}"
APP_XML="${APP_XML//</&lt;}"
APP_XML="${APP_XML//>/&gt;}"
APP_XML="${APP_XML//\"/&quot;}"

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>local.mail-barvy-radku</string>
	<key>ProgramArguments</key>
	<array>
		<string>/usr/bin/open</string>
		<string>-g</string>
		<string>-a</string>
		<string>${APP_XML}</string>
	</array>
	<key>RunAtLoad</key>
	<true/>
	<key>LimitLoadToSessionType</key>
	<string>Aqua</string>
</dict>
</plist>
EOF

launchctl bootout "gui/${UID_NUM}/cz.samekt.mail-barvy-radku" >/dev/null 2>&1 || true
launchctl bootout "gui/${UID_NUM}/local.mail-barvy-radku" >/dev/null 2>&1 || true
launchctl bootstrap "gui/${UID_NUM}" "$PLIST"
launchctl enable "gui/${UID_NUM}/local.mail-barvy-radku"
open -g -a "$APP"

echo
echo "Legacy instalace hotová. Preferuj DMG z Releases."
echo
