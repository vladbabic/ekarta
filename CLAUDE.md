# eKarta — kontekst za Claude Code

macOS app (SwiftUI) + CryptoTokenKit smart card token extension za srpsku ličnu kartu (MUP, Gemalto čip).
Cilj: prijava na eUprava/eID/ePorezi u svim browserima bez ikakvog podešavanja.

- Projekat se generiše iz `project.yml` (XcodeGen). Ne commituj `eKarta.xcodeproj`.
- Ikonica: `Resources/ekarta.icon` (Icon Composer). `options.fileTypes.icon` u `project.yml` je obavezan — bez njega XcodeGen paket razbije na `icon.json` + PNG i aplikacija ostane bez ikonice. Xcode iz nje pravi i `ekarta.icns`, koji `scripts/build.sh` stavlja i na DMG volumen.
- Build/instalacija: `EKARTA_TEAM_ID=… ./scripts/dev.sh`.
  - Posle svakog build-a `scripts/forget-build-copies.sh` odjavljuje kopije ekstenzije van /Applications. Više registrovanih kopija + zamena aplikacije sa karticom u čitaču = mrtav token: svaki program koji traži sertifikate čeka ~30 s, sajtovi ne rade dok se kartica ne izvadi. Lek kad se desi: `pkill -f "ctkd -tw"` pa otvori eKartu.
- Protokol kartice: `Shared/SerbianIDCard.swift`. Referenca: github.com/ubavic/srb-id-pkcs11 (`src/smart-card/Card.zig`, `src/session/Session.zig`).
  - SELECT AID A000000063504B43532D3135 (PKCS#15), indeks fajl 8FFF, meta fajlovi (klasa 1=cert, 2=pub key), sertifikati zlib sa 6B zaglavlja.
  - VERIFY: 00 20 00 80 08 <PIN ASCII + 0x00 padding>. CHANGE: 00 24 00 80 10 <old8><new8>.
  - Potpis: MSE 00 22 41 B6 [80 01 00 84 02 <privFID>], pa PSO 00 2A 9E <block[0]> <block[1..]> Le=00. Sirovi RSA nad celim blokom.
- Ekstenzija podržava samo `.rsaSignatureRaw` / `.rsaEncryptionRaw`; macOS radi padding (PKCS#1 v1.5 i PSS).
- PIN iz sistemskog prozora: `Token/PINAuthOperation.swift` šalje VERIFY sam, BEZ `apduTemplate`. Sa šablonom macOS računa `pinByteOffset` od polja podataka, pa je PIN stizao pomeren i isečen — kartica je odbijala tačan PIN i trošila pokušaje (blokada posle 3).
  - Pošto ne zove `super.finish()`, sam radi ono što Apple-ov put radi usput: briše PIN iz operacije (ista operacija se koristi za sledeći pokušaj), javlja preostale pokušaje (`userSecretTriesLeft`; 0 = macOS prestaje da pita), greške koje nisu do PIN-a šalje kao `corruptedData` (inače prozor iskače u krug), posle uspeha `isSensitive = true`.
  - SELECT + VERIFY idu u ISTOJ sesiji (kod ponovnog pokušaja macOS ne zove `beginAuthFor`).
  - `isSensitive` znači: macOS resetuje karticu kad je preuzme drugi proces (reset = PIN se traži ponovo), a čitač svaki reset javi kao validCard → probing → validCard. Aplikacija zato NE čita karticu posle reseta (`App/CardReadPolicy.swift`), samo kad je kartica ubačena — inače bi je otimala ekstenziji i browser bi tražio PIN pri svakom potpisu.
- Promena PIN-a: VERIFY starog pa CHANGE (kao obe reference).
- ePorezi: eID za ePoreze nudi samo ConsentID (PURS-ova konfiguracija, `authenticators=…MFACID`), pa karticom ide samo preko SmartBox-a. `App/SmartBox/` je zamena za SmartBox 2.0.0: WebSocket na 17165/20806/65097 (prvi slobodan), samo loopback, samo `Origin: https://eporezi.purs.gov.rs` (inače bi bilo koji sajt mogao da troši PIN pokušaje). Protokol: `docs/smartbox-protocol.md`.
  - Poruke idu netaknute PURS serveru: JSON se piše ručno (`SmartBoxJSON`) da redosled ključeva i escape budu kao Gson.
  - Kartica: SELECT apleta → čitanje sertifikata → VERIFY → MSE/PSO; posle VERIFY-ja nema SELECT-a. Samo potpisni sertifikat (nonRepudiation), alias `MUP-<FID>`.
  - Potpis: enveloped XMLDSig, C14N 1.0 (libxml2), RSA-SHA256, PKCS#1 blok pravi `RSAPadding`.
- Testovi: `EKARTA_TEAM_ID=… ./scripts/test.sh` (`Tests/FakeSmartCard.swift` umesto kartice). Svaka izmena PIN koda prvo dobija test na bajtove — pogrešan bajt na pravoj kartici troši pokušaj.
- Namerno `aid: nil` u Token init i bez SELECT-a pre potpisa: ponovni SELECT apleta može da poništi PIN.
- Kod nije testiran sa pravom karticom pre prvog builda — proveri sa `log stream` (vidi README) i `security list-smartcards`.
