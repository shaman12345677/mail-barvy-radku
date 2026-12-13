#!/bin/sh
# Nahradí nainstalovanou aplikaci rozbaleným vydáním a znovu ji spustí.
# Použití: aktualizace.sh <zdroj.app> <cíl.app>
# Skript musí pocházet z důvěryhodné (už nainstalované) aplikace — UpdateChecker
# ho nebere ze staženého zipu.
ZDROJ="${1:-}"
CIL="${2:-}"
LOG="$HOME/Library/Logs/mail-barvy-radku-update.log"
PAUSED="$HOME/Library/Application Support/cz.samekt.mail-barvy-radku/paused"

log() {
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$LOG"
}

fail() {
  log "$1"
  rm -f "$PAUSED"
  if [ -x "$CIL/Contents/MacOS/MailBarvyRadku" ]; then
    /usr/bin/open "$CIL" || true
  fi
  exit 1
}

case "$CIL" in
  *.app) ;;
  *) fail "Cíl není aplikace: $CIL" ;;
esac

case "$CIL" in
  /Applications/*)
    if [ "${MAIL_BARVY_RADKU_BLOCK_APPS_UPDATE:-}" = "1" ] || [ "${CI:-}" = "true" ]; then
      fail "Test režim: aktualizace v /Applications je zakázaná."
    fi
    ;;
esac

case "$ZDROJ" in
  *.app) ;;
  *) fail "Zdroj není aplikace: $ZDROJ" ;;
esac

# Odmítni path traversal / neočekávané cesty se skrytými segmenty.
case "$ZDROJ" in
  *..*) fail "Zdrojová cesta obsahuje '..'." ;;
esac
case "$CIL" in
  *..*) fail "Cílová cesta obsahuje '..'." ;;
esac

if [ ! -x "$ZDROJ/Contents/MacOS/MailBarvyRadku" ]; then
  fail "Ve zdroji chybí spustitelný MailBarvyRadku."
fi

# Ověření codesign před výměnou (obrana do hloubky — UpdateChecker už ověřil).
if ! /usr/bin/codesign --verify --deep --strict "$ZDROJ"; then
  fail "Podpis zdroje je neplatný."
fi

SRC_TEAM="$(/usr/bin/codesign -dv --verbose=2 "$ZDROJ" 2>&1 | /usr/bin/awk -F= '/^TeamIdentifier=/{print $2; exit}')"
DST_TEAM=""
if [ -d "$CIL" ]; then
  DST_TEAM="$(/usr/bin/codesign -dv --verbose=2 "$CIL" 2>&1 | /usr/bin/awk -F= '/^TeamIdentifier=/{print $2; exit}')"
fi
if [ -z "$SRC_TEAM" ] || [ "$SRC_TEAM" = "not set" ]; then
  fail "Zdroj nemá Team ID."
fi
if [ -n "$DST_TEAM" ] && [ "$DST_TEAM" != "not set" ] && [ "$SRC_TEAM" != "$DST_TEAM" ]; then
  fail "Team ID zdroje ($SRC_TEAM) neodpovídá cíli ($DST_TEAM)."
fi

mkdir -p "$(dirname "$PAUSED")" "$HOME/Library/Logs"
MAILPID="$(/usr/bin/pgrep -x Mail | /usr/bin/head -1 || true)"
if [ -n "$MAILPID" ]; then
  printf '%s' "$MAILPID" > "$PAUSED"
fi

log "Aktualizace: $ZDROJ -> $CIL (Team ID $SRC_TEAM)"
i=0
while /usr/bin/pgrep -xq MailBarvyRadku; do
  if [ "$i" -eq 5 ]; then
    /usr/bin/killall MailBarvyRadku || true
  fi
  i=$((i + 1))
  if [ "$i" -gt 40 ]; then
    fail "Aplikaci se nepodařilo ukončit."
  fi
  /bin/sleep 1
done

n=1
while [ "$n" -le 8 ]; do
  /bin/rm -rf "$CIL"
  if /usr/bin/ditto "$ZDROJ" "$CIL"; then
    # Bez xattr -cr: Gatekeeper/notarizace musí stačit; nesmíme maškírovat quarantine.
    if ! /usr/bin/codesign --verify --deep --strict "$CIL"; then
      fail "Po kopírování je podpis cíle neplatný."
    fi
    log "Soubory nahrazeny, spouštím aplikaci."
    /usr/bin/open "$CIL"
    exit 0
  fi
  log "Kopírování selhalo, pokus $n/8."
  /usr/bin/killall MailBarvyRadku || true
  /bin/sleep $((2 * n))
  n=$((n + 1))
done

fail "Kopírování se nezdařilo."
