// CardMonitor.swift
// Prati čitač, karticu i da li je sistemska CryptoTokenKit ekstenzija preuzela karticu.

import AppKit
import CryptoTokenKit
import Foundation

@MainActor
final class CardMonitor: ObservableObject {

    enum Status: Equatable {
        case noAccess
        case noReader
        case noCard
        case probing
        case unsupportedCard
        case reading
        case ready
        case error(String)
    }

    @Published private(set) var status: Status = .noReader
    @Published private(set) var readerName: String?
    @Published private(set) var certificates: [CardCertificate] = []
    @Published private(set) var tokenActive = false
    /// nil = nepoznato (provera isključena ili kartica nije odgovorila).
    @Published private(set) var pinTriesLeft: Int?
    /// Fotografija sa kartice; samo u memoriji, nikad se ne čuva.
    @Published private(set) var photo: NSImage?
    /// Lični podaci i adresa sa kartice; samo u memoriji, nikad se ne čuvaju.
    @Published private(set) var holder: CardHolder?
    /// Lokalni SmartBox server za prijavu na ePoreze (vidi App/SmartBox).
    @Published private(set) var smartBox: SmartBoxServer.State = .starting

    /// Čitanje brojača PIN-a još nije provereno na pravoj kartici. Uključuje se prekidačem u
    /// "Rešavanje problema" (PinTriesToggle), i to SAMO sa karticom koja ima sva 3 pokušaja.
    nonisolated static let pinTriesCheckKey = "pinTriesCheck"
    nonisolated static var pinTriesCheckEnabled: Bool {
        UserDefaults.standard.bool(forKey: pinTriesCheckKey)
    }

    /// Posle promene prekidača: uključeno → pročitaj brojač odmah; isključeno → sakrij ga.
    func pinTriesSettingChanged() {
        if Self.pinTriesCheckEnabled, status == .ready {
            readCertificates()
        } else {
            pinTriesLeft = nil
        }
    }

    /// ID-jevi tokena naše ekstenzije počinju bundle ID-jem ekstenzije.
    let tokenPrefix = (Bundle.main.bundleIdentifier ?? "") + ".token"

    var isInstalledInApplications: Bool {
        Bundle.main.bundlePath.hasPrefix("/Applications/")
    }

    var pkcs11ModulePath: String? {
        Bundle.main.path(forResource: "libsrb-id-pkcs11", ofType: "dylib")
    }

    private let manager = TKSmartCardSlotManager.default
    private let tokenWatcher = TKTokenWatcher()
    private var managerObservation: NSKeyValueObservation?
    private var slotObservation: NSKeyValueObservation?
    private var slot: TKSmartCardSlot?
    private var timer: Timer?
    private var readGeneration = 0
    private let smartBoxCards = SmartBoxCardSource()
    private var smartBoxServer: SmartBoxServer?
    /// Kartica koja je sada u čitaču je već pročitana. Briše se kad se kartica izvadi.
    private var cardWasRead = false

    init() {
        startSmartBox()
        guard let manager else {
            status = .noAccess
            return
        }
        managerObservation = manager.observe(\.slotNames, options: [.initial, .new]) { [weak self] m, _ in
            let names = m.slotNames
            Task { @MainActor in self?.slotsChanged(names) }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshTokenState() }
        }
        refreshTokenState()
    }

#if DEBUG
    /// Panel sa izmišljenim podacima, bez čitača i SmartBox servera (vidi DemoMode).
    init(demo: DemoScenario) {
        readerName = "ACS ACR39U"
        guard demo != .noCard else { status = .noCard; return }
        certificates = DemoMode.certificates()
        photo = DemoMode.photo()
        holder = DemoMode.holder()
        tokenActive = true
        smartBox = .listening(port: 17165)
        pinTriesLeft = demo == .pinLow ? 1 : 3
        status = .ready
        if demo == .pinCancelled { selfTest = .cancelled }
    }
#endif

    // MARK: Čitač

    private func slotsChanged(_ names: [String]) {
        guard let name = names.first else {
            forgetCard(after: .readerChanged)
            slot = nil
            smartBoxCards.update(nil)
            slotObservation = nil
            readerName = nil
            certificates = []
            status = .noReader
            return
        }
        guard name != readerName || slot == nil else { return }
        readerName = name
        manager?.getSlot(withName: name) { [weak self] slot in
            Task { @MainActor in self?.attach(slot) }
        }
    }

    /// Kartica više ne važi kao pročitana (ili to tek postaje), a čitanja u toku se odbacuju.
    private func forgetCard(after event: CardReadPolicy.Event) {
        cardWasRead = CardReadPolicy.cardWasRead(after: event, before: cardWasRead)
        readGeneration += 1
    }

    private func attach(_ slot: TKSmartCardSlot?) {
        // Drugi (ili ponovo priključen) čitač: u njemu može biti druga kartica.
        forgetCard(after: .readerChanged)
        self.slot = slot
        smartBoxCards.update(slot)
        guard let slot else { status = .noReader; return }
        slotObservation = slot.observe(\.state, options: [.initial, .new]) { [weak self] s, _ in
            let state = s.state
            Task { @MainActor in self?.slotStateChanged(state) }
        }
    }

    private func slotStateChanged(_ state: TKSmartCardSlot.State) {
        // Ista kartica, samo resetovana (macOS to radi posle unosa PIN-a): ne čitamo je ponovo,
        // jer bismo je oteli ekstenziji usred prijave. Vidi CardReadPolicy.
        if CardReadPolicy.isResetOfCardAlreadyRead(state, cardWasRead: cardWasRead) { return }
        forgetCard(after: .state(state))
        switch state {
        case .missing:
            status = .noReader; certificates = []; photo = nil; holder = nil
        case .empty:
            status = .noCard; certificates = []; pinTriesLeft = nil; photo = nil; holder = nil
        case .probing:
            status = .probing
        case .muteCard:
            status = .error("Kartica ne odgovara. Izvadi je i ubaci ponovo (čip okrenut ka gore/napred).")
        case .validCard:
            guard SerbianIDCard.isSupported(atr: slot?.atr?.bytes) else {
                status = .unsupportedCard; certificates = []
                return
            }
            status = .reading
            // Sačekaj da sistemska ekstenzija završi svoje čitanje, pa tek onda čitaj i mi.
            let generation = readGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self, self.readGeneration == generation else { return }
                self.readCertificates()
            }
        @unknown default:
            status = .probing
        }
    }

    func readCertificates() {
        guard let card = slot?.makeSmartCard() else {
            cardWasRead = CardReadPolicy.cardWasRead(after: .readFailed, before: cardWasRead)
            status = .noCard
            return
        }
        let generation = readGeneration
        DispatchQueue.global(qos: .userInitiated).async {
            let idCard = SerbianIDCard(card: card)
            let checkTries = Self.pinTriesCheckEnabled
            var tries: Int?
            var eid: SerbianIDCard.EIDFiles?
            let result = Result {
                try card.withSession {
                    eid = try? idCard.readEIDFiles() // vraća karticu na PKCS#15
                    try idCard.selectApplication()
                    let certs = try idCard.readCertificates()
                    if checkTries { tries = try? idCard.pinTriesLeft() }
                    return certs
                }
            }
            Task { @MainActor [weak self] in
                guard let self, self.readGeneration == generation else { return }
                self.pinTriesLeft = tries
                self.photo = eid?.photo.flatMap(NSImage.init(data:))
                self.holder = eid.map(CardHolder.init).flatMap { $0.isEmpty ? nil : $0 }
                switch result {
                case .success(let certs):
                    self.cardWasRead = CardReadPolicy.cardWasRead(after: .readSucceeded, before: self.cardWasRead)
                    self.certificates = certs
                    self.status = certs.isEmpty
                        ? .error("Na kartici nema elektronskih sertifikata. Upisuju se na zahtev u policiji.")
                        : .ready
                case .failure(let error):
                    self.cardWasRead = CardReadPolicy.cardWasRead(after: .readFailed, before: self.cardWasRead)
                    self.status = .error(error.localizedDescription)
                }
            }
        }
    }

    // MARK: Ekstenzija

    private func refreshTokenState() {
        let tokenID = tokenWatcher.tokenIDs.first { $0.hasPrefix(tokenPrefix) }
        tokenActive = tokenID != nil
        activeTokenID = tokenID
        if tokenID == nil {
            testedTokenID = nil
            selfTest = .idle
        }
    }

    // MARK: Provera kartice (PIN + potpis)

    @Published private(set) var selfTest: SelfTestState = .idle
    private var activeTokenID: String?
    private var testedTokenID: String?

    /// Samo na klik: svaki pogrešan PIN troši jedan od 3 pokušaja, pa PIN ne tražimo nenajavljeno.
    func runSelfTest() {
        guard let tokenID = activeTokenID, selfTest != .running else { return }
        testedTokenID = tokenID
        selfTest = .running
        DispatchQueue.global(qos: .userInitiated).async {
            let result = CardSelfTest.run(tokenID: tokenID)
            Task { @MainActor [weak self] in
                guard let self, self.activeTokenID == tokenID else { return }
                self.selfTest = result
                if result == .cancelled { self.resetCancelledSelfTest() }
            }
        }
    }

    /// Prekinuta provera se posle par sekundi vraća u mirno stanje, kao da nije ni pokrenuta.
    private func resetCancelledSelfTest() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self, self.selfTest == .cancelled else { return }
            self.selfTest = .idle
        }
    }

    // MARK: PIN

    func changePIN(old: String, new: String) async throws {
        guard let card = slot?.makeSmartCard() else { throw IDCardError.unsupportedCard }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let idCard = SerbianIDCard(card: card)
                // Promena PIN-a otključava karticu (VERIFY starog PIN-a). Osetljiva sesija znači da
                // je macOS resetuje pre nego što je dobije drugi proces, da ne ostane otključana.
                card.isSensitive = true
                do {
                    try card.withSession {
                        try idCard.selectApplication()
                        try idCard.changePIN(old: old, new: new)
                    }
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    // MARK: ePorezi (SmartBox)

    private func startSmartBox() {
        let cards = smartBoxCards
        let server = SmartBoxServer(makeCard: { SmartBoxCardBackend(source: cards) }) { [weak self] state in
            Task { @MainActor in self?.smartBox = state }
        }
        smartBoxServer = server
        server.start()
    }

    // MARK: Linkovi

    static let links: [(title: String, url: URL)] = [
        ("eUprava", URL(string: "https://euprava.gov.rs")!),
        ("eID portal", URL(string: "https://eid.gov.rs")!),
        ("ePorezi", URL(string: "https://eporezi.purs.gov.rs/user/login.html")!),
    ]

    func open(_ url: URL) { NSWorkspace.shared.open(url) }
}
