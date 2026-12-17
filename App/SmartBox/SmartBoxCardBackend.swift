// SmartBoxCardBackend.swift
// Prava kartica iza SmartBox protokola: lična karta u čitaču koji prati CardMonitor.
// Redosled komandi je isti kao kod prijave preko browsera: SELECT apleta, čitanje sertifikata,
// VERIFY, pa tek onda MSE/PSO — posle VERIFY-ja nema ponovnog SELECT-a apleta (poništio bi PIN).

import CryptoKit
import CryptoTokenKit
import Foundation

/// Čitač i kartica koje vidi CardMonitor, dostupni sa bilo koje niti (SmartBox radi van main-a).
final class SmartBoxCardSource: @unchecked Sendable {
    private let lock = NSLock()
    private var slot: TKSmartCardSlot?

    func update(_ slot: TKSmartCardSlot?) {
        lock.lock(); defer { lock.unlock() }
        self.slot = slot
    }

    /// Čitač u kome je podržana lična karta.
    var supportedSlot: TKSmartCardSlot? {
        lock.lock(); defer { lock.unlock() }
        guard let slot, slot.state == .validCard, SerbianIDCard.isSupported(atr: slot.atr?.bytes) else { return nil }
        return slot
    }
}

final class SmartBoxCardBackend: SmartBoxCard {

    enum Failure: LocalizedError {
        case noCard
        case unknownCertificate
        var errorDescription: String? {
            switch self {
            case .noCard: return "U čitaču nema lične karte."
            case .unknownCertificate: return "Sertifikat više nije na kartici."
            }
        }
    }

    private let source: SmartBoxCardSource

    init(source: SmartBoxCardSource) {
        self.source = source
    }

    var terminalName: String? { source.supportedSlot?.name }

    func certificates(pin: String) throws -> [SmartBoxCertificate] {
        let certificates = try withVerifiedCard(pin: pin) { idCard, certificates in certificates }
        return Self.usable(certificates).map { cert in
            SmartBoxCertificate(alias: Self.alias(cert),
                                name: CertificateInfo(der: cert.der).map(\.holderName) ?? cert.commonName)
        }
    }

    func sign(message: Data, alias: String, pin: String) throws -> (signature: Data, certificate: Data) {
        // Format PIN-a i blok za potpis se proveravaju pre VERIFY-ja: greška ne sme da potroši pokušaj.
        try withVerifiedCard(pin: pin, prepare: { certificates in
            guard let cert = Self.usable(certificates).first(where: { Self.alias($0) == alias }),
                  let key = cert.privateKeyFID
            else { throw Failure.unknownCertificate }
            return (cert, key, try RSAPadding.pkcs1SHA256(message: message, modulusBytes: cert.keySizeBits / 8))
        }) { idCard, prepared in
            let signature = try idCard.rawRSA(privateKeyFID: prepared.1, block: prepared.2, decrypt: false)
            return (signature, prepared.0.der)
        }
    }

    // MARK: Pomoćno

    /// Kao SmartBox: samo potpisni sertifikat (nonRepudiation) koji je trenutno važeći.
    static func usable(_ certificates: [CardCertificate], now: Date = Date()) -> [CardCertificate] {
        certificates.filter { cert in
            cert.isSigningCertificate && cert.privateKeyFID != nil
                && (CertificateInfo(der: cert.der)?.isValid(at: now) ?? false)
        }
    }

    /// Stranica nam alias samo vraća; FID sertifikata je stabilan za istu karticu.
    static func alias(_ cert: CardCertificate) -> String {
        "MUP-" + cert.certificateFID.map { String(format: "%02X", $0) }.joined()
    }

    private func withVerifiedCard<T>(pin: String,
                                     _ body: @escaping (SerbianIDCard, [CardCertificate]) throws -> T) throws -> T {
        try withVerifiedCard(pin: pin, prepare: { $0 }, body)
    }

    /// `TKSmartCard.withSession` traži @escaping zatvaranje, iako ga izvrši odmah.
    private func withVerifiedCard<P, T>(pin: String, prepare: @escaping ([CardCertificate]) throws -> P,
                                        _ body: @escaping (SerbianIDCard, P) throws -> T) throws -> T {
        _ = try SerbianIDCard.paddedPIN(pin)
        guard let card = source.supportedSlot?.makeSmartCard() else { throw Failure.noCard }
        let idCard = SerbianIDCard(card: card)
        // Posle VERIFY-ja kartica je otključana: macOS je resetuje pre nego što je preuzme drugi proces.
        card.isSensitive = true
        return try card.withSession {
            try idCard.selectApplication()
            let prepared = try prepare(try idCard.readCertificates())
            try idCard.verifyPIN(pin)
            return try body(idCard, prepared)
        }
    }
}

/// RSASSA-PKCS1-v1_5 sa SHA-256: blok veličine ključa za sirovu RSA operaciju na kartici.
enum RSAPadding {
    /// DigestInfo zaglavlje za SHA-256 (RFC 8017, 9.2 napomena 1).
    static let sha256DigestInfo = Data([0x30, 0x31, 0x30, 0x0D, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03,
                                        0x04, 0x02, 0x01, 0x05, 0x00, 0x04, 0x20])

    struct KeyTooSmall: Error {}

    static func pkcs1SHA256(message: Data, modulusBytes: Int) throws -> Data {
        let t = sha256DigestInfo + Data(SHA256.hash(data: message))
        guard modulusBytes >= t.count + 11 else { throw KeyTooSmall() }
        return Data([0x00, 0x01]) + Data(repeating: 0xFF, count: modulusBytes - t.count - 3) + Data([0x00]) + t
    }
}
