import AppKit
import MailCore
import MailUI

/// Pills for the finished addresses and a text input after them.
final class RecipientField: NSView, NSTextFieldDelegate {
    private static let pill: CGFloat = 30
    private static let gap: CGFloat = 8
    private static let margin: CGFloat = 8

    let input = NSTextField()
    private(set) var recipients = Recipients()
    private var pills: [Canvas] = []
    var changed: (String) -> Void = { _ in }
    /// The number of lines may have changed.
    var resized: () -> Void = {}
    var removeLabel = ""
    private var wasEmpty = true

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        input.isBordered = false
        input.drawsBackground = false
        input.focusRingType = .none
        input.font = Theme.font(13)
        input.textColor = Theme.ink
        input.usesSingleLineMode = true
        input.cell?.isScrollable = true
        input.delegate = self
        addSubview(input)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(input) }

    /// Takes a value from the model, unless it is what the field already holds.
    func show(_ value: String) {
        guard value != recipients.value else { return }
        recipients = Recipients(value)
        input.stringValue = recipients.typed
        rebuild()
    }

    func controlTextDidChange(_ notification: Notification) {
        recipients.type(input.stringValue)
        apply()
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        recipients.finish()
        apply()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) {
            recipients.finish()
            apply()
            return true
        }
        if selector == #selector(NSResponder.deleteBackward(_:)) && textView.string.isEmpty && !recipients.pills.isEmpty {
            recipients.remove(recipients.pills.count - 1)
            apply()
            return true
        }
        return false
    }

    private func apply() {
        if input.stringValue != recipients.typed { input.stringValue = recipients.typed }
        if pills.count != recipients.pills.count {
            rebuild()
        } else if recipients.typed.isEmpty != wasEmpty {
            needsLayout = true
            resized()
        }
        wasEmpty = recipients.typed.isEmpty
        changed(recipients.value)
    }

    private func rebuild() {
        pills.forEach { $0.removeFromSuperview() }
        pills = recipients.pills.enumerated().map { index, address in
            // The address is always in sight, so a name cannot pose as someone else.
            let name = address.name, email = address.email
            let nameWidth = name.isEmpty ? 0 : Draw.width(name, Theme.font(13)) + 8
            let width = 14 + nameWidth + Draw.width(email, Theme.font(12)) + 34
            let pill = Canvas(label: "\(removeLabel): \(email)", action: { [weak self] in
                self?.recipients.remove(index)
                self?.apply()
            }) { bounds in
                Draw.box(bounds, radius: bounds.height / 2, fill: Theme.f1)
                if !name.isEmpty {
                    Draw.text(name, in: NSRect(x: 14, y: 0, width: nameWidth, height: bounds.height),
                              font: Theme.font(13), color: Theme.ink)
                }
                Draw.text(email, in: NSRect(x: 14 + nameWidth, y: 0, width: max(0, bounds.width - nameWidth - 40),
                                            height: bounds.height),
                          font: Theme.font(12), color: name.isEmpty ? Theme.ink : Theme.ink2)
                Draw.symbol("xmark", in: NSRect(x: bounds.width - 24, y: 0, width: 12, height: bounds.height),
                            size: 9, color: Theme.ink2)
            }
            pill.frame.size = NSSize(width: width, height: Self.pill)
            addSubview(pill)
            return pill
        }
        needsLayout = true
        resized()
    }

    /// Places the pills and the input in lines and returns the height they take.
    @discardableResult
    private func arrange(_ width: CGFloat) -> CGFloat {
        var x: CGFloat = 0, y = Self.margin
        for pill in pills {
            let wanted = min(pill.frame.width, width)
            if x > 0 && x + wanted > width {
                x = 0
                y += Self.pill + Self.gap
            }
            pill.frame = NSRect(x: x, y: y, width: wanted, height: Self.pill)
            x += wanted + Self.gap
        }
        // Once something is typed the input gets room, on a new line if need be.
        if x > 0 && width - x < (recipients.typed.isEmpty ? 24 : 160) {
            x = 0
            y += Self.pill + Self.gap
        }
        input.frame = NSRect(x: x, y: y + (Self.pill - 18) / 2, width: max(0, width - x), height: 18)
        return y + Self.pill + Self.margin
    }

    func height(for width: CGFloat) -> CGFloat { arrange(width) }

    override func layout() {
        super.layout()
        arrange(bounds.width)
    }
}
