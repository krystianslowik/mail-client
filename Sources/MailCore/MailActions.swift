import Foundation

/// Thread-level actions. Everything goes through the local queue and returns what to undo.
public struct MailActions: Sendable {
    let store: MailStore
    public init(store: MailStore) { self.store = store }

    private func apply(_ threads: [ThreadKey], add: Set<String> = [], remove: Set<String> = []) throws -> [LabelChange] {
        let batch = UUID().uuidString
        // Not one write for each: a whole label can be marked read at once.
        return try stride(from: 0, to: threads.count, by: 200).flatMap { start in
            try store.write { db in
                try threads[start..<min(start + 200, threads.count)].flatMap { key in
                    let ids = try String.fetchAll(db.cachedStatement(sql: "SELECT id FROM message WHERE account_id = ? AND thread_id = ? ORDER BY date, id"),
                                                  arguments: [key.accountID, key.threadID])
                    return try MailStore.change(db, key.accountID, ids, add: add, remove: remove, source: .user, batch: batch)
                }
            }
        }
    }

    public func archive(_ threads: [ThreadKey]) throws -> [LabelChange] {
        try apply(threads, remove: ["INBOX"])
    }

    public func markRead(_ threads: [ThreadKey]) throws -> [LabelChange] {
        try apply(threads, remove: ["UNREAD"])
    }

    /// What a message gets, chosen by the labels it has now. One write for all the threads.
    private typealias Edit = (id: String, add: Set<String>, remove: Set<String>)

    private func edit(_ threads: [ThreadKey],
                      _ work: ([(id: String, labels: Set<String>)]) -> [Edit]) throws -> [LabelChange] {
        let batch = UUID().uuidString
        return try store.write { db in
            try threads.flatMap { key -> [LabelChange] in
                let messages = try String.fetchAll(db, sql: """
                    SELECT id FROM message WHERE account_id = ? AND thread_id = ? ORDER BY date, id
                    """, arguments: [key.accountID, key.threadID]).map { id in
                    (id: id, labels: try String.fetchSet(db, sql: """
                        SELECT label_id FROM effective_label WHERE account_id = ? AND message_id = ?
                        """, arguments: [key.accountID, id]))
                }
                return try work(messages).flatMap {
                    try MailStore.change(db, key.accountID, [$0.id], add: $0.add, remove: $0.remove,
                                         source: .user, batch: batch)
                }
            }
        }
    }

    private static let binLabels: Set<String> = ["TRASH", "SPAM"]

    /// Unread is a mark on the newest message somebody else wrote. `binned` looks in the trash or spam.
    public func markUnread(_ threads: [ThreadKey], binned: Bool = false) throws -> [LabelChange] {
        try edit(threads) { messages in
            let last = messages.last {
                $0.labels.isDisjoint(with: ["SENT", "DRAFT"]) && $0.labels.isDisjoint(with: Self.binLabels) != binned
            }
            return last.map { [($0.id, ["UNREAD"], [])] } ?? []
        }
    }

    /// A draft stays where it is, so a reply waiting to be sent survives.
    public func trash(_ threads: [ThreadKey]) throws -> [LabelChange] {
        try edit(threads) { messages in
            messages.filter { $0.labels.isDisjoint(with: ["DRAFT", "TRASH"]) }
                .map { ($0.id, ["TRASH"], ["INBOX", "SPAM"]) }
        }
    }

    /// One's own messages are not spam, but they leave the inbox with the rest.
    public func markSpam(_ threads: [ThreadKey]) throws -> [LabelChange] {
        try edit(threads) { messages in
            let live = messages.filter { $0.labels.isDisjoint(with: ["DRAFT", "TRASH", "SPAM"]) }
            guard live.contains(where: { !$0.labels.contains("SENT") }) else { return [] }
            return live.map { ($0.id, $0.labels.contains("SENT") ? [] : ["SPAM"], ["INBOX"]) }
        }
    }

    public func toInbox(_ threads: [ThreadKey]) throws -> [LabelChange] {
        try edit(threads) { messages in
            MailStore.received(messages.filter { $0.labels.isDisjoint(with: Self.binLabels.union(["DRAFT"])) })
                .map { ($0, ["INBOX"], []) }
        }
    }

    /// Out of the trash or out of spam, and back to the inbox what had been received.
    public func restore(_ threads: [ThreadKey], from bin: Mailbox) throws -> [LabelChange] {
        guard let label = bin.binLabel else { return [] }
        return try edit(threads) { messages in
            messages.filter { $0.labels.contains(label) && !$0.labels.contains("DRAFT") }
                .map { ($0.id, $0.labels.contains("SENT") ? [] : ["INBOX"], [label]) }
        }
    }

    /// The star goes on the newest message; taking it off clears the whole thread.
    public func star(_ threads: [ThreadKey], on: Bool) throws -> [LabelChange] {
        try edit(threads) { messages in
            guard on else { return messages.map { ($0.id, [], ["STARRED"]) } }
            let live = messages.filter { $0.labels.isDisjoint(with: Self.binLabels.union(["DRAFT"])) }
            if live.contains(where: { $0.labels.contains("STARRED") }) { return [] }
            return live.last.map { [($0.id, ["STARRED"], [])] } ?? []
        }
    }

    /// A thread lives in one folder: the target replaces any other folder and the inbox.
    public func move(_ threads: [ThreadKey], toFolder name: String) throws -> [LabelChange] {
        let folderNames = try store.folderNames()
        return try threads.flatMap { key -> [LabelChange] in
            let labels = try store.labels(key.accountID)
            guard let target = labels.first(where: { MailLabel.sameName($0.name, name) }) else { return [] }
            let others = Set(labels.filter { folderNames.contains($0.name.lowercased()) && $0.id != target.id }.map(\.id))
            // One write per message, so add and remove cannot be split by a sync.
            return try apply([key], add: [target.id], remove: others.union(["INBOX"]))
        }
    }

    /// Adds the label and takes the thread out of the inbox, in one write so one undo returns both.
    public func file(_ threads: [ThreadKey], underLabel name: String) throws -> [LabelChange] {
        try threads.flatMap { key -> [LabelChange] in
            guard let label = try store.labels(key.accountID).first(where: { MailLabel.sameName($0.name, name) }) else { return [] }
            return try apply([key], add: [label.id], remove: ["INBOX"])
        }
    }

    public func setLabel(_ threads: [ThreadKey], name: String, on: Bool) throws -> [LabelChange] {
        try threads.flatMap { key -> [LabelChange] in
            guard let label = try store.labels(key.accountID).first(where: { MailLabel.sameName($0.name, name) }) else { return [] }
            return try apply([key], add: on ? [label.id] : [], remove: on ? [] : [label.id])
        }
    }

    /// Takes back what one line of the log says was done, by name, so it works after a restart.
    public func revert(_ entry: ChangeEntry) throws -> [LabelChange] {
        let labels = try store.labels(entry.accountID)
        func ids(_ names: [String]) -> Set<String> {
            Set(names.compactMap { name in
                name == "INBOX" ? name : labels.first { MailLabel.sameName($0.name, name) }?.id
            })
        }
        return try apply([ThreadKey(entry.accountID, entry.threadID)], add: ids(entry.removed), remove: ids(entry.added))
    }

    /// Names of the folders a thread is in. More than one is a conflict made elsewhere.
    public func folders(of thread: ThreadSummary) throws -> [String] {
        let folderNames = try store.folderNames()
        return try store.labels(thread.accountID).filter {
            folderNames.contains($0.name.lowercased()) && thread.labelIDs.contains($0.id)
        }.map(\.name)
    }
}
