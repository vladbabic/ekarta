// CardReadPolicy.swift
// Kad promena stanja čitača znači "nova kartica, čitaj", a kad samo "ista kartica je resetovana".

import CryptoTokenKit

enum CardReadPolicy {

    /// Posle prihvaćenog PIN-a sesija sa karticom je osetljiva (`TKSmartCard.isSensitive`): macOS
    /// resetuje karticu kad je preuzme drugi proces, a svaki reset čitač javi kao
    /// validCard → probing → validCard (bez `.empty`, koje se vidi samo kad se kartica izvadi).
    ///
    /// Ako bismo karticu čitali posle svakog `.validCard`, sami bismo je oteli ekstenziji: sledeći
    /// potpis bi opet tražio reset i PIN, pa mi opet čitali — PIN pri svakom potpisu.
    static func isResetOfCardAlreadyRead(_ state: TKSmartCardSlot.State, cardWasRead: Bool) -> Bool {
        cardWasRead && (state == .probing || state == .validCard)
    }

    enum Event {
        case readSucceeded
        case readFailed
        /// Čitač je izvučen, vraćen ili zamenjen drugim.
        case readerChanged
        case state(TKSmartCardSlot.State)
    }

    /// Da li kartica u čitaču posle događaja i dalje važi kao pročitana.
    static func cardWasRead(after event: Event, before: Bool) -> Bool {
        switch event {
        case .readSucceeded: return true
        // Neuspelo čitanje se ponavlja kod sledećeg stanja; u promenjenom čitaču može biti druga kartica.
        case .readFailed, .readerChanged: return false
        // Reset ne menja ono što znamo o kartici.
        case .state(.probing), .state(.validCard): return before
        // Kartica je izvađena, čitača nema ili kartica ne odgovara.
        case .state: return false
        }
    }
}
