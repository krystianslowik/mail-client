import Foundation
import GRDB

/// Keeps `thread`, `thread_label` and `label_unread` in step with the messages. Triggers note which threads a
/// write touched; this recomputes exactly those, inside the same transaction.
enum ThreadIndex {
    // Spelled out instead of joining effective_label: through the view SQLite starts from
    // every label row of the account, which made each thread cost a scan of the mailbox.
    static let labelSQL = """
        INSERT OR IGNORE INTO thread_label (account_id, thread_id, label_id, latest)
        SELECT t.account_id, t.thread_id, l.label_id, t.latest
        FROM thread t
          CROSS JOIN message m ON m.account_id = t.account_id AND m.thread_id = t.thread_id
          CROSS JOIN message_label l ON l.account_id = m.account_id AND l.message_id = m.id
        WHERE t.account_id = ?1 AND t.thread_id = ?2 AND NOT EXISTS (SELECT 1 FROM pending_label p
          WHERE p.account_id = l.account_id AND p.message_id = l.message_id AND p.label_id = l.label_id)
        UNION ALL
        SELECT t.account_id, t.thread_id, p.label_id, t.latest
        FROM thread t
          CROSS JOIN message m ON m.account_id = t.account_id AND m.thread_id = t.thread_id
          CROSS JOIN pending_label p ON p.account_id = m.account_id AND p.message_id = m.id
        WHERE t.account_id = ?1 AND t.thread_id = ?2 AND p.present = 1
        """

    static func flush(_ db: Database) throws {
        let dirty = try Row.fetchCursor(db, sql: "SELECT account_id, thread_id FROM thread_dirty")
        var keys: [(String, String)] = []
        while let row = try dirty.next() { keys.append((row[0], row[1])) }
        if keys.isEmpty { return }
        // Deleting a thread row takes its labels with it.
        let remove = try db.cachedStatement(sql: "DELETE FROM thread WHERE account_id = ? AND thread_id = ?")
        // SQLite takes the bare id from the row holding MAX(date).
        let add = try db.cachedStatement(sql: """
            INSERT INTO thread (account_id, thread_id, latest, latest_id, total)
            SELECT m.account_id, m.thread_id, MAX(m.date), m.id, COUNT(*) FROM message m
            WHERE m.account_id = ? AND m.thread_id = ? AND NOT EXISTS (SELECT 1 FROM effective_label z
              WHERE z.account_id = m.account_id AND z.message_id = m.id AND z.label_id IN ('SPAM', 'TRASH'))
            GROUP BY m.account_id, m.thread_id
            """)
        let label = try db.cachedStatement(sql: labelSQL)
        // Adds or takes back what one thread contributes to the unread counts.
        let count = try db.cachedStatement(sql: """
            INSERT INTO label_unread (account_id, label_id, total)
            SELECT account_id, label_id, ?3 FROM thread_label WHERE account_id = ?1 AND thread_id = ?2
              AND EXISTS (SELECT 1 FROM thread_label u WHERE u.account_id = ?1 AND u.thread_id = ?2
                AND u.label_id = 'UNREAD')
            ON CONFLICT(account_id, label_id) DO UPDATE SET total = total + excluded.total
            """)
        let splits = try splits(db)
        for (account, thread) in keys {
            try count.execute(arguments: [account, thread, -1])
            try remove.execute(arguments: [account, thread])
            try add.execute(arguments: [account, thread])
            try label.execute(arguments: [account, thread])
            try count.execute(arguments: [account, thread, 1])
            try sort(db, ThreadKey(account, thread), into: splits)
        }
        try db.execute(sql: "DELETE FROM thread_dirty")
    }

    static func splits(_ db: Database) throws -> [Split] {
        try String.fetchAll(db, sql: "SELECT body FROM split ORDER BY position, id")
            .map { try JSONDecoder().decode(Split.self, from: Data($0.utf8)) }
    }

    /// The first split that takes an inbox thread. The latest message of the thread decides.
    static func sort(_ db: Database, _ key: ThreadKey, into splits: [Split]) throws {
        var taken: String?
        if !splits.isEmpty, try Int.fetchOne(db.cachedStatement(sql: """
            SELECT 1 FROM thread_label WHERE account_id = ? AND thread_id = ? AND label_id = 'INBOX'
            """), arguments: [key.accountID, key.threadID]) != nil {
            let facts = try MailStore.facts(db, key, deciding: nil, needs: splits.flatMap(\.conditions))
            taken = splits.first { facts?.test($0.conditions, any: $0.any) == .yes }?.id ?? Split.rest
        }
        try db.cachedStatement(sql: "UPDATE thread SET split = ? WHERE account_id = ? AND thread_id = ? AND split IS NOT ?")
            .execute(arguments: [taken, key.accountID, key.threadID, taken])
    }
}
