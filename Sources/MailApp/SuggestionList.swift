import AppKit
import MailCore

/// The addresses offered under a recipient field. A click takes one; the keys are the field's.
final class SuggestionList: NSView {
    private static let row: CGFloat = 32
    private static let edge: CGFloat = 4

    private var rows: [Address] = []
    var picked: (Int) -> Void = { _ in }

    override var isFlipped: Bool { true }
    var fittingHeight: CGFloat { CGFloat(rows.count) * Self.row + 2 * Self.edge }

    func show(_ addresses: [Address], selected: Int?) {
        rows = addresses
        subviews.forEach { $0.removeFromSuperview() }
        for (index, address) in addresses.enumerated() {
            // The address is always in sight, as in the pills.
            let name = address.name, email = address.email
            let row = Canvas(label: name.isEmpty ? email : "\(name), \(email)", action: { [weak self] in
                self?.picked(index)
            }) { bounds in
                if index == selected { Draw.box(bounds, radius: 7, fill: Theme.f1) }
                let room = max(0, bounds.width - 16)
                let width = name.isEmpty ? 0 : min(Draw.width(name, Theme.font(12, .medium)) + 6, room * 0.6)
                if !name.isEmpty {
                    Draw.text(name, in: NSRect(x: 8, y: 0, width: width, height: bounds.height),
                              font: Theme.font(12, .medium), color: Theme.ink)
                }
                Draw.text(email, in: NSRect(x: 8 + width, y: 0, width: room - width, height: bounds.height),
                          font: Theme.font(12), color: name.isEmpty ? Theme.ink : Theme.ink2)
            }
            addSubview(row)
        }
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        for (index, row) in subviews.enumerated() {
            row.frame = NSRect(x: Self.edge, y: Self.edge + CGFloat(index) * Self.row,
                               width: max(0, bounds.width - 2 * Self.edge), height: Self.row)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        Draw.box(bounds, radius: 10, fill: Theme.line)
        Draw.box(bounds.insetBy(dx: 1, dy: 1), radius: 9, fill: Theme.page)
    }
}
