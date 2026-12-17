// Updater.swift
// Sparkle 2: provera u pozadini (SUScheduledCheckInterval u project.yml) i ručno iz menija sa zupčanikom.
// Kad pozadinska provera nađe novu verziju, Sparkle ne iskače prozor (menu-bar app nema fokus),
// nego se u panelu pojavi traka "Nova verzija" koja jednim klikom pokreće instalaciju.
// Feed i javni EdDSA ključ su u Info.plist (project.yml); release proces je u docs/RELEASING.md.

import AppKit
import Sparkle

@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()

    /// Verzija koju je provera našla; nil kad je aplikacija ažurna.
    @Published private(set) var availableVersion: String?

    private let delegate = Delegate()
    private let controller: SPUStandardUpdaterController

    #if DEBUG
    private static var isDemo: Bool { DemoMode.isActive }
    #else
    private static let isDemo = false
    #endif

    private init() {
        controller = SPUStandardUpdaterController(
            startingUpdater: !Self.isDemo, updaterDelegate: delegate, userDriverDelegate: delegate)
        delegate.onUpdate = { [weak self] version in self?.availableVersion = version }
    }

    /// Menu-bar app nema Dock ikonicu, pa se prozor Sparkle-a inače otvara iza drugih prozora.
    func checkForUpdates() {
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }

    /// Sparkle sam preuzima i instalira nove verzije (traži i automatsku proveru).
    var installsAutomatically: Bool {
        get { controller.updater.automaticallyDownloadsUpdates }
        set {
            objectWillChange.send()
            if newValue { controller.updater.automaticallyChecksForUpdates = true }
            controller.updater.automaticallyDownloadsUpdates = newValue
        }
    }

    var lastCheck: Date? { controller.updater.lastUpdateCheckDate }

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    private final class Delegate: NSObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
        var onUpdate: (@MainActor (String?) -> Void)?

        private func report(_ version: String?) {
            Task { @MainActor [onUpdate] in onUpdate?(version) }
        }

        func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
            report(item.displayVersionString)
        }

        func updaterDidNotFindUpdate(_ updater: SPUUpdater) { report(nil) }

        // Pozadinsko otkriće: Sparkle ne otvara prozor, umesto toga traka u panelu.
        var supportsGentleScheduledUpdateReminders: Bool { true }

        func standardUserDriverShouldHandleShowingScheduledUpdate(
            _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
        ) -> Bool { false }
    }
}
