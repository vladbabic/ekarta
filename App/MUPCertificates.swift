// MUPCertificates.swift
// Instalira MUP CA lanac (posrednički + root) u korisnikov Keychain.
//
// Zašto: browser nudi klijentski sertifikat samo ako macOS složi lanac do CA koji sajt traži.
// Sertifikat sa kartice izdaje "MUP Gradjani CA 4", a macOS ne može sam da ga preuzme
// (AIA link vraća redirect na PEM umesto DER). Bez lanca browser tiho ne šalje ništa i
// eUprava javi "prijavili ste se bez sertifikata".
//
// Dodaju se samo sertifikati, bez podešavanja poverenja — ne traži se lozinka i ne menja se
// kome macOS veruje za HTTPS. Svaki fajl je zaključan SHA-256 otiskom.

import CryptoKit
import Foundation
import os
import Security

enum MUPCertificates {

    private static let log = Logger(subsystem: "rs.ekarta.app", category: "ca")

    /// Ime fajla u Resources → SHA-256 (DER), proveren ručno sa ca.mup.gov.rs.
    private static let pinned: [(file: String, sha256: String)] = [
        ("MUPRootCA4", "6dca4ab9cabd18e5cb0023054316abf78c99b531b2e3aa103109afb9dfa836d4"),
        ("MUPGradjaniCA4", "0e3efeb4f77f95118d2a2d5870709c924647bbdb801cafdbe727d3f4dc354566"),
    ]

    /// Idempotentno: već instaliran sertifikat se preskače.
    static func installIfNeeded() {
        for entry in pinned {
            switch install(entry.file, sha256: entry.sha256) {
            case .success(let added):
                log.info("\(entry.file, privacy: .public): \(added ? "instaliran" : "već postoji", privacy: .public)")
            case .failure(let error):
                log.error("\(entry.file, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private static func install(_ name: String, sha256: String) -> Result<Bool, Error> {
        guard let url = Bundle.main.url(forResource: name, withExtension: "cer"),
              let der = try? Data(contentsOf: url) else {
            return .failure(CAError.missing(name))
        }
        let digest = SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
        guard digest == sha256 else { return .failure(CAError.pinMismatch(name)) }
        guard let certificate = SecCertificateCreateWithData(nil, der as CFData) else {
            return .failure(CAError.invalid(name))
        }

        let status = SecItemAdd([
            kSecClass as String: kSecClassCertificate,
            kSecValueRef as String: certificate,
        ] as CFDictionary, nil)
        switch status {
        case errSecSuccess: return .success(true)
        case errSecDuplicateItem: return .success(false)
        default: return .failure(CAError.keychain(name, status))
        }
    }

    enum CAError: LocalizedError {
        case missing(String), pinMismatch(String), invalid(String), keychain(String, OSStatus)

        var errorDescription: String? {
            switch self {
            case .missing(let n): return "\(n).cer nije u aplikaciji"
            case .pinMismatch(let n): return "\(n).cer ne odgovara očekivanom otisku"
            case .invalid(let n): return "\(n).cer nije ispravan sertifikat"
            case .keychain(let n, let s): return "\(n): Keychain greška \(s)"
            }
        }
    }
}
