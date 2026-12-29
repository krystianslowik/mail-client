import AppKit
import MailCore
import MailUI

/// The list is a table, so only the rows on screen exist as views and are reused when scrolling.
final class ThreadListView: NSView, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let model: MailModel
    private let header = Canvas()
    private let scroller = OverlayScrollView(frame: .zero)
    private let table = NSTableView()
    let searchField = NSTextField()
    private var headerButtons: [NSView] = []
    private var lastCursor: ThreadKey?
    /// Set by the root view when the window buttons sit above this column.
    var leadingInset: CGFloat = 0
    /// Without the sidebar column the list header carries the button that opens it.
    var showsSidebarButton = false
    private(set) var sidebarButton: NSView?
    private var titleInset: CGFloat { leadingInset + (showsSidebarButton ? 36 : 0) }

    override var isFlipped: Bool { true }

    init(model: MailModel) {
        self.model = model
        super.init(frame: .zero)
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = Theme.font(13)
        searchField.delegate = self
        setUpTable()
        addSubview(header)
        addSubview(searchField)
        addSubview(scroller)
    }

    required init?(coder: NSCoder) { fatalError() }

    private var searching: Task<Void, Never>?

    /// Typing must not wait for the database: query in the background, show the latest.
    func controlTextDidChange(_ notification: Notification) {
        let text = searchField.stringValue, store = model.store, scope = model.scope, limit = model.limit
        searching?.cancel()
        searching = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            let found = await Task.detached { (try? store.search(text, accountID: scope, limit: limit, allowBins: true)) ?? [] }.value
            guard !Task.isCancelled, let self, self.model.search != nil, self.model.scope == scope else { return }
            self.model.setSearch(text, found: found)
        }
    }

    override func layout() {
        super.layout()
        header.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 56)
        searchField.frame = NSRect(x: titleInset + 22, y: 19, width: max(0, bounds.width - titleInset - 110), height: 18)
        scroller.frame = NSRect(x: 0, y: 56, width: bounds.width, height: max(0, bounds.height - 56))
        table.tableColumns[0].width = scroller.contentSize.width
        layoutHeaderButtons()
    }

    var headerControls: [NSView] { headerButtons + [sidebarButton].compactMap { $0 } }

    private func layoutHeaderButtons() {
        var x = bounds.width - 12
        for button in headerButtons.reversed() {
            x -= button.frame.width
            button.frame.origin = NSPoint(x: x, y: 14)
        }
    }

    func update() {
        updateHeader()
        updateRows()
        needsLayout = true
    }

    private func updateHeader() {
        searchField.placeholderString = model.text.searchMail
        searchField.setAccessibilityLabel(model.text.search)
        table.setAccessibilityLabel(model.text.threads)
        let searching = model.search != nil
        let title = model.title
        let inset = titleInset
        header.painter = { bounds in
            Theme.line.setFill()
            NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
            if searching {
                Draw.box(NSRect(x: inset + 12, y: 12, width: bounds.width - inset - 96, height: 32), radius: 10, fill: Theme.f0)
            } else {
                Draw.text(title, in: NSRect(x: inset + 20, y: 0, width: bounds.width - inset - 80, height: bounds.height),
                          font: Theme.font(15, .semibold), color: Theme.ink)
            }
        }
        searchField.isHidden = !searching
        if searching, searchField.currentEditor() == nil, searchField.stringValue != model.search { searchField.stringValue = model.search ?? "" }
        headerButtons.forEach { $0.removeFromSuperview() }
        headerButtons = searching
            ? [Buttons.make(model.text.cancel, kind: .quiet) { [model] in model.closeSearch() }]
            : [Buttons.icon("magnifyingglass", label: "\(model.text.searchMail) (/)") { [model] in model.startSearch() },
               Buttons.icon("square.and.pencil", label: "\(model.text.newMessage) (C)") { [model] in model.compose() }]
        headerButtons.forEach { header.addSubview($0) }
        sidebarButton?.removeFromSuperview()
        sidebarButton = nil
        if showsSidebarButton {
            let button = Buttons.icon("sidebar.left", label: model.text.sidebarButton) { [model] in model.toggleSidebar() }
            button.frame.origin = NSPoint(x: leadingInset + 8, y: 14)
            header.addSubview(button)
            sidebarButton = button
        }
    }

    // MARK: Rows

    private enum Row: Equatable {
        case status(String)
        case thread(ThreadSummary, time: String, face: Avatar)
        case empty(String)
        case more
        case gmail(String)
    }

    /// Rows hold text in the language they were made in.
    private var language: Language?

    private var rows: [Row] = []

    /// For the snapshot run, which checks that a click reaches the table.
    var tableView: NSTableView { table }

    private func setUpTable() {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("thread"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .none
        table.refusesFirstResponder = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clickedRow)
        scroller.documentView = table
        scroller.automaticallyAdjustsContentInsets = false
        scroller.contentInsets = NSEdgeInsets(top: 10, left: 0, bottom: 10, right: 0)
    }

    /// Moving the cursor or marking repaints rows; only a different list reloads the table.
    private func updateRows() {
        var next: [Row] = []
        if let status = model.syncStatus { next.append(.status(status)) }
        next += model.threads.map { .thread($0, time: model.time($0.date), face: model.avatar($0)) }
        if model.threads.isEmpty {
            next.append(.empty(model.emptyText))
        } else if model.threads.count - model.remoteAdded >= model.limit {
            next.append(.more)
        }
        if let title = model.remoteSearchRow { next.append(.gmail(title)) }
        if next == rows && language == model.language {
            table.enumerateAvailableRowViews { view, _ in view.subviews.forEach { $0.needsDisplay = true } }
        } else {
            rows = next
            language = model.language
            table.reloadData()
        }
        if model.cursor != lastCursor {
            lastCursor = model.cursor
            if let index = rows.firstIndex(where: { if case .thread(let t, _, _) = $0 { t.key == model.cursor } else { false } }) {
                table.scrollRowToVisible(index)
                // The first row keeps the space above it.
                if index == 0 { scroller.contentView.scroll(to: NSPoint(x: 0, y: -10)) }
            }
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch rows[row] {
        case .thread: 84
        case .more, .gmail: 40
        case .status, .empty: 36
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("row")
        let view = tableView.makeView(withIdentifier: identifier, owner: self) as? RowView ?? {
            let view = RowView()
            view.identifier = identifier
            return view
        }()
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.button)
        view.press = { [weak self] in self?.activate(row) }
        switch rows[row] {
        case .thread(let thread, let time, _):
            view.painter = painter(thread, time: time)
            let star = thread.labelIDs.contains("STARRED") ? ", \(model.text.starredTitle)" : ""
            view.setAccessibilityLabel("\(model.sender(thread)), \(thread.subject)\(star)")
        case .status(let text), .empty(let text):
            view.painter = { bounds in
                Draw.text(text, in: bounds.insetBy(dx: 20, dy: 0), font: Theme.font(12), color: Theme.ink2)
            }
            view.setAccessibilityRole(.staticText)
            view.setAccessibilityLabel(text)
        case .more:
            let more = model.text.showMore
            view.painter = { bounds in
                Draw.text(more, in: bounds, font: Theme.font(12, .semibold), color: Theme.ink2, align: .center)
            }
            view.setAccessibilityLabel(more)
        case .gmail(let title):
            view.painter = { bounds in
                Draw.text(title, in: bounds, font: Theme.font(12, .semibold), color: Theme.ink2, align: .center)
            }
            view.setAccessibilityLabel(title)
        }
        view.needsDisplay = true
        return view
    }

    /// The system's own swipe: a long one runs the action, a short one leaves its button to click.
    func tableView(_ tableView: NSTableView, rowActionsForRow row: Int,
                   edge: NSTableView.RowActionEdge) -> [NSTableViewRowAction] {
        guard rows.indices.contains(row), case .thread(let thread, _, _) = rows[row],
              !thread.key.threadID.hasPrefix("draft:") else { return [] }
        // The leading edge is uncovered by dragging to the right.
        let action = edge == .leading ? model.swipeRight : model.swipeLeft
        let title: String, symbol: String, color: NSColor
        // Trash and spam only give back; spam can also be thrown away.
        if let bin = model.bin, action != .toggleRead,
           !(action == .archive || (action == .trash && bin == .spam)) { return [] }
        switch action {
        case .archive:
            if let bin = model.bin {
                (title, symbol, color) = (bin == .spam ? model.text.notSpam : model.text.restore,
                                          "tray.and.arrow.down", .systemGreen)
            } else {
                (title, symbol, color) = (model.text.archive, "archivebox", .systemGreen)
            }
        case .trash: (title, symbol, color) = (model.text.trashAction, "trash", .systemRed)
        case .snooze: (title, symbol, color) = (model.text.snooze, "clock", .systemOrange)
        case .toggleRead:
            (title, symbol, color) = thread.unread ? (model.text.markRead, "envelope.open", Theme.readTile)
                : (model.text.markUnread, "envelope.badge", Theme.readTile)
        case .folder: (title, symbol, color) = (model.text.folder, "folder", .systemGray)
        case .label: (title, symbol, color) = (model.text.labels, "tag", .systemGray)
        case .none: return []
        }
        let swipe = NSTableViewRowAction(style: .regular, title: title) { [weak self, weak tableView] _, _ in
            tableView?.rowActionsVisible = false
            self?.model.swipe(thread.key, action)
        }
        swipe.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        swipe.backgroundColor = color
        return [swipe]
    }

    @objc private func clickedRow() { activate(table.clickedRow) }

    private func activate(_ row: Int) {
        guard rows.indices.contains(row) else { return }
        switch rows[row] {
        case .thread(let thread, _, _):
            if NSEvent.modifierFlags.contains(.command) { model.toggleMark(thread.key) } else { model.open(thread.key) }
        case .more: model.showMore()
        case .gmail: model.searchGmail()
        case .status, .empty: break
        }
    }

    private func painter(_ thread: ThreadSummary, time: String) -> (NSRect) -> Void {
        let who = model.sender(thread), face = model.avatar(thread)
        return { [model] row in
            // Read at drawing time: the cursor moves without reloading the table.
            let current = thread.key == model.cursor, marked = model.marked.contains(thread.key)
            // The row is the card, inset from the sides, and the gap under it.
            let origin = NSPoint(x: 10, y: 0)
            let bounds = NSRect(x: 0, y: 0, width: row.width - 20, height: 80)
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            let move = NSAffineTransform()
            move.translateX(by: origin.x, yBy: origin.y)
            move.concat()
            if current || marked { Draw.box(bounds, radius: 14, fill: Theme.f1) }
            if thread.unread { Draw.box(NSRect(x: 8, y: 25, width: 6, height: 6), radius: 3, fill: Theme.ink) }
            let avatar = NSRect(x: 26, y: 12, width: 32, height: 32)
            if marked {
                Draw.box(avatar, radius: 10, fill: Theme.main)
                Draw.symbol("checkmark", in: avatar, size: 13, color: Theme.onMain)
            } else {
                Draw.avatar(face, in: avatar)
            }
            let x: CGFloat = 70, right = bounds.width - 12
            let timeWidth = Draw.width(time, Theme.font(12))
            Draw.text(time, in: NSRect(x: right - timeWidth, y: 11, width: timeWidth, height: 18),
                      font: Theme.font(12), color: Theme.ink2)
            let starred = thread.labelIDs.contains("STARRED")
            let starWidth: CGFloat = starred ? 16 : 0
            if starred {
                Draw.symbol("star.fill", in: NSRect(x: right - timeWidth - 16, y: 11, width: 12, height: 18),
                            size: 10, color: Theme.star)
            }
            let nameFont = Theme.font(13, thread.unread ? .bold : .medium)
            let badge = thread.messageCount > 1 ? String(thread.messageCount) : ""
            let badgeWidth = badge.isEmpty ? 0 : Draw.width(badge, Theme.font(11, .semibold)) + 12
            let nameWidth = min(Draw.width(who, nameFont) + 2, right - x - timeWidth - starWidth - badgeWidth - 16)
            Draw.text(who, in: NSRect(x: x, y: 11, width: nameWidth, height: 18), font: nameFont, color: Theme.ink)
            if !badge.isEmpty {
                let box = NSRect(x: x + nameWidth + 6, y: 12, width: badgeWidth, height: 16)
                Draw.box(box, radius: 6, fill: Theme.f1)
                Draw.text(badge, in: box, font: Theme.font(11, .semibold), color: Theme.ink2, align: .center)
            }
            Draw.text(thread.subject, in: NSRect(x: x, y: 31, width: right - x, height: 18),
                      font: Theme.font(13, thread.unread ? .bold : .regular), color: Theme.ink)
            Draw.text(thread.snippet, in: NSRect(x: x, y: 51, width: right - x, height: 17),
                      font: Theme.font(12), color: Theme.ink2)
        }
    }
}

/// One reused row: it draws what it is given and reports its own clicks, like every other
/// clickable view here. The table's action stays for hits the table keeps to itself.
private final class RowView: NSView {
    var painter: ((NSRect) -> Void)?
    var press: () -> Void = {}

    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) { painter?(bounds) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { press() }
    }
    override func accessibilityPerformPress() -> Bool {
        press()
        return true
    }
}
