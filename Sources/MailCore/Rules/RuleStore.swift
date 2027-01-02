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
        try write { db in
            try db.execute(sql: "DELETE FROM rule WHERE id = ?", arguments: [id])
            try db.execute(sql: "DELETE FROM ai_review WHERE rule_id = ?", arguments: [id])
        }
    }

    public func moveRule(_ id: String, by delta: Int) throws {
        try write { db in try Self.shift(db, "rule", id: id, by: delta) }
    }

    // MARK: Splits

    public func splits() throws -> [Split] { try db.read { db in try list("split", db) } }

    /// Changes the splits and notes in the same transaction that the inbox has to be sorted again.
    private func changeSplits(_ change: (Database) throws -> Void) throws {
        try write { db in
            try change(db)
            try db.execute(sql: "INSERT INTO resort DEFAULT VALUES")
        }
        try resortIfNeeded()
    }

    /// Finishes a sort that was not finished, for one because the app quit. Not for the main thread.
    public func resortIfNeeded() throws {
        // A change made while this runs leaves a later mark, which stays.
        guard let mark = try db.read({ db in try Int.fetchOne(db, sql: "SELECT MAX(id) FROM resort") }) else { return }
        try resplit()
        try write { db in try db.execute(sql: "DELETE FROM resort WHERE id <= ?", arguments: [mark]) }
    }

    /// Sorts the inbox again, a few threads per transaction so actions are not held up.
    private func resplit() throws {
        let keys = try db.read { db in
            try Row.fetchAll(db, sql: """
                SELECT account_id, thread_id FROM thread_label WHERE label_id = 'INBOX' ORDER BY latest DESC
                """).map { ThreadKey($0["account_id"], $0["thread_id"]) }
        }
        for start in stride(from: 0, to: keys.count, by: 200) {
            try write { db in
                let splits = try ThreadIndex.splits(db)
                for key in keys[start..<min(start + 200, keys.count)] {
                    try ThreadIndex.sort(db, key, into: splits)
                }
            }
        }
    }

    public func save(_ split: Split) throws {
        try changeSplits { db in try Self.save(db, "split", id: split.id, body: split) }
    }

    public func deleteSplit(_ id: String) throws {
        try changeSplits { db in try db.execute(sql: "DELETE FROM split WHERE id = ?", arguments: [id]) }
    }

    public func moveSplit(_ id: String, by delta: Int) throws {
        try changeSplits { db in try Self.shift(db, "split", id: id, by: delta) }
    }

    /// Inbox threads of one split, newest first. `Split.rest` is what no split takes.
    public func threads(split: String, accountID: String? = nil, limit: Int = 50) throws -> [ThreadSummary] {
        try db.read { db in
            var found: [(key: ThreadKey, latest: Double)] = []
            // One index walk per account, each reading at most `limit` entries.
            for account in try Self.accountIDs(db, accountID) {
                for row in try Row.fetchAll(db, sql: """
                    SELECT thread_id, latest FROM thread WHERE account_id = ? AND split = ? AND split IS NOT NULL
                    ORDER BY latest DESC LIMIT ?
                    """, arguments: [account, split, limit]) {
                    found.append((ThreadKey(account, row["thread_id"]), row["latest"]))
                }
            }
            let fired = try Self.firedKeys(db, accountID: accountID, split: split)
            let rest = found.sorted { $0.latest > $1.latest }.map(\.key).filter { !fired.contains($0) }
            return try Self.summaries(db, Array((fired + rest).prefix(limit)))
        }
    }

    /// The split an inbox thread sorted into; nil outside the inbox.
    public func split(of key: ThreadKey) throws -> String? {
        try db.read { db in
            try String.fetchOne(db, sql: "SELECT split FROM thread WHERE account_id = ? AND thread_id = ?",
                                arguments: [key.accountID, key.threadID])
        }
    }

    /// Unread inbox threads per split id.
    public func unreadCountsBySplit(accountID: String? = nil) throws -> [String: Int] {
        try db.read { db in
            var counts: [String: Int] = [:]
            // Driven by the unread threads, which are few.
            for row in try Row.fetchAll(db, sql: """
                SELECT t.split, COUNT(*) FROM thread_label u
                  CROSS JOIN thread t ON t.account_id = u.account_id AND t.thread_id = u.thread_id
                WHERE u.label_id = 'UNREAD' AND u.account_id IN (SELECT id FROM account WHERE ?1 IS NULL OR id = ?1) AND t.split IS NOT NULL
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

    /// `needs` leaves out what no condition will look at.
    static func facts(_ db: Database, _ key: ThreadKey, deciding: String?, needs: [Condition]? = nil) throws -> Facts? {
        let fields = needs.map { Set($0.compactMap(\.field)) }
        let bodies = needs?.contains(where: \.readsBody) ?? true
        // Spelled out instead of joining effective_label, as in the thread index.
        let ids = try String.fetchAll(db.cachedStatement(sql: """
            SELECT id FROM message m WHERE account_id = ? AND thread_id = ?
              AND NOT EXISTS (SELECT 1 FROM message_label l WHERE l.account_id = m.account_id AND l.message_id = m.id
                AND l.label_id IN ('SPAM', 'TRASH', 'DRAFT') AND NOT EXISTS (SELECT 1 FROM pending_label p
                  WHERE p.account_id = l.account_id AND p.message_id = l.message_id AND p.label_id = l.label_id))
              AND NOT EXISTS (SELECT 1 FROM pending_label p WHERE p.account_id = m.account_id AND p.message_id = m.id
                AND p.present = 1 AND p.label_id IN ('SPAM', 'TRASH', 'DRAFT'))
            ORDER BY date, id
            """), arguments: [key.accountID, key.threadID])
        guard let last = ids.last,
              let message = try message(db, key.accountID, deciding.flatMap { ids.contains($0) ? $0 : nil } ?? last,
                                        bodies: bodies),
              let own = try String.fetchOne(db.cachedStatement(sql: "SELECT email FROM account WHERE id = ?"), arguments: [key.accountID])
        else { return nil }
        let everyone = fields?.contains(.internalOnly) == false ? [] : try Row.fetchAll(db.cachedStatement(sql: """
            SELECT DISTINCT p.email FROM message m CROSS JOIN participant p
              ON p.account_id = m.account_id AND p.message_id = m.id
            WHERE m.account_id = ? AND m.thread_id = ?
            """), arguments: [key.accountID, key.threadID]).map { Address(email: $0["email"]) }
        // Through the thread index: joining effective_label here would scan the account's labels per thread.
        let labels = fields?.contains(.label) == false ? [] : try String.fetchAll(db.cachedStatement(sql: """
            SELECT l.name FROM thread_label t CROSS JOIN label l ON l.account_id = t.account_id AND l.id = t.label_id
            WHERE t.account_id = ? AND t.thread_id = ? AND l.is_system = 0
            """), arguments: [key.accountID, key.threadID])
        var facts = Facts(message: message, everyone: everyone, labels: labels, own: own)
        // Earlier migrations sort threads too, before the table is there.
        if try db.tableExists("own_address") { facts.aliases = try String.fetchSet(db.cachedStatement(sql: "SELECT email FROM own_address WHERE account_id = ?"),
                                            arguments: [key.accountID]) }
        if needs?.contains(where: { $0.field == .ai }) ?? true {
            facts.answers = try answers(db, key.accountID, message.id)
        }
        return facts
    }

    // MARK: Change log

    /// Names the changes of each thread and writes one line per thread.
    static func record(_ db: Database, _ changes: [LabelChange], source: ChangeSource, rule: Rule? = nil,
                       batch: String = UUID().uuidString, date: Date = Date()) throws {
        var threads: [ThreadKey: (added: Set<String>, removed: Set<String>)] = [:]
        for change in changes {
            guard let thread = try String.fetchOne(
                db.cachedStatement(sql: "SELECT thread_id FROM message WHERE account_id = ? AND id = ?"),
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
