// HelpView.swift
// Pomoć: rešavanje problema i PKCS#11 modul za Acrobat/NexU. Otvara se kao panel iz glavnog prozora.

import AppKit
import SwiftUI

struct HelpView: View {
    @EnvironmentObject var monitor: CardMonitor
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Pomoć").font(.title3.weight(.semibold))

                    tip("Koji sertifikat da izaberem?",
                        "Za prijavu biraj sertifikat koji se završava sa „Auth“. „Sign“ služi za potpisivanje dokumenata.")
                    tip("Browser ne nudi sertifikat",
                        "Zatvori browser do kraja (⌘Q), izvadi karticu, ubaci je ponovo i pokušaj opet.")
                    tip("Firefox",
                        "U about:config proveri da je security.osclientcerts.autoload uključeno (na Mac-u jeste podrazumevano).")
                    VStack(alignment: .leading, spacing: 6) {
                        Text("macOS ne vidi karticu").font(.headline)
                        Text("Pokreni eKartu iz foldera Applications. Ako ne pomogne, u Terminalu pokreni:")
                            .foregroundStyle(.secondary)
                        copyable("pluginkit -e use -i \(monitor.tokenPrefix)")
                    }
                    tip("Zaboravljen ili blokiran PIN",
                        "Posle 3 pogrešna PIN-a kartica se blokira. PIN se ne može pročitati sa kartice; deblokada i novi PIN su u policijskoj upravi, uz PUK iz koverte.")

                    if let path = monitor.pkcs11ModulePath {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Adobe Acrobat i APR (NexU)").font(.headline)
                            Text("Za potpisivanje PDF-ova ovim programima zadaj PKCS#11 modul:")
                                .foregroundStyle(.secondary)
                            copyable(path)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Zahvalnice").font(.headline)
                        Text("Komunikacija sa čipom (PKCS#15 aplet, PIN, potpis, fotografija) preuzeta je iz projekata [srb-id-pkcs11](https://github.com/ubavic/srb-id-pkcs11) i [Baš Čelik](https://github.com/ubavic/bas-celik) Nikole Ubavića. Hvala!")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Spacer()
                Button("Nazad") { onDone() }.keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }
        .frame(height: 460)
    }

    private func tip(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func copyable(_ text: String) -> some View {
        HStack {
            Text(text).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                .lineLimit(2).truncationMode(.middle)
            Spacer()
            Button("Kopiraj") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
