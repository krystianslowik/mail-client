import AppKit
import MailCore
import MailUI

final class SidebarView: NSView {
    private let model: MailModel
    private let scroller = Scroller()
    private var signature: [SidebarSection] = []

    override var isFlipped: Bool { true }

    init(model: MailModel) {
        self.model = model
        super.init(frame: .zero)
        addSubview(scroller)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        // Room for the window buttons at the top.
        scroller.frame = NSRect(x: 0, y: 30, width: bounds.width, height: max(0, bounds.height - 30))
    }

    func update() {
        let sections = model.sidebar
        guard sections != signature else { return }
        signature = sections
        let column = scroller.column
        column.removeAll()
        column.insets = NSEdgeInsets(top: 6, left: 10, bottom: 10, right: 10)
        column.add(searchRow())
        for section in sections {
            column.add(heading(section.title), gap: 12)
            var group = ""
            for item in section.items {
                // "a/b" is shown as "b" under "a".
                var title = item.title, indent: CGFloat = 0
                if case .mailbox(.named) = item.target, let slash = title.lastIndex(of: "/") {
                    let parent = String(title[..<slash])
                    if parent != group {
                        group = parent
                        // No heading when the parent is a label with its own row.
                        if !section.items.contains(where: { $0.title == parent }) {
                            column.add(heading(parent, weight: .medium), gap: 4)
                        }
                    }
                    title = String(title[title.index(after: slash)...])
                    indent = 12
                }
                column.add(row(item, title: title, indent: indent), gap: 2)
            }
        }
        scroller.relayout()
    }

    private func searchRow() -> Fixed {
        Fixed.make(32, label: "Polecenia", action: { [model] in model.show(.commands) }) { bounds in
            Draw.symbol("magnifyingglass", in: NSRect(x: 10, y: 0, width: 16, height: bounds.height), size: 12, color: Theme.ink2)
            Draw.text("Polecenia", in: NSRect(x: 34, y: 0, width: 110, height: bounds.height),
                      font: Theme.font(13, .medium), color: Theme.ink2)
            let cap = NSRect(x: 34 + Draw.width("Polecenia", Theme.font(13, .medium)) + 8, y: 7, width: 30, height: 18)
            Draw.box(cap, radius: 5, fill: Theme.f1)
            Draw.text("⌘K", in: cap, font: Theme.font(11, .medium), color: Theme.ink2, align: .center)
        }
    }

    private func heading(_ title: String, weight: NSFont.Weight = .semibold) -> Fixed {
        Fixed.drawing(22) { bounds in
            Draw.text(title, in: bounds.insetBy(dx: 10, dy: 0), font: Theme.font(12, weight), color: Theme.ink2)
        }
    }

    private func row(_ item: SidebarItem, title: String, indent: CGFloat) -> Fixed {
        let row = Fixed.make(32, label: item.title, action: { [model] in model.activate(item) }) { bounds in
            if item.selected { Draw.box(bounds, radius: 10, fill: Theme.current) }
            var x: CGFloat = 10 + indent
            if case .account = item.target {
                Draw.box(NSRect(x: x + 4, y: bounds.midY - 4, width: 8, height: 8), radius: 4,
                         fill: item.tint.map(Theme.tint) ?? Theme.ink2)
                x += 26
            }
            let tail = item.warning ? "zaloguj" : (item.count > 0 ? String(item.count) : "")
            Draw.text(title, in: NSRect(x: x, y: 0, width: bounds.width - x - 56, height: bounds.height),
                      font: Theme.font(13, item.selected ? .semibold : .medium), color: Theme.ink)
            Draw.text(tail, in: NSRect(x: bounds.width - 58, y: 0, width: 48, height: bounds.height),
                      font: Theme.font(12, item.warning ? .semibold : .medium),
                      color: item.warning ? Theme.ink : Theme.ink2, align: .right)
        }
        if case .mailbox(.named(let name)) = item.target {
            let isFolder = model.names(.folder).contains(name)
            row.contextMenu = { [model] in
                let menu = NSMenu()
                menu.addItem(ClosureMenuItem(isFolder ? "Traktuj jako etykietę" : "Traktuj jako folder") {
                    model.setKind(name, isFolder ? .label : .folder)
                })
                return menu
            }
        }
        return row
    }
}

final class ClosureMenuItem: NSMenuItem {
    private var handler: () -> Void = {}

    convenience init(_ title: String, handler: @escaping () -> Void) {
        self.init(title: title, action: #selector(run), keyEquivalent: "")
        self.handler = handler
        target = self
    }

    @objc private func run() { handler() }
}
