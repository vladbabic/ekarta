#!/usr/bin/env bash
# Preuzima najnoviji srb-id-pkcs11 modul (Apple Silicon) — za Adobe Acrobat i APR NexU.
# Projekat: https://github.com/ubavic/srb-id-pkcs11 (Unlicense)
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Resources
URL=$(curl -fsSL https://api.github.com/repos/ubavic/srb-id-pkcs11/releases/latest \
  | grep -Eo '"browser_download_url": *"[^"]+arm[^"]*\.dylib"' | head -1 | sed -E 's/.*"(https[^"]+)"/\1/')
[[ -n "$URL" ]] || { echo "Nisam našao .dylib u poslednjem izdanju."; exit 1; }
echo "→ $URL"
curl -fsSL "$URL" -o Resources/libsrb-id-pkcs11.dylib
xattr -c Resources/libsrb-id-pkcs11.dylib || true
file Resources/libsrb-id-pkcs11.dylib
