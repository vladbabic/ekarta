// PINAuthOperationTests.swift
// Šta TAČNO stiže na karticu kad korisnik unese PIN u sistemski prozor macOS-a, i šta macOS
// sazna iz odgovora. Pogrešan bajt ovde = kartica vidi pogrešan PIN i troši jedan od 3 pokušaja.

import CryptoTokenKit
import XCTest

final class PINAuthOperationTests: XCTestCase {

    /// SELECT PKCS#15 apleta (AID A000000063504B43532D3135), u istoj sesiji neposredno pre VERIFY-ja.
    private let select = "00 A4 04 00 0C A0 00 00 00 63 50 4B 43 53 2D 31 35 FF"
    /// Ključ iz kog macOS čita preostale pokušaje (TKUserSecretTriesLeftErrorKey).
    private let triesLeftKey = "userSecretTriesLeft"

    private struct Outcome {
        /// APDU-ovi poslati kartici, kao heks.
        let sent: [String]
        let error: NSError?
        let card: FakeSmartCard
        let operation: PINAuthOperation
    }

    /// Simulira macOS: upiše PIN u operaciju i pozove finish(). Kartica na SELECT odgovara sa
    /// `selectAnswers`, a na VERIFY sa `cardAnswers`.
    private func enter(_ pin: String?, cardAnswers response: [UInt8] = [0x90, 0x00],
                       selectAnswers: [UInt8] = [0x90, 0x00]) -> Outcome {
        let card = FakeSmartCard()
        card.scriptedResponses = [Data(selectAnswers), Data(response)]
        let operation = PINAuthOperation.make(for: card)
        operation.pin = pin

        var failure: NSError?
        do { try operation.finish() } catch { failure = error as NSError }

        XCTAssertEqual(card.openSessions, 0, "sesija sa karticom mora ostati zatvorena")
        return Outcome(sent: card.sentHex, error: failure, card: card, operation: operation)
    }

    private func assertError(_ outcome: Outcome, is code: TKError.Code,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(outcome.error?.domain, TKErrorDomain, file: file, line: line)
        XCTAssertEqual(outcome.error?.code, code.rawValue, file: file, line: line)
    }

    // MARK: Bajtovi na žici
    // VERIFY: 00 20 00 80 08 <PIN ASCII, levo poravnat, dopunjen 0x00 do 8 bajtova>
    // (isto kao srb-id-pkcs11 `PaddedPin` i Baš Čelik `PadPin`).

    func testFourDigitPINIsLeftAlignedAndZeroPadded() {
        let outcome = enter("1234")
        XCTAssertEqual(outcome.sent, [select, "00 20 00 80 08 31 32 33 34 00 00 00 00"])
        XCTAssertNil(outcome.error)
    }

    func testSixDigitPIN() {
        XCTAssertEqual(enter("123456").sent, [select, "00 20 00 80 08 31 32 33 34 35 36 00 00"])
    }

    func testEightDigitPINFillsTheWholeBlock() {
        let outcome = enter("12345678")
        XCTAssertEqual(outcome.sent, [select, "00 20 00 80 08 31 32 33 34 35 36 37 38"])
        XCTAssertNil(outcome.error)
    }

    /// Sa šablonom macOS sam upisuje PIN u APDU — i to na pogrešno mesto. Šablona ne sme biti.
    func testSystemIsNotAskedToFormatThePIN() {
        let operation = PINAuthOperation.make(for: FakeSmartCard())
        XCTAssertNil(operation.apduTemplate)
        XCTAssertNil(operation.smartCard)
    }

    // MARK: Aplet
    // Dok je prozor za PIN otvoren, druga aplikacija može da izabere drugi aplet; a kod ponovnog
    // pokušaja macOS ne zove beginAuthFor. Zato SELECT ide u istu sesiju kao VERIFY.

    func testFailedSelectSendsNoPIN() {
        let outcome = enter("1234", selectAnswers: [0x6A, 0x82])
        XCTAssertEqual(outcome.sent, [select], "bez izabranog apleta PIN ne sme da ode na karticu")
        assertError(outcome, is: .corruptedData)
    }

    // MARK: Odgovori kartice → šta macOS radi dalje
    // authenticationFailed (-5) = macOS ponovo traži PIN, osim kad je preostalo 0 pokušaja.

    func testWrongPINReportsRemainingAttempts() {
        let outcome = enter("1234", cardAnswers: [0x63, 0xC2])
        assertError(outcome, is: .authenticationFailed)
        XCTAssertEqual(outcome.error?.userInfo[triesLeftKey] as? Int, 2)
        XCTAssertEqual(outcome.error?.localizedDescription, "Pogrešan PIN. Preostalo pokušaja: 2.")
        XCTAssertEqual(outcome.sent.count, 2, "jedan unos PIN-a = jedan SELECT i tačno jedan VERIFY")
    }

    /// Sa 0 preostalih pokušaja macOS prestaje da traži PIN; bez toga bi prozor iskakao zauvek.
    func testBlockedPINStopsThePrompt() {
        for answer: [UInt8] in [[0x69, 0x83], [0x63, 0xC0]] {
            let outcome = enter("1234", cardAnswers: answer)
            assertError(outcome, is: .authenticationFailed)
            XCTAssertEqual(outcome.error?.userInfo[triesLeftKey] as? Int, 0)
            XCTAssertEqual(outcome.error?.localizedDescription,
                           "PIN je blokiran. Deblokada se radi u policijskoj upravi.")
        }
    }

    /// Greška koja nije do PIN-a (pogrešan aplet, kvar) ne sme da traži PIN ponovo.
    func testUnrelatedCardErrorDoesNotAskForThePINAgain() {
        for answer: [UInt8] in [[0x6A, 0x88], [0x6D, 0x00], [0x69, 0x82]] {
            let outcome = enter("1234", cardAnswers: answer)
            assertError(outcome, is: .corruptedData)
            XCTAssertNil(outcome.error?.userInfo[triesLeftKey])
        }
    }

    /// Isti odgovori kartice kroz Apple-ov ugrađeni put (šablon, pomeraj 0) i kroz naš moraju da
    /// daju macOS-u isti signal: kod greške i broj preostalih pokušaja.
    func testErrorsMatchApplesBuiltInPINPath() {
        for answer: [UInt8] in [[0x63, 0xC2], [0x63, 0xC1], [0x63, 0xC0], [0x69, 0x83], [0x6A, 0x88], [0x6D, 0x00]] {
            let card = FakeSmartCard()
            card.response = Data(answer)
            let apple = TKTokenSmartCardPINAuthOperation()
            apple.smartCard = card
            apple.apduTemplate = Data([0x00, 0x20, 0x00, 0x80, 0x08] + [UInt8](repeating: 0x00, count: 8))
            apple.pinByteOffset = 0
            apple.pin = "1234"
            var appleError: NSError?
            do { try card.withSession { try apple.finish() } } catch { appleError = error as NSError }

            let ours = enter("1234", cardAnswers: answer).error
            let status = answer.map { String(format: "%02X", $0) }.joined()
            XCTAssertNotNil(appleError, status)
            XCTAssertEqual(ours?.domain, appleError?.domain, status)
            XCTAssertEqual(ours?.code, appleError?.code, status)
            XCTAssertEqual(ours?.userInfo[triesLeftKey] as? Int, appleError?.userInfo[triesLeftKey] as? Int, status)
        }
    }

    // MARK: Posle unosa

    /// macOS istu operaciju koristi za sledeći pokušaj. PIN ne sme da ostane u njoj: drugi finish()
    /// bez novog unosa ne sme da pošalje stari PIN još jednom (svaki pogrešan VERIFY troši pokušaj).
    func testPINIsWipedAndNeverSentTwice() {
        let outcome = enter("1234", cardAnswers: [0x63, 0xC2])
        XCTAssertNil(outcome.operation.pin)
        XCTAssertThrowsError(try outcome.operation.finish())
        XCTAssertEqual(outcome.card.sentHex.count, 2, "drugi finish() bez novog PIN-a ne šalje ništa")

        XCTAssertNil(enter("1234").operation.pin, "PIN se briše i posle uspeha")
    }

    /// Posle prihvaćenog PIN-a kartica je "osetljiva": macOS je resetuje pre nego što je dobije drugi
    /// proces, da taj proces ne bi potpisivao bez PIN-a.
    func testAcceptedPINMarksTheCardSensitive() {
        XCTAssertTrue(enter("1234").card.isSensitive)
        XCTAssertFalse(enter("1234", cardAnswers: [0x63, 0xC2]).card.isSensitive)
    }

    // MARK: Ništa ne ide na karticu bez ispravnog PIN-a

    func testMissingPINSendsNothing() {
        let outcome = enter(nil)
        assertError(outcome, is: .authenticationFailed)
        XCTAssertEqual(outcome.sent, [])
    }

    func testMalformedPINSendsNothing() {
        for pin in ["", "123", "123456789", "12a4", "12 4", "１２３４"] {
            let outcome = enter(pin)
            assertError(outcome, is: .authenticationFailed)
            XCTAssertEqual(outcome.sent, [], "PIN \"\(pin)\" ne sme da stigne do kartice")
        }
    }
}
