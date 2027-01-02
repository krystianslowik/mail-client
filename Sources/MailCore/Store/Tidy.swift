import Foundation
import GRDB

/// One sender's share of the inbox.
public struct InboxSender: Sendable, Equatable {
    public var accountID: String
    public var address: Address
    public var threads: Int
    public var latest: Date
}

/// Keeping the inbox small by itself. Kept with the settings.
public struct TidySettings: Codable, Sendable, Equatable {
    /// Mail from machines leaves the inbox after this many days; nil leaves it there.
    public var days: Int?
    public init() {}
}

extension MailStore {
    /// What cleaning up never touches: a star, a draft, a wait, and the `open` loose ends.
    private static let keepSQL = """
        NOT EXISTS (SELECT 1 FROM thread_label k WHERE k.account_id = t.account_id AND k.thread_id = t.thread_id
          AND k.label_id IN ('STARRED', 'DRAFT'))
        AND NOT EXISTS (SELECT 1 FROM follow_up f WHERE f.account_id = t.account_id AND f.thread_id = t.thread_id)
        """

    /// Accounts with somewhere to put what leaves the inbox.
    private func archiving() throws -> Set<String> {
        Set(try accounts().filter { $0.capabilities.contains(.archive) }.map(\.id))
    }

    /// Inbox threads whose newest mail is older than `date`, or all from one sender, oldest first.
    public func tidyKeys(before date: Date? = nil, from sender: String? = nil, accountID: String? = nil, keeping open: [LooseEnd],
                         machines: Bool = false, limit: Int = .max) throws -> [ThreadKey] {
        let kept = Set(open.map(\.key)), able = try archiving()
        return try db.read { db in
            let rows = try Row.fetchCursor(db, sql: """
                SELECT t.account_id, t.thread_id, p.email, m.list_unsubscribe, m.auto_submitted, m.precedence
                FROM thread_label l CROSS JOIN thread t ON t.account_id = l.account_id AND t.thread_id = l.thread_id
                  CROSS JOIN message m ON m.account_id = t.account_id AND m.id = t.latest_id
                  LEFT JOIN participant p ON p.account_id = m.account_id AND p.message_id = m.id AND p.role = 'from' AND p.position = 0
                WHERE l.label_id = 'INBOX' AND l.account_id IN (SELECT id FROM account WHERE ?1 IS NULL OR id = ?1)
                  AND (?2 IS NULL OR l.latest < ?2) AND (?3 IS NULL OR p.email = ?3) AND \(Self.keepSQL)
                ORDER BY l.latest
                """, arguments: [accountID, date?.timeIntervalSince1970, sender?.lowercased()])
            var found: [ThreadKey] = []
            while found.count < limit, let row = try rows.next() {
                let key = ThreadKey(row["account_id"], row["thread_id"])
                if kept.contains(key) || !able.contains(key.accountID) { continue }
                if machines, !Bundling.isMachine(from: row["email"] ?? "", listUnsubscribe: row["list_unsubscribe"],
                                                 autoSubmitted: row["auto_submitted"], precedence: row["precedence"]) { continue }
                found.append(key)
            }
            return found
        }
    }

    public func inboxSize(accountID: String? = nil) throws -> Int {
        try db.read { db in
            try Int.fetchOne(db, sql: """
                SELECT COUNT(*) FROM thread_label WHERE label_id = 'INBOX'
                  AND account_id IN (SELECT id FROM account WHERE ?1 IS NULL OR id = ?1)
                """, arguments: [accountID]) ?? 0
        }
    }

    /// Who fills the inbox, the most first.
    public func inboxSenders(accountID: String? = nil, limit: Int = 40) throws -> [InboxSender] {
        let able = try archiving()
        return try db.read { db in
            try Row.fetchAll(db, sql: """
                SELECT t.account_id, p.email, MAX(p.name) AS name, COUNT(*) AS threads, MAX(t.latest) AS latest
                FROM thread_label l CROSS JOIN thread t ON t.account_id = l.account_id AND t.thread_id = l.thread_id
                  CROSS JOIN participant p ON p.account_id = t.account_id AND p.message_id = t.latest_id AND p.role = 'from' AND p.position = 0
                WHERE l.label_id = 'INBOX' AND l.account_id IN (SELECT id FROM account WHERE ?1 IS NULL OR id = ?1)
                  AND NOT EXISTS (SELECT 1 FROM own_address o WHERE o.email = p.email)
                  AND NOT EXISTS (SELECT 1 FROM account o WHERE lower(o.email) = p.email)
                GROUP BY t.account_id, p.email HAVING COUNT(*) > 1 ORDER BY COUNT(*) DESC, latest DESC LIMIT ?2
                """, arguments: [accountID, limit]).filter { able.contains($0["account_id"]) }.map {
                InboxSender(accountID: $0["account_id"], address: Address(name: $0["name"], email: $0["email"]),
                            threads: $0["threads"], latest: Date(timeIntervalSince1970: $0["latest"]))
            }
        }
    }

    /// Takes a handful of threads out of the inbox in one write. A long list goes in parts, so that
    /// the window never waits for the whole of it.
    public func tidy(_ keys: [ThreadKey], batch: String) throws -> [LabelChange] {
        try write { db in
            try keys.flatMap { key -> [LabelChange] in
                let ids = try String.fetchAll(db.cachedStatement(sql: "SELECT id FROM message WHERE account_id = ? AND thread_id = ?"),
                                              arguments: [key.accountID, key.threadID])
                return try Self.change(db, key.accountID, ids, add: [], remove: ["INBOX"], source: .tidy, batch: batch)
            }
        }
    }

    public func untidy(_ changes: [LabelChange]) throws {
        try write { db in
            for c in changes { try Self.queue(db, c.accountID, c.messageID, add: c.removed, remove: c.added) }
        }
    }

    public func tidySettings() throws -> TidySettings {
        try db.read { db in
            guard let body = try String.fetchOne(db, sql: "SELECT value FROM setting WHERE key = 'tidy'") else { return TidySettings() }
            return (try? JSONDecoder().decode(TidySettings.self, from: Data(body.utf8))) ?? TidySettings()
        }
    }

    public func save(_ settings: TidySettings) throws {
        let body = String(decoding: try JSONEncoder().encode(settings), as: UTF8.self)
        try write { db in
            try db.execute(sql: "INSERT OR REPLACE INTO setting (key, value) VALUES ('tidy', ?)", arguments: [body])
        }
    }

    /// The daily tidying, a part at each sync. True when something left the inbox.
    func tidyByAge(_ accountID: String, now: Date) throws -> Bool {
        guard let days = try tidySettings().days else { return false }
        let keys = try tidyKeys(before: now.addingTimeInterval(-Double(days) * 86_400), accountID: accountID,
                                keeping: looseEnds(accountID: accountID, now: now), machines: true, limit: 200)
        var changed = false
        let batch = UUID().uuidString
        for start in stride(from: 0, to: keys.count, by: 50) {
            if try !tidy(Array(keys[start..<min(start + 50, keys.count)]), batch: batch).isEmpty { changed = true }
        }
        return changed
    }

    /// The labels the server has after a change it took without saying so.
    func expected(_ accountID: String, _ change: PendingChange) throws -> Set<String> {
        try db.read { db in
            try String.fetchSet(db.cachedStatement(sql: "SELECT label_id FROM message_label WHERE account_id = ? AND message_id = ?"),
                                arguments: [accountID, change.messageID]).union(change.add).subtracting(change.remove)
        }
    }

    /// Of these changes the server reports, those that are news here. The rest is the echo of our own.
    func news(_ accountID: String, _ effects: [String: [String: Bool]]) throws -> Set<String> {
        try db.read { db in
            let held = try db.cachedStatement(sql: "SELECT label_id FROM message_label WHERE account_id = ? AND message_id = ?")
            return Set(try effects.filter { id, labels in
                let now = try String.fetchSet(held, arguments: [accountID, id])
                return labels.contains { now.contains($0.key) != $0.value }
            }.keys)
        }
    }
}
