import Foundation
import GRDB

public final class MailStore: Sendable {
    public let held = HeldDrafts()
    private let storing = NSLock()
    let db: any DatabaseWriter

    public init(path: String) throws {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        // A second process (CLI next to the app) must wait, not fail.
        configuration.busyMode = .timeout(5)
        // Each reader keeps its own page cache.
        configuration.maximumReaderCount = 4
        configuration.prepareDatabase { Self.addSearchFunctions($0) }
        db = try DatabasePool(path: path, configuration: configuration)
        try Schema.migrator.migrate(db)
    }

    public init() throws {
        var configuration = Configuration()
        configuration.prepareDatabase { Self.addSearchFunctions($0) }
        db = try DatabaseQueue(configuration: configuration)
        try Schema.migrator.migrate(db)
    }

    /// The one way to write (never `db.write`): brings the thread index up to date before committing.
    func write<T>(_ work: (Database) throws -> T) throws -> T {
        try db.write { db in
            let result = try work(db)
            try ThreadIndex.flush(db)
            return result
        }
    }

    // MARK: Accounts

    public func addAccount(id: String, email: String, kind: ProviderKind = .gmail,
                           server: ServerSettings = ServerSettings()) throws {
        try write { db in
            // The stored cursor and ids mean something to one protocol only.
            if let old = try String.fetchOne(db, sql: "SELECT kind FROM account WHERE id = ?", arguments: [id]),
               old != kind.rawValue {
                throw ProviderError.badRequest("\(email) is already added as a \(old) account")
            }
            let used = try Int.fetchSet(db, sql: "SELECT slot FROM account")
            let slot = (0...used.count).first { !used.contains($0) } ?? 0
            try db.execute(sql: """
                INSERT INTO account (id, email, slot, kind, settings) VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET email = excluded.email, needs_login = 0,
                  settings = excluded.settings
                """, arguments: [id, email, slot, kind.rawValue, server.json])
            try db.execute(sql: "INSERT OR IGNORE INTO sync_state (account_id) VALUES (?)", arguments: [id])
        }
    }

    /// What the server turned out to lack, or to have by now.
    func setMissing(_ id: String, _ capability: ProviderCapabilities, _ missing: Bool) throws {
        guard var server = try accounts().first(where: { $0.id == id })?.server else { return }
        var lacking = ProviderCapabilities(rawValue: server.missing ?? 0)
        guard lacking.contains(capability) != missing else { return }
        if missing { lacking.insert(capability) } else { lacking.remove(capability) }
        server.missing = lacking.isEmpty ? nil : lacking.rawValue
        let json = server.json
        try write { db in try db.execute(sql: "UPDATE account SET settings = ? WHERE id = ?", arguments: [json, id]) }
    }

    public func removeAccount(_ id: String) throws {
        try write { db in try db.execute(sql: "DELETE FROM account WHERE id = ?", arguments: [id]) }
    }

    public func accounts() throws -> [Account] {
        try db.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM account ORDER BY slot").map {
                var account = Account(id: $0["id"], email: $0["email"], needsLogin: $0["needs_login"], slot: $0["slot"],
                        name: $0["name"], color: $0["color"], symbol: $0["symbol"], signature: $0["signature"], ai: $0["ai"], agent: $0["agent"], worker: $0["worker"])
                account.kind = ProviderKind(rawValue: $0["kind"]) ?? .gmail
                account.server = ServerSettings(json: $0["settings"])
                return account
            }
        }
    }

    /// By account: its address and those the owner has sent from in it.
    static func ownAddresses(_ db: Database) throws -> [String: Set<String>] {
        var own: [String: Set<String>] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT id, lower(email) FROM account UNION SELECT account_id, email FROM own_address") {
            own[row[0], default: []].insert(row[1])
        }
        return own
    }

    /// Other addresses a Gmail account sends from. Having sent from one shows that Gmail allows it:
    /// From an address it does not know it would put its own there.
    public func aliases() throws -> [String: [String]] {
        try db.read { db in
            var found: [String: [String]] = [:]
            for row in try Row.fetchAll(db, sql: """
                SELECT o.account_id, o.email FROM own_address o JOIN account a ON a.id = o.account_id
                WHERE a.kind = 'gmail' AND o.email <> lower(a.email) ORDER BY o.email
                """) { found[row[0], default: []].append(row[1]) }
            return found
        }
    }

    /// When each account was last sent from.
    public func lastSent() throws -> [String: Date] {
        try db.read { db in
            var found: [String: Date] = [:]
            for account in try Self.accountIDs(db, nil) {
                found[account] = try Double.fetchOne(db, sql: """
                    SELECT latest FROM thread_label WHERE account_id = ? AND label_id = 'SENT' ORDER BY latest DESC LIMIT 1
                    """, arguments: [account]).map(Date.init(timeIntervalSince1970:))
            }
            return found
        }
    }

    /// The name the owner last sent under; empty when unknown. Only sent mail counts: anyone can
    /// write our address into a From header.
    public func ownName(_ accountID: String) throws -> String {
        try db.read { db in
            try String.fetchOne(db, sql: """
                SELECT p.name FROM participant p
                JOIN message m ON m.account_id = p.account_id AND m.id = p.message_id
                JOIN message_label l ON l.account_id = p.account_id AND l.message_id = p.message_id AND l.label_id = 'SENT'
                JOIN account a ON a.id = p.account_id AND p.email = lower(a.email)
                WHERE p.account_id = ? AND p.role = 'from' AND p.name <> ''
                ORDER BY m.date DESC LIMIT 1
                """, arguments: [accountID]) ?? ""
        }
    }

    /// Saves what the owner can choose about an account.
    public func updateAccount(_ account: Account) throws {
        try write { db in
            try db.execute(sql: "UPDATE account SET name = ?, color = ?, symbol = ?, signature = ?, ai = ?, agent = ?, worker = ? WHERE id = ?",
                           arguments: [account.name, account.color, account.symbol, account.signature, account.ai, account.agent, account.worker, account.id])
        }
    }

    /// The next sync lists the whole mailbox again. Nothing is deleted before it has finished, so
    /// queued changes and drafts stay.
    public func restartSync(_ accountID: String) throws {
        try write { db in
            try db.execute(sql: """
                UPDATE sync_state SET history_id = NULL, full_start_history_id = NULL, full_phase = NULL,
                  full_page_token = NULL WHERE account_id = ?
                """, arguments: [accountID])
        }
    }

    public func setNeedsLogin(_ accountID: String, _ value: Bool) throws {
        try write { db in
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

    func binsListed(_ accountID: String) throws -> Bool {
        try db.read { db in
            try Bool.fetchOne(db, sql: "SELECT bins_listed FROM sync_state WHERE account_id = ?",
                              arguments: [accountID]) ?? true
        }
    }

    func setBinsListed(_ accountID: String) throws {
        try write { db in
            try db.execute(sql: "UPDATE sync_state SET bins_listed = 1 WHERE account_id = ?", arguments: [accountID])
        }
    }

    public func beginFullSync(_ accountID: String, startHistoryID: String) throws -> SyncState.FullSync {
        try write { db in
            try db.execute(sql: """
                UPDATE sync_state SET history_id = NULL, full_start_history_id = ?, full_phase = 'recent',
                  full_page_token = NULL, generation = generation + 1 WHERE account_id = ?
                """, arguments: [startHistoryID, accountID])
            let generation = try Int.fetchOne(db, sql: "SELECT generation FROM sync_state WHERE account_id = ?",
                                              arguments: [accountID]) ?? 1
            return .init(startHistoryID: startHistoryID, generation: generation, phase: .recent, pageToken: nil)
        }
    }

    /// Sync writes this many messages per transaction. An action in the UI waits for the writer,
    /// so this bounds how long it can be held up.
    private static let batch = 10

    private func inBatches<T>(_ items: [T], _ work: (Database, ArraySlice<T>) throws -> Void) throws {
        for start in stride(from: 0, to: items.count, by: Self.batch) {
            // With many accounts only one of them waits for the writer at a time, so what the owner does
            // waits for one batch and not for a batch of each.
            storing.lock()
            defer { storing.unlock() }
            try write { db in try work(db, items[start..<min(start + Self.batch, items.count)]) }
        }
    }

    /// One page of a full sync and the position after it. The position moves last, so an
    /// interrupted page is fetched and stored again.
    public func savePage(_ accountID: String, messages: [Message], generation: Int,
                         nextPhase: SyncState.Phase, nextPageToken: String?) throws {
        try inBatches(messages) { db, slice in
            let since = try Double.fetchOne(db, sql: "SELECT rules_since FROM sync_state WHERE account_id = ?",
                                            arguments: [accountID])
            for message in slice {
                if let since, message.date.timeIntervalSince1970 > since {
                    try Self.enqueue(db, accountID, message.id)
                }
                try Self.upsert(db, accountID, message, generation)
            }
        }
        try write { db in
            try db.execute(sql: "UPDATE sync_state SET full_phase = ?, full_page_token = ? WHERE account_id = ?",
                           arguments: [nextPhase.rawValue, nextPageToken, accountID])
        }
    }

    /// Removes mail the full listing no longer contains and publishes the history cursor.
    public func finishFullSync(_ accountID: String, sync: SyncState.FullSync) throws {
        try write { db in
            try db.execute(sql: "DELETE FROM message WHERE account_id = ? AND generation < ?",
                           arguments: [accountID, sync.generation])
            try db.execute(sql: """
                UPDATE sync_state SET history_id = ?, full_start_history_id = NULL, full_phase = NULL,
                  full_page_token = NULL, rules_since = NULL, bins_listed = 1 WHERE account_id = ?
                """, arguments: [sync.startHistoryID, accountID])
        }
    }

    /// The changes of one incremental sync, then the new cursor. Every change states a final
    /// value, so replaying them after an interruption is harmless.
    /// `arrived` are the messages that history reports as added; they are queued for the rules.
    public func applyChanges(_ accountID: String, upserts: [Message], labels: [String: Set<String>],
                             deleted: Set<String>, historyID: String, arrived: Set<String> = [],
                             mailboxCursors: [String: String] = [:]) throws {
        try inBatches(upserts) { db, slice in
            let generation = try Int.fetchOne(db, sql: "SELECT generation FROM sync_state WHERE account_id = ?",
                                              arguments: [accountID]) ?? 0
            for message in slice { try Self.upsert(db, accountID, message, generation) }
        }
        let batch = UUID().uuidString
        try inBatches(Array(labels)) { db, slice in
            var changes: [LabelChange] = []
            for (id, labelIDs) in slice {
                // Compared as shown, so the echo of one's own change is not one.
                let before = try Self.effective(db, accountID, id)
                try Self.setLabels(db, accountID, id, labelIDs)
                let after = try Self.effective(db, accountID, id)
                if after.contains("INBOX") && !before.contains("INBOX") { try Self.noteReturn(db, accountID, id) }
                changes.append(LabelChange(accountID: accountID, messageID: id, added: after.subtracting(before),
                                           removed: before.subtracting(after)))
            }
            try Self.record(db, changes, source: .gmail, batch: batch)
        }
        try inBatches(Array(deleted)) { db, slice in
            for id in slice {
                try db.execute(sql: "DELETE FROM message WHERE account_id = ? AND id = ?", arguments: [accountID, id])
            }
        }
        try write { db in
            for id in arrived.subtracting(deleted) { try Self.enqueue(db, accountID, id) }
            try db.execute(sql: "UPDATE sync_state SET history_id = ? WHERE account_id = ?",
                           arguments: [historyID, accountID])
            for (mailbox, cursor) in mailboxCursors {
                try db.execute(sql: "UPDATE mailbox SET cursor = ? WHERE account_id = ? AND id = ?",
                               arguments: [cursor, accountID, mailbox])
            }
        }
    }

    private static func effective(_ db: Database, _ accountID: String, _ id: String) throws -> Set<String> {
        try String.fetchSet(db, sql: "SELECT label_id FROM effective_label WHERE account_id = ? AND message_id = ?",
                            arguments: [accountID, id])
    }

    private static func enqueue(_ db: Database, _ accountID: String, _ id: String) throws {
        try db.execute(sql: "INSERT OR IGNORE INTO rule_queue (account_id, message_id) VALUES (?, ?)",
                       arguments: [accountID, id])
    }

    /// Before a full sync that replaces an expired history: what is newer than everything here is
    /// new mail, not old mail fetched again.
    func markArrivalsSince(_ accountID: String) throws {
        try write { db in
            try db.execute(sql: """
                UPDATE sync_state SET rules_since = (SELECT MAX(latest) FROM thread WHERE account_id = ?1)
                WHERE account_id = ?1
                """, arguments: [accountID])
        }
    }

    // MARK: Messages

    public func applyDeletion(_ accountID: String, _ id: String) throws {
        try write { db in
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

    func ids(_ accountID: String, since: Date, generation: Int) throws -> [String] {
        try db.read { db in
            try String.fetchAll(db, sql: "SELECT id FROM message WHERE account_id = ? AND date >= ? AND generation = ?",
                                arguments: [accountID, since.timeIntervalSince1970, generation])
        }
    }

    public func message(_ accountID: String, _ id: String) throws -> Message? {
        try db.read { db in try Self.message(db, accountID, id) }
    }

    /// A message without its text, for callers that need who, when and which parts.
    public func messageHeaders(_ accountID: String, _ id: String) throws -> Message? {
        try db.read { db in try Self.message(db, accountID, id, bodies: false) }
    }

    static func message(_ db: Database, _ accountID: String, _ id: String, bodies: Bool = true) throws -> Message? {
        // Bodies can be large; callers that look at headers only do not read them.
        // All columns by `*`, never by name: old migrations read messages before newer columns exist.
        let columns = bodies ? "*" : "id, thread_id, date, subject, snippet, message_id_header, reference_ids, "
            + "list_id, list_unsubscribe, auto_submitted, precedence"
        // Cached: a long thread reads these once for each of its messages.
        func cached(_ sql: String) throws -> Statement { try db.cachedStatement(sql: sql) }
        guard let row = try Row.fetchOne(cached("SELECT \(columns) FROM message WHERE account_id = ? AND id = ?"),
                                         arguments: [accountID, id]) else { return nil }
        var participants: [ParticipantRole: [Address]] = [:]
        for p in try Row.fetchAll(cached("""
            SELECT * FROM participant WHERE account_id = ? AND message_id = ? ORDER BY role, position
            """), arguments: [accountID, id]) {
            guard let role = ParticipantRole(rawValue: p["role"]) else { continue }
            participants[role, default: []].append(Address(name: p["name"], email: p["email"]))
        }
        let attachments = try Row.fetchAll(cached("""
            SELECT * FROM attachment WHERE account_id = ? AND message_id = ? ORDER BY part_id
            """), arguments: [accountID, id]).map {
            Attachment(partID: $0["part_id"], filename: $0["filename"], mimeType: $0["mime_type"],
                       size: $0["size"], attachmentID: $0["attachment_id"], contentID: $0["content_id"])
        }
        let labels = try String.fetchSet(cached("""
            SELECT label_id FROM effective_label WHERE account_id = ? AND message_id = ?
            """), arguments: [accountID, id])
        let date: Double = row["date"]
        var message = Message(id: row["id"], threadID: row["thread_id"], date: Date(timeIntervalSince1970: date),
                       subject: row["subject"], snippet: row["snippet"], labelIDs: labels,
                       participants: participants, messageIDHeader: row["message_id_header"],
                       references: row["reference_ids"], listID: row["list_id"],
                       listUnsubscribe: row["list_unsubscribe"], bodyText: bodies ? (row["body_text"] as String?)?.unixLines : nil,
                       bodyHTML: bodies ? row["body_html"] : nil, attachments: attachments)
        message.autoSubmitted = row["auto_submitted"]
        message.precedence = row["precedence"]
        message.partsComplete = (row["parts_complete"] as Bool?) ?? false
        message.calendarMethod = (row["calendar_method"] as String?) ?? ""
        return message
    }

    private static func upsert(_ db: Database, _ accountID: String, _ m: Message, _ generation: Int) throws {
        // Threads made here (not Gmail's) may have been merged after this value was built.
        var threadID = m.threadID
        for header in Self.messageIDs(in: [m.messageIDHeader, m.references]) {
            if let known = try String.fetchOne(db.cachedStatement(sql: """
                SELECT thread_id FROM thread_ref WHERE account_id = ? AND rfc_id = ?
                """), arguments: [accountID, header]) {
                threadID = known
                break
            }
        }
        // A metadata-only refetch must not erase a stored body.
        let rowID = try Int64.fetchOne(db, sql: """
            INSERT INTO message (account_id, id, thread_id, date, subject, snippet, message_id_header,
              reference_ids, list_id, list_unsubscribe, body_text, body_html, generation, auto_submitted, precedence,
              parts_complete, calendar_method)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(account_id, id) DO UPDATE SET thread_id = excluded.thread_id, date = excluded.date,
              subject = excluded.subject, snippet = excluded.snippet,
              message_id_header = excluded.message_id_header, reference_ids = excluded.reference_ids,
              list_id = excluded.list_id, list_unsubscribe = excluded.list_unsubscribe,
              body_text = COALESCE(excluded.body_text, body_text),
              body_html = COALESCE(excluded.body_html, body_html), generation = excluded.generation,
              auto_submitted = excluded.auto_submitted, precedence = excluded.precedence,
              -- With a body the parts are replaced too; headers alone say nothing about them.
              parts_complete = CASE WHEN COALESCE(excluded.body_text, excluded.body_html) IS NULL
                THEN parts_complete ELSE excluded.parts_complete END,
              calendar_method = CASE WHEN COALESCE(excluded.body_text, excluded.body_html) IS NULL
                THEN calendar_method ELSE excluded.calendar_method END
            RETURNING rowid
            """, arguments: [accountID, m.id, threadID, m.date.timeIntervalSince1970, m.subject, m.snippet,
                             m.messageIDHeader, m.references, m.listID, m.listUnsubscribe, m.bodyText?.unixLines,
                             m.bodyHTML, generation, m.autoSubmitted, m.precedence,
                             m.partsComplete, m.calendarMethod])!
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
        if m.labelIDs.contains("SENT"), let from = m.participants[.from]?.first?.email.lowercased(), !from.isEmpty {
            try db.execute(sql: "INSERT OR IGNORE INTO own_address (account_id, email) VALUES (?, ?)", arguments: [accountID, from])
        }

        try index(db, rowID)
    }

    /// Writes what searching finds the message by, from what is stored: a refetch of the headers alone
    /// keeps the body and the files that are here.
    static func index(_ db: Database, _ rowID: Int64) throws {
        guard let row = try Row.fetchOne(db.cachedStatement(sql: """
            SELECT account_id, id, subject, COALESCE(body_text, snippet) AS body FROM message WHERE rowid = ?
            """), arguments: [rowID]) else { return }
        let key: StatementArguments = [row["account_id"] as String, row["id"] as String]
        let people = try String.fetchAll(db.cachedStatement(sql: """
            SELECT name || ' ' || email FROM participant WHERE account_id = ? AND message_id = ?
            """), arguments: key)
        let files = try String.fetchAll(db.cachedStatement(sql: """
            SELECT filename FROM attachment WHERE account_id = ? AND message_id = ?
            """), arguments: key)
        let content = Folding.fold(([row["subject"], row["body"]] + people + files).joined(separator: "\n"))
        try db.execute(sql: "DELETE FROM message_fts WHERE rowid = ?", arguments: [rowID])
        try db.execute(sql: "INSERT INTO message_fts (rowid, content) VALUES (?, ?)", arguments: [rowID, content])
    }

    private static func setLabels(_ db: Database, _ accountID: String, _ id: String, _ labels: Set<String>) throws {
        guard try Int.fetchOne(db, sql: "SELECT 1 FROM message WHERE account_id = ? AND id = ?",
                               arguments: [accountID, id]) != nil else { return }
        // Local labels are not the server's to take away.
        try db.cachedStatement(sql: """
            DELETE FROM message_label WHERE account_id = ?1 AND message_id = ?2
              AND label_id NOT IN (SELECT id FROM label WHERE account_id = ?1 AND local = 1)
            """).execute(arguments: [accountID, id])
        for label in labels {
            try db.execute(sql: "INSERT OR IGNORE INTO message_label VALUES (?, ?, ?)", arguments: [accountID, id, label])
        }
    }

    // MARK: Labels

    /// Replaces the server's labels. The locally chosen `kind` and the local labels survive.
    public func saveLabels(_ accountID: String, _ labels: [MailLabel]) throws {
        try write { db in
            for l in labels {
                try db.execute(sql: """
                    INSERT INTO label (account_id, id, name, is_system, kind) VALUES (?, ?, ?, ?, ?)
                    ON CONFLICT(account_id, id) DO UPDATE SET name = excluded.name, is_system = excluded.is_system
                    """, arguments: [accountID, l.id, l.name, l.isSystem, l.kind.rawValue])
            }
            let keep = Set(labels.map(\.id))
            for id in try String.fetchAll(db, sql: "SELECT id FROM label WHERE account_id = ? AND local = 0",
                                          arguments: [accountID]) where !keep.contains(id) {
                try db.execute(sql: "DELETE FROM label WHERE account_id = ? AND id = ?", arguments: [accountID, id])
            }
        }
    }

    public func setLabelKind(_ accountID: String, _ labelID: String, _ kind: LabelKind) throws {
        try write { db in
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
                var label = MailLabel(id: $0["id"], name: $0["name"], isSystem: $0["is_system"],
                          kind: LabelKind(rawValue: $0["kind"]) ?? .label)
                label.isLocal = $0["local"]
                return label
            }
        }
    }

    func localLabelIDs(_ accountID: String) throws -> Set<String> {
        try db.read { db in
            try String.fetchSet(db, sql: "SELECT id FROM label WHERE account_id = ? AND local = 1", arguments: [accountID])
        }
    }

    // MARK: Local changes

    public func queue(_ accountID: String, messageIDs: [String], add: Set<String> = [], remove: Set<String> = []) throws {
        try write { db in
            for id in messageIDs { try Self.queue(db, accountID, id, add: add, remove: remove) }
        }
    }

    static func queue(_ db: Database, _ accountID: String, _ id: String,
                              add: Set<String>, remove: Set<String>) throws {
        // Whatever puts a thread back in the inbox (an undo, a rule, a move) ends its snooze.
        if add.contains("INBOX") {
            try db.cachedStatement(sql: """
                DELETE FROM snooze WHERE account_id = ?1
                  AND thread_id = (SELECT thread_id FROM message WHERE account_id = ?1 AND id = ?2)
                """).execute(arguments: [accountID, id])
            try noteReturn(db, accountID, id)
        }
        for (label, present) in add.map({ ($0, true) }) + remove.map({ ($0, false) }) {
            // REPLACE assigns a new seq, so a change made during an upload is not acknowledged with it.
            try db.cachedStatement(sql: """
                INSERT OR REPLACE INTO pending_label (account_id, message_id, label_id, present)
                VALUES (?, ?, ?, ?)
                """).execute(arguments: [accountID, id, label, present])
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

    /// The server accepted the change: fold it into server state and drop it from the queue.
    /// `serverLabels` is nil when the change was about local labels only.
    public func acknowledge(_ accountID: String, _ change: PendingChange, serverLabels: Set<String>?) throws {
        try write { db in
            if let serverLabels { try Self.setLabels(db, accountID, change.messageID, serverLabels) }
            // Local labels have no server to confirm them: they become state here.
            for (label, present) in change.add.map({ ($0, true) }) + change.remove.map({ ($0, false) }) {
                try db.execute(sql: present ? """
                    INSERT OR IGNORE INTO message_label SELECT ?1, ?2, ?3 WHERE EXISTS
                      (SELECT 1 FROM label WHERE account_id = ?1 AND id = ?3 AND local = 1)
                    """ : """
                    DELETE FROM message_label WHERE account_id = ?1 AND message_id = ?2 AND label_id = ?3 AND EXISTS
                      (SELECT 1 FROM label WHERE account_id = ?1 AND id = ?3 AND local = 1)
                    """, arguments: [accountID, change.messageID, label])
            }
            try db.execute(sql: "DELETE FROM pending_label WHERE account_id = ? AND message_id = ? AND seq <= ?",
                           arguments: [accountID, change.messageID, change.throughSequence])
        }
    }

    // MARK: Reading

    /// Threads in a mailbox, newest first. nil account means all accounts.
    public func threads(_ mailbox: Mailbox, accountID: String? = nil, limit: Int = 50) throws -> [ThreadSummary] {
        if case .split(let id) = mailbox { return try threads(split: id, accountID: accountID, limit: limit) }
        return try db.read { db in
            // What nobody answered in time comes first, however old.
            if mailbox == .inbox {
                let fired = try Self.firedKeys(db, accountID: accountID)
                if !fired.isEmpty {
                    let ids = try Self.accountIDs(db, accountID).map { ($0, "INBOX") }
                    let rest = try Self.newest(db, ids, limit: limit).filter { !fired.contains($0) }
                    return try Self.summaries(db, Array((fired + rest).prefix(limit)))
                }
            }
            let labels: [(account: String, label: String)]
            switch mailbox {
            case .inbox, .sent, .drafts, .starred:
                let id = mailbox == .inbox ? "INBOX" : mailbox == .sent ? "SENT"
                    : mailbox == .drafts ? "DRAFT" : "STARRED"
                labels = try Self.accountIDs(db, accountID).map { ($0, id) }
            case .allMail:
                var found: [(key: ThreadKey, latest: Double)] = []
                for account in try Self.accountIDs(db, accountID) {
                    for row in try Row.fetchAll(db, sql: """
                        SELECT thread_id, latest FROM thread WHERE account_id = ? ORDER BY latest DESC LIMIT ?
                        """, arguments: [account, limit]) {
                        found.append((ThreadKey(account, row["thread_id"]), row["latest"]))
                    }
                }
                return try Self.summaries(db, found.sorted { $0.latest > $1.latest }.prefix(limit).map(\.key))
            case .spam, .trash:
                return try Self.binned(db, mailbox.binLabel!, accountID: accountID, limit: limit)
            case .split:
                labels = []
            case .snoozed:
                // One that came back to the inbox is not put away any more.
                let keys = try Row.fetchAll(db, sql: """
                    SELECT s.account_id, s.thread_id FROM snooze s WHERE (?1 IS NULL OR s.account_id = ?1)
                      AND NOT EXISTS (SELECT 1 FROM thread_label l WHERE l.account_id = s.account_id
                        AND l.thread_id = s.thread_id AND l.label_id = 'INBOX')
                    ORDER BY s.wake_at LIMIT ?2
                    """, arguments: [accountID, limit]).map { ThreadKey($0["account_id"], $0["thread_id"]) }
                return try Self.summaries(db, keys)
            case .followUps:
                let keys = try Row.fetchAll(db, sql: """
                    SELECT account_id, thread_id FROM follow_up WHERE (?1 IS NULL OR account_id = ?1)
                      AND thread_id <> '' GROUP BY account_id, thread_id ORDER BY MIN(due) LIMIT ?2
                    """, arguments: [accountID, limit]).map { ThreadKey($0["account_id"], $0["thread_id"]) }
                return try Self.summaries(db, keys)
            // The model lists these from its drafts.
            case .scheduled, .looseEnds:
                return []
            case .company(let domain):
                return try Self.summaries(db, Self.companyKeys(db, domain, accountID: accountID, limit: limit))
            case .review:
                let keys = try Row.fetchAll(db, sql: """
                    SELECT DISTINCT t.account_id, t.thread_id, t.latest FROM ai_review r
                      CROSS JOIN thread t ON t.account_id = r.account_id AND t.thread_id = r.thread_id
                    WHERE ?1 IS NULL OR t.account_id = ?1 ORDER BY t.latest DESC LIMIT ?2
                    """, arguments: [accountID, limit]).map { ThreadKey($0["account_id"], $0["thread_id"]) }
                return try Self.summaries(db, keys)
            case .named(let name):
                // Accounts may spell the same name with different case.
                labels = try Row.fetchAll(db, sql: """
                    SELECT account_id, id, name FROM label
                    WHERE is_system = 0 AND (?1 IS NULL OR account_id = ?1)
                    """, arguments: [accountID])
                    .filter { MailLabel.sameName($0["name"], name) }
                    .map { ($0["account_id"], $0["id"]) }
            }
            return try Self.summaries(db, Self.newest(db, labels, limit: limit))
        }
    }

    /// Every unread thread under a folder or label of this name, not only the listed ones.
    public func unread(named name: String, accountID: String? = nil) throws -> [ThreadKey] {
        try db.read { db in
            let labels = try Row.fetchAll(db, sql: """
                SELECT account_id, id, name FROM label WHERE is_system = 0 AND (?1 IS NULL OR account_id = ?1)
                """, arguments: [accountID])
                .filter { MailLabel.sameName($0["name"], name) }
            return try labels.flatMap { label -> [ThreadKey] in
                let account: String = label["account_id"], id: String = label["id"]
                return try String.fetchAll(db, sql: """
                    SELECT DISTINCT m.thread_id FROM effective_label a
                      JOIN message m ON m.account_id = a.account_id AND m.id = a.message_id
                    WHERE a.account_id = ?1 AND a.label_id = ?2 AND EXISTS (
                      SELECT 1 FROM message u
                        JOIN effective_label r ON r.account_id = u.account_id AND r.message_id = u.id
                      WHERE u.account_id = m.account_id AND u.thread_id = m.thread_id AND r.label_id = 'UNREAD')
                    """, arguments: [account, id]).map { ThreadKey(account, $0) }
            }
        }
    }

    /// One row of the list, wherever the thread is.
    public func summary(_ key: ThreadKey) throws -> ThreadSummary? {
        try db.read { db in try Self.summaries(db, [key]).first }
    }

    public func threads(labelID: String, accountID: String? = nil, limit: Int = 50) throws -> [ThreadSummary] {
        try db.read { db in
            let labels = try Self.accountIDs(db, accountID).map { ($0, labelID) }
            return try Self.summaries(db, Self.newest(db, labels, limit: limit))
        }
    }

    static func accountIDs(_ db: Database, _ only: String?) throws -> [String] {
        try only.map { [$0] } ?? String.fetchAll(db, sql: "SELECT id FROM account")
    }

    /// The newest threads carrying any of the labels. Each label reads at most `limit` index
    /// entries, so the cost does not grow with the mailbox.
    private static func newest(_ db: Database, _ labels: [(account: String, label: String)],
                               limit: Int) throws -> [ThreadKey] {
        let statement = try db.cachedStatement(sql: """
            SELECT thread_id, latest FROM thread_label WHERE account_id = ? AND label_id = ?
            ORDER BY latest DESC LIMIT ?
            """)
        var found: [(key: ThreadKey, latest: Double)] = []
        for (account, label) in labels {
            for row in try Row.fetchAll(statement, arguments: [account, label, limit]) {
                found.append((ThreadKey(account, row["thread_id"]), row["latest"]))
            }
        }
        var seen: Set<ThreadKey> = []
        return Array(found.sorted { $0.latest > $1.latest }.map(\.key).filter { seen.insert($0).inserted }.prefix(limit))
    }

    static func summaries(_ db: Database, _ keys: [ThreadKey]) throws -> [ThreadSummary] {
        let head = try db.cachedStatement(sql: """
            SELECT m.id, m.subject, m.snippet, t.latest, t.total FROM thread t
              CROSS JOIN message m ON m.account_id = t.account_id AND m.id = t.latest_id
            WHERE t.account_id = ? AND t.thread_id = ?
            """)
        let sender = try db.cachedStatement(sql: """
            SELECT name, email FROM participant WHERE account_id = ? AND message_id = ? AND role = 'from'
            """)
        // Most threads have nothing in the bin, and checking each message for it is not free.
        let all = try db.cachedStatement(sql: """
            SELECT p.name, p.email FROM message m CROSS JOIN participant p
              ON p.account_id = m.account_id AND p.message_id = m.id AND p.role = 'from'
            WHERE m.account_id = ? AND m.thread_id = ? ORDER BY m.date
            """)
        let count = try db.cachedStatement(sql: "SELECT COUNT(*) FROM message WHERE account_id = ? AND thread_id = ?")
        let live = try db.cachedStatement(sql: """
            SELECT p.name, p.email FROM message m CROSS JOIN participant p
              ON p.account_id = m.account_id AND p.message_id = m.id AND p.role = 'from'
            WHERE m.account_id = ? AND m.thread_id = ? AND \(ThreadIndex.liveSQL)
            ORDER BY m.date
            """)
        let labelIDs = try db.cachedStatement(sql: """
            SELECT label_id FROM thread_label WHERE account_id = ? AND thread_id = ?
            """)
        let own = try ownAddresses(db)

        return try keys.compactMap { key in
            let thread: StatementArguments = [key.accountID, key.threadID]
            guard let row = try Row.fetchOne(head, arguments: thread) else { return nil }
            let message: String = row["id"]
            let from = try Row.fetchOne(sender, arguments: [key.accountID, message]).map { r -> String in
                let name: String = r["name"]
                return Address.shown(name, r["email"])
            } ?? ""
            var participants: [String] = []
            var peer: (name: String, email: String)?
            let whole = try Int.fetchOne(count, arguments: thread) == row["total"] as Int
            for p in try Row.fetchAll(whole ? all : live, arguments: thread) {
                let name: String = p["name"], email: String = p["email"]
                if peer == nil && own[key.accountID]?.contains(email) != true { peer = (Address.shown(name, email), email) }
                let short = own[key.accountID]?.contains(email) == true ? ThreadSummary.me
                    : String(Address.shown(name, email).split(separator: " ").first ?? "")
                if !participants.contains(short) { participants.append(short) }
            }
            let labels = try String.fetchSet(labelIDs, arguments: thread)
            let latest: Double = row["latest"]
            var summary = ThreadSummary(accountID: key.accountID, threadID: key.threadID, subject: row["subject"],
                                 snippet: row["snippet"], from: from, date: Date(timeIntervalSince1970: latest),
                                 messageCount: row["total"], unread: labels.contains("UNREAD"),
                                 participants: participants, labelIDs: labels)
            summary.peerName = peer?.name
            summary.peerEmail = peer?.email
            return summary
        }
    }

    /// Threads of the trash or of spam, made of the messages there only: the thread index does not
    /// hold them. Gmail empties both after 30 days, so they stay small.
    private static func binned(_ db: Database, _ label: String, accountID: String?,
                               limit: Int) throws -> [ThreadSummary] {
        // What is both counts as trash.
        let messages = """
            FROM effective_label z CROSS JOIN message m ON m.account_id = z.account_id AND m.id = z.message_id
            WHERE z.label_id = ?1 AND NOT EXISTS (SELECT 1 FROM effective_label o WHERE o.account_id = m.account_id
              AND o.message_id = m.id AND (o.label_id = 'DRAFT' OR (?1 = 'SPAM' AND o.label_id = 'TRASH')))
            """
        let threads = try Row.fetchAll(db, sql: """
            SELECT m.account_id, m.thread_id, MAX(m.date) AS latest \(messages)
              AND (?2 IS NULL OR m.account_id = ?2)
            GROUP BY m.account_id, m.thread_id ORDER BY latest DESC LIMIT ?3
            """, arguments: [label, accountID, limit])
        return try binSummaries(db, threads.map { ThreadKey($0["account_id"], $0["thread_id"]) }, label)
    }

    /// Rows made of the messages of the bin only.
    static func binSummaries(_ db: Database, _ keys: [ThreadKey], _ label: String) throws -> [ThreadSummary] {
        let own = try ownAddresses(db)
        return try keys.compactMap { key in
            // From the thread's messages: starting at the label would walk the whole bin for each row.
            let ids = try String.fetchAll(db, sql: """
                SELECT m.id FROM message m WHERE m.account_id = ?2 AND m.thread_id = ?3
                  AND EXISTS (SELECT 1 FROM effective_label z WHERE z.account_id = m.account_id
                    AND z.message_id = m.id AND z.label_id = ?1)
                  AND NOT EXISTS (SELECT 1 FROM effective_label o WHERE o.account_id = m.account_id
                    AND o.message_id = m.id AND (o.label_id = 'DRAFT' OR (?1 = 'SPAM' AND o.label_id = 'TRASH')))
                ORDER BY m.date, m.id
                """, arguments: [label, key.accountID, key.threadID])
            let all = try ids.compactMap { try message(db, key.accountID, $0, bodies: false) }
            guard let last = all.last else { return nil }
            var participants: [String] = []
            var peer: Address?
            for from in all.compactMap({ $0.participants[.from]?.first }) {
                let name = from.shown
                let mine = own[key.accountID]?.contains(from.email) == true
                if peer == nil && !mine { peer = Address(name: name, email: from.email) }
                let short = mine ? ThreadSummary.me : String(name.split(separator: " ").first ?? "")
                if !participants.contains(short) { participants.append(short) }
            }
            let labels = all.reduce(into: Set<String>()) { $0.formUnion($1.labelIDs) }
            let from = last.participants[.from]?.first
            var summary = ThreadSummary(accountID: key.accountID, threadID: key.threadID, subject: last.subject,
                                        snippet: last.snippet,
                                        from: from.map { $0.shown } ?? "", date: last.date,
                                        messageCount: all.count, unread: labels.contains("UNREAD"),
                                        participants: participants, labelIDs: labels)
            summary.peerName = peer?.name
            summary.peerEmail = peer?.email
            return summary
        }
    }

    /// Unread threads in the inbox.
    public func unreadThreadCount(accountID: String? = nil) throws -> Int {
        try db.read { db in
            try Int.fetchOne(db, sql: """
                SELECT TOTAL(total) FROM label_unread WHERE label_id = 'INBOX' AND (?1 IS NULL OR account_id = ?1)
                """, arguments: [accountID]) ?? 0
        }
    }

    /// Unread threads per label, keyed by the lower-cased name so that accounts add up.
    public func unreadCountsByLabel(accountID: String? = nil) throws -> [String: Int] {
        try db.read { db in
            var counts: [String: Int] = [:]
            for row in try Row.fetchAll(db, sql: """
                SELECT l.name AS name, c.total AS total FROM label_unread c
                  CROSS JOIN label l ON l.account_id = c.account_id AND l.id = c.label_id
                WHERE c.total > 0 AND l.is_system = 0 AND (?1 IS NULL OR c.account_id = ?1)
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

    /// Messages of a thread as the trash or spam shows it. Every other reader uses `thread(_:)`.
    public func thread(_ key: ThreadKey, in bin: Mailbox) throws -> [Message] {
        guard let label = bin.binLabel else { return try thread(key) }
        return try messageIDs(key).compactMap { try message(key.accountID, $0) }.filter {
            $0.labelIDs.contains(label) && !$0.labelIDs.contains("DRAFT")
                && (label == "TRASH" || !$0.labelIDs.contains("TRASH"))
        }
    }

    /// Whether message `m` carries a calendar part. Rows of an earlier build have no method stored.
    private static let calendarMail = """
        (m.calendar_method <> '' OR EXISTS (SELECT 1 FROM attachment a WHERE a.account_id = m.account_id
          AND a.message_id = m.id AND (a.mime_type IN ('text/calendar', 'application/ics') OR a.filename LIKE '%.ics')))
        """

    /// Calendar mail from any of `senders`, sent no later than `date`, those of `threadID` first and
    /// then the newest. Spam is left out.
    public func calendarMail(_ accountID: String, from senders: [String], before date: Date, threadID: String,
                             excluding messageID: String, limit: Int = 12) throws -> [String] {
        guard !senders.isEmpty else { return [] }
        let marks = databaseQuestionMarks(count: senders.count)
        var values: [any DatabaseValueConvertible] = [accountID]
        values += senders.map { $0.lowercased() } as [any DatabaseValueConvertible]
        values += [messageID, date.timeIntervalSince1970, threadID, limit] as [any DatabaseValueConvertible]
        return try db.read { db in
            try String.fetchAll(db, sql: """
                SELECT m.id FROM participant p JOIN message m ON m.account_id = p.account_id AND m.id = p.message_id
                WHERE p.account_id = ? AND p.email IN (\(marks)) AND p.role = 'from' AND m.id <> ? AND m.date <= ?
                  AND NOT EXISTS (SELECT 1 FROM effective_label l WHERE l.account_id = m.account_id
                    AND l.message_id = m.id AND l.label_id = 'SPAM')
                  AND \(Self.calendarMail) AND m.calendar_method IN ('', 'REQUEST', 'PUBLISH')
                GROUP BY m.id ORDER BY m.thread_id = ? DESC, m.date DESC LIMIT ?
                """, arguments: StatementArguments(values))
        }
    }

    /// The calendar mail of each thread that has some, newest first, with its latest message of any kind.
    public func calendarThreads(_ keys: [ThreadKey]) throws -> [ThreadKey: (latest: String, mail: [String])] {
        try db.read { db in
            var result: [ThreadKey: (latest: String, mail: [String])] = [:]
            let statement = try db.cachedStatement(sql: """
                SELECT m.id, \(Self.calendarMail) AS calendar,
                  EXISTS (SELECT 1 FROM effective_label l WHERE l.account_id = m.account_id
                    AND l.message_id = m.id AND l.label_id = 'UNREAD') AS unread
                FROM message m WHERE m.account_id = ? AND m.thread_id = ? ORDER BY m.date DESC, m.id DESC LIMIT 20
                """)
            for key in keys {
                var latest: String?, mail: [String] = [], any = false
                for row in try Row.fetchAll(statement, arguments: [key.accountID, key.threadID]) {
                    let id: String = row["id"], calendar: Bool = row["calendar"], unread: Bool = row["unread"]
                    // Newest first: the latest message, then whatever else is unread or a calendar mail.
                    if latest == nil { latest = id }
                    if calendar || unread { mail.append(id) }
                    any = any || calendar
                }
                if let latest, any { result[key] = (latest, mail) }
            }
            return result
        }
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
                      remove: Set<String> = [], source: ChangeSource? = nil,
                      batch: String = UUID().uuidString) throws -> [LabelChange] {
        try write { db in
            try Self.change(db, accountID, messageIDs, add: add, remove: remove, source: source, batch: batch)
        }
    }

    static func change(_ db: Database, _ accountID: String, _ messageIDs: [String], add: Set<String>,
                       remove: Set<String>, source: ChangeSource?, batch: String) throws -> [LabelChange] {
        var changes: [LabelChange] = []
        for id in messageIDs {
            guard try Int.fetchOne(db.cachedStatement(sql: "SELECT 1 FROM message WHERE account_id = ? AND id = ?"),
                                   arguments: [accountID, id]) != nil else { continue }
            let current = try String.fetchSet(db.cachedStatement(sql: """
                SELECT label_id FROM effective_label WHERE account_id = ? AND message_id = ?
                """), arguments: [accountID, id])
            let added = add.subtracting(current), removed = remove.intersection(current)
            if added.isEmpty && removed.isEmpty { continue }
            try queue(db, accountID, id, add: added, remove: removed)
            changes.append(LabelChange(accountID: accountID, messageID: id, added: added, removed: removed))
        }
        // The line is written with the change, so no sync comes between them.
        if let source { try record(db, changes, source: source, batch: batch) }
        return changes
    }

    /// One message deleted since must not keep the others from coming back.
    static func present(_ db: Database, _ changes: [LabelChange]) throws -> [LabelChange] {
        let there = try db.cachedStatement(sql: "SELECT 1 FROM message WHERE account_id = ? AND id = ?")
        return try changes.filter { try Int.fetchOne(there, arguments: [$0.accountID, $0.messageID]) != nil }
    }

    static func noteReturn(_ db: Database, _ accountID: String, _ messageID: String) throws {
        try db.cachedStatement(sql: """
            INSERT OR REPLACE INTO inbox_return (account_id, thread_id, at) SELECT account_id, thread_id, ?3 FROM message WHERE account_id = ?1 AND id = ?2
            """).execute(arguments: [accountID, messageID, Date().timeIntervalSince1970])
    }

    public func revert(_ changes: [LabelChange]) throws {
        try write { db in
            let changes = try Self.present(db, changes)
            for c in changes { try Self.queue(db, c.accountID, c.messageID, add: c.removed, remove: c.added) }
            // An undo is the user's own word on where the thread belongs.
            try Self.record(db, changes.map {
                LabelChange(accountID: $0.accountID, messageID: $0.messageID, added: $0.removed, removed: $0.added)
            }, source: .user)
        }
    }

    /// Stores a message Gmail's search found, unless a sync has stored it meanwhile. While a full sync runs it is marked as not yet
    /// listed, so that the listing still fetches its body.
    func saveFound(_ accountID: String, _ message: Message) throws {
        try write { db in
            // Writing over it would mark it as not listed again, and it would be deleted.
            guard try Int.fetchOne(db, sql: "SELECT 1 FROM message WHERE account_id = ? AND id = ?",
                                   arguments: [accountID, message.id]) == nil else { return }
            let generation = try Int.fetchOne(db, sql: """
                SELECT generation - (full_start_history_id IS NOT NULL) FROM sync_state WHERE account_id = ?
                """, arguments: [accountID]) ?? 0
            try Self.upsert(db, accountID, message, generation)
        }
    }

    /// Which of these are stored without a body.
    func headersOnly(_ accountID: String, among ids: [String]) throws -> Set<String> {
        try db.read { db in
            var found: Set<String> = []
            let statement = try db.makeStatement(sql: """
                SELECT 1 FROM message WHERE account_id = ? AND id = ? AND body_text IS NULL AND body_html IS NULL
                """)
            for id in ids where try Int.fetchOne(statement, arguments: [accountID, id]) != nil { found.insert(id) }
            return found
        }
    }

    /// Stores a message fetched outside the sync loop.
    public func save(_ accountID: String, _ message: Message) throws {
        try write { db in
            let generation = try Int.fetchOne(db, sql: "SELECT generation FROM sync_state WHERE account_id = ?",
                                              arguments: [accountID]) ?? 0
            try Self.upsert(db, accountID, message, generation)
        }
    }

    public func addLabel(_ accountID: String, _ label: MailLabel) throws {
        try write { db in
            try db.execute(sql: """
                INSERT OR REPLACE INTO label (account_id, id, name, is_system, kind, local) VALUES (?, ?, ?, ?, ?, ?)
                """, arguments: [accountID, label.id, label.name, label.isSystem, label.kind.rawValue, label.isLocal])
        }
    }

    /// Drops a change the server will never accept, so it cannot block the queue.
    public func reject(_ accountID: String, _ change: PendingChange, reason: String) throws {
        try write { db in
            try db.execute(sql: "DELETE FROM pending_label WHERE account_id = ? AND message_id = ? AND seq <= ?",
                           arguments: [accountID, change.messageID, change.throughSequence])
            try db.execute(sql: "INSERT INTO push_failure (account_id, message_id, reason) VALUES (?, ?, ?)",
                           arguments: [accountID, change.messageID, reason])
        }
    }

    /// Returns recorded failures once.
    public func takePushFailures() throws -> [PushFailure] {
        // Asked on every refresh of the window, which must not wait for the writer to learn of nothing.
        guard try db.read({ db in try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM push_failure)") }) == true
        else { return [] }
        return try write { db in
            let failures = try Row.fetchAll(db, sql: "SELECT * FROM push_failure ORDER BY id").map {
                PushFailure(messageID: $0["message_id"], reason: $0["reason"])
            }
            try db.execute(sql: "DELETE FROM push_failure")
            return failures
        }
    }
}
