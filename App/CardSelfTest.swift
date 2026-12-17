// CardSelfTest.swift
// "Proveri karticu": pravi potpis ključem za autentifikaciju istim putem kojim ide browser
// (Keychain → CryptoTokenKit → naša ekstenzija → kartica), pa ga proverava javnim ključem.
// Ako ovo prođe, kartica + PIN + ekstenzija sigurno rade za prijavu na eUpravu.

import Foundation
import Security

enum SelfTestState: Equatable {
    case idle
    case running
    case passed(certificateName: String)
    case cancelled
    case failed(String)
}

enum CardSelfTest {

    /// TLS 1.2 klijenti potpisuju PKCS#1 v1.5, TLS 1.3 traži PSS — proveravamo oba.
    private static let algorithms: [(SecKeyAlgorithm, String)] = [
        (.rsaSignatureDigestPKCS1v15SHA256, "PKCS#1 v1.5 (TLS 1.2)"),
        (.rsaSignatureDigestPSSSHA256, "PSS (TLS 1.3)"),
    ]

    /// Blokira dok korisnik ne unese PIN u sistemskom prozoru — zovi van glavne niti.
    static func run(tokenID: String) -> SelfTestState {
        guard let (identity, label) = authIdentity(tokenID: tokenID) else {
            return .failed("macOS ne vidi sertifikat za autentifikaciju sa kartice. Izvadi i ponovo ubaci karticu.")
        }
        var privateKey: SecKey?
        var certificate: SecCertificate?
        guard SecIdentityCopyPrivateKey(identity, &privateKey) == errSecSuccess, let privateKey,
              SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess, let certificate,
              let publicKey = SecCertificateCopyKey(certificate)
        else {
            return .failed("Ne mogu da pročitam ključ sa kartice.")
        }

        // Browser nudi sertifikat samo ako macOS može da složi lanac do CA koji sajt prihvata.
        // Bez "MUP Gradjani CA" u Keychain-u browser tiho ne pošalje ništa ("bez sertifikata").
        MUPCertificates.installIfNeeded()
        guard chainLength(certificate) >= 3 else {
            return .failed("macOS ne može da poveže sertifikat sa MUP CA, pa ga browser neće ponuditi. Izdavač kartice nije među podržanim MUP CA — javi nam ovu grešku.")
        }

        let digest = randomDigest()
        for (algorithm, name) in algorithms {
            var error: Unmanaged<CFError>?
            guard let signature = SecKeyCreateSignature(privateKey, algorithm, digest as CFData, &error) as Data? else {
                return describe(error?.takeRetainedValue(), step: name)
            }
            guard SecKeyVerifySignature(publicKey, algorithm, digest as CFData, signature as CFData, nil) else {
                return .failed("Kartica je vratila neispravan potpis (\(name)). Prijava neće raditi — javi nam ovu grešku.")
            }
        }
        return .passed(certificateName: label)
    }

    // MARK: Pomoćno

    private static func authIdentity(tokenID: String) -> (SecIdentity, String)? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassIdentity,
            kSecAttrTokenID as String: tokenID,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnRef as String: true,
            kSecReturnAttributes as String: true,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]] else { return nil }

        let candidates: [(SecIdentity, String)] = items.compactMap { item in
            guard let ref = item[kSecValueRef as String] else { return nil }
            let label = item[kSecAttrLabel as String] as? String ?? ""
            return ((ref as! SecIdentity), label)
        }
        // Kartica imenuje sertifikate "<IME> <JMBG> Auth" / "… Sign".
        return candidates.first { $0.1.hasSuffix("Auth") }
            ?? candidates.first { !$0.1.hasSuffix("Sign") }
    }

    /// Koliko sertifikata macOS uspe da složi u lanac (kartica → posrednički CA → root).
    private static func chainLength(_ certificate: SecCertificate) -> Int {
        var trust: SecTrust?
        guard SecTrustCreateWithCertificates(certificate, SecPolicyCreateSSL(false, nil), &trust) == errSecSuccess,
              let trust else { return 0 }
        SecTrustSetNetworkFetchAllowed(trust, false)
        _ = SecTrustEvaluateWithError(trust, nil) // ishod nebitan: root ne mora biti "trusted" za klijentski sertifikat
        return (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.count ?? 1
    }

    private static func randomDigest() -> Data {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes)
    }

    /// LocalAuthentication kodovi za otkazan prozor: userCancel, systemCancel, appCancel.
    private static let laCancelCodes: Set<Int> = [-2, -4, -9]

    static func describe(_ error: CFError?, step: String) -> SelfTestState {
        guard let error else { return .failed("Potpis nije uspeo (\(step)).") }
        let ns = error as Error as NSError
        if ns.domain == "com.apple.LocalAuthentication", laCancelCodes.contains(ns.code) {
            return .cancelled
        }
        switch ns.code {
        case Int(errSecUserCanceled):
            return .cancelled
        case Int(errSecAuthFailed):
            return .failed("PIN nije prihvaćen. Pažnja: posle 3 pogrešna pokušaja PIN se blokira.")
        default:
            return .failed("Potpis nije uspeo (\(step)): \(ns.localizedDescription) [\(ns.domain) \(ns.code)]")
        }
    }
}
