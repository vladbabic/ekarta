// EKartaApp.swift
// Menu-bar aplikacija: ikonica u traci menija otvara panel sa karticom. Nema Dock ikonice
// (LSUIElement u project.yml); izlaz i podešavanja su u meniju sa zupčanikom u panelu.

import AppKit
import SwiftUI

@main
struct EKartaApp: App {
    @StateObject private var monitor = CardMonitor()

    init() {
        #if DEBUG
        if let dir = DemoMode.snapshotDirectory {
            DispatchQueue.main.async { SnapshotRunner.run(into: dir) }
            return
        }
        #endif
        _ = Updater.shared // pokreće Sparkle (provera ažuriranja na 6 h)
        DispatchQueue.global(qos: .utility).async { MUPCertificates.installIfNeeded() }
    }

    var body: some Scene {
        MenuBarExtra {
            ContentView()
                .environmentObject(monitor)
        } label: {
            Image(nsImage: MenuBarIcon.image(ready: monitor.status == .ready && monitor.tokenActive))
                .accessibilityLabel("eKarta")
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView().environmentObject(monitor)
        }
    }
}
