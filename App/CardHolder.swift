// CardHolder.swift
// Podaci o nosiocu sa eID apleta (fajlovi 0F02, 0F03, 0F04). Format i tagovi su preuzeti
// iz Baš Čelika (github.com/ubavic/bas-celik, card/idCard.go i card/tlv/tlv.go, MIT).
// Podaci postoje samo u memoriji dok je kartica u čitaču.

import Foundation

struct CardHolder: Equatable {
    struct Field: Equatable, Identifiable {
        let label: String
        let value: String
        var id: String { label }
    }

    let personal: [Field]
    let address: [Field]
    let document: [Field]
    /// Opština i mesto prebivališta, sirovo sa kartice (za ilustraciju opštine).
    let community: String?
    let place: String?
    /// Redovi štampe u formatu Čelika ("Podaci o građaninu" / "Podaci o dokumentu"), vrednosti sirove.
    let printCitizen: [Field]
    let printDocument: [Field]

    var isEmpty: Bool { personal.isEmpty && address.isEmpty && document.isEmpty }

    /// Ono što staje na poleđinu kartice (296×187): prebivalište, rođenje, JMBG, izdavalac.
    var backOfCard: [Field] {
        let pick: [String] = ["Ulica i broj", "Ulaz, sprat, stan", "Mesto", "Ime roditelja",
                              "Datum rođenja", "Mesto rođenja", "JMBG", "Izdaje"]
        let all = Dictionary((address + personal + document).map { ($0.label, $0) }, uniquingKeysWith: { a, _ in a })
        return pick.compactMap { all[$0] }
    }

    init(files: SerbianIDCard.EIDFiles) {
        let p = Self.parseTLV(files.personal)
        let r = Self.parseTLV(files.residence)
        let d = Self.parseTLV(files.document)

        personal = Self.fields([
            ("Ime", p[1560]),
            ("Prezime", p[1559]),
            ("Ime roditelja", p[1561]),
            ("Datum rođenja", p[1566].map(Self.formatDate)),
            ("Mesto rođenja", Self.join(p[1563], p[1564], p[1565])),
            ("Pol", p[1562]),
            ("JMBG", p[1558]),
        ])


        let number = [r[1572], r[1573]].compactMap { $0 }.joined()
        address = Self.fields([
            ("Ulica i broj", [r[1571], number.isEmpty ? nil : number].compactMap { $0 }.joined(separator: " ")
                .nilIfEmpty),
            ("Ulaz, sprat, stan", Self.join(r[1574].map { "ulaz \($0)" },
                                            r[1575].map { "sprat \($0)" },
                                            r[1578].map { "stan \($0)" })),
            ("Mesto", Self.join(r[1570], r[1569])),
            ("Prijavljeno", r[1580].map(Self.formatDate)),
        ])

        document = Self.fields([
            ("Broj dokumenta", d[1546]),
            ("Izdata", d[1549].map(Self.formatDate)),
            ("Važi do", d[1550].map(Self.formatDate)),
            ("Izdaje", d[1551]),
        ])

        community = r[1569]
        place = r[1570]

        let street = [r[1571], number.isEmpty ? nil : number].compactMap { $0 }.joined(separator: " ")
        let flat = [r[1574].map { "ulaz \($0)" }, r[1575].map { "sprat \($0)" }, r[1578].map { "stan \($0)" }]
            .compactMap { $0 }.joined(separator: ", ")
        printCitizen = [
            Field(label: "Prezime:", value: p[1559] ?? ""),
            Field(label: "Ime:", value: p[1560] ?? ""),
            Field(label: "Ime jednog roditelja:", value: p[1561] ?? ""),
            Field(label: "Datum rođenja:", value: p[1566].map(Self.formatDate) ?? ""),
            Field(label: "Mesto rođenja,\nopština i država:",
                  value: [p[1563], p[1564], p[1565]].compactMap { $0 }.joined(separator: ", ")),
            Field(label: "Prebivalište i adresa\nstana:",
                  value: [r[1570], r[1569], street.isEmpty ? nil : street, flat.isEmpty ? nil : flat]
                    .compactMap { $0 }.joined(separator: ", ")),
            Field(label: "JMBG:", value: p[1558] ?? ""),
            Field(label: "Pol:", value: p[1562] ?? ""),
        ]
        printDocument = [
            Field(label: "Dokument izdaje:", value: d[1551] ?? ""),
            Field(label: "Broj dokumenta:", value: d[1546] ?? ""),
            Field(label: "Datum izdavanja:", value: d[1549].map(Self.formatDate) ?? ""),
            Field(label: "Važi do:", value: d[1550].map(Self.formatDate) ?? ""),
        ]
    }

    // MARK: Parsiranje

    /// Jednostavan TLV: tag i dužina po 2 bajta, little-endian; vrednosti su UTF-8.
    static func parseTLV(_ data: Data?) -> [Int: String] {
        guard let data else { return [:] }
        let b = [UInt8](data)
        var out: [Int: String] = [:]
        var i = 0
        while i + 4 <= b.count {
            let tag = Int(b[i]) | Int(b[i + 1]) << 8
            let len = Int(b[i + 2]) | Int(b[i + 3]) << 8
            i += 4
            guard i + len <= b.count else { break }
            let value = String(decoding: b[i..<i + len], as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { out[tag] = value }
            i += len
        }
        return out
    }

    /// DDMMYYYY → DD.MM.YYYY. (godina 0xxx znači da datum nije poznat)
    static func formatDate(_ s: String) -> String {
        let c = Array(s)
        guard c.count == 8, c.allSatisfy(\.isNumber) else { return s }
        if c[4] == "0" { return "nije poznat" }
        return "\(String(c[0...1])).\(String(c[2...3])).\(String(c[4...7]))."
    }

    private static func join(_ parts: String?...) -> String? {
        var present: [String] = []
        for part in parts.compactMap({ $0 }) where !part.isEmpty && !present.contains(part) {
            present.append(part) // mesto i opština su često isti
        }
        return present.isEmpty ? nil : present.joined(separator: ", ")
    }

    private static func fields(_ pairs: [(String, String?)]) -> [Field] {
        pairs.compactMap { label, value in value.map { Field(label: label, value: $0) } }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

#if DEBUG
extension CardHolder {
    /// Izmišljen nosilac za DemoMode.
    init(demoCommunity community: String, place: String) {
        personal = [Field(label: "Ime", value: "PETAR"), Field(label: "Prezime", value: "PETROVIĆ"),
                    Field(label: "Ime roditelja", value: "MARKO"), Field(label: "Datum rođenja", value: "01.01.1990."),
                    Field(label: "Mesto rođenja", value: "BEOGRAD"), Field(label: "JMBG", value: "0101990710000")]
        address = [Field(label: "Ulica i broj", value: "KNEZA MIHAILA 1"), Field(label: "Mesto", value: "\(place), \(community)")]
        document = [Field(label: "Izdaje", value: "MUP R. SRBIJE")]
        self.community = community
        self.place = place
        printCitizen = []
        printDocument = []
    }
}
#endif
