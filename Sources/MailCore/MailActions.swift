import Foundation

/// Thread-level actions. Everything goes through the local queue and returns what to undo.
public struct MailActions: Sendable {
    let store: MailStore
    public init(store: MailStore) { self.store = store }

    private func apply(_ threads: [ThreadKey], add: Set<String> = [], remove: Set<String> = []) throws -> [LabelChange] {
        let batch = UUID().uuidString
        return try threads.flatMap {
            try store.apply($0.accountID, messageIDs: store.messageIDs($0), add: add, remove: remove,
                            source: .user, batch: batch)
        }
    }

    public func archive(_ threads: [ThreadKey]) throws -> [LabelChange] {
        try apply(threads, remove: ["INBOX"])
    }

    public func markRead(_ threads: [ThreadKey]) throws -> [LabelChange] {
        try apply(threads, remove: ["UNREAD"])
    }

    /// Unread is a mark on the newest message, as Gmail does it.
    public func markUnread(_ threads: [ThreadKey]) throws -> [LabelChange] {
        let batch = UUID().uuidString
        return try threads.flatMap {
            try store.apply($0.accountID, messageIDs: Array(store.messageIDs($0).suffix(1)), add: ["UNREAD"],
                            source: .user, batch: batch)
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
