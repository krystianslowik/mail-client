import AppKit

/// Colors of direction B (design/gen.py). Everything resolves per appearance at draw time.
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
    static let backgroundTop = dynamic(rgb(0xF4F1EA), rgb(0x3A3631))
    static let backgroundBottom = dynamic(rgb(0xE4DDD2), rgb(0x211F1C))
    static let scrim = dynamic(rgb(0x000000, 0.18), rgb(0x000000, 0.45))

    static let accountTints = [rgb(0x75602B), rgb(0x8E4A76), rgb(0x466B50), rgb(0x3D5A80)]
    static let ownTint = rgb(0x606163)

    static func tint(_ index: Int) -> NSColor { accountTints[index % accountTints.count] }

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
