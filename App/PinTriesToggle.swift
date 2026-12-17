// PinTriesToggle.swift
// Eksperimentalni prekidač za prikaz preostalih PIN pokušaja (vidi SerbianIDCard.pinTriesLeft).
// Uključivanje traži potvrdu: provera nije testirana na ovom apletu, pa je bezbedna samo
// sa karticom koja ima sva 3 pokušaja.

import SwiftUI

struct PinTriesToggle: View {
    @EnvironmentObject var monitor: CardMonitor
    @AppStorage(CardMonitor.pinTriesCheckKey) private var enabled = false
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Prikaži preostale pokušaje PIN-a (eksperimentalno)", isOn: Binding(
                get: { enabled },
                set: { on in
                    if on {
                        confirming = true
                    } else {
                        enabled = false
                        monitor.pinTriesSettingChanged()
                    }
                }
            ))
            Text("Kartica se pita bez slanja PIN-a. Još nije provereno da li to troši pokušaj.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .confirmationDialog("Uključiti proveru preostalih pokušaja?", isPresented: $confirming) {
            Button("Kartica ima sva 3 pokušaja — uključi") {
                enabled = true
                monitor.pinTriesSettingChanged()
            }
            Button("Otkaži", role: .cancel) {}
        } message: {
            Text("Uključi samo ako ubačena kartica sigurno ima sva 3 pokušaja PIN-a. Ako provera ipak troši pokušaj, kartica sa 1 preostalim pokušajem bi se blokirala.")
        }
    }
}
