import AppKit
import MailCore
import MailUI

final class ThreadListView: NSView, NSTextFieldDelegate {
    private let model: MailModel
    private let header = Canvas()
    private let scroller = Scroller()
    let searchField = NSTextField()
    private var headerButtons: [NSView] = []
    private var rows: [ThreadKey: NSView] = [:]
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
        searchField.placeholderString = "Szukaj w poczcie"
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = Theme.font(13)
        searchField.delegate = self
        searchField.setAccessibilityLabel("Szukaj")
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
            let found = await Task.detached { (try? store.search(text, accountID: scope, limit: limit)) ?? [] }.value
            guard !Task.isCancelled, let self, self.model.search != nil, self.model.scope == scope else { return }
            self.model.setSearch(text, found: found)
        }
    }

    override func layout() {
        super.layout()
        header.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 56)
        searchField.frame = NSRect(x: titleInset + 22, y: 19, width: max(0, bounds.width - titleInset - 110), height: 18)
        scroller.frame = NSRect(x: 0, y: 56, width: bounds.width, height: max(0, bounds.height - 56))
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
            ? [Buttons.make("Anuluj", kind: .quiet) { [model] in model.closeSearch() }]
            : [Buttons.icon("magnifyingglass", label: "Szukaj w poczcie (/)") { [model] in model.startSearch() }]
        headerButtons.forEach { header.addSubview($0) }
        sidebarButton?.removeFromSuperview()
        sidebarButton = nil
        if showsSidebarButton {
            let button = Buttons.icon("sidebar.left", label: "Pasek boczny ([)") { [model] in model.toggleSidebar() }
            button.frame.origin = NSPoint(x: leadingInset + 8, y: 14)
            header.addSubview(button)
            sidebarButton = button
        }
    }

    /// Moving the cursor or marking repaints rows; only a different list rebuilds them.
    private struct ListContent: Equatable {
        var threads: [ThreadSummary]
        var times: [String]
        var status: String?
        var empty: String
        var limit: Int
        var tints: [Int]
    }

    private var content: ListContent?
    /// Rows survive a change of the list, so archiving one thread builds no others.
    private var built: [ThreadKey: (thread: ThreadSummary, time: String, slot: Int, view: Fixed)] = [:]

    private func updateRows() {
        let next = ListContent(threads: model.threads, times: model.threads.map { model.time($0.date) },
                               status: model.syncStatus, empty: model.emptyText, limit: model.limit,
                               tints: model.accounts.map(\.slot))
        if next == content {
            rows.values.forEach { $0.needsDisplay = true }
        } else {
            content = next
            rebuildRows()
        }
        if model.cursor != lastCursor {
            lastCursor = model.cursor
            if let cursor = model.cursor, let row = rows[cursor] { scroller.reveal(row) }
        }
    }

    private func rebuildRows() {
        let column = scroller.column
        column.removeAll()
        column.insets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        rows = [:]
        if let status = model.syncStatus { column.add(Paragraph.make(status, size: 12, color: Theme.ink2), gap: 0) }
        let kept = built
        built = [:]
        for thread in model.threads {
            let time = model.time(thread.date), slot = model.tint(thread.accountID)
            let row: Fixed
            if let old = kept[thread.key], old.thread == thread, old.time == time, old.slot == slot {
                row = old.view
                row.needsDisplay = true
            } else {
                row = makeRow(thread)
            }
            built[thread.key] = (thread, time, slot, row)
            rows[thread.key] = row
            column.add(row, gap: rows.count == 1 && model.syncStatus == nil ? 0 : 4)
        }
        if model.threads.isEmpty {
            column.add(Paragraph.make(model.emptyText, size: 13, color: Theme.ink2), gap: 6)
        } else if model.threads.count >= model.limit {
            let more = Fixed.make(32, label: "Pokaż więcej", action: { [model] in model.showMore() }) { bounds in
                Draw.text("Pokaż więcej", in: bounds, font: Theme.font(12, .semibold), color: Theme.ink2, align: .center)
            }
            column.add(more, gap: 8)
        }
        scroller.relayout()
    }

    private func makeRow(_ thread: ThreadSummary) -> Fixed {
        let time = model.time(thread.date)
        let tint = Theme.tint(model.tint(thread.accountID))
        let who = thread.participants == ["Ja"] ? "Ja" : (thread.messageCount > 1
            ? thread.participants.joined(separator: ", ") : thread.from)
        let initial = String((thread.participants.first { $0 != "Ja" } ?? "Ja").prefix(1)).uppercased()
        let action: () -> Void = { [model] in
            if NSEvent.modifierFlags.contains(.command) { model.toggleMark(thread.key) } else { model.open(thread.key) }
        }
        return Fixed.make(80, label: "\(who), \(thread.subject)", action: action) { [model] bounds in
            // Read at drawing time: the cursor moves without rebuilding the row.
            let current = thread.key == model.cursor, marked = model.marked.contains(thread.key)
            if current || marked { Draw.box(bounds, radius: 14, fill: Theme.f1) }
            if thread.unread { Draw.box(NSRect(x: 8, y: 25, width: 6, height: 6), radius: 3, fill: Theme.ink) }
            let avatar = NSRect(x: 26, y: 12, width: 32, height: 32)
            Draw.box(avatar, radius: 10, fill: marked ? Theme.main : tint)
            if marked {
                Draw.symbol("checkmark", in: avatar, size: 13, color: Theme.onMain)
            } else {
                Draw.text(initial, in: avatar, font: Theme.font(13, .semibold), color: .white, align: .center)
            }
            let x: CGFloat = 70, right = bounds.width - 12
            let timeWidth = Draw.width(time, Theme.font(12))
            Draw.text(time, in: NSRect(x: right - timeWidth, y: 11, width: timeWidth, height: 18),
                      font: Theme.font(12), color: Theme.ink2)
            let nameFont = Theme.font(13, thread.unread ? .bold : .medium)
            let badge = thread.messageCount > 1 ? String(thread.messageCount) : ""
            let badgeWidth = badge.isEmpty ? 0 : Draw.width(badge, Theme.font(11, .semibold)) + 12
            let nameWidth = min(Draw.width(who, nameFont) + 2, right - x - timeWidth - badgeWidth - 16)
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
