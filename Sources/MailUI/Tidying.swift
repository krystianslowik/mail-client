import Foundation
import MailCore

/// What the page "Clean up" shows. Counted when it opens and after each run, not at every refresh.
public struct TidyPage: Equatable, Sendable {
    public var inbox = 0
    /// Threads that would go, by age in days.
    public var older: [Int: Int] = [:]
    public var senders: [InboxSender] = []
    public var settings = TidySettings()
}

extension MailModel {
    public nonisolated static let tidyAges = [7, 30, 90]
    /// Days after which machine mail leaves by itself; nil is off.
    public nonisolated static let tidyAfter: [Int?] = [nil, 3, 7, 30]

    private func before(_ days: Int) -> Date { now().addingTimeInterval(-Double(days) * 86_400) }

    func loadTidy() {
        attempt {
            let open = try store.looseEnds(accountID: scope, now: now())
            var page = TidyPage()
            page.inbox = try store.inboxSize(accountID: scope)
            page.older = try store.tidyCounts(Self.tidyAges, now: now(), accountID: scope, keeping: open)
            page.senders = try store.inboxSenders(accountID: scope)
            page.settings = try store.tidySettings()
            tidyPage = page
        }
    }

    public func setTidyAge(_ days: Int) {
        tidyAge = days
        onChange()
    }

    public func setTidyAfter(_ days: Int?) {
        attempt {
            var settings = try store.tidySettings()
            settings.days = days
            try store.save(settings)
        }
        loadTidy()
        if days != nil { onEffect(.sync) }
        onChange()
    }

    /// Everything older than the chosen age.
    public func tidyOld() {
        attempt { tidy(try store.tidyKeys(before: before(tidyAge), accountID: scope, keeping: store.looseEnds(accountID: scope, now: now()))) }
    }

    public func tidy(_ sender: InboxSender) {
        attempt {
            tidy(try store.tidyKeys(from: sender.address.email, accountID: sender.accountID,
                                    keeping: store.looseEnds(accountID: sender.accountID, now: now())))
        }
    }

    /// A rule for what comes next, with this sender filled in.
    public func alwaysArchive(_ sender: InboxSender) {
        attempt {
            let name = sender.address.shown
            try store.save(Rule(name: name, accountIDs: accounts.count > 1 ? [sender.accountID] : [],
                                conditions: [Condition(.fromAddress, sender.address.email)], actions: [RuleAction(.archive)]))
        }
        tidy(sender)
        reload()
    }

    public func hasArchiveRule(_ sender: InboxSender) -> Bool {
        rules.contains { rule in
            rule.enabled && rule.applies(to: sender.accountID) && rule.actions.contains { $0.type == .archive }
                && rule.conditions.contains { $0.field == .fromAddress && $0.value.lowercased() == sender.address.email }
        }
    }

    private func tidy(_ keys: [ThreadKey]) {
        guard tidying == nil else { return }
        guard !keys.isEmpty else {
            toast = Toast(text: text.nothingToTidy, canUndo: false)
            return onChange()
        }
        tidying = TidyProgress(done: 0, total: keys.count)
        onChange()
        onEffect(.tidy(keys))
    }

    public func tidyProgress(_ done: Int) {
        tidying?.done = done
        onChange()
    }

    /// The run is over, or stopped by an error with a part done.
    public func tidied(_ changes: [LabelChange], threads: Int) {
        tidying = nil
        keepingSend {
            lastTidy = changes
            toast = Toast(text: text.archived(threads), canUndo: !changes.isEmpty, seconds: 20)
        }
        loadTidy()
        reload()
    }

    /// Work that ends in the background must not take away the seconds in which a send can be undone.
    func keepingSend(_ work: () -> Void) {
        let sending = pendingSend, shown = toast
        remember([])
        work()
        guard sending != nil else { return }
        pendingSend = sending
        toast = shown
    }

    public func untidied() {
        tidying = nil
        loadTidy()
        reload()
    }
}

public struct TidyProgress: Equatable, Sendable {
    public var done: Int
    public var total: Int
}
