// SmartBoxJSON.swift
// JSON u istom obliku kao Gson u SmartBox-u: ključevi redom kojim su polja deklarisana, bez
// razmaka, bez null vrednosti, HTML znakovi kao <… Stranica ePorezi odgovore šalje PURS
// serveru netaknute, pa ih pišemo ručno umesto JSONEncoder-a (on ne garantuje redosled ključeva).

import Foundation

indirect enum SmartBoxJSON: Equatable {
    case string(String)
    case int(Int)
    case array([SmartBoxJSON])
    /// Redosled ključeva je redosled u nizu.
    case object([(String, SmartBoxJSON)])

    static func == (lhs: SmartBoxJSON, rhs: SmartBoxJSON) -> Bool { lhs.text == rhs.text }

    var text: String {
        switch self {
        case .string(let s): return Self.quoted(s)
        case .int(let n): return String(n)
        case .array(let items): return "[" + items.map(\.text).joined(separator: ",") + "]"
        case .object(let fields):
            return "{" + fields.map { Self.quoted($0.0) + ":" + $0.1.text }.joined(separator: ",") + "}"
        }
    }

    /// Gson `JsonWriter` sa uključenim HTML escape-om (podrazumevano u `GsonBuilder().create()`).
    static func quoted(_ s: String) -> String {
        var out = "\""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            case "<", ">", "&", "=", "'", "\u{2028}", "\u{2029}":
                out += String(format: "\\u%04x", scalar.value)
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out + "\""
    }
}
