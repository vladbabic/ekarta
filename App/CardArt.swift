// CardArt.swift
// Ilustracija opštine prebivališta za prednju stranu kartice (Resources/CardArt, uvozi
// scripts/import-card-art.sh). Na kartici su opština i mesto (tagovi 1569/1570), u latinici ili ćirilici.

import AppKit

enum CardArt {
    private struct Entry: Decodable {
        let id: String
        let nameLatin: String
        let nameCyrillic: String
        let aliases: [String]
    }

    /// Normalizovano ime (opština ili alias) → id-jevi; "Palilula" postoji i u Beogradu i u Nišu.
    private static let index: [String: [String]] = {
        guard let url = Bundle.main.url(forResource: "municipalities", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([Entry].self, from: data)
        else { return [:] }
        var out: [String: [String]] = [:]
        for e in entries {
            for name in [e.id, e.nameLatin, e.nameCyrillic] + e.aliases {
                let key = normalize(name)
                if !key.isEmpty, !(out[key]?.contains(e.id) ?? false) { out[key, default: []].append(e.id) }
            }
        }
        return out
    }()

    private static var cache: [String: NSImage] = [:]

    /// Prednja ilustracija za opštinu nosioca; podrazumevana ako opština nije prepoznata.
    @MainActor
    static func front(community: String?, place: String?) -> NSImage? {
        let id = municipalityID(community: community, place: place) ?? "default"
        if let image = cache[id] { return image }
        guard let url = Bundle.main.url(forResource: "\(id)-front", withExtension: "heic")
                ?? Bundle.main.url(forResource: "default-front", withExtension: "heic"),
              let image = NSImage(contentsOf: url)
        else { return nil }
        cache[id] = image
        return image
    }

    static func municipalityID(community: String?, place: String?) -> String? {
        let placeIDs = candidates(place).compactMap { index[$0] }.filter { $0.count == 1 }.map { $0[0] }
        for key in candidates(community) + candidates(place) {
            guard let ids = index[key] else { continue }
            if ids.count == 1 { return ids[0] }
            // Dvosmisleno (Palilula): presudi mesto, inače Beograd.
            return ids.first(where: placeIDs.contains) ?? ids.first(where: { $0 == "beograd" }) ?? ids[0]
        }
        return nil
    }

    /// Ceo naziv pa delovi ("BEOGRAD - VOŽDOVAC", "STARI GRAD (BEOGRAD)").
    private static func candidates(_ value: String?) -> [String] {
        guard let value, !value.isEmpty else { return [] }
        let parts = value.components(separatedBy: CharacterSet(charactersIn: "-–,()/"))
        return ([value] + parts).map(normalize).filter { !$0.isEmpty }
    }

    /// Ćirilica → latinica, bez dijakritika, velika slova, samo slova ("Đ" → "DJ", kao u id-jevima).
    static func normalize(_ s: String) -> String {
        let latin = (s.applyingTransform(.toLatin, reverse: false) ?? s)
            .replacingOccurrences(of: "đ", with: "dj")
            .replacingOccurrences(of: "Đ", with: "DJ")
        let plain = latin.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        return String(plain.uppercased().unicodeScalars.filter(CharacterSet.letters.contains).map(Character.init))
    }
}
