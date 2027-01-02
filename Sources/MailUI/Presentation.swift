import Foundation
import MailCore

extension MailModel {
    /// The part before "@" when that is enough to tell the accounts apart.
    public func displayName(_ account: Account) -> String {
        if !account.name.isEmpty { return account.name }
        let local = String(account.email.prefix { $0 != "@" })
        return accounts.filter { $0.email.hasPrefix(local + "@") }.count > 1 ? account.email : local
    }

    /// Colour and symbol index of an account.
    public func tint(_ accountID: String) -> Int {
        accounts.first { $0.id == accountID }.map { $0.color ?? $0.slot } ?? 0
    }

    public var title: String {
        if search != nil { return text.search }
        switch mailbox {
        case .inbox: return text.inbox
        case .sent: return text.sent
        case .drafts: return text.drafts
        case .snoozed: return text.snoozedTitle
        case .scheduled: return text.scheduledTitle
        case .followUps: return text.followUpsTitle
        case .looseEnds: return text.looseEndsTitle
        case .company(let domain): return Company.name(domain)
        case .starred: return text.starredTitle
        case .allMail: return text.allMail
        case .spam: return text.spamTitle
        case .trash: return text.trashTitle
        case .named(let name): return name
        case .split(let id): return splitName(id)
        case .review: return text.reviewTitle
        }
    }

    public var emptyText: String {
        if accounts.isEmpty { return text.noAccountsHint }
        if let search {
            return search.trimmingCharacters(in: .whitespaces).isEmpty ? text.searchHint : text.noResults
        }
        if mailbox == .looseEnds && syncStatus == nil { return text.nothingLoose }
        return syncStatus == nil ? text.nothingIn(title) : text.downloading
    }

    public func isOwn(_ address: Address, _ accountID: String) -> Bool {
        let email = address.email.lowercased()
        return accounts.first { $0.id == accountID }?.email.lowercased() == email || aliases[accountID]?.contains(email) == true
    }

    public func senderName(_ message: Message, accountID: String) -> String {
        guard let from = message.participants[.from]?.first else { return "" }
        // Anyone can write the owner's address into From: only what is in Sent or a draft is theirs.
        if isOwn(from, accountID) { return message.labelIDs.isDisjoint(with: ["SENT", "DRAFT"]) ? from.email : text.me }
        return from.shown
    }

    /// The address under an opened message's name, when the name does not say it.
    public func senderAddress(_ message: Message, accountID: String) -> String? {
        guard let from = message.participants[.from]?.first else { return nil }
        let name = senderName(message, accountID: accountID)
        return name.lowercased() == from.email.lowercased() || name == text.me ? nil : from.email
    }

    public func recipients(_ message: Message, accountID: String) -> String {
        func list(_ role: ParticipantRole) -> String {
            (message.participants[role] ?? []).map {
                isOwn($0, accountID) ? text.meRecipient : ($0.shown)
            }.joined(separator: ", ")
        }
        let to = list(.to), cc = list(.cc)
        return [to.isEmpty ? "" : text.to(to), cc.isEmpty ? "" : text.cc(cc)].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Line under the subject: message count, people, account.
    public var threadMeta: String {
        guard let thread = current, let account = accounts.first(where: { $0.id == thread.accountID }) else { return "" }
        var people: [String] = []
        for message in messages {
            let name = senderName(message, accountID: thread.accountID)
            if !name.isEmpty && !people.contains(name) { people.append(name) }
        }
        let count = messages.count > 1 ? "\(text.messages(messages.count)) · " : ""
        let names = people.isEmpty ? "" : "\(people.joined(separator: ", ")) · "
        return "\(count)\(names)\(text.account(displayName(account)))"
    }

    public func time(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .weekday], from: date)
        let today = now()
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                           to: calendar.startOfDay(for: today)).day ?? 0
        if days == 0 { return String(format: "%d:%02d", parts.hour!, parts.minute!) }
        if days == 1 { return text.yesterday }
        if days > 1 && days < 7 { return text.weekday(parts.weekday!) }
        if parts.year == calendar.component(.year, from: today) { return text.dayMonth(parts.day!, parts.month!) }
        return text.fullDate(parts.day!, parts.month!, parts.year!)
    }

    /// Who a row of the list is from.
    public func sender(_ thread: ThreadSummary) -> String {
        if thread.participants == [ThreadSummary.me] { return text.me }
        if thread.messageCount == 1 { return thread.from }
        return thread.participants.map { $0 == ThreadSummary.me ? text.me : $0 }.joined(separator: ", ")
    }

}
