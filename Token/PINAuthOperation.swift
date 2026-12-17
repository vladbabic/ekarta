// PINAuthOperation.swift
// PIN iz sistemskog prozora macOS-a → VERIFY na kartici.

import CryptoTokenKit
import Foundation
import os

private let pinLog = Logger(subsystem: "rs.ekarta.token", category: "pin")

/// VERIFY šaljemo sami, namerno BEZ `apduTemplate`.
///
/// Sa šablonom macOS sam upisuje PIN u APDU, a `pinByteOffset` računa od početka polja podataka,
/// ne od početka APDU-a. Sa pomerajem 5 je PIN "1234" stizao na karticu kao 00 00 00 00 00 31 32 33
/// (pomeren i isečen na 3 cifre): kartica je odbijala tačan PIN i trošila jedan od 3 pokušaja.
/// Bez šablona macOS samo preda PIN, a bajtove pravi `SerbianIDCard.paddedPIN` — isti na svakoj
/// verziji macOS-a i pokriveni testom. Cena: nema unosa PIN-a na čitaču sa tastaturom (PIN pad).
///
/// Pošto ne zovemo `super.finish()`, ovde radimo i ono što Apple-ov put radi usput (provereno
/// testom `testErrorsMatchApplesBuiltInPINPath`): brišemo PIN iz operacije, javljamo macOS-u
/// preostale pokušaje i označavamo karticu osetljivom posle uspeha.
final class PINAuthOperation: TKTokenSmartCardPINAuthOperation {

    /// Ključ iz kog macOS čita preostale pokušaje (`TKUserSecretTriesLeftErrorKey`; framework ga
    /// izvozi, ali ga nema u zaglavljima). Uz 0 prestaje da traži PIN.
    private static let triesLeftKey = "userSecretTriesLeft"

    /// Naša referenca na karticu. `smartCard` iz nadklase ostaje nil: on služi samo uz šablon.
    private var card: TKSmartCard?

    static func make(for card: TKSmartCard) -> PINAuthOperation {
        let operation = PINAuthOperation()
        operation.card = card
        // Format određuje samo šta sistemski prozor prihvata (4–8 cifara).
        operation.pinFormat.charset = .numeric
        operation.pinFormat.minPINLength = 4
        operation.pinFormat.maxPINLength = 8
        operation.apduTemplate = nil
        return operation
    }

    /// macOS poziva finish() tek kad korisnik unese PIN — tada sesija sa karticom više nije otvorena,
    /// a APDU van sesije ruši ekstenziju ("attempt to transmitRequest out of card session").
    override func finish() throws {
        // macOS istu operaciju koristi i za sledeći pokušaj. PIN ne sme da ostane u njoj: stari PIN
        // ne sme da ode na karticu još jednom bez novog unosa (svaki pogrešan VERIFY troši pokušaj).
        let enteredPIN = pin
        pin = nil

        // Bez kartice ili ispravnog PIN-a ne šaljemo ništa.
        guard let card, let enteredPIN, (try? SerbianIDCard.paddedPIN(enteredPIN)) != nil else {
            pinLog.error("PIN: nema PIN-a ili je neispravan, kartici nije poslato ništa")
            throw Self.tokenError(for: .pinFormat)
        }

        do {
            try card.withSession {
                let idCard = SerbianIDCard(card: card)
                // SELECT u istoj sesiji kao VERIFY: dok je prozor za PIN bio otvoren, druga aplikacija
                // je mogla da izabere drugi aplet, a kod ponovnog pokušaja macOS ne zove beginAuthFor.
                try idCard.selectApplication()
                let status = try idCard.verifyPINStatus(enteredPIN)
                // Status kartice se beleži (PIN nikad) da sledeći problem ne mora da se nagađa.
                pinLog.notice("PIN: VERIFY status \(String(format: "%04X", status), privacy: .public)")
                try SerbianIDCard.checkPINStatus(status, context: "verify")
                // Kartica je sada otključana: macOS je resetuje pre nego što je dobije drugi proces,
                // da taj proces ne bi mogao da potpisuje bez PIN-a.
                card.isSensitive = true
            }
        } catch let error as IDCardError {
            pinLog.error("PIN: \(error.localizedDescription, privacy: .public)")
            throw Self.tokenError(for: error)
        }
    }

    /// Greška kartice → signal macOS-u. `authenticationFailed` znači "pitaj PIN ponovo", osim kad je
    /// preostalo 0 pokušaja. Sve što nije do PIN-a ide kao `corruptedData`, da prozor za PIN ne bi
    /// iskakao u krug zbog greške koju nov unos ne može da reši.
    private static func tokenError(for error: IDCardError) -> NSError {
        var info: [String: Any] = [:]
        if let description = error.errorDescription { info[NSLocalizedDescriptionKey] = description }

        let code: TKError.Code
        switch error {
        case .pinIncorrect(let remaining):
            code = .authenticationFailed
            if let remaining { info[triesLeftKey] = remaining }
        case .pinBlocked:
            code = .authenticationFailed
            info[triesLeftKey] = 0
        case .pinFormat:
            code = .authenticationFailed
        default:
            code = .corruptedData
        }
        return NSError(domain: TKErrorDomain, code: code.rawValue, userInfo: info)
    }
}
