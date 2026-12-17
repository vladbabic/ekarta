// CardReadPolicyTests.swift
// Kad aplikacija sme da čita karticu: kad je ubačena, ne posle svakog reseta.

import CryptoTokenKit
import XCTest

final class CardReadPolicyTests: XCTestCase {

    private let afterReset: [TKSmartCardSlot.State] = [.probing, .validCard]

    /// Tek ubačena kartica još nije pročitana — čitamo je.
    func testNewlyInsertedCardIsRead() {
        for state in afterReset {
            XCTAssertFalse(CardReadPolicy.isResetOfCardAlreadyRead(state, cardWasRead: false))
        }
    }

    /// Posle prihvaćenog PIN-a macOS resetuje karticu kad je preuzme drugi proces; čitač tada javi
    /// validCard → probing → validCard. Novo čitanje bi karticu otelo ekstenziji i pokrenulo sledeći
    /// reset, pa bi browser tražio PIN pri svakom potpisu.
    func testResetOfACardAlreadyReadIsLeftAlone() {
        for state in afterReset {
            XCTAssertTrue(CardReadPolicy.isResetOfCardAlreadyRead(state, cardWasRead: true))
        }
    }

    // MARK: Kad kartica prestaje da važi kao pročitana
    // Ako bi oznaka preživela promenu čitača ili neuspelo čitanje, sledeće `.validCard` bi bilo
    // preskočeno: aplikacija bi ostala bez podataka ili prikazivala podatke prethodne kartice.

    func testSuccessfulReadMarksTheCardAsRead() {
        XCTAssertTrue(CardReadPolicy.cardWasRead(after: .readSucceeded, before: false))
    }

    func testFailedReadIsRetriedOnTheNextState() {
        XCTAssertFalse(CardReadPolicy.cardWasRead(after: .readFailed, before: true))
    }

    /// Čitač izvučen i vraćen (ili drugi čitač): u njemu može biti druga kartica.
    func testReaderChangeForgetsTheCard() {
        XCTAssertFalse(CardReadPolicy.cardWasRead(after: .readerChanged, before: true))
    }

    func testCardRemovalOrFaultForgetsTheCard() {
        for state: TKSmartCardSlot.State in [.missing, .empty, .muteCard] {
            XCTAssertFalse(CardReadPolicy.cardWasRead(after: .state(state), before: true))
        }
    }

    func testResetKeepsWhatWeKnowAboutTheCard() {
        for state in afterReset {
            XCTAssertTrue(CardReadPolicy.cardWasRead(after: .state(state), before: true))
            XCTAssertFalse(CardReadPolicy.cardWasRead(after: .state(state), before: false))
        }
    }

    /// Vađenje kartice, čitača ili kartica koja ne odgovara nikad se ne preskaču.
    func testRemovalAndFaultsAreNeverIgnored() {
        for state: TKSmartCardSlot.State in [.missing, .empty, .muteCard] {
            for cardWasRead in [true, false] {
                XCTAssertFalse(CardReadPolicy.isResetOfCardAlreadyRead(state, cardWasRead: cardWasRead))
            }
        }
    }
}
