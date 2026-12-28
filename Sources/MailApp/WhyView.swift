import AppKit
import MailUI

/// "Why is this here": what changed the thread, and the rule's part taken back if wanted.
@MainActor
enum Why {
    static func show(_ model: MailModel, from anchor: NSView) {
        let popover = NSPopover()
        popover.behavior = .transient
        let column = column(model) { [weak popover] in popover?.close() }
        let size = NSSize(width: 360, height: column.height(for: 360))
        column.frame = NSRect(origin: .zero, size: size)
        let controller = NSViewController()
        controller.view = column
        popover.contentViewController = controller
        popover.contentSize = size
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
    }

    /// What the popover shows.
    static func column(_ model: MailModel, close: @escaping () -> Void) -> Column {
        let column = Column()
        column.insets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        column.add(Paragraph.make(model.text.whyTitle, size: 13, weight: .semibold))
        for line in model.whyLines.suffix(8) {
            column.add(Paragraph.make(line.title, size: 12), gap: 10)
            if !line.detail.isEmpty { column.add(Paragraph.make(line.detail, size: 12, color: Theme.ink2), gap: 2) }
        }
        var buttons: [Fixed] = []
        if let id = model.whyLines.last(where: { $0.ruleID != nil })?.ruleID, model.rules.contains(where: { $0.id == id }) {
            buttons.append(Buttons.make(model.text.openRule, kind: .quiet) {
                close()
                model.showRules(id)
            })
        }
        if model.canUndoRule {
            buttons.append(Buttons.make(model.text.undoRule) {
                close()
                model.undoRule()
            })
        }
        if !buttons.isEmpty {
            let row = Fixed.drawing(28) { _ in }
            row.onLayout = { bounds in
                var x = bounds.width
                for button in buttons.reversed() {
                    x -= button.frame.width
                    button.frame.origin = NSPoint(x: x, y: 0)
                    x -= 8
                }
            }
            buttons.forEach(row.addSubview)
            column.add(row, gap: 12)
        }
        return column
    }
}
