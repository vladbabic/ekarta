// MenuBarIcon.swift
// Ikonica u traci menija. Template slika gubi boju, pa se za stanje "kartica spremna" crta obična
// slika: ikonica u boji teksta trake menija (rešava se pri crtanju, pa prati svetlu/tamnu traku)
// i zelena kvačica u donjem desnom uglu, odvojena providnim prstenom.

import AppKit

enum MenuBarIcon {
    private static let symbol = "person.text.rectangle"
    private static let size = NSSize(width: 22, height: 16)

    static func image(ready: Bool) -> NSImage {
        guard ready else {
            let template = NSImage(systemSymbolName: symbol, accessibilityDescription: "eKarta")!
                .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))!
            template.isTemplate = true
            return template
        }
        let image = NSImage(size: size, flipped: false) { rect in
            drawBase(in: rect)
            drawBadge(in: rect)
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = "eKarta, kartica spremna"
        return image
    }

    private static func drawBase(in rect: NSRect) {
        guard let base = NSImage(systemSymbolName: symbol + ".fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular)) else { return }
        let baseRect = NSRect(x: 0, y: (rect.height - base.size.height) / 2,
                              width: base.size.width, height: base.size.height)
        // Boja teksta trake menija: oboji simbol preko njegove alfe.
        let tinted = NSImage(size: base.size, flipped: false) { r in
            base.draw(in: r)
            NSColor.labelColor.set()
            r.fill(using: .sourceAtop)
            return true
        }
        tinted.draw(in: baseRect)
    }

    private static func drawBadge(in rect: NSRect) {
        let d: CGFloat = 9
        let badge = NSRect(x: rect.maxX - d, y: rect.minY, width: d, height: d)
        // Providni prsten da se kvačica odvoji od ikonice.
        NSGraphicsContext.current?.compositingOperation = .destinationOut
        NSBezierPath(ovalIn: badge.insetBy(dx: -1.5, dy: -1.5)).fill()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
        NSColor.systemGreen.setFill()
        NSBezierPath(ovalIn: badge).fill()
        let check = NSBezierPath()
        check.move(to: NSPoint(x: badge.minX + d * 0.27, y: badge.minY + d * 0.52))
        check.line(to: NSPoint(x: badge.minX + d * 0.44, y: badge.minY + d * 0.33))
        check.line(to: NSPoint(x: badge.minX + d * 0.74, y: badge.minY + d * 0.68))
        check.lineWidth = 1.4
        check.lineCapStyle = .round
        check.lineJoinStyle = .round
        NSColor.white.setStroke()
        check.stroke()
    }
}
