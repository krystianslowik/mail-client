import Foundation
import MailCore

public struct RailAccount: Equatable, Sendable {
    /// nil is "all accounts".
    public var id: String?
    public var slot: Int?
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
    public var title: String
    public var open: Bool
    public var rows: [SidebarRow]
}

public struct LoginNotice: Equatable, Sendable {
    public var accountID: String
    public var text: String
}

extension MailModel {
    /// Lists longer than this fold the rest under "Jeszcze N".
    static let nestedShown = 5, flatShown = 3

    public var rail: [RailAccount] {
        [RailAccount(id: nil, slot: nil, name: "Wszystkie", selected: scope == nil)] + accounts.map {
            RailAccount(id: $0.id, slot: $0.slot, name: displayName($0), selected: scope == $0.id,
                        needsLogin: $0.needsLogin)
        }
    }

    public var sidebarTitle: String {
        guard let name = accounts.first(where: { $0.id == scope }).map(displayName) else { return "Wszystkie" }
        // A full address stays as typed.
        return name.contains("@") ? name : name.prefix(1).uppercased() + name.dropFirst()
    }

    public var sidebarSubtitle: String {
        if let account = accounts.first(where: { $0.id == scope }) { return account.email }
        let count = accounts.count
        if count == 0 { return "brak kont" }
        if count == 1 { return "1 konto" }
        let few = (2...4).contains(count % 10) && !(12...14).contains(count % 100)
        return "\(count) " + (few ? "konta razem" : "kont razem")
    }

    public var loginNotice: LoginNotice? {
        accounts.first { $0.needsLogin }.map {
            LoginNotice(accountID: $0.id, text: "Wylogowane konto\n\(displayName($0))")
        }
    }

    private func isSelected(_ box: Mailbox) -> Bool {
        guard search == nil else { return false }
        if case .named(let a) = box, case .named(let b) = mailbox { return MailLabel.sameName(a, b) }
        return mailbox == box
    }

    public var mailboxRows: [SidebarRow] {
        [("Odebrane", Mailbox.inbox, unreadInbox), ("Szkice", .drafts, 0), ("Wysłane", .sent, 0)].map {
            SidebarRow(kind: .mailbox($0.1), title: $0.0, target: $0.1, count: $0.2, selected: isSelected($0.1))
        }
    }

    public var sidebarSections: [SidebarSection] {
        [("Etykiety", LabelKind.label), ("Foldery", .folder)].compactMap { title, kind in
            let names = names(kind)
            guard !names.isEmpty else { return nil }
            let open = !isClosed(section: title)
            return SidebarSection(title: title, open: open, rows: open ? rows(names, kind: kind) : [])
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
            result.append(SidebarRow(kind: .more, title: "Jeszcze \(hidden)"))
        } else if kind == .label && showsAllLabels
                    && (flat.count > Self.flatShown || children.values.contains { $0.count > Self.nestedShown }) {
            result.append(SidebarRow(kind: .more, title: "Pokaż mniej"))
        }
        return result
    }
}
