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
                try db.execute(sql: "INSERT OR REPLACE INTO snooze (account_id, thread_id, wake_at) VALUES (?, ?, ?)",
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

    /// Brings back, unread, what is due. A thread that returned by itself (a reply arrived) or was
    /// thrown away is only forgotten.
    @discardableResult
    public func wakeSnoozed(_ accountID: String, now: Date) throws -> Bool {
        try write { db in
            try db.execute(sql: """
                DELETE FROM snooze WHERE account_id = ? AND EXISTS (SELECT 1 FROM thread_label l
                  WHERE l.account_id = snooze.account_id AND l.thread_id = snooze.thread_id
                    AND l.label_id IN ('INBOX', 'TRASH', 'SPAM'))
                """, arguments: [accountID])
            let due = try String.fetchAll(db, sql: "SELECT thread_id FROM snooze WHERE account_id = ? AND wake_at <= ?",
                                          arguments: [accountID, now.timeIntervalSince1970])
            var changed = false
            for thread in due {
                let messages = try Self.threadMessages(db, ThreadKey(accountID, thread))
                let batch = UUID().uuidString
                var changes = try Self.change(db, accountID, messages, add: ["INBOX"], remove: [], source: nil, batch: batch)
                changes += try Self.change(db, accountID, Array(messages.suffix(1)), add: ["UNREAD"], remove: [],
                                           source: nil, batch: batch)
                changed = changed || !changes.isEmpty
                try db.execute(sql: "DELETE FROM snooze WHERE account_id = ? AND thread_id = ?",
                               arguments: [accountID, thread])
            }
            return changed
        }
    }

    private static func threadMessages(_ db: Database, _ key: ThreadKey) throws -> [String] {
        try String.fetchAll(db, sql: "SELECT id FROM message WHERE account_id = ? AND thread_id = ? ORDER BY date",
                            arguments: [key.accountID, key.threadID])
    }
}
