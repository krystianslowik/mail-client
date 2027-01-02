import Foundation
import GRDB

/// Gmail's API has no snooze: the thread leaves the inbox and this Mac brings it back.
extension MailStore {
    public func snooze(_ keys: [ThreadKey], until: Date) throws -> [LabelChange] {
        let batch = UUID().uuidString
        return try write { db in
            try keys.flatMap { key -> [LabelChange] in
                let messages = try Self.threadMessages(db, key)
                guard !messages.isEmpty else { return [] }
                // A new time is a new job: the old one is cancelled by the delete.
                try db.execute(sql: "DELETE FROM snooze WHERE account_id = ? AND thread_id = ?",
                               arguments: [key.accountID, key.threadID])
                try db.execute(sql: "INSERT INTO snooze (account_id, thread_id, wake_at) VALUES (?, ?, ?)",
                               arguments: [key.accountID, key.threadID, until.timeIntervalSince1970])
                return try Self.change(db, key.accountID, messages, add: [], remove: ["INBOX"], source: .user, batch: batch)
            }
        }
    }

    /// Forgets the time, leaving the thread where it is.
    public func unsnooze(_ keys: [ThreadKey]) throws {
        try write { db in
            for key in keys {
                try db.execute(sql: "DELETE FROM snooze WHERE account_id = ? AND thread_id = ?",
                               arguments: [key.accountID, key.threadID])
            }
        }
    }

    public func snoozes(accountID: String? = nil) throws -> [ThreadKey: Date] {
        try db.read { db in
            var result: [ThreadKey: Date] = [:]
            for row in try Row.fetchAll(db, sql: """
                SELECT account_id, thread_id, wake_at FROM snooze s WHERE (?1 IS NULL OR account_id = ?1)
                  AND NOT EXISTS (SELECT 1 FROM thread_label l WHERE l.account_id = s.account_id
                    AND l.thread_id = s.thread_id AND l.label_id = 'INBOX')
                """, arguments: [accountID]) {
                result[ThreadKey(row["account_id"], row["thread_id"])] = Date(timeIntervalSince1970: row["wake_at"])
            }
            return result
        }
    }

    /// Brings back, unread, what is due. A thread that returned by itself (a reply arrived) or has
    /// nothing left outside the bin is only forgotten.
    @discardableResult
    public func wakeSnoozed(_ accountID: String, now: Date) throws -> Bool {
        try write { db in
            var changed = false
            for row in try Row.fetchAll(db, sql: "SELECT thread_id, wake_at FROM snooze WHERE account_id = ?",
                                        arguments: [accountID]) {
                let thread: String = row["thread_id"], due: Double = row["wake_at"]
                let live = try Self.liveMessages(db, ThreadKey(accountID, thread))
                let back = live.contains { $0.labels.contains("INBOX") }
                if !back && !live.isEmpty && due > now.timeIntervalSince1970 { continue }
                if !back {
                    let batch = UUID().uuidString
                    var changes = try Self.change(db, accountID, Self.received(live), add: ["INBOX"], remove: [],
                                                  source: nil, batch: batch)
                    // The last one received: one's own answer is not news.
                    if let last = live.last(where: { !$0.labels.contains("SENT") }) ?? live.last {
                        changes += try Self.change(db, accountID, [last.id], add: ["UNREAD"], remove: [],
                                                   source: nil, batch: batch)
                    }
                    changed = changed || !changes.isEmpty
                }
                try db.execute(sql: "DELETE FROM snooze WHERE account_id = ? AND thread_id = ?",
                               arguments: [accountID, thread])
            }
            return changed
        }
    }

    /// What may go to the inbox: not the owner's own messages, which some servers would take out of
    /// Sent for it, unless there is nothing else.
    static func received(_ messages: [(id: String, labels: Set<String>)]) -> [String] {
        let others = messages.filter { !$0.labels.contains("SENT") }.map(\.id)
        return others.isEmpty ? messages.suffix(1).map(\.id) : others
    }

    /// Messages that are neither thrown away nor being written, oldest first.
    private static func liveMessages(_ db: Database, _ key: ThreadKey) throws -> [(id: String, labels: Set<String>)] {
        try threadMessages(db, key).compactMap { id in
            let labels = try String.fetchSet(db, sql: """
                SELECT label_id FROM effective_label WHERE account_id = ? AND message_id = ?
                """, arguments: [key.accountID, id])
            return labels.isDisjoint(with: ["TRASH", "SPAM", "DRAFT"]) ? (id, labels) : nil
        }
    }

    private static func threadMessages(_ db: Database, _ key: ThreadKey) throws -> [String] {
        try String.fetchAll(db, sql: "SELECT id FROM message WHERE account_id = ? AND thread_id = ? ORDER BY date",
                            arguments: [key.accountID, key.threadID])
    }
}
