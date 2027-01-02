import MailCore

/// The app's own context menu (design/context-menu, direction B).
public struct ContextMenu: Equatable, Sendable {
    public struct Item: Equatable, Sendable, Identifiable {
        public var id: Int
        public var title: String
        public var symbol: String
        /// The single key that does the same, shown as a keycap.
        public var key: String?
        public var danger = false
    }

    /// Tells a new menu from the same one with another row highlighted.
    public var serial: Int
    public var heading: String?
    /// The tiles across the top.
    public var quick: [Item] = []
    public var groups: [[Item]] = []
    public var selected: Int?

    public var rows: [Item] { groups.flatMap { $0 } }
}

/// Collects items with what each does.
private struct Builder {
    var menu: ContextMenu
    var actions: [Int: () -> Void] = [:]

    mutating func item(_ title: String, _ symbol: String, key: String? = nil, danger: Bool = false,
                       _ run: @escaping () -> Void) -> ContextMenu.Item {
        let id = actions.count
        actions[id] = run
        return ContextMenu.Item(id: id, title: title, symbol: symbol, key: key, danger: danger)
    }
}

extension MailModel {
    private var takesMenu: Bool {
        overlay == nil && composer?.inline != false && settings == nil && editor == nil && !firstRun
    }

    private func present(_ builder: Builder) {
        var shown = builder.menu
        shown.groups.removeAll(where: \.isEmpty)
        guard !shown.groups.isEmpty else { return }
        menu = shown
        menuActions = builder.actions
        menuTargets = targets
        onChange()
    }

    private func newMenu() -> Builder {
        menuSerial += 1
        return Builder(menu: ContextMenu(serial: menuSerial))
    }

    /// An item of the menu bar, when it can be run now.
    private func command(_ command: MenuCommand, _ symbol: String, _ builder: inout Builder, title: String? = nil,
                         danger: Bool = false) -> [ContextMenu.Item] {
        guard isEnabled(command) else { return [] }
        return [builder.item(title ?? self.title(command), symbol, key: keyHint(command), danger: danger) { [weak self] in
            self?.run(command)
        }]
    }

    /// A right click on a row of the list. On a marked row it is for all that is marked, on any
    /// other row for that row alone.
    public func showMenu(row key: ThreadKey) {
        guard takesMenu, threads.contains(where: { $0.key == key }), !listsWriting,
              !key.threadID.hasPrefix("draft:") else { return closeMenu() }
        closeMenu()
        if !marked.contains(key) {
            marked = []
            setCursor(key)
        }
        key.isBundle && marked.isEmpty ? showBundleMenu(key) : showThreadMenu()
    }

    private func showThreadMenu() {
        var b = newMenu()
        let count = targets.count
        if count > 1 { b.menu.heading = text.selectedCount(count) }
        // In trash and spam, E is the same as giving back, which its own item says.
        let archives = bin == nil
        var quick: [ContextMenu.Item] = []
        if archives { quick += command(.archive, "archivebox", &b) }
        quick += command(.snooze, "clock", &b) + command(.toggleRead, targetsUnread ? "envelope.open" : "envelope.badge", &b)
            + command(.trash, targetsBin == .trash ? "tray.and.arrow.down" : "trash", &b)
        b.menu.quick = quick
        b.menu.groups.append(command(.reply, "arrowshape.turn.up.left", &b)
            + command(.replyAll, "arrowshape.turn.up.left.2", &b) + command(.forward, "arrowshape.turn.up.right", &b))
        var middle = archives ? command(.archive, "archivebox", &b) : []
        middle += command(.finish, "checkmark.circle", &b)
        middle += command(.snooze, "clock", &b)
        middle += command(.followUp, "bell", &b)
        middle += command(.moveToFolder, "folder", &b)
        middle += command(.labels, "tag", &b)
        middle += command(.star, targetsStarred ? "star.slash" : "star", &b)
        middle += command(.toggleRead, targetsUnread ? "envelope.open" : "envelope.badge", &b)
        if let domain = targetCompany {
            middle.append(b.item(text.allFrom(Company.name(domain)), "building.2", key: "G") { [weak self] in self?.openCompany() })
        }
        b.menu.groups.append(middle)
        b.menu.groups.append(command(.spam, "exclamationmark.octagon", &b)
            + command(.trash, targetsBin == .trash ? "tray.and.arrow.down" : "trash", &b, danger: targetsBin != .trash))
        present(b)
    }

    private func showBundleMenu(_ key: ThreadKey) {
        var b = newMenu()
        let open = isBundleOpen(key), count = targets.count
        b.menu.groups.append([b.item(open ? text.closeBundle : text.openBundle, open ? "chevron.up" : "chevron.down", key: "␣") {
            [weak self] in self?.toggleBundle(key)
        }])
        b.menu.groups.append(command(.archive, "archivebox", &b, title: text.archiveAll(count))
            + command(.toggleRead, "envelope.open", &b) + command(.snooze, "clock", &b))
        var last: [ContextMenu.Item] = []
        if canBundleSender {
            last.append(b.item(text.stopBundling, "square.stack.3d.up.slash", key: "B") { [weak self] in self?.bundleSender() })
        }
        last += command(.trash, "trash", &b, danger: true)
        b.menu.groups.append(last)
        present(b)
    }

    /// A right click on a folder or label of the sidebar.
    public func showMenu(sidebar row: SidebarRow) {
        closeMenu()
        if case .company(let domain)? = row.target { return showMenu(company: domain) }
        guard case .named(let name)? = row.target, composer?.inline != false, overlay == nil else { return }
        var b = newMenu()
        let isFolder = names(.folder).contains { MailLabel.sameName($0, name) }
        b.menu.heading = name
        var first = [b.item(text.open, "arrow.right", key: nil) { [weak self] in self?.go(to: .named(name)) }]
        let unread = (try? store.unread(named: name, accountID: scope)) ?? []
        if !unread.isEmpty {
            first.append(b.item(text.markAllRead, "envelope.open") { [weak self] in
                guard let self else { return }
                _ = perform({ self.text.markedRead($0) }, on: unread) { try self.actions.markRead($0) }
            })
        }
        b.menu.groups.append(first)
        b.menu.groups.append([
            b.item(isFolder ? text.treatAsLabel : text.treatAsFolder, isFolder ? "tag" : "folder") { [weak self] in
                self?.setKind(name, isFolder ? .label : .folder)
            },
            b.item(text.ruleFor, "slider.horizontal.3") { [weak self] in
                self?.newRule(filing: name, as: isFolder ? .folder : .label)
            },
        ])
        if canEditLabel(name) {
            b.menu.groups.append([
                b.item(text.renameLabel + "…", "pencil") { [weak self] in self?.askRename(name) },
                b.item(text.deleteLabel + "…", "trash", danger: true) { [weak self] in self?.askDelete(name) },
            ])
        }
        present(b)
    }

    private func showMenu(company domain: String) {
        guard composer?.inline != false, overlay == nil else { return }
        var b = newMenu()
        b.menu.heading = Company.name(domain)
        let pinned = companyChoice.pinned.contains(domain)
        b.menu.groups.append([b.item(text.open, "arrow.right") { [weak self] in self?.go(to: .company(domain)) }])
        b.menu.groups.append([
            b.item(pinned ? text.unpin : text.pin, pinned ? "pin.slash" : "pin") { [weak self] in
                self?.changeCompanies { choice in
                    if pinned { choice.pinned.removeAll { $0 == domain } } else { choice.pinned.append(domain) }
                }
            },
            b.item(text.hideCompany, "eye.slash") { [weak self] in self?.hideCompany(domain) },
        ])
        present(b)
    }

    /// A right click on a message of the open thread.
    public func showMenu(message id: String) {
        closeMenu()
        guard takesMenu, marked.isEmpty, let current, let message = messages.first(where: { $0.id == id }),
              !message.labelIDs.contains("DRAFT") else { return }
        var b = newMenu()
        b.menu.groups.append([
            b.item(text.reply, "arrowshape.turn.up.left", key: "R") { [weak self] in self?.reply(to: id) },
            b.item(text.replyAll, "arrowshape.turn.up.left.2", key: "A") { [weak self] in self?.replyAll(to: id) },
            b.item(text.forward, "arrowshape.turn.up.right", key: "F") { [weak self] in self?.forward(id) },
        ])
        if let from = message.participants[.from]?.first?.email, !from.isEmpty {
            b.menu.groups.append([b.item(text.copyAddress, "doc.on.doc") { [weak self] in self?.onEffect(.copy(from)) }])
        }
        if unsubscribeOffer != nil && current.key == cursor {
            b.menu.groups.append([b.item(text.unsubscribe, "nosign") { [weak self] in self?.askUnsubscribe() }])
        }
        present(b)
    }

    public func closeMenu() {
        guard menu != nil else { return }
        menu = nil
        menuActions = [:]
        onChange()
    }

    public func highlightMenu(_ id: Int?) {
        guard menu != nil, menu?.selected != id else { return }
        menu?.selected = id
        onChange()
    }

    public func runMenu(_ id: Int) {
        guard menu != nil, let action = menuActions[id] else { return }
        let meant = menuTargets
        closeMenu()
        // A sync may have taken the row away meanwhile: then nothing is done to its neighbour.
        guard targets == meant else { return }
        action()
    }

    /// The menu has the keyboard while it is open.
    func menuKey(_ key: Key) -> Bool {
        guard let menu else { return false }
        let rows = menu.rows
        switch key {
        case .escape, .left, .right:
            closeMenu()
        case .up, .down:
            let step = key == .down ? 1 : -1
            let at = rows.firstIndex { $0.id == menu.selected } ?? (step > 0 ? -1 : rows.count)
            highlightMenu(rows[(at + step + rows.count) % rows.count].id)
        case .enter:
            if let id = menu.selected { runMenu(id) }
        case .character(let typed):
            let cap = typed == " " ? "␣" : String(typed).uppercased()
            if let row = rows.first(where: { $0.key == cap }) { runMenu(row.id) }
        }
        return true
    }
}
