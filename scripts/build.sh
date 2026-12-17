#!/usr/bin/env bash
# Pravi potpisan + notarizovan eKarta.dmg spreman za distribuciju.
#
#   EKARTA_TEAM_ID=XXXXXXXXXX ./scripts/build.sh
#
# Opcione promenljive:
#   EKARTA_BUNDLE_ID   (podrazumevano: rs.ekarta.app)
#   NOTARY_PROFILE     keychain profil za notarytool (podrazumevano: sifre-notary)
#   SKIP_PKCS11=1      ne ugrađuj PKCS#11 modul za Acrobat/APR
set -euo pipefail
cd "$(dirname "$0")/.."
# Build izlaz ide van repoa (default: External disk); menja se sa EKARTA_BUILD_DIR.
BUILD="${EKARTA_BUILD_DIR:-/Volumes/External/Xcode/eKarta}"
[ -d "$(dirname "$BUILD")" ] || { echo "Nema $(dirname "$BUILD") — postavi EKARTA_BUILD_DIR"; exit 1; }
mkdir -p "$BUILD"

: "${EKARTA_TEAM_ID:?Postavi EKARTA_TEAM_ID (Apple Developer Team ID)}"
export EKARTA_TEAM_ID
source scripts/config.sh
# Posle build-a ostaje samo kopija ekstenzije u /Applications (vidi forget-build-copies.sh).
trap ./scripts/forget-build-copies.sh EXIT

command -v xcodegen >/dev/null || brew install xcodegen

SIGN_ID=$(security find-identity -v -p codesigning | grep "Developer ID Application" | grep "$EKARTA_TEAM_ID" | head -1 | sed -E 's/.*"(.*)"/\1/')
[[ -n "$SIGN_ID" ]] || { echo "Nema 'Developer ID Application' sertifikata za tim $EKARTA_TEAM_ID u Keychain-u."; exit 1; }
echo "→ Potpisujem sa: $SIGN_ID"

if [[ "${SKIP_PKCS11:-0}" != "1" ]]; then
  ./scripts/fetch-pkcs11.sh
  codesign --force --timestamp --options runtime --sign "$SIGN_ID" Resources/libsrb-id-pkcs11.dylib
fi

xcodegen generate

rm -rf build && mkdir -p build
xcodebuild -project eKarta.xcodeproj -scheme eKarta -configuration Release \
  -archivePath $BUILD/eKarta.xcarchive archive

cat > $BUILD/ExportOptions.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>$EKARTA_TEAM_ID</string>
  <key>signingStyle</key><string>automatic</string>
</dict></plist>
PLIST

xcodebuild -exportArchive -archivePath $BUILD/eKarta.xcarchive \
  -exportOptionsPlist $BUILD/ExportOptions.plist -exportPath $BUILD/export

APP=$BUILD/export/eKarta.app
codesign --verify --deep --strict --verbose=2 "$APP"

# DMG sa prečicom na Applications i ikonicom aplikacije na volumenu
STAGE=$BUILD/dmg && rm -rf "$STAGE" && mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/" && ln -s /Applications "$STAGE/Applications"
# Xcode pravi ekarta.icns iz Resources/ekarta.icon. Build bez ikonice ne ide korisnicima.
ICNS="$APP/Contents/Resources/ekarta.icns"
[[ -f "$ICNS" ]] || { echo "GREŠKA: u aplikaciji nema ikonice ($ICNS)" >&2; exit 1; }
cp "$ICNS" "$STAGE/.VolumeIcon.icns"
# Oznaka "volumen ima svoju ikonicu" može da se upiše samo na montiranom volumenu:
# prvo upisiva slika, pa tek onda kompresovan DMG.
RW=$BUILD/eKarta-rw.dmg
# Tačka montiranja je prazna fascikla na sistemskom disku: montiranje u fasciklu na spoljnom
# disku macOS odbija ("attach failed - Permission denied"). Sama slika ostaje u $BUILD.
MNT="$(mktemp -d)"
hdiutil create -volname "eKarta" -srcfolder "$STAGE" -ov -format UDRW "$RW"
hdiutil attach "$RW" -nobrowse -noautoopen -mountpoint "$MNT"
SetFile -a C "$MNT"
hdiutil detach "$MNT"
rmdir "$MNT"
hdiutil convert "$RW" -format UDZO -ov -o $BUILD/eKarta.dmg
rm -f "$RW"
codesign --force --timestamp --sign "$SIGN_ID" $BUILD/eKarta.dmg

NOTARY_PROFILE="${NOTARY_PROFILE-sifre-notary}"
if [[ -n "$NOTARY_PROFILE" ]]; then
  echo "→ Notarizacija…"
  xcrun notarytool submit $BUILD/eKarta.dmg --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple $BUILD/eKarta.dmg
else
  echo "⚠︎  NOTARY_PROFILE nije postavljen — DMG nije notarizovan (Gatekeeper će upozoriti korisnike)."
fi

echo "✓ Gotovo: $BUILD/eKarta.dmg"
