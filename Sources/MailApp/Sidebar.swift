import AppKit
import MailCore
import MailUI

/// Account rail and the panel of the account, on the grid of design/sidebar.
/// The view covers the window inset, the rail, the panel and the gap to the card.
final class SidebarView: NSView {
    private struct Signature: Equatable {
        var rail: [RailAccount]
        var title: String
        var subtitle: String
        var mailboxes: [SidebarRow]
        var companies: [SidebarRow]
        var tiles: [SidebarRow]
        var splits: [SidebarRow]
        var editors: [SidebarRow]
        var sections: [SidebarSection]
        var notice: LoginNotice?
        var language: Language
        var settings: SettingsSection?
    }

    private typealias Grid = WindowLayout
    var panelWidth = CGFloat(WindowLayout.panel) {
        didSet {
            guard panelWidth != oldValue else { return }
            needsLayout = true
            needsDisplay = true
        }
    }
    private let model: MailModel
    private let scroller = Scroller()
    private let titleView = Canvas()
    private var railViews: [NSView] = []
    /// After the accounts that fit: the list of all, and adding one.
    private var railMore: NSView?
    private var railAdd: NSView?
    private var railSelected = 0
    private var noticeView: NSView?
    /// Rules and splits, at the foot of the panel.
    private(set) var footViews: [NSView] = []
    private let footLine = Canvas.drawing { bounds in
        Theme.line.setFill()
        bounds.fill()
    }
    private(set) var settingsButton: NSView?
    private var signature: Signature?
    private(set) var headerButtons: [NSView] = []
    /// Rows a carried thread can be let go on.
    private var dropRows: [(view: NSView, row: SidebarRow)] = []
    /// Lit while a carried thread is over it.
    var dropTarget: Mailbox? {
        didSet { if dropTarget != oldValue { dropRows.forEach { $0.view.needsDisplay = true } } }
    }

    /// The row under a point of the window, among those in sight.
    func dropRow(at point: NSPoint) -> (row: SidebarRow, view: NSView)? {
        guard !isHidden, scroller.bounds.contains(scroller.convert(point, from: nil)),
              let found = dropRows.first(where: { $0.view.bounds.contains($0.view.convert(point, from: nil)) })
        else { return nil }
        return (found.row, found.view)
    }

    /// For the smoke run: where in the window each row in sight can be let go on.
    var dropPoints: [(row: SidebarRow, point: NSPoint)] {
        dropRows.compactMap { view, row in
            let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
            return dropRow(at: point)?.view === view ? (row, point) : nil
        }
    }

    override var isFlipped: Bool { true }

    private var panel: NSRect {
        let x = CGFloat(Grid.inset + Grid.rail + Grid.railGap)
        let top = CGFloat(Grid.inset + Grid.header)
        return NSRect(x: x, y: top, width: panelWidth, height: max(0, bounds.height - top - CGFloat(Grid.inset)))
    }

    init(model: MailModel) {
        self.model = model
        super.init(frame: .zero)
        addSubview(titleView)
        addSubview(scroller)
        addSubview(footLine)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func updateHeaderButtons() {
        headerButtons.forEach { $0.removeFromSuperview() }
        headerButtons = model.settings != nil
            ? [Buttons.make("Esc", kind: .quiet) { [model] in model.closeSettings() }]
            : [
                Buttons.icon("magnifyingglass", label: model.text.commandsButton) { [model] in model.show(.commands) },
                Buttons.icon("sidebar.left", label: model.text.sidebarButton) { [model] in model.toggleSidebar() },
            ]
        headerButtons.forEach(addSubview)
    }

    /// At the foot of the rail.
    private func updateSettingsButton(_ open: Bool) {
        settingsButton?.removeFromSuperview()
        let button = Canvas(label: model.text.settings, action: { [model] in
            if model.settings == nil { model.showSettings() } else { model.closeSettings() }
        }) { bounds in
            if open { Draw.raised(bounds, radius: CGFloat(Grid.slotRadius)) }
            Draw.symbol("gearshape", in: bounds, size: 15, color: open ? Theme.ink : Theme.ink2)
        }
        button.toolTip = "\(model.text.settings) (⌘,)"
        addSubview(button)
        settingsButton = button
    }

    private func updateSections(_ selected: SettingsSection?) {
        let column = scroller.column
        column.removeAll()
        dropRows = []
        let pad = CGFloat(Grid.padding), gap = CGFloat(Grid.rowGap)
        column.insets = NSEdgeInsets(top: 0, left: pad, bottom: 0, right: pad)
        for (index, section) in SettingsSection.allCases.enumerated() {
            let title = SettingsView.title(section, model.text)
            let row = Fixed.make(CGFloat(Grid.row), label: title, action: { [model] in model.showSettings(section) }) { bounds in
                if section == selected { Draw.raised(bounds, radius: CGFloat(Grid.rowRadius)) }
                Draw.text(title, in: NSRect(x: pad, y: 0, width: bounds.width - 2 * pad, height: bounds.height),
                          font: Theme.font(13, section == selected ? .semibold : .medium), color: Theme.ink)
            }
            column.add(row, gap: index == 0 ? 0 : gap)
        }
        scroller.relayout()
    }

    override func draw(_ dirtyRect: NSRect) {
        Draw.box(panel, radius: CGFloat(Grid.panelRadius), fill: Theme.f0)
    }

    override func layout() {
        super.layout()
        let panel = panel, pad = CGFloat(Grid.padding), slot = CGFloat(Grid.slot)
        // Centred on the same line as the list header and the window buttons.
        let headY = CGFloat(Grid.inset + Grid.header / 2) - 14
        var right = panel.maxX
        for button in headerButtons.reversed() {
            right -= button.frame.width
            button.frame.origin = NSPoint(x: right, y: headY)
            right -= 2
        }
        settingsButton?.frame = NSRect(x: CGFloat(Grid.inset) + (CGFloat(Grid.rail) - slot) / 2,
                                       y: panel.maxY - slot - 2, width: slot, height: slot)

        var y = panel.minY + pad
        // Whole slots above the settings button. What does not fit is in the list of all accounts.
        let room = max(3, Int((panel.maxY - slot - 2 - pad - y) / (slot + 4)))
        let fits = railViews.count + 1 <= room, count = fits ? railViews.count : room - 2
        for (index, view) in railViews.enumerated() {
            // The one in use is always among them.
            view.isHidden = !(index < count - 1 || (railSelected < count ? index == count - 1 : index == railSelected))
        }
        railMore?.isHidden = fits
        for view in railViews + [railMore, railAdd].compactMap({ $0 }) where !view.isHidden {
            view.frame = NSRect(x: CGFloat(Grid.inset) + (CGFloat(Grid.rail) - slot) / 2, y: y, width: slot, height: slot)
            y += slot + 4
        }
        titleView.frame = NSRect(x: panel.minX, y: panel.minY + pad, width: panel.width, height: slot)
        var bottom = panel.maxY - pad
        if let noticeView {
            noticeView.frame = NSRect(x: panel.minX + pad, y: bottom - 44, width: panel.width - 2 * pad, height: 44)
            for button in noticeView.subviews {
                button.frame.origin = NSPoint(x: noticeView.frame.width - button.frame.width - 8, y: 8)
            }
            bottom -= 44 + pad
        }
        footLine.isHidden = footViews.isEmpty
        if !footViews.isEmpty {
            for view in footViews.reversed() {
                bottom -= CGFloat(Grid.row)
                view.frame = NSRect(x: panel.minX + pad, y: bottom, width: panel.width - 2 * pad, height: CGFloat(Grid.row))
                bottom -= CGFloat(Grid.rowGap)
            }
            bottom -= pad
            footLine.frame = NSRect(x: panel.minX + pad, y: bottom, width: panel.width - 2 * pad, height: 1)
            bottom -= pad
        }
        let top = titleView.frame.maxY + pad - CGFloat(Grid.rowGap)
        scroller.frame = NSRect(x: panel.minX, y: top, width: panel.width, height: max(0, bottom - top))
    }

    func update() {
        let next = Signature(rail: model.rail, title: model.sidebarTitle, subtitle: model.sidebarSubtitle,
                             mailboxes: model.mailboxRows, companies: model.companyRows,
                             tiles: model.splitTiles, splits: model.splitRows, editors: model.editorRows, sections: model.sidebarSections, notice: model.loginNotice,
                             language: model.language, settings: model.settings)
        guard next != signature else { return }
        signature = next
        updateHeaderButtons()
        updateRail(next.rail)
        updateTitle(next.settings == nil ? next.title : model.text.settings, next.settings == nil ? next.subtitle : "")
        updateSettingsButton(next.settings != nil)
        updateFoot(next.settings == nil ? next.editors : [])
        if next.settings != nil {
            updateSections(next.settings)
            updateNotice(nil)
        } else {
            updateRows(next)
            updateNotice(next.notice)
        }
        needsLayout = true
        needsDisplay = true
    }

    private func updateRail(_ accounts: [RailAccount]) {
        (railViews + [railMore, railAdd].compactMap { $0 }).forEach { $0.removeFromSuperview() }
        railSelected = accounts.firstIndex(where: \.selected) ?? 0
        railViews = accounts.map { account in
            let view = Canvas(label: model.text.accountNamed(account.name), action: { [model] in model.select(account: account.id) }) { [settingsOpen = model.settings != nil] bounds in
                if account.selected && !settingsOpen { Draw.raised(bounds, radius: CGFloat(Grid.slotRadius)) }
                let mark = bounds.insetBy(dx: 6, dy: 6)
                Draw.box(mark, radius: CGFloat(Grid.slotRadius) - 6, fill: account.slot.map(Theme.tint) ?? Theme.ownTint)
                Draw.symbol(Theme.symbol(account.symbol), in: mark, size: 13, color: .white)
                if account.needsLogin {
                    Draw.box(NSRect(x: bounds.maxX - 10, y: 2, width: 8, height: 8), radius: 4, fill: Theme.main)
                }
            }
            view.toolTip = account.needsLogin ? model.text.signedOutTip(account.name) : account.name
            return view
        }
        let add = Canvas(label: model.text.addAccount, action: { [model] in model.onEffect(.addAccount) }) { bounds in
            Draw.symbol("plus", in: bounds, size: 13, color: Theme.ink2)
        }
        add.toolTip = model.text.addAccount
        let more = Canvas(label: model.text.pickAccount, action: { [model] in model.pickAccount() }) { bounds in
            Draw.symbol("ellipsis", in: bounds, size: 13, color: Theme.ink2)
        }
        more.toolTip = model.text.pickAccount
        (railMore, railAdd) = (more, add)
        (railViews + [more, add]).forEach(addSubview)
    }

    private func updateTitle(_ title: String, _ subtitle: String) {
        titleView.painter = { bounds in
            let width = bounds.width - 32
            Draw.text(title, in: NSRect(x: 16, y: 2, width: width, height: 18), font: Theme.font(15, .semibold), color: Theme.ink)
            Draw.text(subtitle, in: NSRect(x: 16, y: 22, width: width, height: 16), font: Theme.font(12), color: Theme.ink2)
        }
    }

    private func updateRows(_ state: Signature) {
        let column = scroller.column
        column.removeAll()
        dropRows = []
        let pad = CGFloat(Grid.padding), gap = CGFloat(Grid.rowGap)
        column.insets = NSEdgeInsets(top: 0, left: pad, bottom: 0, right: pad)
        if !state.tiles.isEmpty { column.add(tiles(state.tiles)) }
        for (index, row) in (state.splits + state.mailboxes).enumerated() {
            column.add(dropView(row), gap: index == 0 ? (state.tiles.isEmpty ? 0 : pad) : gap)
        }
        for (index, row) in state.companies.enumerated() {
            if index == 0 {
                column.add(heading(row.title, open: row.open) { [model] in model.toggleGroup(row) }, gap: pad)
            } else {
                column.add(view(row), gap: gap)
            }
        }
        for section in state.sections {
            column.add(heading(section.title, open: section.open) { [model] in model.toggleSection(section.kind) }, gap: pad)
            for row in section.rows { column.add(dropView(row), gap: gap) }
        }
        scroller.relayout()
    }

    private func dropView(_ row: SidebarRow) -> Fixed {
        let made = view(row)
        dropRows.append((made, row))
        return made
    }

    /// Splits side by side: symbol and unread count over the name.
    private func tiles(_ rows: [SidebarRow]) -> Fixed {
        let holder = Fixed.drawing(56) { _ in }
        let views = rows.map { row -> Canvas in
            let count = row.count > 0 ? String(row.count) : ""
            let tile = Canvas(label: row.title, action: { [model] in model.activate(row) }) { bounds in
                if row.selected {
                    Draw.raised(bounds, radius: 8)
                } else {
                    Draw.box(bounds, radius: 8, fill: Theme.f0)
                }
                Draw.symbol(Self.symbol(row), in: NSRect(x: 8, y: 8, width: 16, height: 16), size: 12, color: Theme.ink)
                Draw.text(count, in: NSRect(x: 24, y: 8, width: bounds.width - 32, height: 16),
                          font: Theme.font(13, .semibold), color: Theme.ink, align: .right)
                Draw.text(row.title, in: NSRect(x: 8, y: 32, width: bounds.width - 16, height: 16),
                          font: Theme.font(12, .semibold), color: Theme.ink)
            }
            tile.setAccessibilityValue(count)
            holder.addSubview(tile)
            return tile
        }
        holder.onLayout = { bounds in
            // Always a third of the panel, so two tiles do not stretch.
            let width = ((bounds.width - 8) / 3).rounded(.down)
            for (index, view) in views.enumerated() {
                view.frame = NSRect(x: CGFloat(index) * (width + 4), y: 0, width: width, height: bounds.height)
            }
        }
        return holder
    }

    private func updateFoot(_ rows: [SidebarRow]) {
        footViews.forEach { $0.removeFromSuperview() }
        footViews = rows.map { view($0) }
        footViews.forEach(addSubview)
    }

    private func heading(_ title: String, open: Bool, toggle: @escaping () -> Void) -> Fixed {
        Fixed.make(CGFloat(Grid.row), label: title, action: toggle) { bounds in
            let pad = CGFloat(Grid.padding)
            Draw.text(title, in: NSRect(x: pad, y: 0, width: bounds.width - 40, height: bounds.height),
                      font: Theme.font(12, .semibold), color: Theme.ink2)
            Draw.symbol(open ? "chevron.down" : "chevron.right",
                        in: NSRect(x: bounds.width - pad - 12, y: 0, width: 12, height: bounds.height), size: 9, color: Theme.ink2)
        }
    }

    private func view(_ row: SidebarRow) -> Fixed {
        let view = Fixed.make(CGFloat(Grid.row), label: row.title, action: { [model] in
            // On a group that is also a label, the chevron folds and the rest opens it.
            model.activate(row)
        }) { [weak self] bounds in
            let pad = CGFloat(Grid.padding)
            if row.selected { Draw.raised(bounds, radius: CGFloat(Grid.rowRadius)) }
            if let target = row.target, self?.dropTarget == target {
                Draw.box(bounds, radius: CGFloat(Grid.rowRadius), fill: Theme.f1)
                Theme.main.setStroke()
                NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: CGFloat(Grid.rowRadius),
                             yRadius: CGFloat(Grid.rowRadius)).stroke()
            }
            let quiet = row.kind == .more || row.kind == .moreCompanies
            var x = pad + (row.nested ? 16 + pad : 0)
            let icon = NSRect(x: x, y: (bounds.height - 16) / 2, width: 16, height: 16)
            if row.nested || row.kind == .company {
                Draw.box(icon, radius: 5, fill: Theme.f1)
                Draw.text(String(row.title.prefix(1)).uppercased(), in: icon, font: Theme.font(10, .bold),
                          color: Theme.ink, align: .center)
            } else {
                Draw.symbol(Self.symbol(row), in: icon, size: 12, color: quiet ? Theme.ink2 : Theme.ink)
            }
            x += 16 + pad
            let count = row.count > 0 ? String(row.count) : ""
            let countWidth = count.isEmpty ? 0 : Draw.width(count, Theme.font(12, .medium))
            Draw.text(row.title, in: NSRect(x: x, y: 0, width: bounds.width - x - pad - (countWidth > 0 ? countWidth + pad : 0), height: bounds.height),
                      font: Theme.font(13, row.selected ? .semibold : .medium), color: quiet ? Theme.ink2 : Theme.ink)
            Draw.text(count, in: NSRect(x: bounds.width - pad - countWidth - 2, y: 0, width: countWidth + 2, height: bounds.height),
                      font: Theme.font(12, .medium), color: Theme.ink2, align: .right)
        }
        if case .group = row.kind, row.target != nil {
            let chevron = Canvas(label: model.text.collapse(row.title), action: { [model] in model.toggleGroup(row) })
            chevron.frame = NSRect(x: 0, y: 0, width: 32, height: CGFloat(Grid.row))
            view.addSubview(chevron)
        }
        if row.kind == .company { view.onRightClick = { [model] in model.showMenu(sidebar: row) } }
        if case .named? = row.target {
            view.onRightClick = { [model] in model.showMenu(sidebar: row) }
        }
        return view
    }

    private static func symbol(_ row: SidebarRow) -> String {
        switch row.kind {
        case .mailbox(.inbox): "tray"
        case .mailbox(.drafts): "pencil"
        case .mailbox(.looseEnds): "circle.dashed"
        case .mailbox(.starred): "star"
        case .mailbox(.allMail): "tray.2"
        case .mailbox(.spam): "exclamationmark.octagon"
        case .mailbox(.trash): "trash"
        case .mailbox: "paperplane"
        case .folder: "folder"
        case .label: "tag"
        case .group: row.open ? "chevron.down" : "chevron.right"
        case .more, .moreCompanies: "ellipsis"
        case .company: "building.2"
        case .split(let symbol): EditorView.symbol(symbol)
        case .rules: "slider.horizontal.3"
        case .review: "questionmark.circle"
        case .splits: "rectangle.split.3x1"
        case .tidy: "sparkles"
        }
    }

    private func updateNotice(_ notice: LoginNotice?) {
        noticeView?.removeFromSuperview()
        noticeView = nil
        guard let notice else { return }
        let box = Canvas.drawing { bounds in
            Draw.box(bounds, radius: CGFloat(Grid.panelRadius - Grid.padding), fill: Theme.panel)
            for (index, line) in notice.text.split(separator: "\n").enumerated() {
                Draw.text(String(line), in: NSRect(x: 8, y: 6 + CGFloat(index) * 16, width: bounds.width - 96, height: 16),
                          font: Theme.font(12, index == 0 ? .regular : .semibold), color: Theme.ink)
            }
        }
        let button = Buttons.make(model.text.signIn) { [model] in
            if model.accounts.first(where: { $0.id == notice.accountID })?.kind == .imap {
                model.addIMAP(notice.accountID)
            } else {
                model.signIn(account: notice.accountID)
            }
        }
        box.addSubview(button)
        addSubview(box)
        noticeView = box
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
