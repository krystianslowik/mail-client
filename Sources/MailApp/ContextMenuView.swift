import AppKit
import MailUI

/// Draws `model.menu` over the window, where the pointer was when it was asked for.
final class ContextMenuView: NSView {
    private final class Row: Canvas {
        var entered: () -> Void = {}
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self))
        }
        override func mouseEntered(with event: NSEvent) { entered() }
    }

    private static let width: CGFloat = 248, pad: CGFloat = 6, row: CGFloat = 28, tile: CGFloat = 36
    private let model: MailModel
    private let panel = Canvas.drawing { bounds in
        Draw.box(bounds, radius: 14, fill: Theme.line)
        Draw.box(bounds.insetBy(dx: 1, dy: 1), radius: 13, fill: Theme.panel)
    }
    private var shown: Int?

    override var isFlipped: Bool { true }

    init(model: MailModel) {
        self.model = model
        super.init(frame: .zero)
        panel.action = {} // a click between the rows does not close it
        panel.wantsLayer = true
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
        shadow.shadowBlurRadius = 24
        shadow.shadowOffset = NSSize(width: 0, height: -10)
        panel.shadow = shadow
        addSubview(panel)
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    // A click or a scroll outside closes it and does nothing else.
    override func mouseDown(with event: NSEvent) { model.closeMenu() }
    override func rightMouseDown(with event: NSEvent) { model.closeMenu() }
    override func scrollWheel(with event: NSEvent) { model.closeMenu() }

    func update() {
        guard let menu = model.menu else {
            isHidden = true
            shown = nil
            return
        }
        if menu.serial != shown {
            shown = menu.serial
            build(menu)
        } else {
            panel.subviews.forEach { $0.needsDisplay = true }
        }
    }

    private func build(_ menu: ContextMenu) {
        panel.subviews.forEach { $0.removeFromSuperview() }
        let inner = Self.width - 2 * Self.pad
        var y = Self.pad
        func line() {
            let view = Canvas.drawing { bounds in
                Theme.line.setFill()
                bounds.fill(using: .sourceOver)
            }
            view.frame = NSRect(x: Self.pad + 9, y: y + 5, width: inner - 18, height: 1)
            panel.addSubview(view)
            y += 11
        }
        if !menu.quick.isEmpty {
            let gap: CGFloat = 4, count = CGFloat(menu.quick.count)
            let width = (inner - gap * (count - 1)) / count
            for (index, item) in menu.quick.enumerated() {
                let tile = Canvas(label: item.title, action: { [model] in model.runMenu(item.id) }) { bounds in
                    Draw.box(bounds, radius: 9, fill: Theme.f0)
                    Draw.symbol(item.symbol, in: bounds, size: 14, color: item.danger ? Theme.danger : Theme.ink)
                }
                tile.toolTip = item.title
                tile.frame = NSRect(x: Self.pad + CGFloat(index) * (width + gap), y: y, width: width, height: Self.tile)
                panel.addSubview(tile)
            }
            y += Self.tile
            line()
        }
        if let heading = menu.heading {
            let view = Canvas.drawing { bounds in
                Draw.text(heading, in: bounds, font: Theme.font(11, .semibold), color: Theme.ink2)
            }
            view.frame = NSRect(x: Self.pad + 9, y: y, width: inner - 18, height: 22)
            panel.addSubview(view)
            y += 22
        }
        for (index, group) in menu.groups.enumerated() {
            if index > 0 { line() }
            for item in group {
                let view = Row(label: item.title, action: { [model] in model.runMenu(item.id) }) { [model] bounds in
                    if model.menu?.selected == item.id { Draw.box(bounds, radius: 8, fill: Theme.f1) }
                    let color = item.danger ? Theme.danger : Theme.ink
                    Draw.symbol(item.symbol, in: NSRect(x: 8, y: 0, width: 18, height: bounds.height), size: 12,
                                color: item.danger ? Theme.danger : Theme.ink2)
                    var end = bounds.width - 8
                    if let key = item.key {
                        let font = NSFont.monospacedSystemFont(ofSize: 10, weight: .medium)
                        let width = max(17, Draw.width(key, font) + 8)
                        let cap = NSRect(x: end - width, y: (bounds.height - 17) / 2, width: width, height: 17)
                        Draw.box(cap, radius: 4, fill: Theme.f1)
                        Draw.text(key, in: cap, font: font, color: Theme.ink2, align: .center)
                        end = cap.minX - 6
                    }
                    Draw.text(item.title, in: NSRect(x: 34, y: 0, width: end - 34, height: bounds.height),
                              font: Theme.font(13), color: color)
                }
                view.entered = { [model] in model.highlightMenu(item.id) }
                view.frame = NSRect(x: Self.pad, y: y, width: inner, height: Self.row)
                panel.addSubview(view)
                y += Self.row
            }
        }
        place(NSSize(width: Self.width, height: y + Self.pad))
        isHidden = false
        if case .spring(let curve) = MotionSettings.style(.composer) {
            panel.motionGrow(from: 0.96, curve: curve)
            panel.motionFadeIn(0.08)
        }
    }

    private func place(_ size: NSSize) {
        let mouse = window.map { convert($0.mouseLocationOutsideOfEventStream, from: nil) } ?? .zero
        let x = min(max(8, mouse.x), max(8, bounds.width - size.width - 8))
        // Below the pointer, above it near the foot of the window.
        var y = mouse.y
        if y + size.height > bounds.height - 8 { y = mouse.y - size.height }
        panel.frame = NSRect(x: x, y: max(8, min(y, bounds.height - size.height - 8)),
                             width: size.width, height: size.height)
    }
}
