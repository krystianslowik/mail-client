import AppKit

/// Colors of direction B (design/gen.py) and of the sidebar (design/sidebar). Everything resolves per appearance at draw time.
enum Theme {
    static func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }

    static func dynamic(_ light: NSColor, _ dark: NSColor) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
    }

    static let ink = dynamic(rgb(0x0E0F10, 0.90), rgb(0xFFFFFF, 0.86))
    static let ink2 = dynamic(rgb(0x0E0F10, 0.66), rgb(0xFFFFFF, 0.70))
    static let line = dynamic(rgb(0x0E0F10, 0.10), rgb(0xFFFFFF, 0.11))
    static let f0 = dynamic(rgb(0x0E0F10, 0.05), rgb(0xFAFBFF, 0.07))
    static let f1 = dynamic(rgb(0x0E0F10, 0.09), rgb(0xFAFBFF, 0.13))
    static let page = dynamic(rgb(0xFFFFFF), rgb(0x1A1C1E))
    static let panel = dynamic(rgb(0xFAF9F5), rgb(0x262927))
    static let main = dynamic(rgb(0x202321), rgb(0xFAF9F5))
    static let onMain = dynamic(rgb(0xFAF9F5), rgb(0x202321))
    static let current = dynamic(rgb(0xFFFFFF, 0.85), rgb(0xFAFBFF, 0.20))
    static let scrim = dynamic(rgb(0x000000, 0.18), rgb(0x000000, 0.45))

    // By account slot. No blue.
    static let accountTints = [rgb(0x75602B), rgb(0x8E4A76), rgb(0x466B50), rgb(0x96533C), rgb(0x66672F), rgb(0x6F4A78)]
    static let accountSymbols = ["briefcase", "house", "shippingbox", "target", "heart", "leaf"]
    static let ownTint = rgb(0x606163)
    static let star = dynamic(rgb(0xA87B12), rgb(0xE0B64C))
    /// Swipe tiles carry white text in both appearances.
    static let readTile = rgb(0x6F4A78)
    static let swipeArchive = rgb(0x466B50)
    static let swipeTrash = rgb(0x9E4336)
    static let swipeSnooze = rgb(0x8A6416)
    static let danger = dynamic(rgb(0x9E4336), rgb(0xE08A7C))

    static func tint(_ slot: Int) -> NSColor { accountTints[slot % accountTints.count] }

    static func symbol(_ slot: Int?) -> String {
        slot.map { accountSymbols[$0 % accountSymbols.count] } ?? "square.stack.3d.up"
    }

    private static let windowTints: [(Int, Int, Int, Int)] = [
        (0xF7EED2, 0xEBD592, 0x3D3420, 0x1E1A10), (0xF7EEF3, 0xDDB4D2, 0x4A2A3A, 0x1F1520),
        (0xE6EDE3, 0xC4D3C0, 0x2F3B33, 0x171E1A), (0xF8ECE6, 0xE6BFAE, 0x4A2E26, 0x221613),
        (0xEFEFE2, 0xD3D4B0, 0x35361F, 0x1B1C10), (0xF1ECF3, 0xD2C0D8, 0x3C2D42, 0x1C1520),
    ]

    /// Window background of an account; nil for all accounts.
    static func background(_ slot: Int?) -> (from: NSColor, to: NSColor) {
        let t = slot.map { windowTints[$0 % windowTints.count] } ?? (0xF4F1EA, 0xE4DDD2, 0x3A3631, 0x211F1C)
        return (dynamic(rgb(t.0), rgb(t.2)), dynamic(rgb(t.1), rgb(t.3)))
    }

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        .systemFont(ofSize: size, weight: weight)
    }
}

@MainActor
enum Draw {
    static func attributes(_ font: NSFont, _ color: NSColor, _ align: NSTextAlignment = .left) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        paragraph.alignment = align
        return [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
    }

    static func width(_ text: String, _ font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// One line, truncated, vertically centred in `rect`.
    static func text(_ text: String, in rect: NSRect, font: NSFont, color: NSColor, align: NSTextAlignment = .left) {
        let height = ceil(font.ascender - font.descender + font.leading)
        let line = NSRect(x: rect.minX, y: rect.midY - height / 2, width: max(rect.width, 0), height: height)
        (text.replacingOccurrences(of: "\n", with: " ") as NSString)
            .draw(with: line, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                  attributes: attributes(font, color, align), context: nil)
    }

    static func box(_ rect: NSRect, radius: CGFloat, fill: NSColor) {
        fill.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }

    /// The selected row: a light plate lifted off the panel.
    static func raised(_ rect: NSRect, radius: CGFloat) {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.10)
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.set()
        box(rect, radius: radius, fill: Theme.current)
        NSGraphicsContext.restoreGraphicsState()
    }

    static func symbol(_ name: String, in rect: NSRect, size: CGFloat, color: NSColor) {
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) else { return }
        let origin = NSPoint(x: rect.midX - image.size.width / 2, y: rect.midY - image.size.height / 2)
        image.draw(in: NSRect(origin: origin, size: image.size), from: .zero, operation: .sourceOver,
                   fraction: 1, respectFlipped: true, hints: nil)
    }
}
