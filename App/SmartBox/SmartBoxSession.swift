// SmartBoxSession.swift
// Jedna WebSocket veza sa stranicom ePorezi, u ulozi PURS-ove aplikacije SmartBox 2.0.0.
// Prima JSON zahtev, vraća JSON odgovor; sam ne zna ni za mrežu ni za karticu (SmartBoxCard).
// Tačan oblik poruka: docs/smartbox-protocol.md.

import Foundation

/// Sertifikat kako ga vidi stranica: samo neprozirni alias (vraća nam ga pri potpisu) i ime.
struct SmartBoxCertificate: Equatable {
    let alias: String
    let name: String
}

/// Kartica iza SmartBox protokola. Svaki poziv sa PIN-om je zasebna sesija sa VERIFY-jem,
/// kao u originalu (on svaki put radi C_Login).
protocol SmartBoxCard: AnyObject {
    /// Ime čitača u kome je podržana kartica; nil ako kartice nema.
    var terminalName: String? { get }
    /// Potpisni (kvalifikovani) sertifikati, posle provere PIN-a.
    func certificates(pin: String) throws -> [SmartBoxCertificate]
    /// RSA-SHA256 (PKCS#1 v1.5) potpis poruke ključem sertifikata `alias`, i DER tog sertifikata.
    func sign(message: Data, alias: String, pin: String) throws -> (signature: Data, certificate: Data)
}

final class SmartBoxSession {

    enum Operation: String {
        case onOpen = "ON_OPEN_EVENT"
        case getInfo = "GET_INFO"
        case getProviders = "GET_PROVIDERS"
        case getTerminals = "GET_TERMINALS"
        case getCertificates = "GET_CERTIFICATES"
        case getSignedXML = "GET_SIGNED_XML"
    }

    /// Kodovi statusa iz protokola (docs/smartbox-protocol.md, odeljak 3).
    enum Status: Int {
        case success = 0
        case unknown = 1000
        case malformedRequest = 1001
        case missingFields = 1002
        case missingSession = 1003
        case unavailableProvider = 1004
        case unavailableTerminal = 1005
        case unavailableCertificate = 1006
        case getInfoFailed = 1100
        case getProvidersFailed = 1200
        case getTerminalsFailed = 1300
        case getCertificatesFailed = 1400
        case pinIncorrect = 1440
        case pinLocked = 1441
        case signFailed = 1500
    }

    /// Izdavalac MUP u protokolu: id i ime koje stranica očekuje.
    static let providerID = 3
    static let providerName = "Ministarstvo unutrašnjih poslova CA"
    /// Imamo jedan čitač; original ovde šalje PKCS#11 slot ID.
    static let terminalID = 0

    private let card: SmartBoxCard
    private var sbSession: String?
    private var providerID: Int?
    private var terminalID: Int?
    private var certificateID: String?

    init(card: SmartBoxCard) {
        self.card = card
    }

    // MARK: Poruke

    /// Prva poruka posle otvaranja veze. Bez tajni: original šalje iste konstante.
    static func onOpenMessage(osVersion: String = javaOSVersion, osArch: String = javaOSArch) -> String {
        success(.onOpen, payload: [
            ("appName", .string("SmartBox")),
            ("appVersion", .string("2.0.0")),
            ("appBuild", .int(1)),
            ("osName", .string("Mac OS X")),
            ("osVersion", .string(osVersion)),
            ("osArch", .string(osArch)),
        ])
    }

    /// Odgovor na poruku sa stranice; nil = ne odgovaramo (nije JSON objekat, kao original).
    func handle(_ text: String) -> String? {
        guard let data = text.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }
        guard let name = object["operation"] as? String, let operation = Operation(rawValue: name),
              operation != .onOpen
        else { return nil } // nepoznata operacija: bez odgovora
        let input = object["input"] as? [String: Any]

        switch operation {
        case .getInfo: return getInfo(input)
        case .getProviders: return getProviders()
        case .getTerminals: return getTerminals(input)
        case .getCertificates: return getCertificates(input)
        case .getSignedXML: return getSignedXML(input)
        case .onOpen: return nil
        }
    }

    private func getInfo(_ input: [String: Any]?) -> String {
        guard let input, let session = input["sbSession"] as? String, UUID(uuidString: session) != nil,
              input["host"] != nil
        else { return Self.error(.getInfo, .missingFields) }
        if session != sbSession {
            sbSession = session
            providerID = nil; terminalID = nil; certificateID = nil
        }
        var payload: [(String, SmartBoxJSON)] = []
        if let terminalID { payload.append(("terminalId", .int(terminalID))) }
        if let providerID { payload.append(("providerId", .int(providerID))) }
        if let certificateID { payload.append(("certificateId", .string(certificateID))) }
        return Self.success(.getInfo, payload: payload)
    }

    private func getProviders() -> String {
        guard sbSession != nil else { return Self.error(.getProviders, .missingSession) }
        return Self.success(.getProviders, payload: [
            ("providers", .array([.object([("id", .int(Self.providerID)),
                                           ("name", .string(Self.providerName))])])),
        ])
    }

    private func getTerminals(_ input: [String: Any]?) -> String {
        guard sbSession != nil else { return Self.error(.getTerminals, .missingSession) }
        guard let provider = (input?["providerId"] as? NSNumber)?.intValue
        else { return Self.error(.getTerminals, .missingFields) }
        guard provider >= 0 else { return Self.error(.getTerminals, .unavailableProvider) }
        providerID = provider
        var terminals: [SmartBoxJSON] = []
        if provider == Self.providerID, let name = card.terminalName {
            terminals.append(.object([("id", .int(Self.terminalID)), ("name", .string(name))]))
        }
        return Self.success(.getTerminals, payload: [("terminals", .array(terminals))])
    }

    private func getCertificates(_ input: [String: Any]?) -> String {
        guard sbSession != nil else { return Self.error(.getCertificates, .missingSession) }
        guard let pin = input?["pin"] as? String, let terminal = (input?["terminalId"] as? NSNumber)?.intValue
        else { return Self.error(.getCertificates, .missingFields) }
        guard terminal >= 0 else { return Self.error(.getCertificates, .unavailableTerminal) }
        terminalID = terminal
        guard terminal == Self.terminalID, providerID == Self.providerID, card.terminalName != nil
        else { return Self.error(.getCertificates, .getCertificatesFailed) }
        do {
            let certificates = try card.certificates(pin: pin).map {
                SmartBoxJSON.object([("alias", .string($0.alias)), ("name", .string($0.name))])
            }
            return Self.success(.getCertificates, payload: [("certificates", .array(certificates))])
        } catch {
            return Self.error(.getCertificates, Self.status(for: error))
        }
    }

    private func getSignedXML(_ input: [String: Any]?) -> String {
        guard sbSession != nil else { return Self.error(.getSignedXML, .missingSession) }
        guard let certificate = input?["certificate"] as? [String: Any],
              let alias = certificate["alias"] as? String
        else { return Self.error(.getSignedXML, .unavailableCertificate) }
        guard let pin = input?["pin"] as? String, let xml = input?["xml"] as? String
        else { return Self.error(.getSignedXML, .missingFields) }
        certificateID = alias
        do {
            let signed = try XMLSigner.sign(base64XML: xml) { message in
                try card.sign(message: message, alias: alias, pin: pin)
            }
            return Self.success(.getSignedXML, payload: [("xml", .string(signed))])
        } catch {
            // Greška umesto tišine: bez odgovora stranica čeka zauvek.
            return Self.error(.getSignedXML, .signFailed)
        }
    }

    // MARK: Pomoćno

    static func status(for error: Error) -> Status {
        switch error {
        case IDCardError.pinIncorrect, IDCardError.pinFormat: return .pinIncorrect
        case IDCardError.pinBlocked: return .pinLocked
        default: return .getCertificatesFailed
        }
    }

    private static func success(_ operation: Operation, payload: [(String, SmartBoxJSON)]) -> String {
        SmartBoxJSON.object([("operation", .string(operation.rawValue)), ("status", .int(Status.success.rawValue)),
                             ("payload", .object(payload))]).text
    }

    private static func error(_ operation: Operation, _ status: Status) -> String {
        SmartBoxJSON.object([("operation", .string(operation.rawValue)), ("status", .int(status.rawValue))]).text
    }

    /// Verzija macOS-a u obliku koji protokol očekuje: "15.5", "14.4.1".
    static var javaOSVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return v.patchVersion > 0 ? "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
                                  : "\(v.majorVersion).\(v.minorVersion)"
    }

    /// Arhitektura u obliku koji protokol očekuje.
    static var javaOSArch: String {
        #if arch(arm64)
        return "aarch64"
        #else
        return "x86_64"
        #endif
    }
}
