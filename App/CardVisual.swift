// CardVisual.swift
// Ilustracija lične karte: glavni vizuelni element prozora.
// Kad kartica nije u čitaču, crta se prazno mesto (isprekidani okvir); kad je ubačena, kartica
// "ulazi" odozgo — jedini animirani trenutak u aplikaciji.

import AppKit
import SwiftUI

enum CardPalette {
    static let ink = Color(red: 0x22 / 255, green: 0x38 / 255, blue: 0x4D / 255)
    static let steel = Color(red: 0x4F / 255, green: 0x73 / 255, blue: 0x91 / 255)
    static let chip = Color(red: 0xC8 / 255, green: 0xA2 / 255, blue: 0x4E / 255)
    static let paper = Color(red: 0xF2 / 255, green: 0xF4 / 255, blue: 0xF6 / 255)
}

/// Podaci sa kartice koje vredi prikazati na ilustraciji.
struct CardFace: Equatable {
    let holderName: String
    let documentNumber: String?
    let validUntil: Date?
    let photo: NSImage?
    let holder: CardHolder?

    /// CN sertifikata je oblika "<IME PREZIME> <broj> Auth".
    init?(certificates: [CardCertificate], photo: NSImage? = nil, holder: CardHolder? = nil) {
        self.photo = photo
        self.holder = holder
        guard let cert = certificates.first(where: { !$0.isSigningCertificate }) ?? certificates.first
        else { return nil }
        var parts = cert.commonName.split(separator: " ").map(String.init)
        if let last = parts.last, ["Auth", "Sign"].contains(last) { parts.removeLast() }
        if let last = parts.last, last.allSatisfy(\.isNumber) {
            documentNumber = last
            parts.removeLast()
        } else {
            documentNumber = nil
        }
        holderName = parts.joined(separator: " ")
        validUntil = cert.notAfter
    }
}

struct CardVisual: View {
    /// nil = nema kartice; tada se prikazuje `emptyMessage`.
    let face: CardFace?
    let emptyMessage: String
    let emptySymbol: String
    /// Čitač je tu, samo nema kartice: crta se čitač sa karticom koja ulazi.
    var insertHint = false
    /// "Sačuvaj skeniranu ličnu kartu": dugme na kartici kad se pređe mišem.
    var onSavePDF: (() -> Void)? = nil

    static let size = CGSize(width: 312, height: 197) // ID-1 odnos stranica, 85,6 × 54 mm

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let face {
                PresentCard(face: face, onSavePDF: onSavePDF)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            } else if insertHint, let reader = InsertCardHint.image {
                InsertCardHint(image: reader)
                    .transition(.opacity)
            } else {
                EmptySlot(message: emptyMessage, symbol: emptySymbol)
                    .transition(.opacity)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.55, dampingFraction: 0.78),
                   value: face)
    }
}

private struct EmptySlot: View {
    let message: String
    let symbol: String

    var body: some View {
        CardShape.shape
            .stroke(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            .foregroundStyle(.tertiary)
            .overlay {
                VStack(spacing: 8) {
                    Image(systemName: symbol).font(.system(size: 26, weight: .light))
                    Text(message).font(.callout)
                }
                .foregroundStyle(.secondary)
            }
    }
}

/// Čitač sa karticom i strelica koja blago "gura" karticu ka čitaču.
private struct InsertCardHint: View {
    static let image = Bundle.main.url(forResource: "InsertCard", withExtension: "png").flatMap(NSImage.init(contentsOf:))

    let image: NSImage
    @State private var nudge = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(nsImage: image)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    Image(systemName: "arrow.up.left")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                        .rotationEffect(.degrees(12))
                        .offset(x: nudge ? -5 : 0, y: nudge ? -4 : 0)
                        .position(x: geo.size.width * 0.5, y: geo.size.height * 0.92)
                }
            }
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { nudge = true }
            }
            .accessibilityLabel("Ubaci ličnu kartu u čitač, čipom napred")
    }
}

private struct PresentCard: View {
    let face: CardFace
    let onSavePDF: (() -> Void)?
    @State private var flipped = false
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.cardActionsAlwaysVisible) private var actionsAlwaysVisible
    @Environment(\.cardShowsBack) private var showsBack

    var body: some View {
        if let holder = face.holder {
            FlipCard(angle: flipped ? 180 : 0,
                     front: CardSurface(art: art) { content },
                     back: CardSurface { CardBack(holder: holder) })
                .contentShape(Rectangle())
                .onTapGesture { toggle() }
                .overlay(alignment: flipped ? .bottomTrailing : .topLeading) {
                    if hovering || actionsAlwaysVisible {
                        actions.transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.15), value: hovering)
                .onHover { inside in
                    hovering = inside
                    inside ? NSCursor.pointingHand.push() : NSCursor.pop()
                }
                .help(flipped ? "Klikni za prednju stranu" : "Klikni da okreneš karticu")
                .accessibilityElement(children: .combine)
                .accessibilityLabel(flipped ? "Poleđina lične karte" : "Lična karta: \(face.holderName)")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(named: "Okreni karticu") { toggle() }
                .onChange(of: face.holderName) { _ in flipped = false }
                .onAppear { if showsBack { flipped = true } }
        } else {
            CardSurface(art: art) { content }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Lična karta: \(face.holderName)")
        }
    }

    /// Ilustracija opštine prebivališta; bez eID podataka ostaje gradijent.
    private var art: NSImage? {
        guard let holder = face.holder else { return nil }
        return CardArt.front(community: holder.community, place: holder.place)
    }

    private func toggle() {
        withAnimation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.82)) { flipped.toggle() }
    }

    /// Dugmad na kartici. Prednja strana: pored čipa, PDF i okretanje. Poleđina je puna teksta,
    /// pa tamo stoji samo okretanje, u donjem desnom uglu.
    private var actions: some View {
        HStack(spacing: 6) {
            if let onSavePDF, !flipped {
                Button(action: onSavePDF) {
                    Label("PDF", systemImage: "arrow.down.to.line")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                }
                .buttonStyle(CardGlassButtonStyle())
                .help("Sačuvaj skeniranu ličnu kartu (PDF)")
                .accessibilityLabel("Sačuvaj skeniranu ličnu kartu kao PDF")
            }
            Button(action: toggle) {
                Image(systemName: "arrow.trianglehead.2.clockwise.rotate.90")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(CardGlassButtonStyle())
            .help(flipped ? "Prednja strana" : "Okreni karticu")
            .accessibilityLabel(flipped ? "Prednja strana kartice" : "Okreni karticu")
        }
        .padding(flipped ? EdgeInsets(top: 0, leading: 0, bottom: 10, trailing: 10)
                         : EdgeInsets(top: 18, leading: 62, bottom: 0, trailing: 0))
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                Chip()
                Spacer()
                if let photo = face.photo { Portrait(image: photo) }
            }
            Spacer(minLength: 6)
            Text(face.holderName)
                .font(.system(size: 19, weight: .semibold, design: .serif))
                .foregroundStyle(CardPalette.paper)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            HStack(alignment: .firstTextBaseline) {
                if let number = face.documentNumber {
                    Text(number)
                }
                Spacer()
                if let date = face.validUntil {
                    Text("Važi do \(date.formatted(.serbianDate))")
                }
            }
            .font(.system(size: 11, weight: .medium).monospacedDigit())
            .foregroundStyle(CardPalette.paper.opacity(0.7))
            .padding(.top, 4)
        }
        .frame(width: CardVisual.size.width - 36, height: CardVisual.size.height - 36)
    }
}

/// Zajednička podloga obe strane kartice: ilustracija opštine ili gradijent sa zaštitnom šarom.
private struct CardSurface<Content: View>: View {
    var art: NSImage? = nil
    @ViewBuilder let content: Content

    var body: some View {
        let shape = CardShape.shape
        shape
            .fill(LinearGradient(colors: [CardPalette.ink, CardPalette.steel],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                if let art {
                    Image(nsImage: art)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        // Zatamnjenje dna da ime i datumi ostanu čitljivi.
                        .overlay(LinearGradient(colors: [.clear, CardPalette.ink.opacity(0.8)],
                                                startPoint: .center, endPoint: .bottom))
                        .clipShape(shape)
                        .accessibilityHidden(true)
                } else {
                    Guilloche().stroke(CardPalette.paper.opacity(0.07), lineWidth: 0.8).clipShape(shape)
                }
            }
            .overlay(shape.stroke(.white.opacity(0.12), lineWidth: 1).clipShape(shape))
            .overlay(alignment: .topLeading) { content.padding(18) }
            .shadow(color: CardPalette.ink.opacity(0.3), radius: 12, y: 7)
    }
}

/// Okretanje oko vertikalne ose; na 90° se smenjuju strane, pa se poleđina ne vidi u ogledalu.
private struct FlipCard<Front: View, Back: View>: View, Animatable {
    var angle: Double
    let front: Front
    let back: Back

    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    var body: some View {
        ZStack {
            front.opacity(angle < 90 ? 1 : 0)
            back.rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0))
                .opacity(angle < 90 ? 0 : 1)
        }
        .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.35)
    }
}

/// Poleđina: prebivalište i lični podaci, kao na pravoj ličnoj karti.
private struct CardBack: View {
    let holder: CardHolder

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 4) {
            ForEach(holder.backOfCard) { field in
                GridRow {
                    Text(field.label)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(CardPalette.paper.opacity(0.55))
                        .gridColumnAlignment(.trailing)
                    Text(field.value)
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(CardPalette.paper)
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)
                        .textSelection(.enabled)
                }
            }
        }
        .frame(width: CardVisual.size.width - 36, height: CardVisual.size.height - 36, alignment: .topLeading)
    }
}

/// Fotografija nosioca, uokvirena kao na samoj ličnoj karti.
private struct Portrait: View {
    let image: NSImage

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        Image(nsImage: image)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: 64, height: 82)
            .clipShape(shape)
            .overlay(shape.strokeBorder(CardPalette.paper.opacity(0.35), lineWidth: 1))
            .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
            .accessibilityHidden(true)
    }
}

/// Kontaktni čip — zlatna pločica sa poljima kontakata.
private struct Chip: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        shape
            .fill(LinearGradient(colors: [CardPalette.chip.opacity(0.95), CardPalette.chip.opacity(0.7)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(ChipContacts().stroke(.black.opacity(0.25), lineWidth: 0.8).clipShape(shape))
            .frame(width: 36, height: 28)
    }
}

private struct ChipContacts: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.midY)); p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
        p.move(to: CGPoint(x: r.width * 0.34, y: r.minY)); p.addLine(to: CGPoint(x: r.width * 0.34, y: r.maxY))
        p.move(to: CGPoint(x: r.width * 0.66, y: r.minY)); p.addLine(to: CGPoint(x: r.width * 0.66, y: r.maxY))
        p.addRoundedRect(in: r.insetBy(dx: r.width * 0.34, dy: r.height * 0.25), cornerSize: CGSize(width: 3, height: 3))
        return p
    }
}

/// Tanke talasaste linije kao zaštitna šara na dokumentima.
private struct Guilloche: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        for i in 0..<14 {
            let baseY = r.height * (0.15 + Double(i) * 0.065)
            p.move(to: CGPoint(x: r.minX, y: baseY))
            for x in stride(from: 0.0, through: r.width, by: 4) {
                let y = baseY + sin(x / 28 + Double(i) * 0.5) * 9 + sin(x / 61) * 5
                p.addLine(to: CGPoint(x: x, y: y))
            }
        }
        return p
    }
}

/// Oblik kartice: na macOS 26+ ugao je koncentričan sa uglom prozora (ugao prozora minus
/// razmak do kartice), pa ivice idu paralelno. Ranije sistemi: fiksnih 14.
enum CardShape {
    static var shape: AnyShape {
        if #available(macOS 26, *) {
            return AnyShape(ConcentricRectangle(corners: .concentric(minimum: 12), isUniform: true))
        }
        return AnyShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Providno tamno dugme preko ilustracije kartice.
private struct CardGlassButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .background(Capsule().fill(.black.opacity(configuration.isPressed ? 0.65 : 0.45)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1))
            .contentShape(Capsule())
    }
}

private struct CardActionsVisibleKey: EnvironmentKey {
    static let defaultValue = false
}

private struct CardShowsBackKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Kartica se prikazuje okrenuta (DemoMode snimci poleđine).
    var cardShowsBack: Bool {
        get { self[CardShowsBackKey.self] }
        set { self[CardShowsBackKey.self] = newValue }
    }

    /// Dugmad na kartici vidljiva i bez miša (DemoMode snimci).
    var cardActionsAlwaysVisible: Bool {
        get { self[CardActionsVisibleKey.self] }
        set { self[CardActionsVisibleKey.self] = newValue }
    }
}

extension FormatStyle where Self == Date.FormatStyle {
    /// 01.11.2029.
    static var serbianDate: Date.FormatStyle {
        Date.FormatStyle(date: .numeric, time: .omitted, locale: Locale(identifier: "sr_Latn_RS"))
            .day(.twoDigits).month(.twoDigits).year()
    }
}
