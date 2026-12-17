// FakeSmartCard.swift
// TKSmartCard bez čitača i bez kartice: beleži svaki APDU koji bi otišao na karticu i
// odgovara zadatim statusom. Testovi tako vide TAČNE bajtove komande, bez trošenja PIN pokušaja.

import CryptoTokenKit
import Foundation

final class FakeSmartCard: TKSmartCard {

    /// Svaki APDU poslat "kartici", redom.
    private(set) var sent: [Data] = []
    /// Isto, kao heks ("00 20 00 80 …") — čitljivo u poruci kad test padne.
    var sentHex: [String] { sent.map { $0.map { String(format: "%02X", $0) }.joined(separator: " ") } }
    /// Status kojim kartica odgovara na svaki APDU (podrazumevano 90 00).
    var response = Data([0x90, 0x00])
    /// Odgovori redom, po jedan za svaki APDU; kad se potroše, važi `response`.
    var scriptedResponses: [Data] = []
    private(set) var openSessions = 0

    override var isValid: Bool { true }

    // MARK: Sesija

    override func beginSession(reply: @escaping (Bool, Error?) -> Void) {
        openSessions += 1
        reply(true, nil)
    }

    override func endSession() { openSessions -= 1 }

    /// Privatni sinhroni ulaz kojim `withSession` zapravo otvara sesiju; pravi bi tražio čitač.
    @objc(beginSessionWithError:)
    func beginSessionSynchronously(_ error: NSErrorPointer) -> Bool {
        openSessions += 1
        return true
    }

    // MARK: Slanje

    /// `send(ins:p1:p2:data:le:)`. Pravi CryptoTokenKit ovde ide kroz interne redove kojih lažna
    /// kartica nema, pa kratki APDU sklapamo sami: CLA INS P1 P2 [Lc podaci] [Le].
    override func __sendIns(_ ins: UInt8, p1: UInt8, p2: UInt8, data requestData: Data?, le: NSNumber?,
                            sw: UnsafeMutablePointer<UInt16>) throws -> Data {
        var apdu = Data([cla, ins, p1, p2])
        if let requestData {
            precondition(requestData.count <= 0xFF, "lažna kartica zna samo kratke APDU-ove")
            apdu.append(UInt8(requestData.count))
            apdu.append(requestData)
        }
        if let le { apdu.append(UInt8(truncatingIfNeeded: le.intValue)) }
        let answer = record(apdu)
        sw.pointee = UInt16(answer[answer.count - 2]) << 8 | UInt16(answer[answer.count - 1])
        return answer.dropLast(2)
    }

    override func transmit(_ request: Data, reply: @escaping (Data?, Error?) -> Void) {
        reply(record(request), nil)
    }

    /// Privatni ulaz kojim `TKTokenSmartCardPINAuthOperation.finish()` šalje APDU koji je macOS sam
    /// popunio iz `apduTemplate`. Beležimo i njega: ako se šablon ikad vrati, test vidi šta je poslato.
    @objc(transmitRequest:synchronous:logActivity:reply:)
    func transmitSynchronously(_ request: Data, synchronous: Bool, logActivity: Bool,
                               reply: @escaping (Data?, Error?) -> Void) {
        reply(record(request), nil)
    }

    /// Zabeleži APDU i vrati odgovor kartice na njega.
    private func record(_ apdu: Data) -> Data {
        precondition(openSessions > 0, "APDU poslat van sesije sa karticom")
        sent.append(apdu)
        return scriptedResponses.isEmpty ? response : scriptedResponses.removeFirst()
    }
}
