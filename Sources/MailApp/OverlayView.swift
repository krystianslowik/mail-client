import AppKit
import MailUI

/// ⌘K palette and the folder and label pickers.
final class OverlayView: NSView, NSTextFieldDelegate {
    private let model: MailModel
    private let panel = Canvas()
    let field = NSTextField()
    private var rowViews: [NSView] = []
    private var shown = false
    /// One list may follow another without a moment in between.
    private var shownKind: Overlay?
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
        guard let kind = model.overlay else {
            // What is typed next must not land in the hidden field.
            if let editor = field.currentEditor(), window?.firstResponder === editor { window?.makeFirstResponder(nil) }
            isHidden = true
            shown = false
            typedTime = false
            return
        }
        // Opened by the mouse it fades in; from the keyboard it is there to be typed into.
        if isHidden, case .fade(let duration) = MotionSettings.style(.overlay) { motionFadeIn(duration) }
        isHidden = false
        if !shown || kind != shownKind || (model.customTime && !typedTime) {
            typedTime = model.customTime
            shown = true
            shownKind = kind
            field.stringValue = model.overlayQuery
            window?.makeFirstResponder(field)
        }
        // A question is read, not typed over.
        let asks = kind == .sendCheck || kind == .deleteLabel
        field.placeholderAttributedString = NSAttributedString(string: model.overlayTitle, attributes: [
            .font: asks ? Theme.font(15, .semibold) : field.font ?? Theme.font(15), .foregroundColor: asks ? Theme.ink : Theme.ink2,
        ])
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
        if model.overlay == .shortcuts { return layoutSheet(rows) }
        // The hint of a wish is its placeholder; a long one still fits the field.
        let visible = max(1, min(10, Int((bounds.height - 180) / 32)))
        let first = max(0, min(model.overlayIndex - visible + 1, rows.count - visible))
        let slice = Array(rows.enumerated()).dropFirst(first).prefix(visible)
        let width = min(440, bounds.width - 32)
        let footer = model.laterNote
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
            let hint = model.overlay == .snooze || model.overlay == .sendLater ? model.text.typeTime
                : model.overlay == .renameLabel ? model.text.typeNewName
                : model.overlay == .sender || model.overlay == .account ? model.text.noResults
                : model.overlay == .followUp ? model.text.typeDays : model.text.typeToCreate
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

    /// All the keys at once, in two columns; typing narrows them.
    private func layoutSheet(_ rows: [OverlayRow]) {
        let width = min(640, bounds.width - 32)
        let lines = max(1, (rows.count + 1) / 2)
        let line = max(18, min(28, ((bounds.height - 94) / CGFloat(lines)).rounded(.down)))
        let height = 62 + CGFloat(lines) * line
        panel.frame = NSRect(x: (bounds.width - width) / 2, y: max(16, (bounds.height - height) / 2),
                             width: width, height: height)
        panel.painter = { bounds in
            Draw.box(bounds, radius: 16, fill: Theme.panel)
            Theme.line.setFill()
            NSRect(x: 0, y: 47, width: bounds.width, height: 1).fill()
        }
        field.frame = NSRect(x: 16, y: 14, width: width - 32, height: 22)
        let column = (width - 32) / 2
        for (index, row) in rows.enumerated() {
            let view = Canvas.drawing { bounds in
                Draw.text(row.title, in: NSRect(x: 8, y: 0, width: bounds.width - 76, height: bounds.height),
                          font: Theme.font(13), color: Theme.ink)
                Draw.text(row.shortcut, in: NSRect(x: bounds.width - 68, y: 0, width: 60, height: bounds.height),
                          font: Theme.font(12, .medium), color: Theme.ink2, align: .right)
            }
            view.frame = NSRect(x: 16 + CGFloat(index / lines) * column, y: 52 + CGFloat(index % lines) * line,
                                width: column, height: line)
            panel.addSubview(view)
            rowViews.append(view)
        }
        needsDisplay = true
    }
}
