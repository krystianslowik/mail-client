import Foundation
import MailCore

public enum Key: Equatable, Sendable {
    case character(Character)
    case up, down, enter, escape
}

public enum Overlay: Equatable, Sendable {
    case commands, folders, labels
}

/// Work the model cannot do itself: network, timers, other apps.
public enum Effect: Equatable, Sendable {
    case loadBodies(accountID: String, messageIDs: [String])
    /// Call `markOpenRead` after one second.
    case markReadLater(ThreadKey)
    case sync
    case addAccount
    /// Create the label in Gmail for these accounts, then call `apply(name:)`.
    case createLabel(name: String, kind: LabelKind, accountIDs: [String])
    case open(URL)
}

public struct OverlayRow: Equatable, Sendable {
    public var title: String
    public var shortcut: String = ""
    public var checked = false
}

public struct SidebarItem: Equatable, Sendable {
    public enum Target: Equatable, Sendable {
        case mailbox(Mailbox)
        case account(String?)
    }
    public var title: String
    public var target: Target
    public var selected: Bool
    public var count: Int = 0
    public var warning = false
    public var tint: Int?
}

public struct SidebarSection: Equatable, Sendable {
    public var title: String
    public var items: [SidebarItem]
}

public enum ThreadItem: Equatable, Sendable {
    case message(Message, expanded: Bool)
    /// Collapsed middle of a long thread.
    case gap(Int)
}

public struct Toast: Equatable, Sendable {
    public var text: String
    public var canUndo: Bool
}

/// All state and keyboard behaviour of the window. No AppKit, so it is tested on Linux.
@MainActor
public final class MailModel {
    public let store: MailStore
    private let actions: MailActions
    public let now: () -> Date
    public var onChange: () -> Void = {}
    public var onEffect: (Effect) -> Void = { _ in }

    public private(set) var accounts: [Account] = []
    public private(set) var scope: String?
    public private(set) var mailbox: Mailbox = .inbox
    public private(set) var threads: [ThreadSummary] = []
    public private(set) var cursor: ThreadKey?
    public private(set) var marked: Set<ThreadKey> = []
    public private(set) var messages: [Message] = []
    private var expanded: [String: Bool] = [:]
    private var showAll = false
    public private(set) var search: String?
    public private(set) var overlay: Overlay?
    public private(set) var overlayQuery = ""
    public private(set) var overlayIndex = 0
    public private(set) var toast: Toast?
    public private(set) var problem: String?
    public private(set) var sidebarVisible = true
    /// In a narrow window only one of list and thread is visible.
    public private(set) var threadInFront = false
    public private(set) var limit = 50
    private var lastChanges: [LabelChange] = []
    private var cursorBeforeAction: ThreadKey?
    private var labels: [String: [MailLabel]] = [:]

    public init(store: MailStore, now: @escaping () -> Date = Date.init) {
        self.store = store
        self.actions = MailActions(store: store)
        self.now = now
    }

    // MARK: Loading

    /// Re-reads the store, keeping the cursor on the same thread or the same position.
    public func reload() {
        attempt {
            let index = threads.firstIndex { $0.key == cursor } ?? 0
            accounts = try store.accounts()
            if let scope, !accounts.contains(where: { $0.id == scope }) { self.scope = nil }
            labels = [:]
            for account in accounts { labels[account.id] = try store.labels(account.id) }
            if let search, !search.trimmingCharacters(in: .whitespaces).isEmpty {
                threads = try store.search(search, accountID: scope, limit: limit)
            } else {
                threads = try store.threads(mailbox, accountID: scope, limit: limit)
            }
            marked.formIntersection(threads.map(\.key))
            if !threads.contains(where: { $0.key == cursor }) {
                setCursor(threads.isEmpty ? nil : threads[min(index, threads.count - 1)].key)
            } else {
                try loadMessages()
            }
            if try !store.takePushFailures().isEmpty {
                toast = Toast(text: "Gmail odrzucił zmianę. Przywróciłem stan z serwera.", canUndo: false)
            }
        }
        onChange()
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { problem = "Błąd bazy: \(error)" }
    }

    private func setCursor(_ key: ThreadKey?) {
        if key != cursor {
            expanded = [:]
            showAll = false
        }
        cursor = key
        attempt { try loadMessages() }
    }

    private func loadMessages() throws {
        messages = try cursor.map { try store.thread($0) } ?? []
        // Unread state at the moment of opening decides what starts expanded.
        for (index, message) in messages.enumerated() where expanded[message.id] == nil {
            expanded[message.id] = index == messages.count - 1 || message.labelIDs.contains("UNREAD")
        }
        let missing = messages.filter { $0.bodyText == nil && $0.bodyHTML == nil }.map(\.id)
        if let cursor, !missing.isEmpty { onEffect(.loadBodies(accountID: cursor.accountID, messageIDs: missing)) }
    }

    public func reportProblem(_ text: String?) {
        problem = text
        onChange()
    }

    public func showMore() {
        limit += 50
        reload()
    }

    // MARK: Navigation

    public var current: ThreadSummary? { threads.first { $0.key == cursor } }

    public func open(_ key: ThreadKey, byUser: Bool = true) {
        setCursor(key)
        threadInFront = true
        if byUser, current?.unread == true { onEffect(.markReadLater(key)) }
        onChange()
    }

    public func move(_ delta: Int) {
        guard !threads.isEmpty else { return }
        let index = threads.firstIndex { $0.key == cursor } ?? 0
        let next = min(max(index + delta, 0), threads.count - 1)
        setCursor(threads[next].key)
        if current?.unread == true, let cursor { onEffect(.markReadLater(cursor)) }
        onChange()
    }

    /// The one second after opening has passed.
    public func markOpenRead(_ key: ThreadKey) {
        guard key == cursor, marked.isEmpty else { return }
        attempt {
            if try !actions.markRead([key]).isEmpty { onEffect(.sync) }
        }
        reload()
    }

    public func go(_ target: SidebarItem.Target) {
        switch target {
        case .mailbox(let box): mailbox = box
        case .account(let id): scope = id
        }
        search = nil
        marked = []
        limit = 50
        cursor = nil
        threadInFront = false
        reload()
    }

    /// A sidebar row was clicked. An account that lost access asks to sign in again.
    public func activate(_ item: SidebarItem) {
        if item.warning { onEffect(.addAccount) }
        go(item.target)
    }

    /// Messages downloaded so far by running syncs, per account.
    private var syncing: [String: Int] = [:]

    public var syncStatus: String? {
        syncing.isEmpty ? nil : "Synchronizuję: \(syncing.values.reduce(0, +)). Szukanie będzie pełne po zakończeniu."
    }

    /// `count` is nil when the account's sync ends.
    public func setSyncProgress(_ accountID: String, _ count: Int?) {
        syncing[accountID] = count
        reload()
    }

    public func toggleSidebar() {
        sidebarVisible.toggle()
        onChange()
    }

    public func back() {
        threadInFront = false
        onChange()
    }

    public func toggleMark(_ key: ThreadKey? = nil) {
        guard let key = key ?? cursor else { return }
        if marked.remove(key) == nil { marked.insert(key) }
        onChange()
    }

    public func clearMarks() {
        marked = []
        onChange()
    }

    public func toggleMessage(_ id: String) {
        expanded[id] = !(expanded[id] ?? false)
        onChange()
    }

    public func expandAll() {
        showAll.toggle()
        for message in messages { expanded[message.id] = showAll }
        if !showAll, let last = messages.last { expanded[last.id] = true }
        onChange()
    }

    public func revealGap() {
        showAll = true
        onChange()
    }

    public var threadItems: [ThreadItem] {
        let all = messages.map { ThreadItem.message($0, expanded: expanded[$0.id] ?? false) }
        // Long threads show the first and the last two; unread ones are never hidden.
        guard !showAll, messages.count > 4 else { return all }
        let middle = messages[1..<(messages.count - 2)]
        if middle.contains(where: { expanded[$0.id] == true }) { return all }
        return [all[0], .gap(middle.count)] + all.suffix(2)
    }

    // MARK: Search

    public func startSearch(_ text: String = "") {
        search = text
        overlay = nil
        threadInFront = false
        reload()
    }

    public func setSearch(_ text: String) {
        guard search != nil else { return }
        search = text
        cursor = nil
        reload()
    }

    public func closeSearch() {
        search = nil
        cursor = nil
        reload()
    }

    // MARK: Actions

    /// Marked threads, or the one under the cursor.
    public var targets: [ThreadKey] {
        marked.isEmpty ? [cursor].compactMap { $0 } : threads.map(\.key).filter(marked.contains)
    }

    private func perform(_ text: (Int) -> String, _ work: ([ThreadKey]) throws -> [LabelChange]) {
        let targets = targets
        guard !targets.isEmpty else { return }
        attempt {
            let changes = try work(targets)
            guard !changes.isEmpty else { return }
            lastChanges = changes
            cursorBeforeAction = cursor
            toast = Toast(text: text(targets.count), canUndo: true)
            marked = []
            onEffect(.sync)
        }
        reload()
    }

    public func archive() {
        perform({ "Zarchiwizowano: \($0)" }) { try actions.archive($0) }
    }

    public func undo() {
        guard !lastChanges.isEmpty else { return }
        attempt { try store.revert(lastChanges) }
        lastChanges = []
        toast = nil
        cursor = cursorBeforeAction
        onEffect(.sync)
        reload()
    }

    public func dismissToast() {
        toast = nil
        onChange()
    }

    /// Folder or label names across the accounts in scope.
    public func names(_ kind: LabelKind) -> [String] {
        let shown = scope.map { [$0] } ?? accounts.map(\.id)
        let all = shown.flatMap { labels[$0] ?? [] }.filter { !$0.isSystem && $0.kind == kind }.map(\.name)
        return Set(all).sorted { Folding.fold($0) < Folding.fold($1) }
    }

    public func labelNames(of thread: ThreadSummary) -> [String] {
        (labels[thread.accountID] ?? []).filter { !$0.isSystem && thread.labelIDs.contains($0.id) }.map(\.name)
    }

    public func folders(of thread: ThreadSummary) -> [String] {
        (labels[thread.accountID] ?? []).filter { $0.kind == .folder && thread.labelIDs.contains($0.id) }.map(\.name)
    }

    /// Turns a label into a folder or back, in every account that has it.
    public func setKind(_ name: String, _ kind: LabelKind) {
        attempt {
            for (account, list) in labels {
                for label in list where label.name == name && !label.isSystem {
                    try store.setLabelKind(account, label.id, kind)
                }
            }
        }
        reload()
    }

    private func targetAccounts(missing name: String) -> [String] {
        Set(targets.map(\.accountID)).filter { id in !(labels[id] ?? []).contains { $0.name == name } }.sorted()
    }

    private func isOnAllTargets(_ name: String) -> Bool {
        let rows = threads.filter { targets.contains($0.key) }
        return !rows.isEmpty && rows.allSatisfy { labelNames(of: $0).contains(name) }
    }

    /// Moves to the folder, or toggles the label, chosen in the picker. Creates it first where missing.
    public func apply(name: String, as kind: LabelKind) {
        labelsChanged() // the label may have just been created
        let missing = targetAccounts(missing: name)
        if !missing.isEmpty {
            onEffect(.createLabel(name: name, kind: kind, accountIDs: missing))
            return
        }
        if kind == .folder {
            perform({ "Przeniesiono do \(name): \($0)" }) { try actions.move($0, toFolder: name) }
        } else {
            let on = !isOnAllTargets(name)
            perform({ on ? "Dodano \(name): \($0)" : "Usunięto \(name): \($0)" }) {
                try actions.setLabel($0, name: name, on: on)
            }
        }
    }

    private func labelsChanged() {
        attempt { for account in accounts { labels[account.id] = try store.labels(account.id) } }
    }

    // MARK: Overlay

    public func show(_ kind: Overlay) {
        if kind != .commands && targets.isEmpty { return }
        overlay = kind
        overlayQuery = ""
        overlayIndex = 0
        onChange()
    }

    public func closeOverlay() {
        overlay = nil
        onChange()
    }

    public func setOverlayQuery(_ text: String) {
        overlayQuery = text
        overlayIndex = 0
        onChange()
    }

    public var overlayTitle: String {
        switch overlay {
        case .folders: "Przenieś do folderu"
        case .labels: "Etykiety"
        default: "Polecenia"
        }
    }

    private var commandList: [(OverlayRow, () -> Void)] {
        var list: [(OverlayRow, () -> Void)] = [
            (OverlayRow(title: "Archiwizuj", shortcut: "E"), { self.archive() }),
            (OverlayRow(title: "Przenieś do folderu…", shortcut: "V"), { self.show(.folders) }),
            (OverlayRow(title: "Etykiety…", shortcut: "L"), { self.show(.labels) }),
            (OverlayRow(title: "Zaznacz", shortcut: "X"), { self.toggleMark() }),
            (OverlayRow(title: "Rozwiń lub zwiń cały wątek", shortcut: "O"), { self.expandAll() }),
            (OverlayRow(title: "Cofnij", shortcut: "Z"), { self.undo() }),
            (OverlayRow(title: "Szukaj w poczcie", shortcut: "/"), { self.startSearch() }),
            (OverlayRow(title: "Pokaż lub ukryj pasek boczny", shortcut: "["), { self.toggleSidebar() }),
            (OverlayRow(title: "Otwórz w Gmailu"), { self.openInGmail() }),
            (OverlayRow(title: "Odśwież", shortcut: "⌘R"), { self.onEffect(.sync) }),
            (OverlayRow(title: "Dodaj konto"), { self.onEffect(.addAccount) }),
        ]
        for section in sidebar {
            for item in section.items {
                let prefix = if case .account = item.target { "Konto: " } else { "Przejdź do: " }
                list.append((OverlayRow(title: prefix + item.title), { self.go(item.target) }))
            }
        }
        return list
    }

    private var overlayEntries: [(OverlayRow, () -> Void)] {
        let raw = overlayQuery.trimmingCharacters(in: .whitespaces)
        let query = Folding.fold(raw)
        func matches(_ title: String) -> Bool { query.isEmpty || Folding.fold(title).contains(query) }
        switch overlay {
        case nil:
            return []
        case .commands:
            var list = commandList.filter { matches($0.0.title) }
            if !raw.isEmpty {
                list.append((OverlayRow(title: "Szukaj w poczcie: \(raw)"), { self.startSearch(raw) }))
            }
            return list
        case .folders, .labels:
            let kind: LabelKind = overlay == .folders ? .folder : .label
            let names = names(kind)
            var list: [(OverlayRow, () -> Void)] = names.filter(matches).map { name in
                (OverlayRow(title: name, checked: isOnAllTargets(name)), { self.apply(name: name, as: kind) })
            }
            let taken = (names + self.names(kind == .folder ? .label : .folder)).map(Folding.fold)
            if !raw.isEmpty && !taken.contains(query) {
                list.append((OverlayRow(title: "Utwórz „\(raw)”"), { self.apply(name: raw, as: kind) }))
            }
            return list
        }
    }

    public var overlayRows: [OverlayRow] { overlayEntries.map(\.0) }

    public func choose(_ index: Int) {
        let entries = overlayEntries
        guard entries.indices.contains(index) else { return }
        overlay = nil
        entries[index].1()
        onChange()
    }

    // MARK: Keyboard

    /// Returns false when the key is not ours. While a text field is edited pass `typing`.
    @discardableResult
    public func handle(_ key: Key, command: Bool = false, typing: Bool = false) -> Bool {
        if command {
            switch key {
            case .character("k"):
                if overlay == .commands { closeOverlay() } else { show(.commands) }
            case .character("r"): onEffect(.sync)
            case .character("z") where !typing: undo()
            default: return false
            }
            return true
        }
        if key == .escape {
            escape()
            return true
        }
        if overlay != nil {
            let count = overlayRows.count
            switch key {
            case .down where count > 0: overlayIndex = (overlayIndex + 1) % count
            case .up where count > 0: overlayIndex = (overlayIndex + count - 1) % count
            case .enter: choose(overlayIndex)
            default: return false
            }
            onChange()
            return true
        }
        if typing {
            // Only the search field: Enter and arrows leave it for the results.
            guard search != nil, key == .enter || key == .down else { return false }
            if let cursor { open(cursor) }
            return true
        }
        switch key {
        case .character("j"), .down: move(1)
        case .character("k"), .up: move(-1)
        case .enter: if let cursor { open(cursor) }
        case .character("e"): archive()
        case .character("v"): show(.folders)
        case .character("l"): show(.labels)
        case .character("x"): toggleMark()
        case .character("o"): expandAll()
        case .character("z"): undo()
        case .character("/"): startSearch()
        case .character("["): toggleSidebar()
        default: return false
        }
        return true
    }

    private func escape() {
        if overlay != nil { closeOverlay() }
        else if !marked.isEmpty { clearMarks() }
        else if search != nil { closeSearch() }
        else if threadInFront { back() }
        else if toast != nil { dismissToast() }
    }

    /// The link format is Gmail's web UI, not the API.
    public func openInGmail() {
        guard let cursor, let account = accounts.first(where: { $0.id == cursor.accountID }),
              let user = account.email.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let url = URL(string: "https://mail.google.com/mail/u/?authuser=\(user)#all/\(cursor.threadID)")
        else { return }
        onEffect(.open(url))
    }
}
