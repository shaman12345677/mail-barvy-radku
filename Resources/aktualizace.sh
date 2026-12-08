#!/bin/sh
# Nahradí nainstalovanou aplikaci rozbaleným vydáním a znovu ji spustí.
# Použití: aktualizace.sh <zdroj.app> <cíl.app>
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
  if [ -d "$CIL/Contents/MacOS/MailBarvyRadku" ]; then
    /usr/bin/open "$CIL" || true
  fi
  exit 1
}

case "$CIL" in
  *.app) ;;
  *) fail "Cíl není aplikace: $CIL" ;;
esac

if [ ! -d "$ZDROJ/Contents/MacOS/MailBarvyRadku" ]; then
  fail "Ve zdroji chybí Mail barvy řádku.app."
fi

mkdir -p "$(dirname "$PAUSED")" "$HOME/Library/Logs"
MAILPID="$(/usr/bin/pgrep -x Mail | /usr/bin/head -1 || true)"
if [ -n "$MAILPID" ]; then
  printf '%s' "$MAILPID" > "$PAUSED"
fi

log "Aktualizace: $ZDROJ -> $CIL"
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
    /usr/bin/xattr -cr "$CIL" || true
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
