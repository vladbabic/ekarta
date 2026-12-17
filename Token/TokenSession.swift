// TokenSession.swift
// PIN (sistemski prozor macOS-a) + RSA potpis/dekripcija na kartici.
// Kartica radi "sirovi" RSA; macOS sam pravi PKCS#1 v1.5 i PSS padding (TLS 1.2 i 1.3 rade).

import CryptoTokenKit
import Foundation

final class TokenSession: TKSmartCardTokenSession, TKTokenSessionDelegate {

    // MARK: PIN

    func tokenSession(_ session: TKTokenSession,
                      beginAuthFor operation: TKTokenOperation,
                      constraint: Any) throws -> TKTokenAuthOperation {
        guard (constraint as? String) == Token.pinConstraint else {
            throw TKError(.badParameter)
        }

        // Osiguraj da je PKCS#15 aplikacija selektovana pre VERIFY (druga aplikacija je mogla da je promeni).
        let card = SerbianIDCard(card: smartCard)
        try smartCard.withSession { try card.selectApplication() }

        return PINAuthOperation.make(for: smartCard)
    }

    // MARK: Podržani algoritmi

    func tokenSession(_ session: TKTokenSession,
                      supports operation: TKTokenOperation,
                      keyObjectID: Any,
                      algorithm: TKTokenKeyAlgorithm) -> Bool {
        guard let key = try? session.token.keychainContents?.key(forObjectID: keyObjectID) else {
            return false
        }
        switch operation {
        case .signData:
            return key.canSign && algorithm.isAlgorithm(.rsaSignatureRaw)
        case .decryptData:
            return key.canDecrypt && algorithm.isAlgorithm(.rsaEncryptionRaw)
        default:
            return false
        }
    }

    // MARK: Operacije

    func tokenSession(_ session: TKTokenSession,
                      sign dataToSign: Data,
                      keyObjectID: Any,
                      algorithm: TKTokenKeyAlgorithm) throws -> Data {
        try rawOperation(dataToSign, keyObjectID: keyObjectID, decrypt: false)
    }

    func tokenSession(_ session: TKTokenSession,
                      decrypt ciphertext: Data,
                      keyObjectID: Any,
                      algorithm: TKTokenKeyAlgorithm) throws -> Data {
        try rawOperation(ciphertext, keyObjectID: keyObjectID, decrypt: true)
    }

    private func rawOperation(_ input: Data, keyObjectID: Any, decrypt: Bool) throws -> Data {
        guard let keyFID = keyObjectID as? Data,
              let key = try token.keychainContents?.key(forObjectID: keyObjectID)
        else { throw TKError(.objectNotFound) }

        let keyBytes = key.keySizeInBits / 8
        guard input.count <= keyBytes else { throw TKError(.badParameter) }
        let block = Data(count: keyBytes - input.count) + input

        let card = SerbianIDCard(card: smartCard)
        do {
            return try smartCard.withSession {
                try card.rawRSA(privateKeyFID: keyFID, block: block, decrypt: decrypt)
            }
        } catch IDCardError.authenticationNeeded {
            // Kartica traži (ponovni) PIN — macOS će pozvati beginAuthFor i pitati korisnika.
            throw TKError(.authenticationNeeded)
        } catch IDCardError.status(_, _) {
            // Možda je druga aplikacija promenila selektovani aplet; posle novog SELECT-a treba PIN ponovo.
            try? smartCard.withSession { try card.selectApplication() }
            throw TKError(.authenticationNeeded)
        }
    }
}
