import AppKit
import MailUI

/// A view with pages made of outlined groups of rows: settings, rules, splits.
@MainActor
protocol FormHost: NSView {
    /// Targets of pop-up buttons and fields, which hold them weakly.
    var actions: [ControlAction] { get set }
}

extension FormHost {
    /// Rows in one outlined box, with lines between them.
    func group(_ rows: [Fixed]) -> Fixed {
        let heights = rows.map(\.fixedHeight)
        let box = Fixed.drawing(heights.reduce(0, +)) { bounds in
            Draw.box(bounds, radius: 12, fill: Theme.line)
            Draw.box(bounds.insetBy(dx: 1, dy: 1), radius: 11, fill: Theme.page)
            var y: CGFloat = 0
            Theme.line.setFill()
            for height in heights.dropLast() {
                y += height
                NSRect(x: 0, y: y, width: bounds.width, height: 1).fill()
            }
        }
        box.onLayout = { bounds in
            var y: CGFloat = 0
            for row in rows {
                row.frame = NSRect(x: 0, y: y, width: bounds.width, height: row.fixedHeight)
                y += row.fixedHeight
            }
        }
        for row in rows {
            box.addSubview(row)
        }
        return box
    }

    func row(_ label: String, sub: String = "", key: String = "", control: NSView? = nil) -> Fixed {
        let height: CGFloat = control == nil ? 40 : sub.isEmpty ? 48 : 60
        let row = Fixed.drawing(height) { bounds in
            let room = bounds.width - 24
            if sub.isEmpty {
                Draw.text(label, in: NSRect(x: 12, y: 0, width: room, height: bounds.height), font: Theme.font(13), color: Theme.ink)
            } else {
                Draw.text(label, in: NSRect(x: 12, y: 12, width: room, height: 17), font: Theme.font(13), color: Theme.ink)
                Draw.text(sub, in: NSRect(x: 12, y: 32, width: room, height: 16), font: Theme.font(12), color: Theme.ink2)
            }
            Draw.text(key, in: NSRect(x: 12, y: 0, width: room, height: bounds.height),
                      font: Theme.font(12, .medium), color: Theme.ink2, align: .right)
        }
        if let control {
            row.onLayout = { bounds in
                control.frame.origin = NSPoint(x: bounds.width - control.frame.width - 12,
                                               y: ((bounds.height - control.frame.height) / 2).rounded())
            }
            row.addSubview(control)
        }
        return row
    }

    /// Buttons side by side, from the left.
    func buttonRow(_ buttons: [Fixed]) -> Fixed {
        let row = Fixed.drawing(28) { _ in }
        var x: CGFloat = 0
        for button in buttons {
            button.frame.origin = NSPoint(x: x, y: 0)
            x += button.frame.width + 8
            row.addSubview(button)
        }
        return row
    }

    func popUp(_ titles: [String], selected: Int, label: String, choose: @escaping (Int) -> Void) -> NSPopUpButton {
        let button = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 220, height: 28), pullsDown: false)
        // Menu items by hand: `addItems` would merge two accounts with the same name.
        for title in titles { button.menu?.addItem(NSMenuItem(title: title, action: nil, keyEquivalent: "")) }
        button.selectItem(at: selected)
        let action = ControlAction { control in
            if let popUp = control as? NSPopUpButton, popUp.indexOfSelectedItem >= 0 { choose(popUp.indexOfSelectedItem) }
        }
        button.target = action
        button.action = #selector(ControlAction.run)
        button.setAccessibilityLabel(label)
        actions.append(action)
        return button
    }

    func field(_ value: String, placeholder: String, label: String,
               changed: @escaping (String) -> Void, done: @escaping () -> Void) -> NSView {
        let field = LiveField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        field.stringValue = value
        field.placeholderString = placeholder
        field.setAccessibilityLabel(label)
        field.changed = changed
        field.done = done
        field.delegate = field
        return field
    }

    /// Choices side by side, each a small square.
    func swatches(count: Int, selected: Int, label: String,
                  paint: @escaping (NSRect, Int, Bool) -> Void, choose: @escaping (Int) -> Void) -> NSView {
        let holder = Canvas()
        holder.frame = NSRect(x: 0, y: 0, width: CGFloat(count) * 30 - 2, height: 28)
        for index in 0..<count {
            let chosen = index == selected % count
            let cell = Canvas(label: "\(label) \(index + 1)", action: { choose(index) }) { bounds in
                paint(bounds, index, chosen)
            }
            cell.setAccessibilityValue(chosen)
            cell.frame = NSRect(x: CGFloat(index) * 30, y: 0, width: 28, height: 28)
            holder.addSubview(cell)
        }
        return holder
    }
}
