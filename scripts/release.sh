#!/usr/bin/env bash
# Pravi, notarizuje, EdDSA-potpisuje i objavljuje eKarta izdanje u Cloudflare R2 za Sparkle.
#
#   ./scripts/release.sh                      # proba: postavlja samo DMG izdanja, korisnici ništa ne vide
#   PUBLISH_APPCAST=1 ./scripts/release.sh    # objava: appcast + eKarta.dmg (link za preuzimanje)
#
# Korisnici vide izdanje tek kad se appcast prepiše, a to radi samo PUBLISH_APPCAST=1.
#
# Promenljive (podrazumevano u zagradama):
#   EKARTA_TEAM_ID      [DY4JMWWW5S]
#   NOTARY_PROFILE      notarytool keychain profil [sifre-notary]
#   SPARKLE_ACCOUNT     Keychain nalog EdDSA ključa [ekarta]
#   R2_APP_PREFIX       [ekarta/macos]  (ekarta/macos-test za probu od početka do kraja)
#   WRANGLER            [npx --yes wrangler@4.107.1]
#
# Treba: docs/release-notes/<verzija>.md. Verzija je MARKETING_VERSION u project.yml.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"

export EKARTA_TEAM_ID="${EKARTA_TEAM_ID:-DY4JMWWW5S}"
export NOTARY_PROFILE="${NOTARY_PROFILE:-sifre-notary}"
SPARKLE_ACCOUNT="${SPARKLE_ACCOUNT:-ekarta}"
PUBLISH_APPCAST="${PUBLISH_APPCAST:-0}"
read -r -a WRANGLER <<<"${WRANGLER:-npx --yes wrangler@4.107.1}"
source scripts/config.sh   # R2_*, EKARTA_FEED_URL

PROD_PREFIX="ekarta/macos"
BUILD="${EKARTA_BUILD_DIR:-/Volumes/External/Xcode/eKarta}"
VERSION="$(sed -nE 's/^ *MARKETING_VERSION: *"?([0-9.]+)"?.*/\1/p' project.yml | head -1)"
DMG_KEY="$R2_APP_PREFIX/releases/v$VERSION/eKarta-$VERSION.dmg"
DMG_URL="$R2_PUBLIC_BASE_URL/$DMG_KEY"
LATEST_KEY="$R2_APP_PREFIX/eKarta.dmg"
NOTES="$ROOT/docs/release-notes/$VERSION.md"
OUT="$ROOT/dist/release-$VERSION"
SIGN_UPDATE="$ROOT/vendor/Sparkle/bin/sign_update"

die() { echo "GREŠKA: $*" >&2; exit 1; }

[[ -n "$VERSION" ]] || die "nema MARKETING_VERSION u project.yml"
echo "==> eKarta $VERSION → $EKARTA_FEED_URL"
[[ -s "$NOTES" ]] || die "nema beleški izdanja: docs/release-notes/$VERSION.md"
./scripts/fetch-sparkle.sh >/dev/null

echo "==> Proveravam objavljene verzije u appcast-u…"
LIVE="$(curl -fsSL -H 'Cache-Control: no-cache' "$EKARTA_FEED_URL" 2>/dev/null || true)"
LATEST="$(grep -o '<sparkle:version>[^<]*' <<<"$LIVE" | sed 's/.*>//' | sort -V | tail -1 || true)"
if [[ -n "$LATEST" ]]; then
  NEWEST="$(printf '%s\n%s\n' "$LATEST" "$VERSION" | sort -V | tail -1)"
  [[ "$LATEST" != "$VERSION" && "$NEWEST" == "$VERSION" ]] \
    || die "verzija $VERSION nije novija od objavljene $LATEST (povećaj MARKETING_VERSION u project.yml)"
fi
echo "    objavljena: ${LATEST:-nijedna (prvo izdanje na $R2_APP_PREFIX)}"

echo "==> Build, potpis i notarizacija…"
./scripts/build.sh
APP="$BUILD/export/eKarta.app"
DMG="$BUILD/eKarta.dmg"

# Build sa pogrešnim feedom ili bez ključa zauvek ostaje bez ažuriranja — ne puštaj ga.
PLIST="$APP/Contents/Info.plist"
[[ "$(plutil -extract SUFeedURL raw "$PLIST")" == "$EKARTA_FEED_URL" ]] || die "SUFeedURL u buildu nije $EKARTA_FEED_URL"
[[ "$(plutil -extract SUPublicEDKey raw "$PLIST")" == "$(cat sparkle-public-ed-key.txt)" ]] || die "SUPublicEDKey u buildu ne odgovara sparkle-public-ed-key.txt"
[[ "$(plutil -extract CFBundleVersion raw "$PLIST")" == "$VERSION" ]] || die "CFBundleVersion u buildu nije $VERSION"
xcrun stapler validate "$DMG" >/dev/null || die "DMG nije notarizovan (NOTARY_PROFILE=$NOTARY_PROFILE)"

rm -rf "$OUT" && mkdir -p "$OUT"
cp "$DMG" "$OUT/eKarta-$VERSION.dmg"

echo "==> EdDSA potpis ažuriranja (Keychain nalog $SPARKLE_ACCOUNT)…"
SIG_ATTRS="$("$SIGN_UPDATE" --account "$SPARKLE_ACCOUNT" "$OUT/eKarta-$VERSION.dmg")"
grep -q 'sparkle:edSignature=' <<<"$SIG_ATTRS" || die "sign_update nije dao potpis"

echo "==> Pišem appcast…"
python3 scripts/appcast.py --version "$VERSION" --url "$DMG_URL" --sig-attrs "$SIG_ATTRS" \
  --notes "$NOTES" --existing <(printf '%s' "$LIVE") --out "$OUT/appcast.xml"

echo "==> Postavljam DMG na r2://$R2_BUCKET/$DMG_KEY…"
"${WRANGLER[@]}" r2 object put "$R2_BUCKET/$DMG_KEY" --file "$OUT/eKarta-$VERSION.dmg" \
  --content-type application/x-apple-diskimage --remote
CODE="$(curl -s -o /dev/null -w '%{http_code}' -I "$DMG_URL")"
[[ "$CODE" == "200" ]] || die "postavljeni DMG vraća HTTP $CODE: $DMG_URL"
echo "    $DMG_URL → 200"

if [[ "$PUBLISH_APPCAST" != "1" ]]; then
  echo "==> Proba gotova. Appcast NIJE objavljen (PUBLISH_APPCAST=1 za objavu)."
  echo "    Pripremljen appcast: $OUT/appcast.xml"
  exit 0
fi

echo "==> OBJAVA: eKarta.dmg (link za preuzimanje) pa appcast…"
"${WRANGLER[@]}" r2 object put "$R2_BUCKET/$LATEST_KEY" --file "$OUT/eKarta-$VERSION.dmg" \
  --content-type application/x-apple-diskimage --cache-control "no-cache" --remote
"${WRANGLER[@]}" r2 object put "$R2_BUCKET/$R2_APP_PREFIX/appcast.xml" --file "$OUT/appcast.xml" \
  --content-type application/xml --cache-control "no-cache" --remote
curl -fsSL -H 'Cache-Control: no-cache' "$EKARTA_FEED_URL" | grep -q "<sparkle:version>$VERSION<" \
  || die "objavljeni appcast još ne sadrži $VERSION"
if [[ "$R2_APP_PREFIX" == "$PROD_PREFIX" ]]; then
  cp "$OUT/appcast.xml" docs/appcast.xml
  echo "    docs/appcast.xml ažuriran — commituj ga kao \"Appcast za $VERSION\"."
fi
echo "==> eKarta $VERSION je objavljena."
echo "    Feed:        $EKARTA_FEED_URL"
echo "    Preuzimanje: $R2_PUBLIC_BASE_URL/$LATEST_KEY"
