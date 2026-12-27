import Foundation
import GRDB

public final class MailStore: Sendable {
    let db: any DatabaseWriter

    public init(path: String) throws {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        // A second process (CLI next to the app) must wait, not fail.
        configuration.busyMode = .timeout(5)
        db = try DatabasePool(path: path, configuration: configuration)
        try Schema.migrator.migrate(db)
    }

    public init() throws {
        db = try DatabaseQueue()
        try Schema.migrator.migrate(db)
    }

    // MARK: Accounts

    public func addAccount(id: String, email: String) throws {
        try db.write { db in
            let used = try Int.fetchSet(db, sql: "SELECT slot FROM account")
            let slot = (0...used.count).first { !used.contains($0) } ?? 0
            try db.execute(sql: """
                INSERT INTO account (id, email, slot) VALUES (?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET email = excluded.email, needs_login = 0
                """, arguments: [id, email, slot])
            try db.execute(sql: "INSERT OR IGNORE INTO sync_state (account_id) VALUES (?)", arguments: [id])
        }
    }

    public func removeAccount(_ id: String) throws {
        try db.write { db in try db.execute(sql: "DELETE FROM account WHERE id = ?", arguments: [id]) }
    }

    public func accounts() throws -> [Account] {
        try db.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM account ORDER BY slot").map {
                Account(id: $0["id"], email: $0["email"], needsLogin: $0["needs_login"], slot: $0["slot"])
            }
        }
    }

    public func setNeedsLogin(_ accountID: String, _ value: Bool) throws {
        try db.write { db in
            try db.execute(sql: "UPDATE account SET needs_login = ? WHERE id = ?", arguments: [value, accountID])
        }
    }

    // MARK: Sync state

    public func syncState(_ accountID: String) throws -> SyncState {
        try db.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM sync_state WHERE account_id = ?",
                                             arguments: [accountID]) else { return SyncState() }
            var state = SyncState(historyID: row["history_id"])
            if let start: String = row["full_start_history_id"],
               let phase = SyncState.Phase(rawValue: row["full_phase"] ?? "") {
                state.fullSync = .init(startHistoryID: start, generation: row["generation"],
                                       phase: phase, pageToken: row["full_page_token"])
            }
            return state
        }
    }

    public func beginFullSync(_ accountID: String, startHistoryID: String) throws -> SyncState.FullSync {
        try db.write { db in
            try db.execute(sql: """
                UPDATE sync_state SET history_id = NULL, full_start_history_id = ?, full_phase = 'recent',
                  full_page_token = NULL, generation = generation + 1 WHERE account_id = ?
                """, arguments: [startHistoryID, accountID])
            let generation = try Int.fetchOne(db, sql: "SELECT generation FROM sync_state WHERE account_id = ?",
                                              arguments: [accountID]) ?? 1
            return .init(startHistoryID: startHistoryID, generation: generation, phase: .recent, pageToken: nil)
        }
    }

    /// One page of a full sync and the position after it, atomically.
    public func savePage(_ accountID: String, messages: [Message], generation: Int,
                         nextPhase: SyncState.Phase, nextPageToken: String?) throws {
        try db.write { db in
            for message in messages { try Self.upsert(db, accountID, message, generation) }
            try db.execute(sql: "UPDATE sync_state SET full_phase = ?, full_page_token = ? WHERE account_id = ?",
                           arguments: [nextPhase.rawValue, nextPageToken, accountID])
        }
    }

    /// Removes mail the full listing no longer contains and publishes the history cursor.
    public func finishFullSync(_ accountID: String, sync: SyncState.FullSync) throws {
        try db.write { db in
            try db.execute(sql: "DELETE FROM message WHERE account_id = ? AND generation < ?",
                           arguments: [accountID, sync.generation])
            try db.execute(sql: """
                UPDATE sync_state SET history_id = ?, full_start_history_id = NULL, full_phase = NULL,
                  full_page_token = NULL WHERE account_id = ?
                """, arguments: [sync.startHistoryID, accountID])
        }
    }

    /// All changes of one incremental sync and the new cursor, atomically.
    public func applyChanges(_ accountID: String, upserts: [Message], labels: [String: Set<String>],
                             deleted: Set<String>, historyID: String) throws {
        try db.write { db in
            let generation = try Int.fetchOne(db, sql: "SELECT generation FROM sync_state WHERE account_id = ?",
                                              arguments: [accountID]) ?? 0
            for message in upserts { try Self.upsert(db, accountID, message, generation) }
            for (id, labelIDs) in labels { try Self.setLabels(db, accountID, id, labelIDs) }
            for id in deleted {
                try db.execute(sql: "DELETE FROM message WHERE account_id = ? AND id = ?", arguments: [accountID, id])
            }
            try db.execute(sql: "UPDATE sync_state SET history_id = ? WHERE account_id = ?",
                           arguments: [historyID, accountID])
        }
    }

    // MARK: Messages

    public func applyDeletion(_ accountID: String, _ id: String) throws {
        try db.write { db in
            try db.execute(sql: "DELETE FROM message WHERE account_id = ? AND id = ?", arguments: [accountID, id])
        }
    }

    public func knownIDs(_ accountID: String, among ids: [String]) throws -> Set<String> {
        try db.read { db in
            var known: Set<String> = []
            let statement = try db.makeStatement(sql: "SELECT 1 FROM message WHERE account_id = ? AND id = ?")
            for id in ids where try Int.fetchOne(statement, arguments: [accountID, id]) != nil { known.insert(id) }
            return known
        }
    }

    /// Ids already stored by the current full sync.
    public func ids(_ accountID: String, among ids: [String], generation: Int) throws -> Set<String> {
        try db.read { db in
            var found: Set<String> = []
            let statement = try db.makeStatement(
                sql: "SELECT 1 FROM message WHERE account_id = ? AND id = ? AND generation = ?")
            for id in ids where try Int.fetchOne(statement, arguments: [accountID, id, generation]) != nil {
                found.insert(id)
            }
            return found
        }
    }

    public func message(_ accountID: String, _ id: String) throws -> Message? {
        try db.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM message WHERE account_id = ? AND id = ?",
                                             arguments: [accountID, id]) else { return nil }
            var participants: [ParticipantRole: [Address]] = [:]
            for p in try Row.fetchAll(db, sql: """
                SELECT * FROM participant WHERE account_id = ? AND message_id = ? ORDER BY role, position
                """, arguments: [accountID, id]) {
                guard let role = ParticipantRole(rawValue: p["role"]) else { continue }
                participants[role, default: []].append(Address(name: p["name"], email: p["email"]))
            }
            let attachments = try Row.fetchAll(db, sql: """
                SELECT * FROM attachment WHERE account_id = ? AND message_id = ? ORDER BY part_id
                """, arguments: [accountID, id]).map {
                Attachment(partID: $0["part_id"], filename: $0["filename"], mimeType: $0["mime_type"],
                           size: $0["size"], attachmentID: $0["attachment_id"], contentID: $0["content_id"])
            }
            let labels = try String.fetchSet(db, sql: """
                SELECT label_id FROM effective_label WHERE account_id = ? AND message_id = ?
                """, arguments: [accountID, id])
            let date: Double = row["date"]
            return Message(id: row["id"], threadID: row["thread_id"], date: Date(timeIntervalSince1970: date),
                           subject: row["subject"], snippet: row["snippet"], labelIDs: labels,
                           participants: participants, messageIDHeader: row["message_id_header"],
                           references: row["reference_ids"], listID: row["list_id"],
                           listUnsubscribe: row["list_unsubscribe"], bodyText: row["body_text"],
                           bodyHTML: row["body_html"], attachments: attachments)
        }
    }

    private static func upsert(_ db: Database, _ accountID: String, _ m: Message, _ generation: Int) throws {
        // A metadata-only refetch must not erase a stored body.
        let rowID = try Int64.fetchOne(db, sql: """
            INSERT INTO message (account_id, id, thread_id, date, subject, snippet, message_id_header,
              reference_ids, list_id, list_unsubscribe, body_text, body_html, generation)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(account_id, id) DO UPDATE SET thread_id = excluded.thread_id, date = excluded.date,
              subject = excluded.subject, snippet = excluded.snippet,
              message_id_header = excluded.message_id_header, reference_ids = excluded.reference_ids,
              list_id = excluded.list_id, list_unsubscribe = excluded.list_unsubscribe,
              body_text = COALESCE(excluded.body_text, body_text),
              body_html = COALESCE(excluded.body_html, body_html), generation = excluded.generation
            RETURNING rowid
            """, arguments: [accountID, m.id, m.threadID, m.date.timeIntervalSince1970, m.subject, m.snippet,
                             m.messageIDHeader, m.references, m.listID, m.listUnsubscribe, m.bodyText,
                             m.bodyHTML, generation])!
        try db.execute(sql: "DELETE FROM participant WHERE account_id = ? AND message_id = ?",
                       arguments: [accountID, m.id])
        for (role, addresses) in m.participants {
            for (position, address) in addresses.enumerated() {
                try db.execute(sql: "INSERT INTO participant VALUES (?, ?, ?, ?, ?, ?)", arguments:
                    [accountID, m.id, role.rawValue, position, address.email.lowercased(), address.name])
            }
        }
        if m.bodyText != nil || m.bodyHTML != nil {
            try db.execute(sql: "DELETE FROM attachment WHERE account_id = ? AND message_id = ?",
                           arguments: [accountID, m.id])
            for a in m.attachments {
                try db.execute(sql: "INSERT OR REPLACE INTO attachment VALUES (?, ?, ?, ?, ?, ?, ?, ?)", arguments:
                    [accountID, m.id, a.partID, a.filename, a.mimeType, a.size, a.attachmentID, a.contentID])
            }
        }
        try setLabels(db, accountID, m.id, m.labelIDs)

        let body = try String.fetchOne(db, sql: "SELECT body_text FROM message WHERE rowid = ?",
                                       arguments: [rowID]) ?? m.snippet
        let people = m.participants.values.flatMap { $0 }.map { "\($0.name) \($0.email)" }
        let content = Folding.fold(([m.subject, body] + people + m.attachments.map(\.filename))
            .joined(separator: "\n"))
        try db.execute(sql: "DELETE FROM message_fts WHERE rowid = ?", arguments: [rowID])
        try db.execute(sql: "INSERT INTO message_fts (rowid, content) VALUES (?, ?)", arguments: [rowID, content])
    }

    private static func setLabels(_ db: Database, _ accountID: String, _ id: String, _ labels: Set<String>) throws {
        guard try Int.fetchOne(db, sql: "SELECT 1 FROM message WHERE account_id = ? AND id = ?",
                               arguments: [accountID, id]) != nil else { return }
        try db.execute(sql: "DELETE FROM message_label WHERE account_id = ? AND message_id = ?",
                       arguments: [accountID, id])
        for label in labels {
            try db.execute(sql: "INSERT INTO message_label VALUES (?, ?, ?)", arguments: [accountID, id, label])
        }
    }

    // MARK: Labels

    /// Replaces the label list. The locally chosen `kind` survives.
    public func saveLabels(_ accountID: String, _ labels: [MailLabel]) throws {
        try db.write { db in
            for l in labels {
                try db.execute(sql: """
                    INSERT INTO label (account_id, id, name, is_system) VALUES (?, ?, ?, ?)
                    ON CONFLICT(account_id, id) DO UPDATE SET name = excluded.name, is_system = excluded.is_system
                    """, arguments: [accountID, l.id, l.name, l.isSystem])
            }
            let keep = Set(labels.map(\.id))
            for id in try String.fetchAll(db, sql: "SELECT id FROM label WHERE account_id = ?",
                                          arguments: [accountID]) where !keep.contains(id) {
                try db.execute(sql: "DELETE FROM label WHERE account_id = ? AND id = ?", arguments: [accountID, id])
            }
        }
    }

    public func setLabelKind(_ accountID: String, _ labelID: String, _ kind: LabelKind) throws {
        try db.write { db in
            try db.execute(sql: "UPDATE label SET kind = ? WHERE account_id = ? AND id = ?",
                           arguments: [kind.rawValue, accountID, labelID])
        }
    }

    /// Lower-cased names of folders. Names merge across accounts, so a name that is a folder
    /// in one account is a folder in all of them.
    public func folderNames() throws -> Set<String> {
        try db.read { db in
            Set(try String.fetchAll(db, sql: "SELECT name FROM label WHERE kind = ? AND is_system = 0",
                                    arguments: [LabelKind.folder.rawValue]).map { $0.lowercased() })
        }
    }

    public func labels(_ accountID: String) throws -> [MailLabel] {
        try db.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM label WHERE account_id = ? ORDER BY name",
                             arguments: [accountID]).map {
                MailLabel(id: $0["id"], name: $0["name"], isSystem: $0["is_system"],
                          kind: LabelKind(rawValue: $0["kind"]) ?? .label)
            }
        }
    }

    // MARK: Local changes

    public func queue(_ accountID: String, messageIDs: [String], add: Set<String> = [], remove: Set<String> = []) throws {
        try db.write { db in
            for id in messageIDs {
                for (label, present) in add.map({ ($0, true) }) + remove.map({ ($0, false) }) {
                    // REPLACE assigns a new seq, so a change made during an upload is not acknowledged with it.
                    try db.execute(sql: """
                        INSERT OR REPLACE INTO pending_label (account_id, message_id, label_id, present)
                        VALUES (?, ?, ?, ?)
                        """, arguments: [accountID, id, label, present])
                }
            }
        }
    }

    public func pendingChanges(_ accountID: String) throws -> [PendingChange] {
        try db.read { db in
            var changes: [String: PendingChange] = [:]
            var order: [String] = []
            for row in try Row.fetchAll(db, sql: "SELECT * FROM pending_label WHERE account_id = ? ORDER BY seq",
                                        arguments: [accountID]) {
                let id: String = row["message_id"]
                if changes[id] == nil {
                    changes[id] = PendingChange(messageID: id, add: [], remove: [], throughSequence: 0)
                    order.append(id)
                }
                let label: String = row["label_id"]
                if row["present"] { changes[id]!.add.append(label) } else { changes[id]!.remove.append(label) }
                changes[id]!.throughSequence = row["seq"]
            }
            return order.compactMap { changes[$0] }
        }
    }

    /// Gmail accepted the change: fold it into server state and drop it from the queue.
    public func acknowledge(_ accountID: String, _ change: PendingChange, serverLabels: Set<String>) throws {
        try db.write { db in
            try Self.setLabels(db, accountID, change.messageID, serverLabels)
            try db.execute(sql: "DELETE FROM pending_label WHERE account_id = ? AND message_id = ? AND seq <= ?",
                           arguments: [accountID, change.messageID, change.throughSequence])
        }
    }

    // MARK: Reading

    /// Threads in a mailbox, newest first. nil account means all accounts.
    public func threads(_ mailbox: Mailbox, accountID: String? = nil, limit: Int = 50) throws -> [ThreadSummary] {
        let condition: String, arguments: [String]
        switch mailbox {
        case .inbox: (condition, arguments) = ("e.label_id = ?", ["INBOX"])
        case .sent: (condition, arguments) = ("e.label_id = ?", ["SENT"])
        case .drafts: (condition, arguments) = ("e.label_id = ?", ["DRAFT"])
        case .named(let name):
            // Accounts may spell the same name with different case.
            let spellings = try db.read { db in
                try String.fetchAll(db, sql: "SELECT DISTINCT name FROM label WHERE is_system = 0")
            }.filter { MailLabel.sameName($0, name) }
            if spellings.isEmpty { return [] }
            let marks = spellings.map { _ in "?" }.joined(separator: ", ")
            (condition, arguments) = (
                "EXISTS (SELECT 1 FROM label l WHERE l.account_id = e.account_id AND l.id = e.label_id AND l.name IN (\(marks)))",
                spellings)
        }
        return try summaries(matching: """
            SELECT DISTINCT x.account_id, x.thread_id FROM effective_label e
              CROSS JOIN message x ON x.account_id = e.account_id AND x.id = e.message_id WHERE \(condition)
            """, arguments: arguments, accountID: accountID, limit: limit)
    }

    public func threads(labelID: String, accountID: String? = nil, limit: Int = 50) throws -> [ThreadSummary] {
        try summaries(matching: """
            SELECT DISTINCT x.account_id, x.thread_id FROM effective_label e
              CROSS JOIN message x ON x.account_id = e.account_id AND x.id = e.message_id WHERE e.label_id = ?
            """, arguments: [labelID], accountID: accountID, limit: limit)
    }

    public func search(_ query: String, accountID: String? = nil, limit: Int = 50) throws -> [ThreadSummary] {
        guard let match = Folding.matchExpression(query) else { return [] }
        return try summaries(matching: """
            SELECT DISTINCT x.account_id, x.thread_id FROM message_fts f
              CROSS JOIN message x ON x.rowid = f.rowid WHERE message_fts MATCH ?
            """, arguments: [match], accountID: accountID, limit: limit)
    }

    private func summaries(matching threads: String, arguments: [String], accountID: String?,
                           limit: Int) throws -> [ThreadSummary] {
        try db.read { db in
            var values: [any DatabaseValueConvertible] = arguments
            var scope = ""
            if let accountID {
                scope = "AND m.account_id = ?"
                values.append(accountID)
            }
            values.append(limit)
            // SQLite returns the bare columns from the row holding MAX(date).
            let sql = """
                WITH hit AS (\(threads))
                SELECT m.account_id, m.thread_id, m.id, m.subject, m.snippet, MAX(m.date) AS latest, COUNT(*) AS total
                FROM hit CROSS JOIN message m ON m.account_id = hit.account_id AND m.thread_id = hit.thread_id
                WHERE NOT EXISTS (SELECT 1 FROM effective_label z WHERE z.account_id = m.account_id
                  AND z.message_id = m.id AND z.label_id IN ('SPAM', 'TRASH')) \(scope)
                GROUP BY m.account_id, m.thread_id ORDER BY latest DESC LIMIT ?
                """
            return try Row.fetchAll(db, sql: sql, arguments: StatementArguments(values)).map { row in
                let account: String = row["account_id"], message: String = row["id"], thread: String = row["thread_id"]
                let from = try Row.fetchOne(db, sql: """
                    SELECT name, email FROM participant WHERE account_id = ? AND message_id = ? AND role = 'from'
                    """, arguments: [account, message]).map { r -> String in
                    let name: String = r["name"]
                    return name.isEmpty ? r["email"] : name
                } ?? ""
                let own = try String.fetchOne(db, sql: "SELECT lower(email) FROM account WHERE id = ?",
                                              arguments: [account]) ?? ""
                var participants: [String] = []
                for p in try Row.fetchAll(db, sql: """
                    SELECT p.name, p.email FROM message u CROSS JOIN participant p
                      ON p.account_id = u.account_id AND p.message_id = u.id AND p.role = 'from'
                    WHERE u.account_id = ? AND u.thread_id = ? ORDER BY u.date
                    """, arguments: [account, thread]) {
                    let name: String = p["name"], email: String = p["email"]
                    let short = email == own ? "Ja"
                        : String((name.isEmpty ? email : name).split(separator: " ").first ?? "")
                    if !participants.contains(short) { participants.append(short) }
                }
                let labels = try String.fetchSet(db, sql: """
                    SELECT e.label_id FROM message u CROSS JOIN effective_label e
                      ON e.account_id = u.account_id AND e.message_id = u.id
                    WHERE u.account_id = ? AND u.thread_id = ?
                    """, arguments: [account, thread])
                let latest: Double = row["latest"]
                return ThreadSummary(accountID: account, threadID: thread, subject: row["subject"],
                                     snippet: row["snippet"], from: from, date: Date(timeIntervalSince1970: latest),
                                     messageCount: row["total"], unread: labels.contains("UNREAD"),
                                     participants: participants, labelIDs: labels)
            }
        }
    }

    /// Cheap enough to run on every redraw.
    public func unreadThreadCount(accountID: String? = nil) throws -> Int {
        try db.read { db in
            try Int.fetchOne(db, sql: """
                SELECT COUNT(*) FROM (SELECT DISTINCT m.account_id, m.thread_id FROM effective_label u
                  CROSS JOIN message m ON m.account_id = u.account_id AND m.id = u.message_id
                  WHERE u.label_id = 'UNREAD' AND (?1 IS NULL OR u.account_id = ?1)
                  AND EXISTS (SELECT 1 FROM message t CROSS JOIN effective_label i
                    ON i.account_id = t.account_id AND i.message_id = t.id
                    WHERE t.account_id = m.account_id AND t.thread_id = m.thread_id AND i.label_id = 'INBOX'))
                """, arguments: [accountID]) ?? 0
        }
    }

    /// Unread threads per label, keyed by the lower-cased name so that accounts add up.
    public func unreadCountsByLabel(accountID: String? = nil) throws -> [String: Int] {
        try db.read { db in
            var counts: [String: Int] = [:]
            for row in try Row.fetchAll(db, sql: """
                SELECT l.name AS name, COUNT(DISTINCT m.account_id || '/' || m.thread_id) AS total
                FROM effective_label u
                  CROSS JOIN message m ON m.account_id = u.account_id AND m.id = u.message_id
                  CROSS JOIN message t ON t.account_id = m.account_id AND t.thread_id = m.thread_id
                  CROSS JOIN effective_label e ON e.account_id = t.account_id AND e.message_id = t.id
                  CROSS JOIN label l ON l.account_id = e.account_id AND l.id = e.label_id
                WHERE u.label_id = 'UNREAD' AND l.is_system = 0 AND (?1 IS NULL OR u.account_id = ?1)
                GROUP BY l.name
                """, arguments: [accountID]) {
                let name: String = row["name"]
                counts[name.lowercased(), default: 0] += row["total"] as Int
            }
            return counts
        }
    }

    /// Messages of a thread, oldest first, without spam and trash.
    public func thread(_ key: ThreadKey) throws -> [Message] {
        try messageIDs(key).compactMap { try message(key.accountID, $0) }
            .filter { $0.labelIDs.isDisjoint(with: ["SPAM", "TRASH"]) }
    }

    public func messageIDs(_ key: ThreadKey) throws -> [String] {
        try db.read { db in
            try String.fetchAll(db, sql: "SELECT id FROM message WHERE account_id = ? AND thread_id = ? ORDER BY date, id",
                                arguments: [key.accountID, key.threadID])
        }
    }

    // MARK: Actions

    /// Queues label changes and returns exactly what changed, for undo.
    @discardableResult
    public func apply(_ accountID: String, messageIDs: [String], add: Set<String> = [],
                      remove: Set<String> = []) throws -> [LabelChange] {
        var changes: [LabelChange] = []
        for id in messageIDs {
            guard let current = try message(accountID, id)?.labelIDs else { continue }
            let added = add.subtracting(current), removed = remove.intersection(current)
            if added.isEmpty && removed.isEmpty { continue }
            try queue(accountID, messageIDs: [id], add: added, remove: removed)
            changes.append(LabelChange(accountID: accountID, messageID: id, added: added, removed: removed))
        }
        return changes
    }

    public func revert(_ changes: [LabelChange]) throws {
        for c in changes {
            try queue(c.accountID, messageIDs: [c.messageID], add: c.removed, remove: c.added)
        }
    }

    /// Stores a message fetched outside the sync loop.
    public func save(_ accountID: String, _ message: Message) throws {
        try db.write { db in
            let generation = try Int.fetchOne(db, sql: "SELECT generation FROM sync_state WHERE account_id = ?",
                                              arguments: [accountID]) ?? 0
            try Self.upsert(db, accountID, message, generation)
        }
    }

    public func addLabel(_ accountID: String, _ label: MailLabel) throws {
        try db.write { db in
            try db.execute(sql: "INSERT OR REPLACE INTO label (account_id, id, name, is_system, kind) VALUES (?, ?, ?, ?, ?)",
                           arguments: [accountID, label.id, label.name, label.isSystem, label.kind.rawValue])
        }
    }

    /// Drops a change Gmail will never accept, so it cannot block the queue.
    public func reject(_ accountID: String, _ change: PendingChange, reason: String) throws {
        try db.write { db in
            try db.execute(sql: "DELETE FROM pending_label WHERE account_id = ? AND message_id = ? AND seq <= ?",
                           arguments: [accountID, change.messageID, change.throughSequence])
            try db.execute(sql: "INSERT INTO push_failure (account_id, message_id, reason) VALUES (?, ?, ?)",
                           arguments: [accountID, change.messageID, reason])
        }
    }

    /// Returns recorded failures once.
    public func takePushFailures() throws -> [PushFailure] {
        try db.write { db in
            let failures = try Row.fetchAll(db, sql: "SELECT * FROM push_failure ORDER BY id").map {
                PushFailure(messageID: $0["message_id"], reason: $0["reason"])
            }
            try db.execute(sql: "DELETE FROM push_failure")
            return failures
        }
    }
}
