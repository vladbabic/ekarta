// TokenDriver.swift
// Ulazna tačka CryptoTokenKit ekstenzije. macOS je poziva za svaku ubačenu karticu.

import CryptoTokenKit

final class TokenDriver: TKSmartCardTokenDriver, TKSmartCardTokenDriverDelegate {

    override init() {
        super.init()
        self.delegate = self
    }

    func tokenDriver(_ driver: TKSmartCardTokenDriver,
                     createTokenFor smartCard: TKSmartCard,
                     aid AID: Data?) throws -> TKSmartCardToken {
        log.info("tokenDriver createTokenFor pozvan")
        return try Token(smartCard: smartCard, aid: AID, tokenDriver: self)
    }

    /// macOS gasi ekstenziju kad miruje, a menja je pri ažuriranju eKarte. Tada token za karticu
    /// koja je ostala u čitaču traži po ID-ju, a ne kroz ubacivanje kartice. Bez ovoga token
    /// ostaje "mrtav" (vidi se u Keychain-u, ali potpis ne radi) dok se kartica ne izvadi.
    func tokenDriver(_ driver: TKTokenDriver, tokenFor configuration: TKToken.Configuration) throws -> TKToken {
        let wanted = configuration.instanceID
        log.info("tokenFor configuration \(wanted, privacy: .public)")
        guard let manager = TKSmartCardSlotManager.default else { throw TKError(.tokenNotFound) }
        for name in manager.slotNames {
            guard let slot = manager.slotNamed(name), slot.state == .validCard,
                  let card = slot.makeSmartCard(),
                  let token = try? Token(smartCard: card, aid: nil, tokenDriver: self),
                  token.cardInstanceID == wanted
            else { continue }
            log.info("tokenFor configuration: kartica pronađena u \(name, privacy: .public)")
            return token
        }
        log.error("tokenFor configuration: kartica \(wanted, privacy: .public) nije u čitaču")
        throw TKError(.tokenNotFound)
    }
}
