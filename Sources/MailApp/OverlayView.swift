import AppKit
import MailUI

/// ⌘K palette and the folder and label pickers.
final class OverlayView: NSView, NSTextFieldDelegate {
    private let model: MailModel
    private let panel = Canvas()
    let field = NSTextField()
    private var rowViews: [NSView] = []
    private var shown = false
    private var typedTime = false

    override var isFlipped: Bool { true }

    init(model: MailModel) {
        self.model = model
        super.init(frame: .zero)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Theme.font(15)
        field.delegate = self
        addSubview(panel)
        panel.addSubview(field)
        panel.action = {} // clicks inside the panel do not close it
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    func controlTextDidChange(_ notification: Notification) {
        model.setOverlayQuery(field.stringValue)
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.scrim.setFill()
        bounds.fill(using: .sourceOver)
    }

    override func mouseDown(with event: NSEvent) {
        model.closeOverlay()
    }

    func update() {
        guard model.overlay != nil else {
            isHidden = true
            shown = false
            typedTime = false
            return
        }
        isHidden = false
        if !shown || (model.customTime && !typedTime) {
            typedTime = model.customTime
            shown = true
            field.stringValue = ""
            window?.makeFirstResponder(field)
        }
        field.placeholderString = model.overlayTitle
        field.setAccessibilityLabel(model.text.commandOrName)
        layoutPanel()
    }

    override func layout() {
        super.layout()
        if model.overlay != nil { layoutPanel() }
    }

    private func layoutPanel() {
        rowViews.forEach { $0.removeFromSuperview() }
        rowViews = []
        let rows = model.overlayRows
        // The hint of a wish is its placeholder; a long one still fits the field.
        let visible = max(1, min(10, Int((bounds.height - 180) / 32)))
        let first = max(0, min(model.overlayIndex - visible + 1, rows.count - visible))
        let slice = Array(rows.enumerated()).dropFirst(first).prefix(visible)
        let width = min(440, bounds.width - 32)
        let footer = model.overlay == .sendLater ? model.text.appMustRun : nil
        let height = 52 + CGFloat(max(1, slice.count)) * 32 + 10 + (footer == nil ? 0 : 28)
        panel.frame = NSRect(x: (bounds.width - width) / 2, y: min(110, max(16, bounds.height - height - 16)),
                             width: width, height: height)
        panel.painter = { bounds in
            Draw.box(bounds, radius: 16, fill: Theme.panel)
            Theme.line.setFill()
            NSRect(x: 0, y: 47, width: bounds.width, height: 1).fill()
        }
        field.frame = NSRect(x: 16, y: 14, width: width - 32, height: 22)
        var y: CGFloat = 52
        for (index, row) in slice {
            let selected = index == model.overlayIndex
            let view = Canvas(label: row.title, action: { [model] in model.choose(index) }) { bounds in
                if selected { Draw.box(bounds, radius: 10, fill: Theme.f1) }
                if row.checked { Draw.symbol("checkmark", in: NSRect(x: 8, y: 0, width: 14, height: 32), size: 11, color: Theme.ink) }
                Draw.text(row.title, in: NSRect(x: 30, y: 0, width: bounds.width - 90, height: 32),
                          font: Theme.font(13), color: Theme.ink)
                Draw.text(row.shortcut, in: NSRect(x: bounds.width - 58, y: 0, width: 48, height: 32),
                          font: Theme.font(12), color: Theme.ink2, align: .right)
            }
            view.frame = NSRect(x: 6, y: y, width: width - 12, height: 32)
            panel.addSubview(view)
            rowViews.append(view)
            y += 32
        }
        if let footer {
            let view = Canvas.drawing { bounds in
                Draw.text(footer, in: bounds.insetBy(dx: 24, dy: 0), font: Theme.font(12), color: Theme.ink2)
            }
            view.frame = NSRect(x: 6, y: height - 34, width: width - 12, height: 28)
            panel.addSubview(view)
            rowViews.append(view)
        }
        if rows.isEmpty {
            let hint = model.overlay == .snooze || model.overlay == .sendLater ? model.text.typeTime : model.text.typeToCreate
            let empty = Canvas.drawing { bounds in
                Draw.text(hint, in: bounds.insetBy(dx: 24, dy: 0),
                          font: Theme.font(13), color: Theme.ink2)
            }
            empty.frame = NSRect(x: 6, y: y, width: width - 12, height: 32)
            panel.addSubview(empty)
            rowViews.append(empty)
        }
        needsDisplay = true
    }
}
