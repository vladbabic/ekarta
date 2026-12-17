# Izdavanje eKarte (Sparkle + Cloudflare R2)

Ažuriranja idu kroz Sparkle 2. Feed i DMG fajlovi su u Cloudflare R2. Aplikacija proverava
feed jednom dnevno, a korisnik može i ručno: zupčanik › **Proveri ažuriranja…**.

| Šta | Gde |
|---|---|
| Feed (`SUFeedURL`) | `https://pub-be0b55b9e6cd4d4fb4eae595e19438dd.r2.dev/ekarta/macos/appcast.xml` |
| Link za preuzimanje (poslednja verzija) | `https://pub-be0b55b9e6cd4d4fb4eae595e19438dd.r2.dev/ekarta/macos/eKarta.dmg` |
| DMG po izdanju | `r2://ios-apps/ekarta/macos/releases/v<VER>/eKarta-<VER>.dmg` |
| Potpis | `Developer ID Application: Vladimir Babic (DY4JMWWW5S)` + hardened runtime |
| Notarizacija | notarytool keychain profil `sifre-notary` |
| Potpis ažuriranja | Sparkle EdDSA ključ u login Keychain-u, nalog `ekarta`; javni deo u `sparkle-public-ed-key.txt` i `project.yml` |
| Sparkle | 2.10.1: SPM u `project.yml`, alati u `scripts/fetch-sparkle.sh` (SHA-256 proveren) |

Napravi rezervnu kopiju privatnog ključa i čuvaj je van računara:
`./vendor/Sparkle/bin/generate_keys --account ekarta -x ekarta-ed25519.key`.
Ako se ključ izgubi, instalirane kopije više nikad ne mogu da prime ažuriranje.

## Svako izdanje

1. Povećaj `MARKETING_VERSION` u `project.yml`. Ista vrednost postaje i `CFBundleVersion`.
2. Napiši `docs/release-notes/<VER>.md` (pasusi, `- ` stavke, `## ` naslovi).
3. Proba (postavlja samo DMG izdanja; instalirane aplikacije ništa ne vide):
   ```bash
   ./scripts/release.sh
   ```
4. Objava (prepisuje appcast i `eKarta.dmg`). Samo ovaj korak vide korisnici:
   ```bash
   PUBLISH_APPCAST=1 ./scripts/release.sh
   ```
5. Commituj `docs/appcast.xml` kao "Appcast za <VER>".

Probu od početka do kraja radi na posebnom feedu: `R2_APP_PREFIX=ekarta/macos-test`.
Taj build gleda u test feed, pa ga instaliraj, objavi višu verziju tamo i klikni Proveri ažuriranja.

## Zaštite u skripti

- Verzija mora biti novija od svega u objavljenom appcast-u.
- `SUFeedURL`, `SUPublicEDKey` i `CFBundleVersion` u gotovom buildu moraju da odgovaraju
  feedu, ključu i verziji. Build sa pogrešnim feedom zauvek ostaje bez ažuriranja.
- DMG mora biti notarizovan, a postavljeni DMG mora da vrati HTTP 200 pre nego što se appcast dira.
  Appcast se uvek postavlja poslednji.

## Sandbox

Aplikacija je u sandbox-u i nema dozvolu za mrežu. Sparkle zato preuzima ažuriranje kroz svoj
Downloader XPC servis (`SUEnableDownloaderService`) i instalira kroz Installer servis
(`SUEnableInstallerLauncherService`, mach-lookup izuzeci `-spks`/`-spki` u entitlements).

## Sajt (ekarta.pages.dev)

Sajt sam čita appcast: `/download` vodi na DMG najnovije verzije, a `/api/latest` daje broj verzije i veličinu za tekst na stranici (`functions/`). Posle izdanja na sajtu ne treba ništa menjati.
Izmene samog sajta (`site/`, `functions/`) se objavljuju iz korena repoa: `npx wrangler pages deploy site --project-name ekarta --branch master`. Lokalni pregled: `npx wrangler pages dev site --port 4321`.
