import Foundation
import MailCore

public struct RailAccount: Equatable, Sendable {
    /// nil is "all accounts".
    public var id: String?
    public var slot: Int?
    public var symbol: Int?
    public var name: String
    public var selected: Bool
    public var needsLogin = false
}

public struct SidebarRow: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case mailbox(Mailbox)
        case folder, label
        /// "a" of the labels "a/b".
        case group
        /// Shows the labels that were left out.
        case more
        /// A split of the inbox; its symbol number.
        case split(Int)
        case rules, splits, review, tidy
        case company
        /// Shows the companies that were left out.
        case moreCompanies
    }
    public var kind: Kind
    public var title: String
    public var target: Mailbox?
    public var count = 0
    public var selected = false
    public var nested = false
    public var groupKey: String?
    public var open = true
}

public struct SidebarSection: Equatable, Sendable {
    public var kind: LabelKind
    public var title: String
    public var open: Bool
    public var rows: [SidebarRow]
}

public struct LoginNotice: Equatable, Sendable {
    public var accountID: String
    public var text: String
}

extension MailModel {
    /// Lists longer than this fold the rest under "N more".
    static let nestedShown = 5, flatShown = 3
    static let tiles = 3

    public var rail: [RailAccount] {
        [RailAccount(id: nil, slot: nil, name: text.all, selected: scope == nil)] + accounts.map {
            RailAccount(id: $0.id, slot: $0.color ?? $0.slot, symbol: $0.symbol ?? $0.slot, name: displayName($0),
                        selected: scope == $0.id,
                        needsLogin: $0.needsLogin)
        }
    }

    public var sidebarTitle: String {
        guard let name = accounts.first(where: { $0.id == scope }).map(displayName) else { return text.all }
        // A full address stays as typed.
        return name.contains("@") ? name : name.prefix(1).uppercased() + name.dropFirst()
    }

    public var sidebarSubtitle: String {
        if let account = accounts.first(where: { $0.id == scope }) { return account.email }
        let count = accounts.count
        return count == 0 ? text.noAccounts : text.accountsTogether(count)
    }

    public var loginNotice: LoginNotice? {
        accounts.first { $0.needsLogin }.map {
            LoginNotice(accountID: $0.id, text: text.signedOut(displayName($0)))
        }
    }

    private func isSelected(_ box: Mailbox) -> Bool {
        guard editor == nil else { return false }
        guard search == nil else { return false }
        if case .named(let a) = box, case .named(let b) = mailbox { return MailLabel.sameName(a, b) }
        return mailbox == box
    }

    public var mailboxRows: [SidebarRow] {
        let boxes = [(text.inbox, Mailbox.inbox, unreadInbox), (text.looseEndsTitle, .looseEnds, looseEndCount), (text.starredTitle, .starred, 0),
                     (text.drafts, .drafts, 0), (text.sent, .sent, 0), (text.allMail, .allMail, 0),
                     (text.spamTitle, .spam, 0), (text.trashTitle, .trash, 0)]
        // Splits take the place of the one inbox.
        return boxes.dropFirst(splits.isEmpty ? 0 : 1).map {
            SidebarRow(kind: .mailbox($0.1), title: $0.0, target: $0.1, count: $0.2, selected: isSelected($0.1))
        }
    }

    private func splitRow(_ id: String, symbol: Int) -> SidebarRow {
        SidebarRow(kind: .split(symbol), title: splitName(id), target: .split(id), count: splitUnread[id] ?? 0,
                   selected: editor == nil && isSelected(.split(id)))
    }

    /// Up to two pinned splits and what no split takes.
    public var splitTiles: [SidebarRow] {
        guard !splits.isEmpty else { return [] }
        return splits.filter(\.pinned).prefix(Self.tiles - 1).map { splitRow($0.id, symbol: $0.symbol) }
            + [splitRow(Split.rest, symbol: Split.restSymbol)]
    }

    /// The splits that did not fit among the tiles.
    public var splitRows: [SidebarRow] {
        let tiled = Set(splits.filter(\.pinned).prefix(Self.tiles - 1).map(\.id))
        return splits.filter { !tiled.contains($0.id) }.map { splitRow($0.id, symbol: $0.symbol) }
    }

    public var editorRows: [SidebarRow] {
        // Only when there is something to look at.
        let waiting = Set(reviews.map(\.key)).count
        let review = waiting == 0 && mailbox != .review ? [] : [SidebarRow(
            kind: .review, title: text.reviewTitle, target: .review, count: waiting,
            selected: editor == nil && isSelected(.review))]
        // What is put away shows only while there is some.
        let later = [(text.snoozedTitle, Mailbox.snoozed, snoozes.count), (text.scheduledTitle, .scheduled, self.waiting.count),
                     (text.followUpsTitle, .followUps, followUps.count)]
            .filter { $0.2 > 0 || mailbox == $0.1 }
            .map { SidebarRow(kind: .mailbox($0.1), title: $0.0, target: $0.1, count: $0.2,
                              selected: editor == nil && isSelected($0.1)) }
        return later + review + [SidebarRow(kind: .rules, title: text.rulesTitle, selected: editor?.isRules == true),
         SidebarRow(kind: .splits, title: text.splitsTitle, selected: editor?.isRules == false),
         SidebarRow(kind: .tidy, title: text.tidyTitle, selected: settings == .tidy)]
    }

    public var sidebarSections: [SidebarSection] {
        [(text.labels, LabelKind.label), (text.folders, .folder)].compactMap { title, kind in
            let names = names(kind)
            guard !names.isEmpty else { return nil }
            let open = !isClosed(section: kind)
            return SidebarSection(kind: kind, title: title, open: open, rows: open ? rows(names, kind: kind) : [])
        }
    }

    /// Groups ("a/b" under "a") first, then the plain names. Only labels get folded away.
    private func rows(_ names: [String], kind: LabelKind) -> [SidebarRow] {
        var children: [String: [String]] = [:], order: [String] = []
        for name in names {
            guard let slash = name.firstIndex(of: "/") else { continue }
            let parent = String(name[..<slash]), key = parent.lowercased()
            if children[key] == nil { order.append(parent) }
            children[key, default: []].append(name)
        }
        let flat = names.filter { !$0.contains("/") && children[$0.lowercased()] == nil }
        let limited = kind == .label && !showsAllLabels
        var hidden = 0

        func row(_ name: String, title: String, nested: Bool) -> SidebarRow {
            SidebarRow(kind: kind == .folder ? .folder : .label, title: title, target: .named(name),
                       count: unreadByLabel[name.lowercased()] ?? 0, selected: isSelected(.named(name)), nested: nested)
        }
        /// The first few, and always the selected one.
        func capped(_ rows: [SidebarRow], _ limit: Int) -> [SidebarRow] {
            guard limited else { return rows }
            let shown = rows.enumerated().filter { $0.offset < limit || $0.element.selected }.map(\.element)
            hidden += rows.count - shown.count
            return shown
        }

        var result: [SidebarRow] = []
        for parent in order {
            let key = parent.lowercased(), groupKey = "\(kind.rawValue)/\(key)"
            let items = children[key]!.map { row($0, title: String($0.dropFirst(parent.count + 1)), nested: true) }
            let open = !isClosed(group: groupKey)
            let real = names.first { $0.lowercased() == key }
            let own = real.map { unreadByLabel[$0.lowercased()] ?? 0 } ?? 0
            result.append(SidebarRow(
                kind: .group, title: parent, target: real.map { .named($0) },
                count: open ? own : own + items.reduce(0) { $0 + $1.count },
                selected: real.map { isSelected(.named($0)) } ?? false, groupKey: groupKey, open: open))
            if open { result += capped(items, Self.nestedShown) }
        }
        result += capped(flat.map { row($0, title: $0, nested: false) }, Self.flatShown)
        if hidden > 0 {
            result.append(SidebarRow(kind: .more, title: text.moreRows(hidden)))
        } else if kind == .label && showsAllLabels
                    && (flat.count > Self.flatShown || children.values.contains { $0.count > Self.nestedShown }) {
            result.append(SidebarRow(kind: .more, title: text.showLess))
        }
        return result
    }
}
