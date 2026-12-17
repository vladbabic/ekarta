// Token.swift
// Predstavlja ubačenu ličnu kartu. Sertifikati i ključevi sa kartice se objavljuju u Keychain-u,
// pa ih Safari, Chrome, Edge i Firefox (osclientcerts) vide bez ikakvog podešavanja.

import CryptoKit
import CryptoTokenKit
import Foundation
import Security
import os

let log = Logger(subsystem: "rs.ekarta.token", category: "token")

final class Token: TKSmartCardToken, TKTokenDelegate {

    static let pinConstraint = "PIN"

    /// Stabilan ID tokena (heš prvog sertifikata). Po njemu macOS traži token posle restarta ekstenzije.
    let cardInstanceID: String

    init(smartCard: TKSmartCard, aid AID: Data?, tokenDriver: TKSmartCardTokenDriver) throws {
        let atr = smartCard.slot.atr?.bytes
        let atrHex = atr.map { $0.map { String(format: "%02X", $0) }.joined() } ?? "nil"
        let knownATR = SerbianIDCard.isSupported(atr: atr)
        log.info("createToken: ATR=\(atrHex, privacy: .public) known=\(knownATR, privacy: .public)")

        // ATR je samo nagoveštaj: u ekstenziji slot.atr može biti nil ili drugačiji, pa pravu
        // odluku donosi SELECT PKCS#15 apleta. Nepoznata kartica → tokenNotFound (bez štete).
        let card = SerbianIDCard(card: smartCard)
        let certificates: [CardCertificate]
        do {
            certificates = try smartCard.withSession {
                try card.selectApplication()
                return try card.readCertificates()
            }
        } catch {
            log.error("createToken: kartica odbijena: \(String(describing: error), privacy: .public)")
            throw knownATR ? error : TKError(.tokenNotFound)
        }
        log.info("createToken: pročitano \(certificates.count, privacy: .public) sertifikata")
        guard !certificates.isEmpty else { throw TKError(.objectNotFound) }

        // Stabilan ID tokena = heš prvog sertifikata (isti za istu karticu)
        let digest = SHA256.hash(data: certificates[0].der)
        let instanceID = digest.prefix(10).map { String(format: "%02x", $0) }.joined()
        cardInstanceID = instanceID

        // aid: nil — namerno. Ponovni SELECT aplikacije može da poništi već unet PIN.
        super.init(smartCard: smartCard, aid: nil, instanceID: instanceID, tokenDriver: tokenDriver)
        self.delegate = self

        var items: [TKTokenKeychainItem] = []
        for cert in certificates {
            guard let secCert = cert.secCertificate,
                  let certItem = TKTokenKeychainCertificate(certificate: secCert, objectID: cert.certificateFID)
            else { continue }
            certItem.label = cert.commonName
            items.append(certItem)

            guard let keyFID = cert.privateKeyFID,
                  let keyItem = TKTokenKeychainKey(certificate: secCert, objectID: keyFID)
            else { continue }
            keyItem.label = cert.commonName
            keyItem.keyType = kSecAttrKeyTypeRSA as String
            keyItem.keySizeInBits = cert.keySizeBits
            keyItem.canSign = true
            keyItem.canDecrypt = cert.canDecrypt
            keyItem.canPerformKeyExchange = false
            // Ne nudi "uparivanje kartice za login na Mac" — ovo je samo za portale.
            keyItem.isSuitableForLogin = false
            keyItem.constraints = [
                NSNumber(value: TKTokenOperation.signData.rawValue): Token.pinConstraint,
                NSNumber(value: TKTokenOperation.decryptData.rawValue): Token.pinConstraint,
            ]
            items.append(keyItem)
        }
        keychainContents?.fill(with: items)
    }

    func createSession(_ token: TKToken) throws -> TKTokenSession {
        let session = TokenSession(token: self)
        session.delegate = session
        return session
    }
}
