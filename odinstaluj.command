#!/bin/bash
set -euo pipefail

UID_NUM="$(id -u)"
APP="$HOME/Applications/Mail barvy radku.app"
PLIST="$HOME/Library/LaunchAgents/local.mail-barvy-radku.plist"
OLD_PLIST="$HOME/Library/LaunchAgents/cz.samekt.mail-barvy-radku.plist"

osascript -e 'tell application "Mail barvy radku" to quit' >/dev/null 2>&1 || true
sleep 1
launchctl bootout "gui/${UID_NUM}/local.mail-barvy-radku" >/dev/null 2>&1 || true
launchctl bootout "gui/${UID_NUM}/cz.samekt.mail-barvy-radku" >/dev/null 2>&1 || true
rm -f "$PLIST" "$OLD_PLIST"
rm -rf "$APP"

echo
echo "Hlídač je vypnutý a smazaný z tohoto Macu."
echo "Složka se skriptem zůstala, takže instalaci můžeš spustit znovu."
echo
