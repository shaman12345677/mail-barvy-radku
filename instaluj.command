#!/bin/bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
APP="$HOME/Applications/Mail barvy radku.app"
SCRIPT_DST="$HOME/Library/Scripts/mail-barvy-radku.applescript"
PLIST="$HOME/Library/LaunchAgents/local.mail-barvy-radku.plist"
UID_NUM="$(id -u)"

mkdir -p "$HOME/Library/Scripts" "$HOME/Applications" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
cp "$DIR/mail-barvy-radku.applescript" "$SCRIPT_DST"

osascript -e 'tell application "Mail barvy radku" to quit' >/dev/null 2>&1 || true
sleep 1
rm -rf "$APP"
osacompile -s -o "$APP" "$SCRIPT_DST"
/usr/libexec/PlistBuddy -c "Add :LSUIElement bool true" "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP"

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
		<string>${APP}</string>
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
echo "Hotovo. Hlídač běží a po přihlášení se spustí sám."
echo "Až se macOS zeptá, povol aplikaci „Mail barvy radku“ ovládat Mail."
echo
