# eKarta — srpska lična karta na Mac-u, bez muke

Instaliraš, ubaciš karticu, i eUprava / eID / ePorezi rade u **Safariju, Chrome-u, Edge-u i Firefoxu**.
Bez Firefox „Security Devices“, bez ručnog skidanja `.dylib`-ova, bez TrustEdgeID-a.

## Kako radi

| Deo | Šta radi |
|---|---|
| `Token/` — CryptoTokenKit ekstenzija | macOS je pokreće kad ubaciš Gemalto ličnu kartu. Čita sertifikate i objavljuje ih u Keychain-u. Potpis za prijavu radi kartica (sirovi RSA), a macOS dodaje PKCS#1 / PSS padding — TLS 1.2 i 1.3 rade. PIN traži sistemski prozor. |
| `App/` — SwiftUI aplikacija | Nosi ekstenziju, pokazuje status čitača/kartice/sertifikata, promena PIN-a, linkovi na portale, menu bar ikonica. |
| `App/SmartBox/` — ePorezi | ePorezi karticu ne prima preko eID-a (tamo nudi samo ConsentID), nego preko PURS-ove aplikacije SmartBox i WebSocket-a na `localhost:17165`. eKarta igra tu ulogu: isti protokol (`docs/smartbox-protocol.md`), XMLDSig potpis karticom. Sluša samo na loopback-u i prima samo stranicu `https://eporezi.purs.gov.rs`. Na ePorezima izaberi „Kvalifikovani sertifikat · SmartBox“. |
| `Shared/SerbianIDCard.swift` | APDU protokol kartice (SELECT PKCS#15, čitanje i dekompresija sertifikata, VERIFY/CHANGE PIN, MSE + PSO). |
| `Resources/libsrb-id-pkcs11.dylib` (opciono) | PKCS#11 modul za Adobe Acrobat i APR NexU potpisivanje PDF-ova. |

Protokol kartice je preuzet iz [srb-id-pkcs11](https://github.com/ubavic/srb-id-pkcs11) (Unlicense / public domain) i [Baš Čelik](https://github.com/ubavic/bas-celik) (MIT) — hvala Nikoli Ubaviću.

## Privatnost

Podaci sa kartice ne napuštaju tvoj Mac. Ovo možeš da proveriš u kodu:

- **Aplikacija nema dozvolu za odlazne veze.** Radi u sandbox-u, a u `project.yml` jedina mrežna dozvola je `com.apple.security.network.server` (lokalni server za ePoreze). Nema `network.client`, pa macOS ne bi pustio vezu ka internetu ni kad bi je kod tražio. U `App/`, `Token/` i `Shared/` nema nijednog `URLSession` poziva.
- **Ekstenzija koja čita karticu (`Token/`) nema nikakvu mrežnu dozvolu**, samo `smartcard`.
- **Jedini poziv ka internetu koji eKarta pravi je provera nove verzije.** [Sparkle](https://github.com/sparkle-project/Sparkle) na 6 sati preuzme `appcast.xml` sa Cloudflare R2 (adresa je u `scripts/config.sh`) i pogleda da li postoji novija verzija. Ako postoji, sa istog mesta preuzme novi DMG. Uz taj zahtev ne ide ništa sa kartice, a slanje profila sistema nije uključeno. Kao kod svakog preuzimanja, server vidi IP adresu i verziju aplikacije.
- **Server za ePoreze sluša samo na loopback-u** (`127.0.0.1` / `::1`) i prima samo stranicu `https://eporezi.purs.gov.rs` (`App/SmartBox/SmartBoxServer.swift`). Druge stranice i drugi računari ne mogu da mu priđu.
- **PIN se ne čuva i ne upisuje u log.** Ide pravo kartici (VERIFY); u log ide samo odgovor kartice (`9000`, `63Cx`, `6983`).
- **Na disk se upisuje samo:** jedno podešavanje (provera preostalih PIN pokušaja), MUP CA sertifikati u Keychain (javni, isti za sve) i PDF sa podacima, ako ga sam sačuvaš, tamo gde izabereš.
- **Nema analitike, prijavljivanja grešaka ni naloga**, ni u aplikaciji ni na sajtu.

Podaci sa kartice (ime, JMBG, fotografija) postoje samo u memoriji dok je aplikacija otvorena.

## Build

Treba: Xcode 15+, Apple Developer nalog, `brew`.

```bash
# razvoj (instalira u /Applications i pokreće)
EKARTA_TEAM_ID=TVOJ_TEAM_ID ./scripts/dev.sh

# testovi (bez čitača i bez kartice — ne troše PIN pokušaje)
EKARTA_TEAM_ID=TVOJ_TEAM_ID ./scripts/test.sh

# distribucija (Developer ID potpis + notarizacija + DMG)
xcrun notarytool store-credentials ekarta-notary --apple-id ti@primer.rs --team-id TVOJ_TEAM_ID
EKARTA_TEAM_ID=TVOJ_TEAM_ID NOTARY_PROFILE=ekarta-notary ./scripts/build.sh
```

`EKARTA_BUNDLE_ID` menja bundle ID (podrazumevano `rs.ekarta.app`; ekstenzija je `<id>.token`).

## Provera da li radi

```bash
pluginkit -m -p com.apple.ctk-tokens -v | grep ekarta   # ekstenzija registrovana
security list-smartcards                                 # kad je kartica ubačena: rs.ekarta.app.token:…
```

Zatim https://eid.gov.rs → Prijava → **Kvalifikovani elektronski sertifikat** → izaberi sertifikat za autentifikaciju → PIN.

## Rešavanje problema

- **Ekstenzija se ne pojavljuje:** aplikacija mora biti u `/Applications` i pokrenuta bar jednom. `pluginkit -e use -i rs.ekarta.app.token`.
- **Browser ne nudi sertifikat:** ⌘Q browser, izvadi/ubaci karticu. Firefox: `security.osclientcerts.autoload = true` (podrazumevano na macOS-u).
- **Log:** `log stream --predicate 'process CONTAINS "eKartaToken" OR subsystem == "com.apple.CryptoTokenKit"'`
- **PIN nije prihvaćen:** ne pokušavaj ponovo napamet — kartica se blokira posle 3 pogrešna unosa. Ekstenzija beleži odgovor kartice (PIN nikad): `log show --last 10m --predicate 'subsystem == "rs.ekarta.token" AND category == "pin"'`. `9000` = prihvaćen, `63Cx` = pogrešan (x pokušaja ostalo), `6983` = blokiran.

## Podržane kartice

Gemalto biometrijske lične karte (2014 → danas, sva 4 poznata ATR-a). Stare Apollo karte (pre 2014) nemaju sertifikate.

## Licenca

[MIT + Commons Clause](LICENSE): koristi, menjaj i deli slobodno, i u komercijalne svrhe. Jedino što nije dozvoljeno je prodaja eKarte ili proizvoda čija vrednost dolazi od nje.

Tuđi kod i materijali: [NOTICE.md](NOTICE.md). eKarta nije proizvod MUP-a ni Vlade Republike Srbije.
