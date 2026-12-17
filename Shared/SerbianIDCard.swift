// SerbianIDCard.swift
// Komunikacija sa čipom srpske lične karte (Gemalto, MUP RS) preko CryptoTokenKit-a.
//
// Protokol je preuzet iz open-source projekta srb-id-pkcs11 (Nikola Ubavić, Unlicense / public domain):
// https://github.com/ubavic/srb-id-pkcs11
//
// Koristi ga i CryptoTokenKit ekstenzija (prijava u browseru) i glavna aplikacija (status, PIN).
// Sve metode osim statičkih moraju da se pozivaju unutar `TKSmartCard` sesije (withSession / beginSession).

import CryptoTokenKit
import Foundation
import Security
import Compression

// MARK: - Greške

public enum IDCardError: LocalizedError {
    case unsupportedCard
    case status(UInt16, String)
    case malformed(String)
    case pinFormat
    case pinIncorrect(remainingAttempts: Int?)
    case pinBlocked
    case authenticationNeeded

    public var errorDescription: String? {
        switch self {
        case .unsupportedCard:
            return "Kartica nije podržana (nije Gemalto lična karta MUP-a)."
        case .status(let sw, let context):
            return String(format: "Kartica je vratila grešku 0x%04X (%@).", sw, context)
        case .malformed(let what):
            return "Neispravni podaci na kartici: \(what)."
        case .pinFormat:
            return "PIN mora imati od 4 do 8 cifara."
        case .pinIncorrect(let remaining):
            if let r = remaining { return "Pogrešan PIN. Preostalo pokušaja: \(r)." }
            return "Pogrešan PIN."
        case .pinBlocked:
            return "PIN je blokiran. Deblokada se radi u policijskoj upravi."
        case .authenticationNeeded:
            return "Potreban je PIN."
        }
    }
}

// MARK: - Model

public struct CardCertificate: Identifiable {
    public var id: Data { certificateFID }
    /// 2 bajta — ime fajla sertifikata na kartici
    public let certificateFID: Data
    /// 2 bajta — ime fajla privatnog ključa na kartici (nil ako sertifikat nema par)
    public let privateKeyFID: Data?
    public let der: Data
    public let keySizeBits: Int
    public let canDecrypt: Bool

    public var secCertificate: SecCertificate? {
        SecCertificateCreateWithData(nil, der as CFData)
    }

    public var commonName: String {
        guard let c = secCertificate else { return "Sertifikat" }
        var cn: CFString?
        if SecCertificateCopyCommonName(c, &cn) == errSecSuccess, let cn { return cn as String }
        return (SecCertificateCopySubjectSummary(c) as String?) ?? "Sertifikat"
    }

    /// Kvalifikovani (potpisni) vs. autentifikacioni sertifikat — heuristika po KeyUsage ekstenziji.
    public var isSigningCertificate: Bool {
        guard let c = secCertificate,
              let values = SecCertificateCopyValues(c, [kSecOIDKeyUsage] as CFArray, nil) as? [String: Any],
              let ku = values[kSecOIDKeyUsage as String] as? [String: Any],
              let bits = ku[kSecPropertyKeyValue as String] as? NSNumber
        else { return false }
        // Bit 1 = nonRepudiation (vrednost 2 u Apple reprezentaciji)
        return (bits.intValue & 0x02) != 0
    }

    public var notAfter: Date? {
        guard let c = secCertificate,
              let values = SecCertificateCopyValues(c, [kSecOIDX509V1ValidityNotAfter] as CFArray, nil) as? [String: Any],
              let entry = values[kSecOIDX509V1ValidityNotAfter as String] as? [String: Any],
              let num = entry[kSecPropertyKeyValue as String] as? NSNumber
        else { return nil }
        return Date(timeIntervalSinceReferenceDate: num.doubleValue)
    }
}

// MARK: - Kartica

public final class SerbianIDCard {

    /// PKCS#15 aplikacija na Gemalto čipu
    public static let pkcs15AID = Data([0xA0, 0x00, 0x00, 0x00, 0x63, 0x50, 0x4B, 0x43, 0x53, 0x2D, 0x31, 0x35])

    /// Poznati ATR-ovi Gemalto ličnih karata (2014 → danas)
    public static let supportedATRs: [Data] = [
        Data([0x3B, 0xFF, 0x94, 0x00, 0x00, 0x81, 0x31, 0x80, 0x43, 0x80, 0x31, 0x80, 0x65, 0xB0, 0x85, 0x02,
              0x01, 0xF3, 0x12, 0x0F, 0xFF, 0x82, 0x90, 0x00, 0x79]),
        Data([0x3B, 0xF9, 0x96, 0x00, 0x00, 0x80, 0x31, 0xFE, 0x45, 0x53, 0x43, 0x45, 0x37, 0x20, 0x47, 0x43,
              0x4E, 0x33, 0x5E]),
        Data([0x3B, 0x9E, 0x96, 0x80, 0x31, 0xFE, 0x45, 0x53, 0x43, 0x45, 0x20, 0x38, 0x2E, 0x30, 0x2D, 0x43,
              0x31, 0x56, 0x30, 0x0D, 0x0A, 0x6F]),
        Data([0x3B, 0x9E, 0x96, 0x80, 0x31, 0xFE, 0x45, 0x53, 0x43, 0x45, 0x20, 0x38, 0x2E, 0x30, 0x2D, 0x43,
              0x32, 0x56, 0x30, 0x0D, 0x0A, 0x6C]),
    ]

    public static func isSupported(atr: Data?) -> Bool {
        guard let atr else { return false }
        return supportedATRs.contains(atr)
    }

    public let card: TKSmartCard

    public init(card: TKSmartCard) {
        self.card = card
        card.cla = 0x00
        card.useExtendedLength = false
    }

    // MARK: APDU

    @discardableResult
    private func send(_ ins: UInt8, _ p1: UInt8, _ p2: UInt8, data: Data? = nil, le: Int? = nil,
                      context: String) throws -> Data {
        let (sw, response) = try card.send(ins: ins, p1: p1, p2: p2, data: data, le: le)
        switch sw {
        case 0x9000:
            return response
        case 0x6982, 0x6985:
            throw IDCardError.authenticationNeeded
        default:
            throw IDCardError.status(sw, context)
        }
    }

    /// SELECT; vraća veličinu fajla iz FCI odgovora (ako postoji)
    @discardableResult
    private func select(_ name: Data, p1: UInt8 = 0x00) throws -> Int? {
        let rsp = try send(0xA4, p1, 0x00, data: name, le: 0xFF, context: "select")
        guard rsp.count >= 8 else { return nil }
        return Int(rsp[rsp.startIndex + 2]) << 8 | Int(rsp[rsp.startIndex + 3])
    }

    public func selectApplication() throws {
        try select(Self.pkcs15AID, p1: 0x04)
    }

    public func readFile(_ fid: Data) throws -> Data {
        guard let size = try select(fid) else { throw IDCardError.malformed("fajl bez veličine") }
        var out = Data(capacity: size)
        var offset = 0
        while offset < size {
            let chunk = min(size - offset, 0xFF)
            let part = try send(0xB0, UInt8((offset >> 8) & 0xFF), UInt8(offset & 0xFF), le: chunk,
                                context: "read")
            if part.isEmpty { break }
            out.append(part)
            offset += part.count
        }
        return out
    }

    // MARK: Podaci o nosiocu (eID aplet, kao Baš Čelik `Gemalto.ReadCard`)

    /// eID apleti: lična karta (SERID), za strance (SERIF), boravišna dozvola (SERRP).
    private static let eIDApplets: [Data] = [
        Data([0xF3, 0x81, 0x00, 0x00, 0x02, 0x53, 0x45, 0x52, 0x49, 0x44, 0x01]),
        Data([0xF3, 0x81, 0x00, 0x00, 0x02, 0x53, 0x45, 0x52, 0x49, 0x46, 0x01]),
        Data([0xF3, 0x81, 0x00, 0x00, 0x02, 0x53, 0x45, 0x52, 0x52, 0x50, 0x01]),
    ]

    /// Sirovi eID fajlovi; TLV parsiranje je u aplikaciji (CardHolder).
    public struct EIDFiles {
        public let document: Data?   // 0F02
        public let personal: Data?   // 0F03
        public let residence: Data?  // 0F04
        public let photo: Data?      // 0F06, JPEG
    }

    /// Čita podatke o nosiocu (ne traži PIN). Bira eID aplet, pa ga na kraju vraća na PKCS#15
    /// da token zatekne karticu u očekivanom stanju. Zovi PRE verifikacije PIN-a (pri ubacivanju).
    public func readEIDFiles() throws -> EIDFiles {
        defer { try? selectApplication() }
        guard Self.eIDApplets.contains(where: { (try? card.send(ins: 0xA4, p1: 0x04, p2: 0x00, data: $0, le: nil))?.0 == 0x9000 })
        else { throw IDCardError.unsupportedCard }

        // Fotografija ima još 4 bajta zaglavlja pre JPEG-a (Baš Čelik `trim4b`).
        let photo = (try? readEIDFile(0x06)).flatMap { $0.count > 4 ? Data($0.dropFirst(4)) : nil }
        return EIDFiles(document: try? readEIDFile(0x02), personal: try? readEIDFile(0x03),
                        residence: try? readEIDFile(0x04), photo: photo)
    }

    /// Fajl 0F<id>: SELECT po putanji, 4 bajta zaglavlja (dužina LE u [2..3]), pa sadržaj.
    private func readEIDFile(_ id: UInt8) throws -> Data {
        try send(0xA4, 0x08, 0x00, data: Data([0x0F, id]), le: 4, context: "select eid")
        let header = try send(0xB0, 0x00, 0x00, le: 4, context: "eid header")
        guard header.count == 4 else { throw IDCardError.malformed("eID zaglavlje") }
        let length = Int(header[header.startIndex + 2]) | Int(header[header.startIndex + 3]) << 8

        var out = Data(capacity: length)
        var offset = 4
        while out.count < length {
            let part = try send(0xB0, UInt8((offset >> 8) & 0xFF), UInt8(offset & 0xFF),
                                le: min(length - out.count, 0xFF), context: "eid read")
            if part.isEmpty { break }
            out.append(part)
            offset += part.count
        }
        return out
    }

    // MARK: Objekti (sertifikati + ključevi)

    private struct Meta {
        let cls: UInt8
        let fileName: Data
        let id: Data
    }

    private struct PublicKeyInfo {
        let id: Data
        let privateKeyFID: Data
        let modulusLength: Int
        let canDecrypt: Bool
    }

    private static func parseMeta(_ b: [UInt8]) throws -> Meta {
        guard b.count >= 4, (1...3).contains(b[0]) else { throw IDCardError.malformed("meta fajl") }
        var pos = 3
        let labelLen = Int(b[pos]); pos += 1 + labelLen
        guard pos < b.count else { throw IDCardError.malformed("meta labela") }
        let idLen = Int(b[pos]); pos += 1
        guard idLen == 20, pos + idLen <= b.count else { throw IDCardError.malformed("meta id") }
        return Meta(cls: b[0], fileName: Data(b[1...2]), id: Data(b[pos..<(pos + idLen)]))
    }

    private static func parsePublicKey(_ b: [UInt8], id: Data) throws -> PublicKeyInfo {
        guard b.count >= 7, b[0] == 0x00, b[1] == 0x05 else { throw IDCardError.malformed("javni ključ") }
        let priv = Data(b[3...4])
        let modLen = Int(b[5]) << 8 | Int(b[6])
        let canDecrypt = ((b[4] >> 2) & 0b11) == 1
        return PublicKeyInfo(id: id, privateKeyFID: priv, modulusLength: modLen, canDecrypt: canDecrypt)
    }

    /// Čita sve sertifikate i uparuje ih sa privatnim ključevima.
    public func readCertificates() throws -> [CardCertificate] {
        let index = [UInt8](try readFile(Data([0x8F, 0xFF])))
        guard index.count >= 2 else { throw IDCardError.malformed("indeks") }
        let count = Int(index[0]) | Int(index[1]) << 8
        guard 2 + 2 * count <= index.count else { throw IDCardError.malformed("indeks dužina") }

        var certs: [(meta: Meta, der: Data)] = []
        var keys: [Data: PublicKeyInfo] = [:]

        for i in 0..<count {
            let pos = 2 + 2 * i
            let metaFID = Data([index[pos + 1], index[pos]])
            guard let meta = try? Self.parseMeta([UInt8](readFile(metaFID))) else { continue }
            switch meta.cls {
            case 0x01:
                let compressed = try readFile(meta.fileName)
                if let der = Self.decompressCertificate(compressed) {
                    certs.append((meta, der))
                }
            case 0x02:
                if let pk = try? Self.parsePublicKey([UInt8](readFile(meta.fileName)), id: meta.id) {
                    keys[meta.id] = pk
                }
            default:
                break // privatni ključ — sve znamo iz javnog
            }
        }

        return certs.map { entry in
            let key = keys[entry.meta.id]
            return CardCertificate(
                certificateFID: entry.meta.fileName,
                privateKeyFID: key?.privateKeyFID,
                der: entry.der,
                keySizeBits: (key?.modulusLength ?? 256) * 8,
                canDecrypt: key?.canDecrypt ?? false
            )
        }
    }

    /// Sertifikati su zlib-kompresovani, sa 6 bajtova zaglavlja kartice ispred zlib toka.
    static func decompressCertificate(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        // Pokušaj: preskoči 6 bajtova zaglavlja + 2 bajta zlib zaglavlja → raw deflate
        for start in [8, 6, 4, 2, 0] where bytes.count > start {
            if let out = inflateRaw(Array(bytes[start...])),
               SecCertificateCreateWithData(nil, out as CFData) != nil {
                return out
            }
        }
        // Možda nije kompresovan
        if SecCertificateCreateWithData(nil, data as CFData) != nil { return data }
        return nil
    }

    /// Raw DEFLATE (Apple COMPRESSION_ZLIB = RFC 1951 bez zaglavlja); toleriše višak bajtova na kraju.
    static func inflateRaw(_ input: [UInt8]) -> Data? {
        guard !input.isEmpty else { return nil }
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK
        else { return nil }
        defer { compression_stream_destroy(stream) }

        let bufSize = 64 * 1024
        let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: bufSize)
        defer { dst.deallocate() }

        var output = Data()
        var status = COMPRESSION_STATUS_OK
        input.withUnsafeBufferPointer { src in
            stream.pointee.src_ptr = src.baseAddress!
            stream.pointee.src_size = src.count
            repeat {
                stream.pointee.dst_ptr = dst
                stream.pointee.dst_size = bufSize
                status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = bufSize - stream.pointee.dst_size
                if produced > 0 { output.append(dst, count: produced) }
            } while status == COMPRESSION_STATUS_OK && stream.pointee.dst_size == 0
        }
        guard status == COMPRESSION_STATUS_END || (status == COMPRESSION_STATUS_OK && !output.isEmpty)
        else { return nil }
        return output
    }

    // MARK: PIN

    public static func paddedPIN(_ pin: String) throws -> Data {
        let digits = Array(pin.utf8)
        guard (4...8).contains(digits.count), digits.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 })
        else { throw IDCardError.pinFormat }
        return Data(digits + [UInt8](repeating: 0x00, count: 8 - digits.count))
    }

    /// Status kartice posle VERIFY / CHANGE REFERENCE DATA → greška (ili ništa za 90 00).
    /// `context` kaže koja komanda je odbijena ("verify", "change pin").
    public static func checkPINStatus(_ sw: UInt16, context: String) throws {
        switch sw {
        case 0x9000: return
        case 0x63C0, 0x6983: throw IDCardError.pinBlocked
        case 0x63C1...0x63CF: throw IDCardError.pinIncorrect(remainingAttempts: Int(sw & 0x000F))
        // 63xx bez brojača: provera nije uspela (pokušaj je potrošen), kartica ne kaže koliko ih je ostalo.
        case 0x6300...0x63FF: throw IDCardError.pinIncorrect(remainingAttempts: nil)
        // Ostali statusi ne govore ništa o PIN-u — ne prikazuj ih kao "Pogrešan PIN".
        default: throw IDCardError.status(sw, context)
        }
    }

    /// VERIFY: 00 20 00 80 08 <PIN ASCII dopunjen nulama do 8 bajtova>. Vraća sirovi status
    /// kartice, da pozivalac može da ga zabeleži (PIN se nigde ne beleži).
    public func verifyPINStatus(_ pin: String) throws -> UInt16 {
        try card.send(ins: 0x20, p1: 0x00, p2: 0x80, data: try Self.paddedPIN(pin), le: nil).sw
    }

    public func verifyPIN(_ pin: String) throws {
        try Self.checkPINStatus(try verifyPINStatus(pin), context: "verify")
    }

    /// Preostali PIN pokušaji: VERIFY bez podataka (00 20 00 80), kao Baš Čelik `PinTriesLeft`.
    /// Po ISO 7816-4 ne troši pokušaj, ali na ovom apletu NIJE provereno — zato je iza zastavice
    /// `CardMonitor.pinTriesCheckEnabled` (podrazumevano isključeno). Prvo testirati na kartici sa 3 pokušaja.
    /// - Returns: 0…3, ili nil ako kartica ne odgovori očekivano.
    public func pinTriesLeft() throws -> Int? {
        let (sw, _) = try card.send(ins: 0x20, p1: 0x00, p2: 0x80, data: nil, le: nil)
        switch sw {
        case 0x63C0, 0x6983: return 0
        case 0x63C1...0x63CF: return Int(sw & 0x000F)
        default: return nil
        }
    }

    /// Promena PIN-a: VERIFY starog, pa CHANGE REFERENCE DATA (00 24 00 80 10 <stari8><novi8>).
    /// Redosled je isti kao u srb-id-pkcs11 (`Session.setPin`) i Baš Čeliku (`ChangePin`);
    /// sam CHANGE, bez VERIFY-ja pre njega, kartica odbija i kad je stari PIN tačan.
    public func changePIN(old: String, new: String) throws {
        // Oba PIN-a se proveravaju pre slanja ičega: neispravan novi PIN ne sme da potroši VERIFY.
        let data = try Self.paddedPIN(old) + Self.paddedPIN(new)
        try verifyPIN(old)
        let (sw, _) = try card.send(ins: 0x24, p1: 0x00, p2: 0x80, data: data, le: nil)
        try Self.checkPINStatus(sw, context: "change pin")
    }

    // MARK: RSA

    /// Sirova RSA operacija privatnim ključem (sign: PSO 9E; decrypt: PSO 80).
    /// `block` mora biti tačno veličine ključa (npr. 256 bajtova za RSA-2048) — paddovanje radi macOS.
    public func rawRSA(privateKeyFID: Data, block: Data, decrypt: Bool) throws -> Data {
        guard privateKeyFID.count == 2, block.count >= 2 else { throw IDCardError.malformed("ključ/blok") }
        let mse = Data([0x80, 0x01, 0x00, 0x84, 0x02, privateKeyFID[privateKeyFID.startIndex],
                        privateKeyFID[privateKeyFID.startIndex + 1]])
        try send(0x22, 0x41, 0xB6, data: mse, context: "MSE set")

        let first = block[block.startIndex]
        let rest = block.dropFirst()
        return try send(0x2A, decrypt ? 0x80 : 0x9E, first, data: Data(rest), le: 256,
                        context: decrypt ? "PSO decrypt" : "PSO sign")
    }
}
