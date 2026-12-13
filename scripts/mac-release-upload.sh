#!/bin/bash
# Mac worker: notarizovaný build + upload GitHub Release včetně SHA256SUMS.
#
# Použití:
#   git checkout cursor/security-fixes-mail-barvy-6a78 && git pull
#   unset GITHUB_TOKEN GH_TOKEN
#   ./scripts/mac-release-upload.sh 1.0.1
#
# Vyžaduje: Xcode, Developer ID v Keychainu, scripts/notary.env (NOTARY_KEY_*)
set -euo pipefail

VERSION="${1:-}"
if [[ -z "${VERSION}" ]]; then
  echo "Usage: $0 <verze>   např. $0 1.0.1" >&2
  exit 1
fi
VERSION="${VERSION#v}"
TAG="v${VERSION}"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${REPO_ROOT}"

export RELEASE_VERSION="${VERSION}"
echo "==> Build + notarizace (verze ${VERSION}, tag ${TAG})"
bash ./scripts/build-dmg.sh

DIST="${REPO_ROOT}/dist"
DMG="${DIST}/Mail-barvy-radku.dmg"
ZIP="$(ls "${DIST}"/*-"${VERSION}"-mac.zip 2>/dev/null | head -1)"
SUMS="${DIST}/SHA256SUMS"

for f in "$DMG" "$ZIP" "$SUMS"; do
  if [[ ! -f "$f" ]]; then
    echo "Chybí artefakt: $f" >&2
    exit 1
  fi
done

echo "==> Ověření SHA256SUMS lokálně"
( cd "$DIST" && shasum -a 256 -c SHA256SUMS )

if ! command -v gh >/dev/null 2>&1; then
  echo "Chybí gh CLI pro upload." >&2
  exit 1
fi

if gh release view "${TAG}" >/dev/null 2>&1; then
  echo "==> gh release upload ${TAG} --clobber"
  gh release upload "${TAG}" "$DMG" "$ZIP" "$SUMS" --clobber
else
  echo "==> gh release create ${TAG}"
  gh release create "${TAG}" "$DMG" "$ZIP" "$SUMS" \
    --title "${TAG}" \
    --notes "macOS 13+. První instalace z DMG; automatická aktualizace vyžaduje SHA256SUMS a notarizovaný podpis."
fi

echo "Hotovo: https://github.com/shaman12345677/mail-barvy-radku/releases/tag/${TAG}"