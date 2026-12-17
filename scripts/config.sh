# Zajednička podešavanja build i release skripti (source-uje se, ne pokreće).
# Sparkle feed i fajlovi su u Cloudflare R2: bucket ios-apps, javni r2.dev domen.
R2_BUCKET="${R2_BUCKET:-ios-apps}"
R2_PUBLIC_BASE_URL="${R2_PUBLIC_BASE_URL:-https://pub-be0b55b9e6cd4d4fb4eae595e19438dd.r2.dev}"
R2_APP_PREFIX="${R2_APP_PREFIX:-ekarta/macos}"   # ekarta/macos-test za probu od početka do kraja
export EKARTA_FEED_URL="${EKARTA_FEED_URL:-$R2_PUBLIC_BASE_URL/$R2_APP_PREFIX/appcast.xml}"
export EKARTA_BUNDLE_ID="${EKARTA_BUNDLE_ID:-rs.ekarta.app}"
