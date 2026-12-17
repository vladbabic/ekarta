// SettingsView.swift
// Podešavanja (⌘, i zupčanik u panelu): pokretanje pri prijavi, ažuriranja, kartica,
// PKCS#11 modul za Acrobat/NexU i potpis autora.

import AppKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var monitor: CardMonitor
    @ObservedObject private var updater = Updater.shared
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var launchError: String?
    @State private var copied = false

    var body: some View {
        Form {
            Section("Opšte") {
                Toggle("Pokreni eKartu pri prijavi na Mac", isOn: Binding(
                    get: { launchAtLogin },
                    set: setLaunchAtLogin
                ))
                if let launchError {
                    Text(launchError).font(.caption).foregroundStyle(.red)
                }
            }

            Section("Ažuriranja") {
                Toggle("Automatski instaliraj ažuriranja", isOn: Binding(
                    get: { updater.installsAutomatically },
                    set: { updater.installsAutomatically = $0 }
                ))
                HStack {
                    Text(versionLine).foregroundStyle(.secondary)
                    Spacer()
                    Button("Proveri sada") { updater.checkForUpdates() }
                }
            }

            Section("Kartica") {
                PinTriesToggle()
            }

            if let path = monitor.pkcs11ModulePath {
                Section("Adobe Acrobat i APR (NexU)") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Ovim programima zadaj PKCS#11 modul:")
                            .font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Text(path)
                                .font(.system(.caption, design: .monospaced))
                                .lineLimit(1).truncationMode(.middle)
                                .textSelection(.enabled)
                            Spacer()
                            Button(copied ? "Kopirano" : "Kopiraj") { copy(path) }
                        }
                    }
                }
            }

            Section("O eKarti") {
                Credits()
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize()
        .onAppear { launchAtLogin = SMAppService.mainApp.status == .enabled }
    }

    private var versionLine: String {
        guard let date = updater.lastCheck else { return "eKarta \(Updater.version)" }
        let when = date.formatted(.relative(presentation: .named, unitsStyle: .wide).locale(Locale(identifier: "sr_Latn_RS")))
        return "eKarta \(Updater.version) · provereno \(when)"
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchError = nil
        } catch {
            launchError = "Nije uspelo: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            copied = false
        }
    }
}
