// ContentView.swift
// Glavni prozor: ilustracija kartice, status, jedna glavna akcija (eUprava), provera PIN-a, sertifikati.

import AppKit
import SwiftUI

struct StatusPresentation {
    let title: String
    let detail: String
    let symbol: String
    let color: Color

    @MainActor
    init(monitor: CardMonitor) {
        let v = Self.values(for: monitor)
        title = v.0; detail = v.1; symbol = v.2; color = v.3
    }

    @MainActor
    private static func values(for monitor: CardMonitor) -> (String, String, String, Color) {
        switch monitor.status {
        case .noAccess:
            return ("Nema pristupa čitaču",
                "Aplikacija nema dozvolu za čitače kartica. Preuzmi zvaničnu verziju eKarte.",
                "lock.slash", .red)
        case .noReader:
            return ("Uključi čitač kartica",
                "Radi bilo koji USB čitač pametnih kartica, bez drajvera.",
                "cable.connector", .secondary)
        case .noCard:
            return ("Ubaci ličnu kartu",
                "Čip okrenut ka čitaču. Čitač: \(monitor.readerName ?? "nepoznat")",
                "creditcard", .secondary)
        case .probing, .reading:
            return ("Čitam karticu…", "Samo sekund.", "hourglass", .secondary)
        case .unsupportedCard:
            return ("Kartica nije podržana",
                "Ovo nije biometrijska lična karta sa čipom, ili je izdata pre 2014.",
                "exclamationmark.triangle", .orange)
        case .error(let message):
            return ("Problem sa karticom", message, "exclamationmark.triangle", .orange)
        case .ready:
            if monitor.tokenActive {
                return ("Kartica je spremna",
                    "Radi u Safariju, Chrome-u, Edge-u i Firefoxu.",
                    "checkmark.circle.fill", .green)
            } else {
                return ("macOS još ne nudi karticu browserima",
                    monitor.isInstalledInApplications
                        ? "Izvadi i ponovo ubaci karticu. Ako ne pomogne, otvori Pomoć."
                        : "Prevuci eKartu u folder Applications, pokreni je odatle i ponovo ubaci karticu.",
                    "exclamationmark.circle.fill", .orange)
            }
        }
    }
}

/// Panel u menu baru menja "stranice" umesto da otvara listove: poseban prozor bi zatvorio panel.
enum PanelPage { case main, help, changePIN }

struct ContentView: View {
    @EnvironmentObject var monitor: CardMonitor
    @ObservedObject private var updater = Updater.shared
    @State private var page: PanelPage = .main

    static let panelWidth: CGFloat = 336
    /// Razmak od ivice panela do kartice; ugao kartice je ugao panela minus ovaj razmak.
    private static let inset: CGFloat = 12
    private static let columnWidth: CGFloat = panelWidth - 2 * inset

    private var isReady: Bool { monitor.status == .ready && monitor.tokenActive }

    var body: some View {
        Group {
            switch page {
            case .main: mainPage
            case .help: HelpView { page = .main }
            case .changePIN: ChangePINView { page = .main }
            }
        }
        .frame(width: Self.panelWidth)
        .onChange(of: monitor.status) { _ in
            if page == .changePIN && monitor.status != .ready { page = .main }
        }
    }

    private var mainPage: some View {
        let p = StatusPresentation(monitor: monitor)
        let face = monitor.status == .ready ? CardFace(certificates: monitor.certificates, photo: monitor.photo, holder: monitor.holder) : nil

        return VStack(spacing: 12) {
                if let version = updater.availableVersion {
                    UpdateBanner(version: version) { updater.checkForUpdates() }
                }

                CardVisual(face: face, emptyMessage: p.title, emptySymbol: p.symbol,
                           insertHint: monitor.status == .noCard,
                           onSavePDF: monitor.holder == nil ? nil : savePDF)

                // Kad sve radi, dovoljan je naslov; objašnjenje treba samo kad nešto ne radi.
                StatusLine(presentation: p, showsDetail: !isReady)

                if isReady {
                    portals
                    SelfTestRow(changePIN: { page = .changePIN }, openHelp: { page = .help })
                }

                if !monitor.certificates.isEmpty {
                    certificates
                }

                footer
                Divider()
                Credits()
        }
        .frame(width: Self.columnWidth)
        .padding(Self.inset)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Tri portala u jednom redu; samo eUprava je istaknuta.
    private var portals: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Button { monitor.open(CardMonitor.links[0].url) } label: {
                    Text("Otvori eUpravu").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(CardPalette.steel)
                .keyboardShortcut(.defaultAction)
                .accessibilityHint("Otvara euprava.gov.rs u browseru")

                ForEach(CardMonitor.links.dropFirst(), id: \.title) { link in
                    Button(link.title == "eID portal" ? "eID" : link.title) { monitor.open(link.url) }
                        .buttonStyle(.bordered)
                        .help(tooltip(for: link))
                }
            }
            .controlSize(.large)

            SmartBoxHint(state: monitor.smartBox)
        }
    }

    private var certificates: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Sertifikati").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(monitor.certificates) { CertificateRow(cert: $0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Button("Pomoć") { page = .help }
            Spacer()
            Menu {
                SettingsMenuItem()
                Button("Proveri ažuriranja…") { Updater.shared.checkForUpdates() }
                Divider()
                Text("eKarta \(Updater.version)")
                Divider()
                Button("Zatvori eKartu") { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "gearshape")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Još opcija")
        }
        .buttonStyle(.link)
        .font(.subheadline)
        .padding(.top, 2)
    }
}

extension ContentView {
    /// Skenirana lična karta: izvod podataka sa kartice, za štampu.
    func savePDF() {
        guard let holder = monitor.holder else { return }
        let name = CardFace(certificates: monitor.certificates)?.holderName ?? "eKarta"
        CardReport.save(holder: holder, photo: monitor.photo, name: name)
    }

    /// ePorezi primaju karticu samo preko SmartBox dugmeta; uputstvo je u oblačiću.
    func tooltip(for link: (title: String, url: URL)) -> String {
        if link.title == "ePorezi", case .listening = monitor.smartBox {
            return "Na ePorezima izaberi „Kvalifikovani sertifikat · SmartBox“."
        }
        return link.url.host ?? link.title
    }
}

/// Potpis autora aplikacije i zahvalnica autoru projekata iz kojih je preuzet protokol kartice.
/// Stoji na dnu panela i u Podešavanjima.
struct Credits: View {
    var body: some View {
        VStack(spacing: 4) {
            Text("Napravio [Vladimir Babić](https://vladbabic.com)")
            Text("Protokol kartice preuzet iz projekata [srb-id-pkcs11](https://github.com/ubavic/srb-id-pkcs11) i [Baš Čelik](https://github.com/ubavic/bas-celik) Nikole Ubavića.")
        }
        .font(.caption2)
        .foregroundStyle(.tertiary)
        .tint(.secondary)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }
}

private struct StatusLine: View {
    let presentation: StatusPresentation
    var showsDetail = true

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: presentation.symbol).foregroundStyle(presentation.color)
                Text(presentation.title)
            }
            .font(.headline)
            if showsDetail {
                Text(presentation.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Red sertifikata: namena i stanje. Ime i datum su već na kartici; puni naziv je u oblačiću.
struct CertificateRow: View {
    let cert: CardCertificate

    /// Datum isteka se prikazuje tek kad je blizu.
    private static let warnAhead: TimeInterval = 60 * 24 * 60 * 60

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: cert.isSigningCertificate ? "signature" : "person.badge.key")
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(cert.isSigningCertificate ? "Potpisivanje dokumenata" : "Prijava na portale")
                .font(.subheadline)
            Spacer(minLength: 6)
            Text(state.text)
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundStyle(state.color)
        }
        .help(tooltip)
        .accessibilityElement(children: .combine)
    }

    private var state: (text: String, color: Color) {
        guard let date = cert.notAfter else { return ("", .secondary) }
        let now = Date()
        if date < now { return ("Istekao", .red) }
        if date.timeIntervalSince(now) < Self.warnAhead {
            return ("Ističe \(date.formatted(.serbianDate))", .orange)
        }
        return ("Važeći", .green)
    }

    private var tooltip: String {
        guard let date = cert.notAfter else { return cert.commonName }
        return "\(cert.commonName)\nVaži do \(date.formatted(date: .long, time: .omitted))"
    }
}

/// "Podešavanja…" u meniju sa zupčanikom. SwiftUI `Settings` scena se ne otvara iz aplikacije
/// koja živi samo u traci menija (ni `showSettingsWindow:` ni `openSettings`), pa Podešavanja
/// imaju svoj prozor.
struct SettingsMenuItem: View {
    @EnvironmentObject var monitor: CardMonitor

    var body: some View {
        Button("Podešavanja…") { SettingsPresenter.open(monitor: monitor) }
    }
}

/// Prozor Podešavanja. Dok je otvoren, aplikacija je "obična" (Dock ikonica, ⌘-Tab), da prozor
/// ne ostane iza drugih; posle zatvaranja se vraća u traku menija.
@MainActor
enum SettingsPresenter {
    private static var window: NSWindow?
    private static var closeObserver: NSObjectProtocol?

    static func open(monitor: CardMonitor) {
        let window = window ?? makeWindow(monitor: monitor)
        Self.window = window
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    private static func makeWindow(monitor: CardMonitor) -> NSWindow {
        let controller = NSHostingController(rootView: SettingsView().environmentObject(monitor))
        let window = NSWindow(contentViewController: controller)
        window.title = "Podešavanja"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { _ in
            Task { @MainActor in NSApp.setActivationPolicy(.accessory) }
        }
        return window
    }
}

/// Traka kad pozadinska provera nađe novu verziju; klik otvara Sparkle (beleške, preuzimanje, restart).
private struct UpdateBanner: View {
    let version: String
    let install: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.title3)
                .foregroundStyle(CardPalette.steel)
            Text("Dostupna je eKarta \(version)")
                .font(.callout.weight(.medium))
            Spacer()
            Button("Ažuriraj", action: install)
                .buttonStyle(.borderedProminent)
                .tint(CardPalette.steel)
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(CardPalette.steel.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// ePorezi karticu primaju samo preko SmartBox dugmeta; eKarta tu glumi SmartBox.
private struct SmartBoxHint: View {
    let state: SmartBoxServer.State

    var body: some View {
        switch state {
        case .listening:
            EmptyView() // uputstvo je u oblačiću na dugmetu ePorezi
        case .unavailable(let reason):
            Text("Prijava na ePoreze karticom nije dostupna. \(reason) Zatvori aplikaciju SmartBox ako je pokrenuta.")
                .font(.caption).foregroundStyle(.orange)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        case .starting:
            EmptyView()
        }
    }
}
