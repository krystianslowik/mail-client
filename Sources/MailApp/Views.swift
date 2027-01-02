import AppKit

/// A flipped view that draws itself with a closure and can be clicked.
class Canvas: NSView {
    static func drawing(_ painter: @escaping (NSRect) -> Void) -> Canvas { Canvas(painter: painter) }

    var painter: ((NSRect) -> Void)? { didSet { needsDisplay = true } }
    var action: (() -> Void)?
    var contextMenu: (() -> NSMenu?)?
    /// The app's own menu; a right click or a click with ⌃.
    var onRightClick: (() -> Void)?
    /// Its release is not a click.
    private var controlClick = false
    /// Places the children, for the few canvases that have any with a moving position.
    var onLayout: ((NSRect) -> Void)? { didSet { needsLayout = true } }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        onLayout?(bounds)
    }

    convenience init(label: String? = nil, action: (() -> Void)? = nil, painter: ((NSRect) -> Void)? = nil) {
        self.init(frame: .zero)
        self.painter = painter
        self.action = action
        if let label {
            setAccessibilityElement(true)
            setAccessibilityRole(.button)
            setAccessibilityLabel(label)
        }
    }

    override func draw(_ dirtyRect: NSRect) { painter?(bounds) }

    override func mouseDown(with event: NSEvent) {
        controlClick = event.modifierFlags.contains(.control) && onRightClick != nil
        if controlClick { return onRightClick!() }
        if action == nil { super.mouseDown(with: event) }
    }

    override func rightMouseDown(with event: NSEvent) {
        if let onRightClick { onRightClick() } else { super.rightMouseDown(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        if controlClick { return controlClick = false }
        if let action, bounds.contains(convert(event.locationInWindow, from: nil)) {
            action()
        } else {
            super.mouseUp(with: event)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        action?()
        return action != nil
    }

    override func menu(for event: NSEvent) -> NSMenu? { contextMenu?() }
}

/// Something that knows its height for a given width.
@MainActor
protocol Sizing: NSView {
    func height(for width: CGFloat) -> CGFloat
}

/// A canvas with a fixed height.
final class Fixed: Canvas, Sizing {
    var fixedHeight: CGFloat = 0

    static func make(_ height: CGFloat, label: String? = nil, action: (() -> Void)? = nil,
                     painter: ((NSRect) -> Void)? = nil) -> Fixed {
        let view = Fixed(label: label, action: action, painter: painter)
        view.fixedHeight = height
        return view
    }

    func height(for width: CGFloat) -> CGFloat { fixedHeight }

    /// Not clickable. Separate from `make`, where a trailing closure would bind to `action`.
    static func drawing(_ height: CGFloat, _ painter: @escaping (NSRect) -> Void) -> Fixed {
        make(height, painter: painter)
    }
}

/// Selectable wrapping text.
final class Paragraph: NSTextField, Sizing {
    static func make(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = Theme.ink,
                     lineSpacing: CGFloat = 0) -> Paragraph {
        let field = Paragraph(wrappingLabelWithString: "")
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        style.lineBreakMode = .byWordWrapping
        field.attributedStringValue = NSAttributedString(string: text, attributes: [
            .font: Theme.font(size, weight), .foregroundColor: color, .paragraphStyle: style,
        ])
        field.isSelectable = true
        field.allowsEditingTextAttributes = true
        return field
    }

    /// Where a click on an address in the text goes.
    private var onLink: ((URL) -> Void)?

    /// The text of a mail: addresses in it can be clicked. What is shown is where it leads.
    static func mail(_ text: String, onLink: @escaping (URL) -> Void) -> Paragraph {
        let field = make(text, size: 15, lineSpacing: 5)
        let result = NSMutableAttributedString(attributedString: field.attributedStringValue)
        let whole = NSRange(location: 0, length: result.length)
        let found = (try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue))?.matches(in: result.string, range: whole) ?? []
        for match in found {
            guard let url = match.url, ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") else { continue }
            result.addAttributes([.link: url, .underlineStyle: NSUnderlineStyle.single.rawValue, .cursor: NSCursor.pointingHand], range: match.range)
        }
        if !found.isEmpty { field.attributedStringValue = result }
        field.onLink = onLink
        return field
    }

    @objc func textView(_ textView: NSTextView, clickedOnLink link: Any, at index: Int) -> Bool {
        guard let onLink, let url = link as? URL else { return false }
        onLink(url)
        return true
    }

    func height(for width: CGFloat) -> CGFloat {
        ceil(cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height ?? 0)
    }
}

/// Lays children out top to bottom at full width.
final class Column: NSView, Sizing {
    private var items: [(view: any Sizing, gap: CGFloat)] = []
    var insets = NSEdgeInsets()
    var maxContentWidth: CGFloat = .greatestFiniteMagnitude

    override var isFlipped: Bool { true }

    func add(_ view: any Sizing, gap: CGFloat = 0) {
        items.append((view, gap))
        addSubview(view)
        needsLayout = true
    }

    func removeAll() {
        for item in items { item.view.removeFromSuperview() }
        items = []
        needsLayout = true
    }

    private func contentWidth(_ width: CGFloat) -> CGFloat {
        max(0, min(width - insets.left - insets.right, maxContentWidth))
    }

    func height(for width: CGFloat) -> CGFloat {
        let inner = contentWidth(width)
        return items.reduce(insets.top + insets.bottom) { $0 + $1.gap + $1.view.height(for: inner) }
    }

    override func layout() {
        super.layout()
        let inner = contentWidth(bounds.width)
        let x = max(insets.left, (bounds.width - inner) / 2)
        var y = insets.top
        for item in items {
            y += item.gap
            let height = item.view.height(for: inner)
            item.view.frame = NSRect(x: x, y: y, width: inner, height: height)
            item.view.needsLayout = true
            item.view.needsDisplay = true
            y += height
        }
    }
}

/// Thin scroll bars whatever the system setting says. Setting the style once does not hold:
/// AppKit writes it back when the preference or the pointing device changes.
class OverlayScrollView: NSScrollView {
    override var scrollerStyle: NSScroller.Style {
        get { .overlay }
        set { super.scrollerStyle = .overlay }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        scrollerStyle = .overlay
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// A vertical scroll view around a column.
final class Scroller: OverlayScrollView {
    let column = Column()

    override init(frame: NSRect) {
        super.init(frame: frame)
        documentView = column
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        relayout()
    }

    func relayout() {
        let width = contentView.bounds.width
        column.frame = NSRect(x: 0, y: 0, width: width, height: max(column.height(for: width), contentView.bounds.height))
        column.needsLayout = true
    }

    func scrollToBottom() {
        relayout()
        column.layoutSubtreeIfNeeded()
        contentView.scroll(to: NSPoint(x: 0, y: max(0, column.frame.height - 60 - contentView.bounds.height)))
        reflectScrolledClipView(contentView)
    }

    func scrollToTop() {
        contentView.scroll(to: .zero)
        reflectScrolledClipView(contentView)
    }

    func reveal(_ view: NSView) {
        column.layoutSubtreeIfNeeded()
        column.scrollToVisible(view.frame.insetBy(dx: 0, dy: -10))
    }
}

/// A row of choices, one of them raised.
@MainActor
enum Segmented {
    static func make(_ titles: [String], selected: Int, choose: @escaping (Int) -> Void) -> Fixed {
        let font = Theme.font(13, .semibold)
        let widths = titles.map { Draw.width($0, font) + 24 }
        let control = Fixed.drawing(28) { bounds in Draw.box(bounds, radius: 8, fill: Theme.f0) }
        var x: CGFloat = 2
        for (index, title) in titles.enumerated() {
            let cell = Canvas(label: title, action: { choose(index) }) { bounds in
                if index == selected { Draw.raised(bounds, radius: 6) }
                Draw.text(title, in: bounds, font: Theme.font(13, index == selected ? .semibold : .regular),
                          color: index == selected ? Theme.ink : Theme.ink2, align: .center)
            }
            cell.setAccessibilityValue(index == selected)
            cell.frame = NSRect(x: x, y: 2, width: widths[index], height: 24)
            control.addSubview(cell)
            x += widths[index] + 2
        }
        control.frame.size = NSSize(width: x, height: 28)
        return control
    }
}

/// Pill button with an optional icon and key cap.
@MainActor
enum Buttons {
    enum Kind { case normal, quiet, main }

    static func make(_ title: String, key: String? = nil, symbol: String? = nil, kind: Kind = .normal,
                     action: @escaping () -> Void) -> Fixed {
        let font = Theme.font(13, .semibold)
        let button = Fixed.make(28, label: title, action: action) { bounds in
            let text = kind == .main ? Theme.onMain : Theme.ink
            if kind != .quiet { Draw.box(bounds, radius: 8, fill: kind == .main ? Theme.main : Theme.f1) }
            var x: CGFloat = 12
            if let symbol {
                Draw.symbol(symbol, in: NSRect(x: x, y: 0, width: 14, height: bounds.height), size: 12, color: text)
                x += 20
            }
            Draw.text(title, in: NSRect(x: x, y: 0, width: bounds.width - x, height: bounds.height), font: font, color: text)
            if let key {
                let cap = NSRect(x: bounds.width - capWidth(key) - 6, y: 5, width: capWidth(key), height: 18)
                Draw.box(cap, radius: 5, fill: kind == .main ? Theme.onMain.withAlphaComponent(0.18) : Theme.f1)
                Draw.text(key, in: cap, font: Theme.font(11, .medium), color: kind == .main ? Theme.onMain : Theme.ink2,
                          align: .center)
            }
        }
        var width = 24 + Draw.width(title, font)
        if symbol != nil { width += 20 }
        if let key { width += capWidth(key) + 2 }
        button.frame.size = NSSize(width: width, height: 28)
        return button
    }

    /// What is chosen, and that there is more to choose from.
    static func choice(_ title: String, label: String, room: CGFloat = 420, action: @escaping () -> Void) -> Fixed {
        let font = Theme.font(13, .medium), width = min(Draw.width(title, font) + 2, max(80, min(420, room) - 42))
        let button = Fixed.make(28, label: "\(label): \(title)", action: action) { bounds in
            Draw.box(bounds, radius: 8, fill: Theme.f0)
            Draw.text(title, in: NSRect(x: 12, y: 0, width: width, height: bounds.height), font: font, color: Theme.ink)
            Draw.symbol("chevron.up.chevron.down", in: NSRect(x: bounds.width - 24, y: 0, width: 12, height: bounds.height), size: 9, color: Theme.ink2)
        }
        button.frame.size = NSSize(width: width + 42, height: 28)
        return button
    }

    static func icon(_ symbol: String, label: String, action: @escaping () -> Void) -> Fixed {
        let button = Fixed.make(28, label: label, action: action) { bounds in
            Draw.symbol(symbol, in: bounds, size: 13, color: Theme.ink2)
        }
        button.frame.size = NSSize(width: 28, height: 28)
        button.toolTip = label
        return button
    }

    private static func capWidth(_ key: String) -> CGFloat {
        max(18, Draw.width(key, Theme.font(11, .medium)) + 10)
    }
}
