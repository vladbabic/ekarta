// CardReport.swift
// "Sačuvaj PDF…": A4 štampa podataka sa lične karte, ista kao štampa u Čeliku.
// Strana se crta SwiftUI-jem i renderuje u vektorski PDF; čuva se samo gde korisnik izabere.

import AppKit
import SwiftUI

enum CardReport {
    static let pageSize = CGSize(width: 595, height: 842) // A4 u pt

    /// Pita gde da sačuva, upisuje PDF i otvara ga (Pregled → štampa).
    @MainActor
    static func save(holder: CardHolder, photo: NSImage?, name: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "Lična karta – \(name).pdf"
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try pdf(holder: holder, photo: photo).write(to: url, options: .atomic)
            NSWorkspace.shared.open(url)
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "PDF nije sačuvan"
            alert.runModal()
        }
    }

    @MainActor
    static func pdf(holder: CardHolder, photo: NSImage?) throws -> Data {
        let renderer = ImageRenderer(content: ReportPage(holder: holder, photo: photo, printed: Date()))
        renderer.proposedSize = ProposedViewSize(pageSize)
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: pageSize)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        renderer.render { _, draw in
            ctx.beginPDFPage(nil)
            draw(ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }
}

/// Strana u formatu štampe iz Čelika ("Čitač elektronske lične karte: štampa podataka").
/// Svaka linija i svaki red stoje na apsolutnoj poziciji izmerenoj sa Čelikove A4 štampe (pt od
/// gornjeg levog ugla), pa nema nagomilavanja razmaka. Tekst je Arial, sve crno na belom.
private struct ReportPage: View {
    let holder: CardHolder
    let photo: NSImage?
    let printed: Date

    private enum M {
        static let lineX: CGFloat = 58.1, lineWidth: CGFloat = 476.5, lineHeight: CGFloat = 1.2
        static let rules: [CGFloat] = [55.8, 82.9, 260.3, 283.5, 491.9, 514.4, 608.2, 687.9, 748.4]
        static let textX: CGFloat = 67.4
        static let valueX: CGFloat = 175.1
        static let secondLine: CGFloat = 11.6  // razmak redova labele u dva reda
        static let title = (y: CGFloat(69.0), size: CGFloat(13.5))
        static let photo = CGRect(x: 58.9, y: 96.8, width: 120.1, height: 151.1)
        static let citizenHeader: CGFloat = 271.9
        static let citizenRows: [CGFloat] = [295.2, 317.6, 340.9, 364.1, 386.6, 422.2, 456.3, 479.5]
        static let documentHeader: CGFloat = 502.0
        static let documentRows: [CGFloat] = [525.3, 548.5, 571.7, 595.0]
        static let printDate: CGFloat = 620.6
        static let footnote = (x: CGFloat(57.4), y: CGFloat(699.6), pitch: CGFloat(9.4), size: CGFloat(8.8))
        static let body: CGFloat = 10
    }

    /// Prelomi su isti kao u Čelikovoj štampi.
    private static let footnotes = [
        "1. U čipu lične karte, podaci o imenu i prezimenu imaoca lične karte ispisani su na nacionalnom pismu onako kako su",
        "ispisani na samom obrascu lične karte, dok su ostali podaci ispisani latiničkim pismom.",
        "2. Ako se ime lica sastoji od dve reči čija je ukupna dužina između 20 i 30 karaktera ili prezimena od dve reči čija je",
        "ukupna dužina između 30 i 36 karaktera, u čipu lične karte izdate pre 18.08.2014. godine, druga reč u imenu ili",
        "prezimenu skraćuje se na prva dva karaktera.",
    ]

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.white
            ForEach(M.rules, id: \.self) { y in
                Rectangle().fill(Color.black)
                    .frame(width: M.lineWidth, height: M.lineHeight)
                    .offset(x: M.lineX, y: y - M.lineHeight / 2)
            }
            text("ČITAČ ELEKTRONSKE LIČNE KARTE: ŠTAMPA PODATAKA", x: M.textX, y: M.title.y, size: M.title.size)
            if let photo {
                Image(nsImage: photo)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: M.photo.width, height: M.photo.height)
                    .clipped()
                    .offset(x: M.photo.minX, y: M.photo.minY)
            }
            text("Podaci o građaninu", x: M.textX, y: M.citizenHeader)
            rows(holder.printCitizen, at: M.citizenRows)
            text("Podaci o dokumentu", x: M.textX, y: M.documentHeader)
            rows(holder.printDocument, at: M.documentRows)
            text("Datum štampe: \(printed.formatted(.serbianDate))", x: M.textX, y: M.printDate)
            ForEach(Array(Self.footnotes.enumerated()), id: \.offset) { i, line in
                text(line, x: M.footnote.x, y: M.footnote.y + CGFloat(i) * M.footnote.pitch, size: M.footnote.size)
            }
        }
        .foregroundStyle(Color.black)
        .frame(width: CardReport.pageSize.width, height: CardReport.pageSize.height, alignment: .topLeading)
        .environment(\.colorScheme, .light)
    }

    @ViewBuilder
    private func rows(_ fields: [CardHolder.Field], at ys: [CGFloat]) -> some View {
        ForEach(Array(zip(fields, ys)), id: \.0.label) { field, y in
            let lines = field.label.components(separatedBy: "\n")
            ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                text(line, x: M.textX, y: y + CGFloat(i) * M.secondLine)
            }
            text(field.value, x: M.valueX, y: y)
        }
    }

    /// Jedan red teksta čija je sredina velikih slova na visini `y`.
    private func text(_ string: String, x: CGFloat, y: CGFloat, size: CGFloat = M.body) -> some View {
        let font = NSFont(name: "ArialMT", size: size) ?? .systemFont(ofSize: size)
        let baseline = y + font.capHeight / 2
        return Text(string)
            .font(Font(font))
            .lineLimit(1)
            .fixedSize()
            .offset(x: x, y: baseline - font.ascender)
    }
}
