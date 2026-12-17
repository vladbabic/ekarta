// CertificateInfo.swift
// Polja X.509 sertifikata koja SmartBox stavlja u potpis i u spisak sertifikata, u obliku u kome
// ih piše Java: izdavalac po RFC 2253 (`X500Principal.getName()`), subjekat kao
// `X500Principal.toString()`, serijski broj decimalno. Mali DER čitač, bez zavisnosti.

import Foundation

struct CertificateInfo: Equatable {
    let serialNumber: String
    let issuerRFC2253: String
    let subjectJava: String
    let notBefore: Date
    let notAfter: Date

    init?(der: Data) {
        var reader = DER(der)
        guard var certificate = reader.read(0x30)?.children,
              var tbs = certificate.read(0x30)?.children
        else { return nil }
        if tbs.peekTag == 0xA0 { _ = tbs.read(0xA0) } // verzija
        guard let serial = tbs.read(0x02),
              tbs.read(0x30) != nil,                  // algoritam potpisa
              let issuer = tbs.read(0x30).flatMap(Self.name),
              var validity = tbs.read(0x30)?.children,
              let notBefore = validity.readTime(),
              let notAfter = validity.readTime(),
              let subject = tbs.read(0x30).flatMap(Self.name)
        else { return nil }
        self.serialNumber = Self.decimal(serial.value)
        self.issuerRFC2253 = Self.rfc2253(issuer)
        self.subjectJava = Self.javaString(subject)
        self.notBefore = notBefore
        self.notAfter = notAfter
    }

    func isValid(at date: Date) -> Bool { notBefore <= date && date <= notAfter }

    /// Ime koje stranica prikazuje uz sertifikat: "IME PREZIME", ili CN bez JMBG-a.
    /// Original traži GIVENNAME pa SURNAME baš tim redom; ovde redosled ne mora da se poklopi.
    var holderName: String {
        if let given = Self.firstMatch(#"GIVENNAME=([^,]+)"#, in: subjectJava)?.first,
           let surname = Self.firstMatch(#"SURNAME=([^,]+)"#, in: subjectJava)?.first {
            return "\(given.trimmingCharacters(in: .whitespaces)) \(surname.trimmingCharacters(in: .whitespaces))"
        }
        if let m = Self.firstMatch(#"CN=(.+?) \d{13}-\d{13}, .+$"#, in: subjectJava) { return m[0] }
        return ""
    }

    // MARK: Ime (Name)

    /// Jedan atribut: OID + DER vrednosti (tag, dužina, sadržaj).
    struct Attribute: Equatable {
        let oid: String
        let tag: UInt8
        let value: Data
        let encoded: Data

        var string: String? {
            switch tag {
            case 0x0C, 0x13, 0x16, 0x14, 0x1A: return String(data: value, encoding: .utf8)
                ?? String(data: value, encoding: .isoLatin1)
            case 0x1E: return String(data: value, encoding: .utf16BigEndian)
            default: return nil
            }
        }
    }

    /// RDN-ovi redom kao u DER-u; svaki RDN može imati više atributa.
    private static func name(_ element: DER.Element) -> [[Attribute]]? {
        var rdns = element.children
        var result: [[Attribute]] = []
        while !rdns.isAtEnd {
            guard var set = rdns.read(0x31)?.children else { return nil }
            var rdn: [Attribute] = []
            while !set.isAtEnd {
                guard var pair = set.read(0x30)?.children,
                      let oid = pair.read(0x06).map({ Self.oid($0.value) }),
                      let value = pair.readAny()
                else { return nil }
                rdn.append(Attribute(oid: oid, tag: value.tag, value: value.value, encoded: value.encoded))
            }
            result.append(rdn)
        }
        return result
    }

    /// Ključne reči koje zna i `getName()` (RFC 2253); ostali OID-ovi idu kao `1.2.3=#hex`.
    private static let rfc2253Keywords: [String: String] = [
        "2.5.4.3": "CN", "2.5.4.6": "C", "2.5.4.7": "L", "2.5.4.8": "ST", "2.5.4.10": "O",
        "2.5.4.11": "OU", "2.5.4.9": "STREET", "0.9.2342.19200300.100.1.25": "DC",
        "0.9.2342.19200300.100.1.1": "UID",
    ]

    /// Ključne reči `toString()`-a (Java `AVAKeyword`, podrazumevani skup).
    private static let javaKeywords: [String: String] = rfc2253Keywords.merging([
        "2.5.4.5": "SERIALNUMBER", "2.5.4.42": "GIVENNAME", "2.5.4.4": "SURNAME",
        "1.2.840.113549.1.9.1": "EMAILADDRESS", "2.5.4.12": "T", "2.5.4.43": "INITIALS",
        "2.5.4.44": "GENERATION", "2.5.4.46": "DNQ",
    ]) { a, _ in a }

    static func rfc2253(_ rdns: [[Attribute]]) -> String {
        rdns.reversed().map { rdn in
            rdn.map { a -> String in
                if let keyword = rfc2253Keywords[a.oid], let s = a.string {
                    return "\(keyword)=\(escapeRFC2253(s))"
                }
                return "\(a.oid)=#" + a.encoded.map { String(format: "%02x", $0) }.joined()
            }.joined(separator: "+")
        }.joined(separator: ",")
    }

    static func javaString(_ rdns: [[Attribute]]) -> String {
        rdns.reversed().map { rdn in
            rdn.map { a -> String in
                let keyword = javaKeywords[a.oid] ?? "OID.\(a.oid)"
                guard let s = a.string else {
                    return "\(keyword)=#" + a.encoded.map { String(format: "%02x", $0) }.joined()
                }
                return "\(keyword)=\(quoteJava(s))"
            }.joined(separator: " + ")
        }.joined(separator: ", ")
    }

    private static func escapeRFC2253(_ s: String) -> String {
        var out = ""
        for (i, c) in s.enumerated() {
            if ",+\"\\<>;".contains(c) || (i == 0 && (c == "#" || c == " ")) || (i == s.count - 1 && c == " ") {
                out.append("\\")
            }
            out.append(c)
        }
        return out
    }

    /// Java `toString()` stavlja vrednost pod navodnike kad sadrži specijalne znakove.
    private static func quoteJava(_ s: String) -> String {
        guard s.contains(where: { ",+=\n<>#;\\\"".contains($0) }) || s.hasPrefix(" ") || s.hasSuffix(" ")
        else { return s }
        return "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    // MARK: Brojevi

    private static func oid(_ bytes: Data) -> String {
        let b = [UInt8](bytes)
        guard let first = b.first else { return "" }
        var parts = [String(first / 40), String(first % 40)]
        var value: UInt64 = 0
        for byte in b.dropFirst() {
            value = value << 7 | UInt64(byte & 0x7F)
            if byte & 0x80 == 0 { parts.append(String(value)); value = 0 }
        }
        return parts.joined(separator: ".")
    }

    /// Pozitivan big-endian ceo broj → decimalni zapis (`BigInteger.toString()`).
    static func decimal(_ bytes: Data) -> String {
        var digits = [UInt8](bytes)
        while digits.first == 0 { digits.removeFirst() }
        guard !digits.isEmpty else { return "0" }
        var out: [Character] = []
        while !digits.isEmpty {
            var remainder = 0
            var next: [UInt8] = []
            for d in digits {
                let acc = remainder * 256 + Int(d)
                let q = acc / 10
                remainder = acc % 10
                if !(next.isEmpty && q == 0) { next.append(UInt8(q)) }
            }
            out.append(Character(String(remainder)))
            digits = next
        }
        return String(out.reversed())
    }

    private static func firstMatch(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
        else { return nil }
        return (1..<m.numberOfRanges).compactMap { Range(m.range(at: $0), in: text).map { String(text[$0]) } }
    }
}

// MARK: - DER

private struct DER {
    struct Element {
        let tag: UInt8
        let value: Data
        let encoded: Data
        var children: DER { DER(value) }
    }

    private let bytes: [UInt8]
    private var position = 0

    init(_ data: Data) { bytes = [UInt8](data) }

    var isAtEnd: Bool { position >= bytes.count }
    var peekTag: UInt8? { isAtEnd ? nil : bytes[position] }

    mutating func read(_ tag: UInt8) -> Element? {
        guard peekTag == tag else { return nil }
        return readAny()
    }

    mutating func readAny() -> Element? {
        let start = position
        guard position + 2 <= bytes.count else { return nil }
        let tag = bytes[position]
        var length = Int(bytes[position + 1])
        position += 2
        if length & 0x80 != 0 {
            let count = length & 0x7F
            guard count > 0, count <= 4, position + count <= bytes.count else { return nil }
            length = bytes[position..<(position + count)].reduce(0) { $0 << 8 | Int($1) }
            position += count
        }
        guard length >= 0, position + length <= bytes.count else { return nil }
        let value = Data(bytes[position..<(position + length)])
        position += length
        return Element(tag: tag, value: value, encoded: Data(bytes[start..<position]))
    }

    /// UTCTime (YYMMDDHHMMSSZ) ili GeneralizedTime (YYYYMMDDHHMMSSZ).
    mutating func readTime() -> Date? {
        guard let element = readAny(), let text = String(data: element.value, encoding: .ascii) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        switch element.tag {
        case 0x17:
            formatter.dateFormat = "yyMMddHHmmss'Z'"
            // X.509: YY >= 50 je 19YY, inače 20YY.
            formatter.twoDigitStartDate = DateComponents(calendar: Calendar(identifier: .gregorian),
                                                         timeZone: TimeZone(identifier: "UTC"),
                                                         year: 1950, month: 1, day: 1).date
        case 0x18: formatter.dateFormat = "yyyyMMddHHmmss'Z'"
        default: return nil
        }
        return formatter.date(from: text)
    }
}
