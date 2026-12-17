// ChangePINView.swift

import SwiftUI

struct ChangePINView: View {
    @EnvironmentObject var monitor: CardMonitor
    let onDone: () -> Void
    @State private var oldPIN = ""
    @State private var newPIN = ""
    @State private var confirmPIN = ""
    @State private var message: String?
    @State private var working = false

    private var valid: Bool {
        (4...8).contains(newPIN.count) && newPIN.allSatisfy(\.isNumber) && newPIN == confirmPIN && !oldPIN.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Promena PIN-a").font(.headline)
                Text("Pogrešan trenutni PIN troši jedan od 3 pokušaja.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Form {
                SecureField("Trenutni PIN", text: $oldPIN)
                SecureField("Novi PIN", text: $newPIN, prompt: Text("4–8 cifara"))
                SecureField("Ponovi novi PIN", text: $confirmPIN)
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button("Nazad") { onDone() }
                    .keyboardShortcut(.cancelAction)
                Button("Promeni PIN") {
                    working = true
                    Task {
                        do {
                            try await monitor.changePIN(old: oldPIN, new: newPIN)
                            message = "PIN je promenjen."
                            oldPIN = ""; newPIN = ""; confirmPIN = ""
                        } catch {
                            message = error.localizedDescription
                        }
                        working = false
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!valid || working)
            }
        }
        .padding(20)
    }
}
