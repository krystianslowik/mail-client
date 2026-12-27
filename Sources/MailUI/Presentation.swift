import Foundation
import MailCore

extension MailModel {
    public var sidebar: [SidebarSection] {
        func box(_ title: String, _ mailbox: Mailbox, count: Int = 0) -> SidebarItem {
            SidebarItem(title: title, target: .mailbox(mailbox), selected: self.mailbox == mailbox && search == nil,
                        count: count)
        }
        let unread = (try? store.unreadThreadCount(accountID: scope)) ?? 0
        var sections = [SidebarSection(title: "Skrzynki", items: [
            box("Odebrane", .inbox, count: unread), box("Szkice", .drafts), box("Wysłane", .sent),
        ])]
        for (title, kind) in [("Foldery", LabelKind.folder), ("Etykiety", .label)] {
            let items = names(kind).map { box($0, .named($0)) }
            if !items.isEmpty { sections.append(SidebarSection(title: title, items: items)) }
        }
        var accountItems = [SidebarItem(title: "Wszystkie", target: .account(nil), selected: scope == nil)]
        for (index, account) in accounts.enumerated() {
            accountItems.append(SidebarItem(title: displayName(account), target: .account(account.id),
                                            selected: scope == account.id, warning: account.needsLogin, tint: index))
        }
        sections.append(SidebarSection(title: "Konta", items: accountItems))
        return sections
    }

    /// The part before "@" when that is enough to tell the accounts apart.
    public func displayName(_ account: Account) -> String {
        let local = String(account.email.prefix { $0 != "@" })
        return accounts.filter { $0.email.hasPrefix(local + "@") }.count > 1 ? account.email : local
    }

    public func tint(_ accountID: String) -> Int {
        accounts.firstIndex { $0.id == accountID } ?? 0
    }

    public var title: String {
        if search != nil { return "Szukaj" }
        switch mailbox {
        case .inbox: return "Odebrane"
        case .sent: return "Wysłane"
        case .drafts: return "Szkice"
        case .named(let name): return name
        }
    }

    public var emptyText: String {
        if accounts.isEmpty { return "Brak kont. Dodaj konto z menu lub przez ⌘K." }
        if let search {
            return search.trimmingCharacters(in: .whitespaces).isEmpty
                ? "Wpisz nazwisko, temat albo słowo z treści" : "Brak wyników. Spróbuj innego słowa."
        }
        return syncStatus == nil ? "Nic nie czeka w: \(title)" : "Pobieram pocztę…"
    }

    public func isOwn(_ address: Address, _ accountID: String) -> Bool {
        accounts.first { $0.id == accountID }?.email.lowercased() == address.email.lowercased()
    }

    public func senderName(_ message: Message, accountID: String) -> String {
        guard let from = message.participants[.from]?.first else { return "" }
        if isOwn(from, accountID) { return "Ja" }
        return from.name.isEmpty ? from.email : from.name
    }

    public func recipients(_ message: Message, accountID: String) -> String {
        func list(_ role: ParticipantRole) -> String {
            (message.participants[role] ?? []).map {
                isOwn($0, accountID) ? "mnie" : ($0.name.isEmpty ? $0.email : $0.name)
            }.joined(separator: ", ")
        }
        let to = list(.to), cc = list(.cc)
        return [to.isEmpty ? "" : "do \(to)", cc.isEmpty ? "" : "DW \(cc)"].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Line under the subject: message count, people, account.
    public var threadMeta: String {
        guard let thread = current, let account = accounts.first(where: { $0.id == thread.accountID }) else { return "" }
        var people: [String] = []
        for message in messages {
            let name = senderName(message, accountID: thread.accountID)
            if !name.isEmpty && !people.contains(name) { people.append(name) }
        }
        let count = messages.count > 1 ? "\(messages.count) wiadomości · " : ""
        return "\(count)\(people.joined(separator: ", ")) · konto \(displayName(account))"
    }

    public func time(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .weekday], from: date)
        let today = now()
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                           to: calendar.startOfDay(for: today)).day ?? 0
        if days == 0 { return String(format: "%d:%02d", parts.hour!, parts.minute!) }
        if days == 1 { return "wczoraj" }
        if days > 1 && days < 7 { return ["niedz.", "pon.", "wt.", "śr.", "czw.", "pt.", "sob."][parts.weekday! - 1] }
        let months = ["sty", "lut", "mar", "kwi", "maj", "cze", "lip", "sie", "wrz", "paź", "lis", "gru"]
        if parts.year == calendar.component(.year, from: today) { return "\(parts.day!) \(months[parts.month! - 1])" }
        return String(format: "%d.%02d.%d", parts.day!, parts.month!, parts.year!)
    }
}

public enum Plural {
    public static func earlierMessages(_ count: Int) -> String {
        if count == 1 { return "1 wcześniejsza wiadomość" }
        let few = (2...4).contains(count % 10) && !(12...14).contains(count % 100)
        return "\(count) " + (few ? "wcześniejsze wiadomości" : "wcześniejszych wiadomości")
    }
}
