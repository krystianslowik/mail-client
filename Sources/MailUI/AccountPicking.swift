import Foundation
import MailCore

/// Lists of accounts to search, for when there are too many to stand side by side.
extension MailModel {
    /// More than these do not fit beside each other.
    public nonisolated static let accountsInRow = 3

    public func pickSender() {
        guard senderChoices.count > 1 else { return }
        show(.sender)
    }

    public func pickAccount() { show(.account) }

    /// The one in use first, then those written from lately: with thirty accounts few are in daily use.
    private func byUse<T>(_ list: [T], current: (T) -> Bool, account: (T) -> String) -> [T] {
        let sent = (try? store.lastSent()) ?? [:]
        return list.enumerated().sorted { a, b in
            if current(a.element) != current(b.element) { return current(a.element) }
            let left = sent[account(a.element)] ?? .distantPast, right = sent[account(b.element)] ?? .distantPast
            return left != right ? left > right : a.offset < b.offset
        }.map(\.element)
    }

    private func email(_ accountID: String) -> String { accounts.first { $0.id == accountID }?.email ?? accountID }

    /// "praca  ·  praca@example.com", or the address alone when the account has no other name.
    private func label(_ title: String, _ email: String) -> String { title == email ? email : "\(title)  ·  \(email)" }

    /// The sender of the open message, for the button that opens the list.
    public var senderTitle: String {
        guard let draft = composer?.draft else { return "" }
        return draft.sender.isEmpty ? label(accounts.first { $0.id == draft.accountID }.map(displayName) ?? draft.accountID, email(draft.accountID))
            : draft.sender
    }

    func senderEntries(_ matches: (String) -> Bool) -> [(OverlayRow, () -> Void)] {
        guard let draft = composer?.draft else { return [] }
        func isCurrent(_ choice: (title: String, accountID: String, address: String)) -> Bool {
            choice.accountID == draft.accountID && choice.address == draft.sender
        }
        return byUse(senderChoices, current: isCurrent, account: { $0.accountID }).compactMap { choice in
            let title = choice.address.isEmpty ? label(choice.title, email(choice.accountID)) : choice.address
            guard matches(title) else { return nil }
            return (OverlayRow(title: title, checked: isCurrent(choice)), { self.setSender(choice.accountID, address: choice.address) })
        }
    }

    func accountEntries(_ matches: (String) -> Bool) -> [(OverlayRow, () -> Void)] {
        let all: [(OverlayRow, () -> Void)] = matches(text.all)
            ? [(OverlayRow(title: text.all, checked: scope == nil), { self.select(account: nil) })] : []
        return all + byUse(accounts, current: { $0.id == self.scope }, account: \.id).compactMap { account in
            let title = label(displayName(account), account.email)
            guard matches(title) else { return nil }
            return (OverlayRow(title: title, checked: account.id == scope), { self.select(account: account.id) })
        }
    }
}
