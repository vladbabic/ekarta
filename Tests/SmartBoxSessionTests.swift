// SmartBoxSessionTests.swift
// SmartBox poruke sa stranicom ePorezi: tačan JSON (stranica ga netaknut šalje PURS serveru)
// i tok GET_INFO → … → GET_SIGNED_XML. Oblik poruka: docs/smartbox-protocol.md.

import XCTest

final class SmartBoxSessionTests: XCTestCase {

    private final class FakeCard: SmartBoxCard {
        var terminalName: String? = "Alcor Micro AU9560"
        var certificatesResult: Result<[SmartBoxCertificate], Error> =
            .success([SmartBoxCertificate(alias: "MUP-7102", name: "PETAR PETROVIĆ")])
        var signError: Error?
        private(set) var pins: [String] = []
        private(set) var signedAliases: [String] = []
        let key = SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary, nil)!

        func certificates(pin: String) throws -> [SmartBoxCertificate] {
            pins.append(pin)
            return try certificatesResult.get()
        }

        func sign(message: Data, alias: String, pin: String) throws -> (signature: Data, certificate: Data) {
            pins.append(pin)
            signedAliases.append(alias)
            if let signError { throw signError }
            let signature = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, message as CFData, nil)!
            return (signature as Data, XMLSignerTests.certificateDER)
        }
    }

    private let card = FakeCard()
    private lazy var session = SmartBoxSession(card: card)
    private let sbSession = "3f2504e0-4f89-41d3-9a0c-0305e82c3301"

    private func send(_ json: String) -> String? { session.handle(json) }

    private func startSession() {
        XCTAssertEqual(send(#"{"operation":"GET_INFO","input":{"sbSession":"\#(sbSession)","host":"eporezi.purs.gov.rs","language":"sr-Cyrl-RS"}}"#),
                       #"{"operation":"GET_INFO","status":0,"payload":{}}"#)
    }

    // MARK: Prva poruka

    func testOnOpenMatchesSmartBox200() {
        XCTAssertEqual(SmartBoxSession.onOpenMessage(osVersion: "15.5", osArch: "aarch64"),
                       #"{"operation":"ON_OPEN_EVENT","status":0,"payload":{"appName":"SmartBox","appVersion":"2.0.0","appBuild":1,"osName":"Mac OS X","osVersion":"15.5","osArch":"aarch64"}}"#)
    }

    // MARK: Srećan put

    func testFullLoginFlow() throws {
        startSession()

        XCTAssertEqual(send(#"{"operation":"GET_PROVIDERS"}"#),
                       #"{"operation":"GET_PROVIDERS","status":0,"payload":{"providers":[{"id":3,"name":"Ministarstvo unutrašnjih poslova CA"}]}}"#)

        XCTAssertEqual(send(#"{"operation":"GET_TERMINALS","input":{"providerId":3}}"#),
                       #"{"operation":"GET_TERMINALS","status":0,"payload":{"terminals":[{"id":0,"name":"Alcor Micro AU9560"}]}}"#)

        XCTAssertEqual(send(#"{"operation":"GET_CERTIFICATES","input":{"terminalId":0,"pin":"1234"}}"#),
                       #"{"operation":"GET_CERTIFICATES","status":0,"payload":{"certificates":[{"alias":"MUP-7102","name":"PETAR PETROVIĆ"}]}}"#)

        let xml = Data("<login><id>42</id></login>".utf8).base64EncodedString()
        let reply = try XCTUnwrap(send(#"{"operation":"GET_SIGNED_XML","input":{"certificate":{"alias":"MUP-7102","name":"PETAR PETROVIĆ"},"pin":"1234","xml":"\#(xml)"}}"#))
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any])
        XCTAssertEqual(object["operation"] as? String, "GET_SIGNED_XML")
        XCTAssertEqual(object["status"] as? Int, 0)
        let signed = try XCTUnwrap((object["payload"] as? [String: Any])?["xml"] as? String)
        XCTAssertFalse(signed.contains("="), "Base64 bez dopune, kao Java withoutPadding()")
        let document = try XCTUnwrap(XMLSigner.decodeBase64(signed)).utf8String
        XCTAssertTrue(document.hasPrefix(#"<?xml version="1.0" encoding="UTF-8" standalone="no"?><login><id>42</id><Signature"#))

        XCTAssertEqual(card.pins, ["1234", "1234"])
        XCTAssertEqual(card.signedAliases, ["MUP-7102"])

        // GET_INFO na istoj vezi vraća zapamćeno stanje.
        XCTAssertEqual(send(#"{"operation":"GET_INFO","input":{"sbSession":"\#(sbSession)","host":"x"}}"#),
                       #"{"operation":"GET_INFO","status":0,"payload":{"terminalId":0,"providerId":3,"certificateId":"MUP-7102"}}"#)
    }

    // MARK: Greške

    func testEverythingNeedsGetInfoFirst() {
        XCTAssertEqual(send(#"{"operation":"GET_PROVIDERS"}"#), #"{"operation":"GET_PROVIDERS","status":1003}"#)
        XCTAssertEqual(send(#"{"operation":"GET_CERTIFICATES","input":{"terminalId":0,"pin":"1234"}}"#),
                       #"{"operation":"GET_CERTIFICATES","status":1003}"#)
        XCTAssertTrue(card.pins.isEmpty, "bez sesije kartica ne sme da vidi PIN")
    }

    func testGetInfoWithoutSessionIsMissingFields() {
        XCTAssertEqual(send(#"{"operation":"GET_INFO","input":{"host":"x"}}"#), #"{"operation":"GET_INFO","status":1002}"#)
        XCTAssertEqual(send(#"{"operation":"GET_INFO","input":{"sbSession":"nije-uuid","host":"x"}}"#),
                       #"{"operation":"GET_INFO","status":1002}"#)
    }

    func testUnknownOrMalformedMessagesGetNoReply() {
        XCTAssertNil(send("nije json"))
        XCTAssertNil(send(#"{"operation":"ON_OPEN_EVENT"}"#))
        XCTAssertNil(send(#"{"operation":"NEPOZNATO"}"#))
        XCTAssertNil(send(#"[1,2]"#))
    }

    func testWrongPINIs1440() {
        startSession()
        _ = send(#"{"operation":"GET_TERMINALS","input":{"providerId":3}}"#)
        card.certificatesResult = .failure(IDCardError.pinIncorrect(remainingAttempts: 2))
        XCTAssertEqual(send(#"{"operation":"GET_CERTIFICATES","input":{"terminalId":0,"pin":"0000"}}"#),
                       #"{"operation":"GET_CERTIFICATES","status":1440}"#)
    }

    func testBlockedPINIs1441() {
        startSession()
        _ = send(#"{"operation":"GET_TERMINALS","input":{"providerId":3}}"#)
        card.certificatesResult = .failure(IDCardError.pinBlocked)
        XCTAssertEqual(send(#"{"operation":"GET_CERTIFICATES","input":{"terminalId":0,"pin":"0000"}}"#),
                       #"{"operation":"GET_CERTIFICATES","status":1441}"#)
    }

    func testNoCardInReader() {
        card.terminalName = nil
        startSession()
        XCTAssertEqual(send(#"{"operation":"GET_TERMINALS","input":{"providerId":3}}"#),
                       #"{"operation":"GET_TERMINALS","status":0,"payload":{"terminals":[]}}"#)
        XCTAssertEqual(send(#"{"operation":"GET_CERTIFICATES","input":{"terminalId":0,"pin":"1234"}}"#),
                       #"{"operation":"GET_CERTIFICATES","status":1400}"#)
        XCTAssertTrue(card.pins.isEmpty)
    }

    func testOtherProvidersHaveNoTerminals() {
        startSession()
        XCTAssertEqual(send(#"{"operation":"GET_TERMINALS","input":{"providerId":0}}"#),
                       #"{"operation":"GET_TERMINALS","status":0,"payload":{"terminals":[]}}"#)
        XCTAssertEqual(send(#"{"operation":"GET_TERMINALS","input":{"providerId":-1}}"#),
                       #"{"operation":"GET_TERMINALS","status":1004}"#)
    }

    func testSigningFailureIs1500() {
        startSession()
        card.signError = IDCardError.pinIncorrect(remainingAttempts: 1)
        let xml = Data("<a/>".utf8).base64EncodedString()
        XCTAssertEqual(send(#"{"operation":"GET_SIGNED_XML","input":{"certificate":{"alias":"MUP-7102","name":""},"pin":"1","xml":"\#(xml)"}}"#),
                       #"{"operation":"GET_SIGNED_XML","status":1500}"#)
    }

    func testSigningNonBase64Is1500WithoutTouchingTheCard() {
        startSession()
        XCTAssertEqual(send(#"{"operation":"GET_SIGNED_XML","input":{"certificate":{"alias":"MUP-7102","name":""},"pin":"1234","xml":"<a/>"}}"#),
                       #"{"operation":"GET_SIGNED_XML","status":1500}"#)
        XCTAssertTrue(card.pins.isEmpty)
    }

    // MARK: JSON

    func testJSONEscapesLikeGson() {
        // Gson escape-uje HTML znakove kao \u003c…; "u" se ovde slaže iz delova da ostane doslovno.
        let u = "\\u"
        XCTAssertEqual(SmartBoxJSON.string("a\"b\\c<d>&='\n\u{01}Ć").text,
                       "\"a\\\"b\\\\c\(u)003cd\(u)003e\(u)0026\(u)003d\(u)0027\\n\(u)0001Ć\"")
    }

    // MARK: Server

    func testOnlyTheEPoreziOriginMayConnect() {
        XCTAssertTrue(SmartBoxServer.isAllowed(origin: "https://eporezi.purs.gov.rs"))
        XCTAssertFalse(SmartBoxServer.isAllowed(origin: nil))
        XCTAssertFalse(SmartBoxServer.isAllowed(origin: "http://eporezi.purs.gov.rs"))
        XCTAssertFalse(SmartBoxServer.isAllowed(origin: "https://eporezi.purs.gov.rs.evil.example"))
        XCTAssertFalse(SmartBoxServer.isAllowed(origin: "https://example.com"))
    }
}

private extension Data {
    var utf8String: String { String(decoding: self, as: UTF8.self) }
}
