#!/usr/bin/env bash
# Jedinični testovi (bez čitača i bez kartice — kartica je FakeSmartCard).
#   EKARTA_TEAM_ID=XXXXXXXXXX ./scripts/test.sh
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
xcodebuild test -project eKarta.xcodeproj -scheme eKartaTests -destination 'platform=macOS' \
  -derivedDataPath "$BUILD/dd-tests" -allowProvisioningUpdates "$@"
