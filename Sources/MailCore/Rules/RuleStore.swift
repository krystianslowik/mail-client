import Foundation
import GRDB

/// The label Gmail keeps the inbox in, and the only system label the change log follows.
private let inbox = "INBOX"

private struct ChangeBody: Codable {
    var ruleName: String?
    var added: [String]
    var removed: [String]
    var because: [Condition]
}

extension MailStore {
    private func list<T: Decodable>(_ table: String, _ db: Database) throws -> [T] {
        try String.fetchAll(db, sql: "SELECT body FROM \(table) ORDER BY position, id")
            .map { try JSONDecoder().decode(T.self, from: Data($0.utf8)) }
    }

    private static func save(_ db: Database, _ table: String, id: String, body: some Encodable) throws {
        let json = String(decoding: try JSONEncoder().encode(body), as: UTF8.self)
        try db.execute(sql: """
            INSERT INTO \(table) (id, position, body)
            VALUES (?1, (SELECT COALESCE(MAX(position), 0) + 1 FROM \(table)), ?2)
            ON CONFLICT(id) DO UPDATE SET body = excluded.body
            """, arguments: [id, json])
    }

    private static func shift(_ db: Database, _ table: String, id: String, by delta: Int) throws {
        var ids = try String.fetchAll(db, sql: "SELECT id FROM \(table) ORDER BY position, id")
        guard let index = ids.firstIndex(of: id), ids.indices.contains(index + delta) else { return }
        ids.swapAt(index, index + delta)
        for (position, id) in ids.enumerated() {
            try db.execute(sql: "UPDATE \(table) SET position = ? WHERE id = ?", arguments: [position, id])
        }
    }

    public func rules() throws -> [Rule] { try db.read { db in try list("rule", db) } }

    public func save(_ rule: Rule) throws {
        try write { db in try Self.save(db, "rule", id: rule.id, body: rule) }
    }

    public func deleteRule(_ id: String) throws {
        try write { db in try db.execute(sql: "DELETE FROM rule WHERE id = ?", arguments: [id]) }
    }

    public func moveRule(_ id: String, by delta: Int) throws {
        try write { db in try Self.shift(db, "rule", id: id, by: delta) }
    }

    // MARK: Splits

    public func splits() throws -> [Split] { try db.read { db in try list("split", db) } }

    /// Every inbox thread is sorted again in the same transaction.
    private static func resplit(_ db: Database) throws {
        try db.execute(sql: """
            INSERT INTO thread_dirty SELECT account_id, thread_id FROM thread_label l WHERE label_id = 'INBOX'
              AND NOT EXISTS (SELECT 1 FROM thread_dirty d WHERE d.account_id = l.account_id AND d.thread_id = l.thread_id)
            """)
    }

    public func save(_ split: Split) throws {
        try write { db in
            try Self.save(db, "split", id: split.id, body: split)
            try Self.resplit(db)
        }
    }

    public func deleteSplit(_ id: String) throws {
        try write { db in
            try db.execute(sql: "DELETE FROM split WHERE id = ?", arguments: [id])
            try Self.resplit(db)
        }
    }

    public func moveSplit(_ id: String, by delta: Int) throws {
        try write { db in
            try Self.shift(db, "split", id: id, by: delta)
            try Self.resplit(db)
        }
    }

    /// Inbox threads of one split, newest first. `Split.rest` is what no split takes.
    public func threads(split: String, accountID: String? = nil, limit: Int = 50) throws -> [ThreadSummary] {
        try db.read { db in
            let keys = try Row.fetchAll(db, sql: """
                SELECT t.account_id, t.thread_id FROM thread_label l
                  CROSS JOIN thread t ON t.account_id = l.account_id AND t.thread_id = l.thread_id
                WHERE l.label_id = 'INBOX' AND (?1 IS NULL OR l.account_id = ?1) AND t.split = ?2
                ORDER BY l.latest DESC LIMIT ?3
                """, arguments: [accountID, split, limit]).map { ThreadKey($0["account_id"], $0["thread_id"]) }
            return try Self.summaries(db, keys)
        }
    }

    /// Unread inbox threads per split id.
    public func unreadCountsBySplit(accountID: String? = nil) throws -> [String: Int] {
        try db.read { db in
            var counts: [String: Int] = [:]
            for row in try Row.fetchAll(db, sql: """
                SELECT t.split, COUNT(*) FROM thread_label l
                  CROSS JOIN thread t ON t.account_id = l.account_id AND t.thread_id = l.thread_id
                WHERE l.label_id = 'INBOX' AND (?1 IS NULL OR l.account_id = ?1) AND EXISTS (SELECT 1 FROM thread_label u
                  WHERE u.account_id = l.account_id AND u.thread_id = l.thread_id AND u.label_id = 'UNREAD')
                GROUP BY t.split
                """, arguments: [accountID]) { counts[row[0]] = row[1] }
            return counts
        }
    }

    // MARK: Facts

    /// The thread as conditions see it. nil when it has no message outside spam and trash.
    public func facts(_ key: ThreadKey, deciding: String? = nil) throws -> Facts? {
        try db.read { db in try Self.facts(db, key, deciding: deciding) }
    }

    static func facts(_ db: Database, _ key: ThreadKey, deciding: String?) throws -> Facts? {
        let ids = try String.fetchAll(db, sql: """
            SELECT id FROM message m WHERE account_id = ? AND thread_id = ? AND NOT EXISTS (SELECT 1 FROM effective_label z
              WHERE z.account_id = m.account_id AND z.message_id = m.id AND z.label_id IN ('SPAM', 'TRASH', 'DRAFT'))
            ORDER BY date, id
            """, arguments: [key.accountID, key.threadID])
        guard let last = ids.last,
              let message = try message(db, key.accountID, deciding.flatMap { ids.contains($0) ? $0 : nil } ?? last),
              let own = try String.fetchOne(db, sql: "SELECT email FROM account WHERE id = ?", arguments: [key.accountID])
        else { return nil }
        let everyone = try Row.fetchAll(db, sql: """
            SELECT DISTINCT p.email FROM message m CROSS JOIN participant p
              ON p.account_id = m.account_id AND p.message_id = m.id
            WHERE m.account_id = ? AND m.thread_id = ?
            """, arguments: [key.accountID, key.threadID]).map { Address(email: $0["email"]) }
        let labels = try String.fetchAll(db, sql: """
            SELECT DISTINCT l.name FROM message m
              CROSS JOIN effective_label e ON e.account_id = m.account_id AND e.message_id = m.id
              CROSS JOIN label l ON l.account_id = e.account_id AND l.id = e.label_id
            WHERE m.account_id = ? AND m.thread_id = ? AND l.is_system = 0
            """, arguments: [key.accountID, key.threadID])
        return Facts(message: message, everyone: everyone, labels: labels, own: own)
    }

    // MARK: Change log

    /// Names the changes of each thread and writes one line per thread.
    static func record(_ db: Database, _ changes: [LabelChange], source: ChangeSource, rule: Rule? = nil,
                       batch: String = UUID().uuidString, date: Date = Date()) throws {
        var threads: [ThreadKey: (added: Set<String>, removed: Set<String>)] = [:]
        for change in changes {
            guard let thread = try String.fetchOne(db, sql: "SELECT thread_id FROM message WHERE account_id = ? AND id = ?",
                                                   arguments: [change.accountID, change.messageID]) else { continue }
            let key = ThreadKey(change.accountID, thread)
            threads[key, default: ([], [])].added.formUnion(change.added)
            threads[key, default: ([], [])].removed.formUnion(change.removed)
        }
        for (key, change) in threads {
            func names(_ ids: Set<String>) throws -> [String] {
                try ids.compactMap { id in
                    if id == inbox { return inbox }
                    return try String.fetchOne(db, sql: """
                        SELECT name FROM label WHERE account_id = ? AND id = ? AND is_system = 0
                        """, arguments: [key.accountID, id])
                }.sorted()
            }
            let added = try names(change.added), removed = try names(change.removed)
            // Read and unread marks are not worth a line.
            guard !added.isEmpty || !removed.isEmpty else { continue }
            try note(db, key, source: source, rule: rule, added: added, removed: removed, batch: batch, date: date)
        }
    }

    public func log(_ changes: [LabelChange], source: ChangeSource) throws {
        guard !changes.isEmpty else { return }
        try write { db in try Self.record(db, changes, source: source) }
    }

    static func note(_ db: Database, _ key: ThreadKey, source: ChangeSource, rule: Rule?, added: [String],
                     removed: [String], batch: String, date: Date) throws {
        let body = ChangeBody(ruleName: rule?.name, added: added, removed: removed, because: rule?.conditions ?? [])
        try db.execute(sql: """
            INSERT INTO change_log (account_id, thread_id, date, source, rule_id, batch, body) VALUES (?, ?, ?, ?, ?, ?, ?)
            """, arguments: [key.accountID, key.threadID, date.timeIntervalSince1970, source.rawValue, rule?.id, batch,
                             String(decoding: try JSONEncoder().encode(body), as: UTF8.self)])
    }

    /// Oldest first.
    public func history(_ key: ThreadKey) throws -> [ChangeEntry] {
        try db.read { db in try Self.history(db, key) }
    }

    static func history(_ db: Database, _ key: ThreadKey) throws -> [ChangeEntry] {
        try Row.fetchAll(db, sql: "SELECT * FROM change_log WHERE account_id = ? AND thread_id = ? ORDER BY id",
                         arguments: [key.accountID, key.threadID]).map { row in
            let body = try JSONDecoder().decode(ChangeBody.self, from: Data((row["body"] as String).utf8))
            return ChangeEntry(date: Date(timeIntervalSince1970: row["date"]), accountID: key.accountID,
                               threadID: key.threadID, source: ChangeSource(rawValue: row["source"]) ?? .gmail,
                               ruleID: row["rule_id"], ruleName: body.ruleName, added: body.added,
                               removed: body.removed, because: body.because, batch: row["batch"])
        }
    }

    // MARK: Queue

    /// Messages that arrived and have not been through the rules.
    public func unruled(_ accountID: String) throws -> [String] {
        try db.read { db in
            try String.fetchAll(db, sql: """
                SELECT q.message_id FROM rule_queue q CROSS JOIN message m
                  ON m.account_id = q.account_id AND m.id = q.message_id
                WHERE q.account_id = ? AND q.done = 0 ORDER BY m.date
                """, arguments: [accountID])
        }
    }
}
