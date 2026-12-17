#!/usr/bin/env bash
# Brzi razvojni build: pravi Debug, instalira u /Applications, pokreće i proverava ekstenziju.
#   EKARTA_TEAM_ID=XXXXXXXXXX ./scripts/dev.sh
set -euo pipefail
cd "$(dirname "$0")/.."
# Build izlaz ide van repoa (default: External disk); menja se sa EKARTA_BUILD_DIR.
BUILD="${EKARTA_BUILD_DIR:-/Volumes/External/Xcode/eKarta}"
[ -d "$(dirname "$BUILD")" ] || { echo "Nema $(dirname "$BUILD") — postavi EKARTA_BUILD_DIR"; exit 1; }
mkdir -p "$BUILD"
: "${EKARTA_TEAM_ID:?Postavi EKARTA_TEAM_ID}"
export EKARTA_TEAM_ID
source scripts/config.sh
# Posle build-a ostaje samo kopija ekstenzije u /Applications (vidi forget-build-copies.sh).
trap ./scripts/forget-build-copies.sh EXIT
command -v xcodegen >/dev/null || brew install xcodegen
xcodegen generate
xcodebuild -project eKarta.xcodeproj -scheme eKarta -configuration Debug \
  -derivedDataPath $BUILD/dd -allowProvisioningUpdates build
pkill -x eKarta || true
rm -rf /Applications/eKarta.app
cp -R $BUILD/dd/Build/Products/Debug/eKarta.app /Applications/
open /Applications/eKarta.app
sleep 2
echo "→ Registrovane CTK ekstenzije:"
pluginkit -m -p com.apple.ctk-tokens -v | grep -i ekarta || echo "  (nije još registrovana)"
echo "→ Tokeni u sistemu:"
security list-smartcards || true
echo
echo "Log ekstenzije uživo:  log stream --predicate 'subsystem == \"com.apple.CryptoTokenKit\" OR process CONTAINS \"eKartaToken\"'"
