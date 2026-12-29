import AppKit

/// Draws the `keys` of a hint as keycaps, inside the running text.
extension Paragraph {
    static func keyed(_ text: String, size: CGFloat, color: NSColor = Theme.ink2) -> Paragraph {
        let field = make("", size: size, color: color)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 6
        style.lineBreakMode = .byWordWrapping
        let plain: [NSAttributedString.Key: Any] = [.font: Theme.font(size), .foregroundColor: color, .paragraphStyle: style]
        let result = NSMutableAttributedString()
        // Every second piece is a key.
        for (index, piece) in text.components(separatedBy: "`").enumerated() where !piece.isEmpty {
            if index % 2 == 0 {
                result.append(NSAttributedString(string: piece, attributes: plain))
            } else {
                let key = NSMutableAttributedString(attachment: cap(piece, size: size - 1))
                key.addAttributes(plain, range: NSRange(location: 0, length: key.length))
                result.append(key)
            }
        }
        field.attributedStringValue = result
        field.setAccessibilityLabel(text.replacingOccurrences(of: "`", with: ""))
        return field
    }

    private static func cap(_ key: String, size: CGFloat) -> NSTextAttachment {
        let font = NSFont.monospacedSystemFont(ofSize: size, weight: .medium)
        let height = ceil(size * 1.55)
        let width = max(height, ceil((key as NSString).size(withAttributes: [.font: font]).width) + 10)
        // Drawn when shown, so it follows light and dark.
        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { rect in
            let box = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
            Theme.f1.setFill()
            box.fill()
            Theme.line.setStroke()
            box.lineWidth = 1
            box.stroke()
            let label = NSAttributedString(string: key, attributes: [.font: font, .foregroundColor: Theme.ink])
            let fits = label.size()
            label.draw(at: NSPoint(x: rect.midX - fits.width / 2, y: rect.midY - fits.height / 2))
            return true
        }
        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = NSRect(x: 0, y: -(height - size) / 2 + 0.5, width: width, height: height)
        return attachment
    }
}
