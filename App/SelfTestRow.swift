// SelfTestRow.swift
// Red "PIN": preostali pokušaji i probni potpis istim putem kao browser (CardSelfTest).
// Promena PIN-a je retka radnja, pa je u meniju ⋯.
// Kad ostane jedan pokušaj (ili nijedan), ispod reda stoji upozorenje.

import SwiftUI

struct SelfTestRow: View {
    @EnvironmentObject var monitor: CardMonitor
    let changePIN: () -> Void
    let openHelp: () -> Void

    private var tries: Int? { monitor.pinTriesLeft }
    private var isBlocked: Bool { tries == 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 15))
                    .foregroundStyle(color)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.subheadline.weight(.semibold))
                    subtitle
                }
                Spacer(minLength: 6)
                if monitor.selfTest == .running {
                    ProgressView().controlSize(.small)
                } else if !isBlocked {
                    Button(showsRetry ? "Ponovo" : "Proveri") { monitor.runSelfTest() }
                        .controlSize(.small)
                        .help("Probni potpis: traži PIN i proverava karticu istim putem kao browser")
                }
                Menu {
                    if !isBlocked {
                        Button("Promeni PIN…", action: changePIN)
                    }
                    Button("Zaboravljen ili blokiran PIN", action: openHelp)
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: 22, height: 22)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Još opcija za PIN")
                .accessibilityLabel("Još opcija za PIN")
            }
            if let tries, tries <= 1 {
                TriesWarning(tries: tries)
            }
        }
        .padding(.vertical, 10)
        .overlay(alignment: .top) { Divider() }
        .overlay(alignment: .bottom) { Divider() }
    }

    @ViewBuilder
    private var subtitle: some View {
        if monitor.selfTest == .idle {
            if let tries {
                TriesDots(tries: tries)
            } else {
                Text("Proveri pre prijave na portal")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } else {
            Text(detail)
                .font(.caption)
                .foregroundStyle(monitor.selfTest.isFailure ? Color.red : .secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Escape u prozoru za PIN je izbor, ne kvar: dugme ostaje "Proveri".
    private var showsRetry: Bool {
        switch monitor.selfTest {
        case .passed, .failed: return true
        default: return false
        }
    }

    private var title: String {
        switch monitor.selfTest {
        case .idle: return "PIN"
        case .running: return "Unesi PIN u prozoru macOS-a"
        case .passed: return "PIN je ispravan"
        case .cancelled: return "Provera prekinuta"
        case .failed: return "Prijava neće raditi"
        }
    }

    private var detail: String {
        switch monitor.selfTest {
        case .idle: return ""
        case .running: return "Pravim probni potpis, istim putem kao browser."
        case .passed(let name): return "Na portalu izaberi sertifikat „\(name)“."
        case .cancelled: return "PIN nije unet."
        case .failed(let message): return message
        }
    }

    private var symbol: String {
        switch monitor.selfTest {
        case .passed: return "checkmark.seal.fill"
        case .failed: return "xmark.octagon.fill"
        default: return "key.horizontal"
        }
    }

    private var color: Color {
        switch monitor.selfTest {
        case .passed: return .green
        case .failed: return .red
        default: return .secondary
        }
    }
}

private extension SelfTestState {
    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }
}

/// Tri tačke, popunjene koliko je pokušaja ostalo.
private struct TriesDots: View {
    let tries: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(i < tries ? tint : Color.secondary.opacity(0.3))
                    .frame(width: 6, height: 6)
            }
            Text(tries == 0 ? "PIN je blokiran" : "\(tries) od 3 pokušaja")
                .font(.caption)
                .foregroundStyle(tries >= 2 ? Color.secondary : tint)
                .padding(.leading, 3)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tries == 0 ? "PIN je blokiran" : "Preostalo pokušaja PIN-a: \(tries) od 3")
    }

    private var tint: Color {
        switch tries {
        case 0: return .red
        case 1: return .orange
        default: return .green
        }
    }
}

/// Upozorenje kad je kartica jedan pogrešan PIN od blokade (ili je već blokirana).
private struct TriesWarning: View {
    let tries: Int

    var body: some View {
        let tint: Color = tries == 0 ? .red : .orange
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: tries == 0 ? "lock.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(tries == 0 ? "PIN je blokiran" : "Ostao je 1 pokušaj")
                    .font(.subheadline.weight(.semibold))
                Text(tries == 0
                     ? "Deblokada je u policijskoj upravi, uz PUK iz koverte koju si dobio uz karticu."
                     : "Još jedan pogrešan PIN blokira karticu. Ako nisi siguran, PIN je u koverti koju si dobio uz karticu.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(tint.opacity(0.35), lineWidth: 1))
    }
}
