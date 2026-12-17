// ChangePINTests.swift
// Promena PIN-a iz aplikacije: šta TAČNO stiže na karticu i kako se njeni odgovori tumače.

import CryptoTokenKit
import XCTest

final class ChangePINTests: XCTestCase {

    private let verify1234 = "00 20 00 80 08 31 32 33 34 00 00 00 00"
    private let change1234To5678 = "00 24 00 80 10 31 32 33 34 00 00 00 00 35 36 37 38 00 00 00 00"

    private struct Outcome {
        let sent: [String]
        let error: IDCardError?
    }

    /// Isto što radi `CardMonitor.changePIN`: sesija, pa promena PIN-a. Odgovori kartice idu redom.
    private func change(old: String, new: String, cardAnswers: [[UInt8]]) -> Outcome {
        let card = FakeSmartCard()
        card.scriptedResponses = cardAnswers.map { Data($0) }
        var failure: IDCardError?
        do {
            try card.withSession { try SerbianIDCard(card: card).changePIN(old: old, new: new) }
        } catch let error as IDCardError {
            failure = error
        } catch {
            XCTFail("neočekivana greška: \(error)")
        }
        return Outcome(sent: card.sentHex, error: failure)
    }

    // Kartica prima CHANGE REFERENCE DATA tek posle VERIFY starog PIN-a
    // (srb-id-pkcs11 `Session.setPin`, Baš Čelik `ChangePin`).

    func testOldPINIsVerifiedBeforeTheChange() {
        let outcome = change(old: "1234", new: "5678", cardAnswers: [[0x90, 0x00], [0x90, 0x00]])
        XCTAssertEqual(outcome.sent, [verify1234, change1234To5678])
        XCTAssertNil(outcome.error)
    }

    func testWrongOldPINStopsBeforeTheChange() {
        let outcome = change(old: "1234", new: "5678", cardAnswers: [[0x63, 0xC2]])
        XCTAssertEqual(outcome.sent, [verify1234], "posle odbijenog VERIFY-ja ništa više ne ide na karticu")
        XCTAssertEqual(outcome.error?.errorDescription, "Pogrešan PIN. Preostalo pokušaja: 2.")
    }

    func testBlockedPINStopsBeforeTheChange() {
        let outcome = change(old: "1234", new: "5678", cardAnswers: [[0x69, 0x83]])
        XCTAssertEqual(outcome.sent, [verify1234])
        XCTAssertEqual(outcome.error?.errorDescription, "PIN je blokiran. Deblokada se radi u policijskoj upravi.")
    }

    /// Neispravan novi PIN se odbija pre slanja ičega: ne sme da potroši VERIFY starog.
    func testMalformedPINSendsNothing() {
        for (old, new) in [("1234", "12"), ("1234", "12a45"), ("12", "5678"), ("1234", "123456789")] {
            let outcome = change(old: old, new: new, cardAnswers: [])
            XCTAssertEqual(outcome.sent, [], "\(old) → \(new)")
            XCTAssertEqual(outcome.error?.errorDescription, "PIN mora imati od 4 do 8 cifara.")
        }
    }

    /// Status koji ne govori ništa o PIN-u ne sme da se prikaže kao "Pogrešan PIN",
    /// a iz poruke se vidi koja komanda je odbijena.
    func testUnrelatedCardErrorIsNotReportedAsWrongPIN() {
        let atChange = change(old: "1234", new: "5678", cardAnswers: [[0x90, 0x00], [0x6A, 0x88]])
        XCTAssertEqual(atChange.sent, [verify1234, change1234To5678])
        XCTAssertEqual(atChange.error?.errorDescription, "Kartica je vratila grešku 0x6A88 (change pin).")

        let atVerify = change(old: "1234", new: "5678", cardAnswers: [[0x6A, 0x88]])
        XCTAssertEqual(atVerify.sent, [verify1234])
        XCTAssertEqual(atVerify.error?.errorDescription, "Kartica je vratila grešku 0x6A88 (verify).")
    }

    /// 63xx bez brojača i dalje znači da provera PIN-a nije uspela (pokušaj je potrošen),
    /// samo kartica ne kaže koliko ih je ostalo. Isto tumače srb-id-pkcs11 i Baš Čelik.
    func testFailedVerificationWithoutCounterIsStillAWrongPIN() {
        let outcome = change(old: "1234", new: "5678", cardAnswers: [[0x63, 0x00]])
        XCTAssertEqual(outcome.sent, [verify1234])
        XCTAssertEqual(outcome.error?.errorDescription, "Pogrešan PIN.")
    }
}
