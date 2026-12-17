// DemoMode.swift
// Samo za razvoj (DEBUG): `eKarta -EKartaSnapshot <folder>` iscrtava panel sa izmišljenim
// podacima (bez čitača, kartice, Sparkle-a i Keychain-a), snima PNG za svako stanje i izlazi.
// Tako se izgled panela proverava pravim SwiftUI/AppKit kodom, bez kartice u ruci.

#if DEBUG
import AppKit
import SwiftUI

enum DemoScenario: String, CaseIterable {
    case ready
    case noCard = "no-card"
    case pinLow = "pin-low"
    /// Kartica spremna, sa dugmadima na kartici kao kad je miš iznad nje.
    case hover
    /// Poleđina kartice, sa dugmetom za okretanje.
    case back
    /// Korisnik je pritisnuo Escape u prozoru za PIN.
    case pinCancelled = "pin-cancelled"
}

enum DemoMode {
    static var snapshotDirectory: URL? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-EKartaSnapshot"), i + 1 < args.count else { return nil }
        return URL(fileURLWithPath: args[i + 1], isDirectory: true)
    }

    static var isActive: Bool { snapshotDirectory != nil }

    /// Samopotpisani EC sertifikati sa CN kao na kartici; izmišljena osoba.
    static func certificates() -> [CardCertificate] {
        [(auth, Data([0x71, 0x02])), (sign, Data([0x71, 0x04]))].compactMap { b64, fid in
            Data(base64Encoded: b64).map {
                CardCertificate(certificateFID: fid, privateKeyFID: nil, der: $0, keySizeBits: 2048, canDecrypt: false)
            }
        }
    }

    static func holder() -> CardHolder {
        CardHolder(demoCommunity: "BEOGRAD", place: "STARI GRAD")
    }

    /// Siva silueta umesto fotografije.
    static func photo() -> NSImage {
        let size = NSSize(width: 128, height: 164)
        return NSImage(size: size, flipped: false) { rect in
            NSColor(calibratedWhite: 0.78, alpha: 1).setFill()
            rect.fill()
            let config = NSImage.SymbolConfiguration(pointSize: 96, weight: .regular)
                .applying(.init(paletteColors: [NSColor(calibratedWhite: 0.55, alpha: 1)]))
            if let person = NSImage(systemSymbolName: "person.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(config) {
                let s = person.size
                person.draw(in: NSRect(x: (rect.width - s.width) / 2, y: 0, width: s.width, height: s.height))
            }
            return true
        }
    }

    private static let auth = "MIIBrzCCAVSgAwIBAgIUCHM/itQkwxGyViaeS4X9VQjM/xUwCgYIKoZIzj0EAwIwNTEzMDEGA1UEAwwq0J/QldCi0JDQoCDQn9CV0KLQoNCe0JLQmNCLIDAxMjM0NTY3OCBBdXRoMB4XDTI0MTEwMTAwMDAwMFoXDTI5MTEwMTAwMDAwMFowNTEzMDEGA1UEAwwq0J/QldCi0JDQoCDQn9CV0KLQoNCe0JLQmNCLIDAxMjM0NTY3OCBBdXRoMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEIbtrSZdLSNc7umvT8YMgFLtq3Y3QVzWTzlyZK3Udxp139uDKuKGmVh25PPiaU46i9gWGTf0hfF/Mx5lt0r4UCaNCMEAwHQYDVR0OBBYEFIndi0z2pbWEOLWmKZf1McX95Z9hMA8GA1UdEwEB/wQFMAMBAf8wDgYDVR0PAQH/BAQDAgWgMAoGCCqGSM49BAMCA0kAMEYCIQDrXTF6k6JJf8KTOOXL6glIppJLcbEr90DHDhS03T2S/AIhAOnkIcC/6Hv26hjh1Nh+Px6yYRJp7MIfhtDpbGSiBhJ4"
    private static let sign = "MIIBrjCCAVSgAwIBAgIUZkmguUiAWY8XSgUp9JGq4AXiyVMwCgYIKoZIzj0EAwIwNTEzMDEGA1UEAwwq0J/QldCi0JDQoCDQn9CV0KLQoNCe0JLQmNCLIDAxMjM0NTY3OCBTaWduMB4XDTI0MTEwMTAwMDAwMFoXDTI5MTEwMTAwMDAwMFowNTEzMDEGA1UEAwwq0J/QldCi0JDQoCDQn9CV0KLQoNCe0JLQmNCLIDAxMjM0NTY3OCBTaWduMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEmg+NuKI1CqKj+ue39qCGVZGWWJClVLBf1/zpR8/W1UlA/6G8GY/GTCKnyTJN921LK4bgJqj7RCuLlE3Vf8tK2KNCMEAwHQYDVR0OBBYEFMIh3oUPzrJFovfGbh00t6347jLlMA8GA1UdEwEB/wQFMAMBAf8wDgYDVR0PAQH/BAQDAgZAMAoGCCqGSM49BAMCA0gAMEUCIF4b/uzOsO2ClvTzuWSp3tJAPQCEGCIcte6k8Xx8Lta1AiEApCPplWaxdyr1Cjgeqp11xKGTxUsuOxSjLbd8TQb91UY="
}

/// Hostuje pravi `ContentView` u prozoru sa istim materijalom kao panel u traci menija i snima ga.
@MainActor
enum SnapshotRunner {
    static func run(into dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Task { @MainActor in
            for scenario in DemoScenario.allCases {
                let monitor = CardMonitor(demo: scenario)
                let panel = ContentView()
                    .environmentObject(monitor)
                    .environment(\.cardActionsAlwaysVisible, scenario == .hover || scenario == .back)
                    .environment(\.cardShowsBack, scenario == .back)
                    .containerShape(RoundedRectangle(cornerRadius: panelRadius, style: .continuous))
                await capture(panel, radius: panelRadius, name: scenario.rawValue, into: dir)
            }
            let settings = SettingsView().environmentObject(CardMonitor(demo: .ready))
            await capture(settings, radius: 12, name: "settings", into: dir)
            NSApp.terminate(nil)
        }
    }

    /// Približan ugao panela u traci menija na macOS 26.
    private static let panelRadius: CGFloat = 26

    private static func capture<V: View>(_ view: V, radius: CGFloat, name: String, into dir: URL) async {
        let hosting = NSHostingView(rootView: view)
        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.state = .active
        effect.blendingMode = .behindWindow
        effect.wantsLayer = true
        effect.layer?.cornerRadius = radius
        effect.layer?.masksToBounds = true
        effect.addSubview(hosting)

        let window = KeyWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = effect
        layout(window, effect, hosting)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)

        try? await Task.sleep(nanoseconds: 1_800_000_000) // animacija ulaska kartice
        layout(window, effect, hosting)
        try? await Task.sleep(nanoseconds: 400_000_000)

        defer { window.orderOut(nil) }
        guard let image = CGWindowListCreateImage(.null, .optionIncludingWindow,
                                                  CGWindowID(window.windowNumber),
                                                  [.boundsIgnoreFraming, .bestResolution]),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else {
            NSLog("eKarta snapshot: capture failed for \(name)")
            return
        }
        try? png.write(to: dir.appendingPathComponent("\(name).png"))
    }

    private static func layout(_ window: NSWindow, _ effect: NSView, _ hosting: NSView) {
        let size = hosting.fittingSize
        window.setFrame(NSRect(x: 60, y: 60, width: size.width, height: size.height), display: true)
        effect.frame = NSRect(origin: .zero, size: size)
        hosting.frame = effect.bounds
    }
}
/// Bez okvira prozor inače ne može da bude "key", pa bi istaknuta dugmad izgledala neaktivno.
private final class KeyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}
#endif
