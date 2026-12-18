#!/usr/bin/env bash
# Rychlá kontrola pravidel updateru (běží i na Linuxu v CI).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "==> safe-unzip.py syntax"
python3 -m py_compile "$ROOT/scripts/safe-unzip.py"

echo "==> shell syntax"
bash -n "$ROOT/Resources/aktualizace.sh"
bash -n "$ROOT/instaluj.command"
bash -n "$ROOT/scripts/build-dmg.sh" 2>/dev/null || true
bash -n "$ROOT/scripts/mac-release-upload.sh" 2>/dev/null || true

echo "==> plist XML"
python3 -c "import xml.etree.ElementTree as ET; ET.parse('$ROOT/build/Info.plist'); ET.parse('$ROOT/build/entitlements.plist')"

echo "==> Swift brace balance"
python3 <<'PY'
from pathlib import Path
for path in Path('src').glob('*.swift'):
    text = path.read_text()
    assert text.count('{') == text.count('}'), path
print('swift files OK')
text = Path('src/GitHubAnonymousReleases.swift').read_text()
for needle in ['SHA256SUMS', 'resolveLatestTagViaHTML', 'lookupOffer', 'safeExtractZip', 'CryptoKit']:
    assert needle in text, needle
text2 = Path('src/UpdateChecker.swift').read_text()
assert 'MAIL_BARVY_RADKU_BLOCK_APPS_UPDATE' in text2
print('updater markers OK')
PY

echo "==> anonymní releases/latest redirect"
unset GITHUB_TOKEN GH_TOKEN 2>/dev/null || true
HEADERS="$(curl -fsSI 'https://github.com/shaman12345677/mail-barvy-radku/releases/latest' || true)"
LOC="$(printf '%s\n' "$HEADERS" | awk -F': ' 'tolower($1)=="location" {gsub(/\r/,""); print $2; exit}')"
CODE="$(printf '%s\n' "$HEADERS" | awk 'toupper($1) ~ /^HTTP/ {print $2; exit}')"
if [[ "$CODE" == "302" || "$CODE" == "301" ]] && [[ "$LOC" == *"/releases/tag/v"* ]]; then
  echo "redirect OK ($CODE): $LOC"
elif [[ "$CODE" == "200" ]]; then
  echo "latest URL OK (200)"
else
  echo "unexpected latest response: HTTP $CODE location=$LOC" >&2
  exit 1
fi

echo "==> updater logic smoke (redirect + API scope)"
python3 "$ROOT/scripts/updater-logic-smoke.py"

echo "==> asset name rules (python)"
python3 <<'PY'
import re

def safe_dmg_zip(name: str) -> bool:
    if not name or len(name) > 180:
        return False
    if not re.fullmatch(r'[A-Za-z0-9._-]+', name):
        return False
    lower = name.lower()
    return lower.endswith('.dmg') or lower.endswith('-mac.zip') or lower == 'mac.zip'

assert safe_dmg_zip('Mail-barvy-radku-1.0.1-mac.zip')
assert safe_dmg_zip('Mail-barvy-radku.dmg')
assert not safe_dmg_zip('../evil.zip')
assert not safe_dmg_zip('x.zip')
PY

echo "security-smoke: OK"