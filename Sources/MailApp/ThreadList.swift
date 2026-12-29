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
    private var lastMarked: Set<ThreadKey> = []
    /// Rows still on their way to their place, by thread: the table reuses its row views.
    private var slides: [ThreadKey: Slide] = [:]
    private var seenMove = 0
    /// Something else already shows the row leaving: the system's swipe, or a carried copy.
    private var quiet = false
    private let leaving = MotionLayer()
    private lazy var driver = SpringDriver(view: self)
    /// Threads being carried, drawn faint.
    private var carried: Set<ThreadKey> = []
    /// A row dragged away from the point, in window coordinates. False when it cannot be carried.
    var onDrag: (ThreadKey, NSView, NSPoint) -> Bool = { _, _, _ in false }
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
        leaving.clipsToBounds = true
        addSubview(leaving)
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
        leaving.frame = scroller.frame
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
        case thread(ThreadSummary, time: String, face: Avatar, mark: String?)
        case empty(String)
        case more
        case gmail(String)
    }

    /// Rows hold text in the language they were made in.
    private var language: Language?

    private var rows: [Row] = []

    /// For the snapshot run, which checks that a click reaches the table.
    var tableView: NSTableView { table }

    /// For the smoke run, once motion is over: how the rows on screen differ from the model.
    var settledProblems: [String] {
        var problems: [String] = [], keys: [ThreadKey] = []
        for case .thread(let thread, _, _, _) in rows { keys.append(thread.key) }
        if keys != model.threads.map(\.key) {
            problems.append("the list holds \(keys.count) threads, the model \(model.threads.count), or in another order")
        }
        if table.numberOfRows != rows.count { problems.append("the table has \(table.numberOfRows) rows of \(rows.count)") }
        if !carried.isEmpty { problems.append("rows are still drawn as carried") }
        let visible = table.rows(in: table.visibleRect)
        for index in visible.location..<NSMaxRange(visible) where rows.indices.contains(index) {
            guard let view = table.rowView(atRow: index, makeIfNecessary: false) else {
                problems.append("row \(index) is on screen without a view")
                continue
            }
            if view.layer?.animationKeys()?.contains(where: { $0.hasPrefix("row") }) == true {
                problems.append("row \(index) is still sliding")
            }
            guard case .thread(let thread, _, _, _) = rows[index],
                  let now = model.threads.first(where: { $0.key == thread.key }) else { continue }
            let expected = label(now)
            let shown = (table.view(atColumn: 0, row: index, makeIfNecessary: false) as? RowView)?.accessibilityLabel()
            if shown != expected { problems.append("row \(index) shows \(shown ?? "nothing"), not \(expected)") }
        }
        return problems
    }

    private func label(_ thread: ThreadSummary) -> String {
        if thread.key.isBundle {
            let name = model.text.bundleRow(model.sender(thread), thread.messageCount, open: model.isBundleOpen(thread.key))
            return "\(name), \(thread.subject)"
        }
        let star = thread.labelIDs.contains("STARRED") ? ", \(model.text.starredTitle)" : ""
        let waits = model.followUpMark(thread.key).map { ", \($0)" } ?? ""
        return "\(model.sender(thread)), \(thread.subject)\(star)\(waits)"
    }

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
        next += model.threads.map { thread -> Row in
            // A changed meeting says what changed where the mail's first words would be.
            var shown = thread
            if let line = model.calendarLine(thread.key) { shown.snippet = line }
            return .thread(shown, time: model.time(thread.date), face: model.avatar(thread),
                           mark: model.followUpMark(thread.key))
        }
        if model.threads.isEmpty {
            next.append(.empty(model.emptyText))
        } else if model.hasMore {
            next.append(.more)
        }
        if let title = model.remoteSearchRow { next.append(.gmail(title)) }
        let changed = next != rows || language != model.language
        let old = rows, oldOrigin = scroller.contentView.bounds.minY
        let was = (cursor: lastCursor, marked: lastMarked)
        lastMarked = model.marked
        // One action redraws more than once; its motion is taken once.
        let move = model.lastMove
        let fresh = move.serial != seenMove
        seenMove = move.serial
        if !changed {
            repaint()
        } else {
            rows = next
            language = model.language
            table.reloadData()
        }
        if model.cursor != lastCursor {
            lastCursor = model.cursor
            if let index = rows.firstIndex(where: { if case .thread(let t, _, _, _) = $0 { t.key == model.cursor } else { false } }) {
                table.scrollRowToVisible(index)
                // The first row keeps the space above it.
                if index == 0 { scroller.contentView.scroll(to: NSPoint(x: 0, y: -10)) }
            }
        }
        if changed { animate(from: old, origin: oldOrigin, was: was, move: fresh ? move : nil) }
    }

    private func repaint() {
        table.enumerateAvailableRowViews { view, _ in view.subviews.forEach { $0.needsDisplay = true } }
    }

    // MARK: Motion

    private struct Slide {
        var x: SpringState
        var y: SpringState
        var since: CFTimeInterval
    }

    /// Where each thread's row begins in the table.
    private static func tops(_ rows: [Row]) -> [ThreadKey: CGFloat] {
        var tops: [ThreadKey: CGFloat] = [:], y: CGFloat = 0
        for row in rows {
            if case .thread(let thread, _, _, _) = row { tops[thread.key] = y }
            y += height(row)
        }
        return tops
    }

    /// The table is already right. Rows are shown from where they were, and those that left as copies.
    private func animate(from old: [Row], origin oldOrigin: CGFloat, was: (cursor: ThreadKey?, marked: Set<ThreadKey>),
                         move: ListMove?) {
        let now = CACurrentMediaTime()
        for (key, var slide) in slides {
            slide.x.step(now - slide.since)
            slide.y.step(now - slide.since)
            slide.since = now
            slides[key] = slide.x.settled && slide.y.settled ? nil : slide
        }
        guard window != nil, !isHiddenOrHasHiddenAncestor, !MotionSettings.instant else {
            table.enumerateAvailableRowViews { view, _ in view.motionStop(key: "row") }
            slides = [:]
            return
        }
        table.layoutSubtreeIfNeeded()
        let origin = scroller.contentView.bounds.minY, width = scroller.contentSize.width
        if let move {
            let style = MotionSettings.style(move.returning ? .rowReturn : .rowLeave)
            let side: CGFloat = move.way == .right ? 1 : move.way == .left ? -1 : 0
            let before = Self.tops(old), after = Self.tops(rows)
            if !quiet && !move.returning {
                for case .thread(let thread, let time, _, _) in old where after[thread.key] == nil {
                    let y = (before[thread.key] ?? 0) - oldOrigin
                    guard y > -84, y < leaving.bounds.height else { continue }
                    let ghost = MotionGhost(size: NSSize(width: width, height: 84),
                                            card: NSRect(x: 10, y: 0, width: width - 20, height: 80),
                                            painter: painter(thread, time: time, as: (thread.key == was.cursor,
                                                                                      was.marked.contains(thread.key))))
                    ghost.setFrameOrigin(NSPoint(x: 0, y: y))
                    leaving.addSubview(ghost)
                    driver.leave(ghost, by: CGVector(dx: side * width, dy: 0), style: style)
                }
            }
            if case .spring(let curve) = style {
                let rest = SpringState(curve, value: 0, target: 0)
                for (key, top) in after {
                    var slide = slides[key] ?? Slide(x: rest, y: rest, since: now)
                    if let previous = before[key] {
                        let delta = (previous - oldOrigin) - (top - origin)
                        guard delta != 0 else { continue }
                        slide.y.value += Double(delta)
                    } else if move.returning && side != 0 {
                        slide.x.value = Double(side * width)
                    } else {
                        continue
                    }
                    slides[key] = slide
                }
            }
        }
        let visible = table.rows(in: table.visibleRect)
        for index in visible.location..<NSMaxRange(visible) where rows.indices.contains(index) {
            guard let view = table.rowView(atRow: index, makeIfNecessary: true) else { continue }
            // Every one: a reused view still has the slide of the row it showed before.
            view.motionStop(key: "row")
            guard case .thread(let thread, _, _, _) = rows[index], let slide = slides[thread.key] else { continue }
            view.motionSlide(from: CGVector(dx: slide.x.value, dy: slide.y.value),
                             velocity: CGVector(dx: slide.x.velocity, dy: slide.y.velocity),
                             curve: slide.y.curve, key: "row")
        }
    }

    /// Runs `work` without a copy of the rows it removes.
    func quietly(_ work: () -> Void) {
        quiet = true
        work()
        quiet = false
    }

    func setCarried(_ keys: Set<ThreadKey>) {
        carried = keys
        repaint()
    }

    /// The row of `key` in this view's coordinates, when it is on screen.
    func rowFrame(_ key: ThreadKey) -> NSRect? {
        guard let index = rows.firstIndex(where: { if case .thread(let t, _, _, _) = $0 { t.key == key } else { false } })
        else { return nil }
        let rect = table.rect(ofRow: index)
        return table.visibleRect.intersects(rect) ? convert(rect, from: table) : nil
    }

    /// A copy of the row to carry.
    func picture(of key: ThreadKey, size: NSSize) -> MotionGhost? {
        for case .thread(let thread, let time, _, _) in rows where thread.key == key {
            return MotionGhost(size: size, card: NSRect(x: 10, y: 0, width: size.width - 20, height: 80),
                               painter: painter(thread, time: time, as: (thread.key == model.cursor,
                                                                         model.marked.contains(thread.key))))
        }
        return nil
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        Self.height(rows[row])
    }

    private static func height(_ row: Row) -> CGFloat {
        switch row {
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
        view.lift = nil
        switch rows[row] {
        case .thread(let thread, let time, _, _):
            view.lift = { [weak self, weak view] point in
                guard let self, let view else { return }
                _ = self.onDrag(thread.key, view, point)
            }
            view.painter = painter(thread, time: time)
            view.setAccessibilityLabel(label(thread))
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
        guard rows.indices.contains(row), case .thread(let thread, _, _, _) = rows[row],
              !thread.key.threadID.hasPrefix("draft:") else { return [] }
        // The leading edge is uncovered by dragging to the right.
        let action = edge == .leading ? model.swipeRight : model.swipeLeft
        let title: String, symbol: String, color: NSColor
        // Trash and spam only give back; spam can also be thrown away.
        let rowBin = model.bin(of: thread)
        if let bin = rowBin, action != .toggleRead,
           !(action == .archive || (action == .trash && bin == .spam)) { return [] }
        switch action {
        case .archive:
            if let bin = rowBin {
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
        let swipe = NSTableViewRowAction(style: .regular, title: title) { [weak self] _, _ in
            self?.swiped(thread.key, action)
        }
        swipe.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        swipe.backgroundColor = color
        return [swipe]
    }

    /// The system has shown the row leaving. Also what the smoke run calls: a row action cannot be
    /// run from outside.
    func swiped(_ key: ThreadKey, _ action: SwipeAction) {
        table.rowActionsVisible = false
        quietly { model.swipe(key, action) }
    }

    @objc private func clickedRow() { activate(table.clickedRow) }

    private func activate(_ row: Int) {
        guard rows.indices.contains(row) else { return }
        switch rows[row] {
        case .thread(let thread, _, _, _):
            if NSEvent.modifierFlags.contains(.command) { model.toggleMark(thread.key) } else { model.open(thread.key) }
        case .more: model.showMore()
        case .gmail: model.searchGmail()
        case .status, .empty: break
        }
    }

    /// `state` fixes the highlight for a copy; a row in the table reads it when it draws.
    private func painter(_ thread: ThreadSummary, time: String,
                         as state: (current: Bool, marked: Bool)? = nil) -> (NSRect) -> Void {
        let who = model.sender(thread), face = model.avatar(thread), mark = model.followUpMark(thread.key)
        // A bundle points right when closed; its threads sit a step in.
        let chevron = thread.key.isBundle
            ? (model.isBundleOpen(thread.key) ? "chevron.down" : "chevron.right") : nil
        let inset: CGFloat = model.isBundled(thread.key) ? 26 : 10
        return { [model, weak self] row in
            // Read at drawing time: the cursor moves without reloading the table.
            let current = state?.current ?? (thread.key == model.cursor)
            let marked = state?.marked ?? model.marked.contains(thread.key)
            // The row is the card, inset from the sides, and the gap under it.
            let origin = NSPoint(x: inset, y: 0)
            let bounds = NSRect(x: 0, y: 0, width: row.width - inset - 10, height: 80)
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            if state == nil, self?.carried.contains(thread.key) == true { NSGraphicsContext.current?.cgContext.setAlpha(0.35) }
            let move = NSAffineTransform()
            move.translateX(by: origin.x, yBy: origin.y)
            move.concat()
            if current || marked { Draw.box(bounds, radius: 14, fill: Theme.f1) }
            // An "accepted" with nothing written keeps its dot and loses its weight.
            let quiet = model.isQuiet(thread.key)
            let strong = thread.unread && !quiet
            if thread.unread { Draw.box(NSRect(x: 8, y: 25, width: 6, height: 6), radius: 3, fill: Theme.ink) }
            let avatar = NSRect(x: 26, y: 12, width: 32, height: 32)
            if marked {
                Draw.box(avatar, radius: 10, fill: Theme.main)
                Draw.symbol("checkmark", in: avatar, size: 13, color: Theme.onMain)
            } else {
                Draw.avatar(face, in: avatar)
            }
            if let chevron {
                Draw.symbol(chevron, in: NSRect(x: 36, y: 50, width: 12, height: 18), size: 10, color: Theme.ink2)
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
            let nameFont = Theme.font(13, strong ? .bold : quiet ? .regular : .medium)
            let badge = thread.messageCount > 1 ? String(thread.messageCount) : ""
            let badgeWidth = badge.isEmpty ? 0 : Draw.width(badge, Theme.font(11, .semibold)) + 12
            let nameWidth = min(Draw.width(who, nameFont) + 2, right - x - timeWidth - starWidth - badgeWidth - 16)
            Draw.text(who, in: NSRect(x: x, y: 11, width: nameWidth, height: 18), font: nameFont, color: quiet ? Theme.ink2 : Theme.ink)
            if !badge.isEmpty {
                let box = NSRect(x: x + nameWidth + 6, y: 12, width: badgeWidth, height: 16)
                Draw.box(box, radius: 6, fill: Theme.f1)
                Draw.text(badge, in: box, font: Theme.font(11, .semibold), color: Theme.ink2, align: .center)
            }
            Draw.text(thread.subject, in: NSRect(x: x, y: 31, width: right - x, height: 18),
                      font: Theme.font(13, strong ? .bold : .regular), color: quiet ? Theme.ink2 : Theme.ink)
            // A wait for an answer takes the place of the first words.
            Draw.text(mark ?? thread.snippet, in: NSRect(x: x, y: 51, width: right - x, height: 17),
                      font: Theme.font(12, mark == nil ? .regular : .semibold), color: mark == nil ? Theme.ink2 : Theme.ink)
        }
    }
}

/// One reused row: it draws what it is given and reports its own clicks, like every other
/// clickable view here. The table's action stays for hits the table keeps to itself.
private final class RowView: NSView {
    var painter: ((NSRect) -> Void)?
    var press: () -> Void = {}
    var lift: ((NSPoint) -> Void)?
    private var down: NSPoint?

    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) { painter?(bounds) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }
    override func mouseDown(with event: NSEvent) { down = event.locationInWindow }
    override func mouseDragged(with event: NSEvent) {
        let at = event.locationInWindow
        guard let start = down, let lift, hypot(at.x - start.x, at.y - start.y) >= 10 else { return }
        down = nil
        lift(start)
    }
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { press() }
    }
    override func accessibilityPerformPress() -> Bool {
        press()
        return true
    }
}
