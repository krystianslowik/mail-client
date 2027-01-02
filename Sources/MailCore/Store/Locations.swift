import Foundation
import GRDB

/// For providers whose server ids change (IMAP) or whose threads are made here. Gmail uses none of it.

public enum MailboxRole: String, Sendable {
    case inbox, sent, drafts, trash, spam, archive
    case other = ""
}

public struct ServerMailbox: Sendable, Equatable {
    /// The path (IMAP) or folder id (Graph).
    public var id: String
    public var name: String
    public var role: MailboxRole
    public var delimiter = ""
    public var uidValidity: Int64 = 0
    public var uidNext: Int64 = 0
    public var highestModSeq: Int64 = 0
    /// Opaque, e.g. a delta link. Written by `ChangeSet.mailboxCursors`.
    public var cursor: String?
    /// Where an unfinished listing of this mailbox stands.
    public var pageToken: String?

    public init(id: String, name: String, role: MailboxRole = .other) {
        self.id = id
        self.name = name
        self.role = role
    }
}

public struct ServerLocation: Sendable, Equatable {
    public var mailboxID: String
    /// IMAP: UIDVALIDITY and UID. Zero elsewhere.
    public var uidValidity: Int64 = 0
    public var uid: Int64 = 0
    /// Graph: the server's id. Empty for IMAP.
    public var remoteID = ""
    public var changeKey = ""
    public var flags = ""

    public init(mailboxID: String, uidValidity: Int64 = 0, uid: Int64 = 0, remoteID: String = "",
                changeKey: String = "", flags: String = "") {
        self.mailboxID = mailboxID
        self.uidValidity = uidValidity
        self.uid = uid
        self.remoteID = remoteID
        self.changeKey = changeKey
        self.flags = flags
    }
}

extension MailStore {
    public func mailboxes(_ accountID: String) throws -> [ServerMailbox] {
        try db.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM mailbox WHERE account_id = ? ORDER BY id",
                             arguments: [accountID]).map {
                var box = ServerMailbox(id: $0["id"], name: $0["name"], role: MailboxRole(rawValue: $0["role"]) ?? .other)
                box.delimiter = $0["delimiter"]
                box.uidValidity = $0["uid_validity"]
                box.uidNext = $0["uid_next"]
                box.highestModSeq = $0["highest_modseq"]
                box.cursor = $0["cursor"]
                box.pageToken = $0["page_token"]
                return box
            }
        }
    }

    public func saveMailbox(_ accountID: String, _ box: ServerMailbox) throws {
        try write { db in
            try db.execute(sql: """
                INSERT OR REPLACE INTO mailbox (account_id, id, name, role, delimiter, uid_validity, uid_next,
                  highest_modseq, cursor, page_token) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, arguments: [accountID, box.id, box.name, box.role.rawValue, box.delimiter, box.uidValidity,
                                 box.uidNext, box.highestModSeq, box.cursor, box.pageToken])
        }
    }

    /// Its messages are then nowhere unless they are elsewhere too.
    public func removeMailbox(_ accountID: String, _ id: String) throws {
        try write { db in
            try db.execute(sql: "DELETE FROM message_location WHERE account_id = ? AND mailbox_id = ?",
                           arguments: [accountID, id])
            try db.execute(sql: "DELETE FROM mailbox WHERE account_id = ? AND id = ?", arguments: [accountID, id])
        }
    }

    /// The local id of what the server has at `location`, noting the place. A message seen before
    /// under the same Message-ID, and not already in this mailbox (under this UIDVALIDITY), is the same one: that is how a
    /// move or a new UIDVALIDITY keeps its id. Otherwise a new id is made.
    public func localID(_ accountID: String, at location: ServerLocation, messageID header: String,
                        gone: Set<Int64> = []) throws -> String {
        try write { db in
            let key: StatementArguments = [accountID, location.mailboxID, location.uidValidity, location.uid,
                                           location.remoteID]
            var id = try String.fetchOne(db, sql: """
                SELECT message_id FROM message_location WHERE account_id = ? AND mailbox_id = ? AND uid_validity = ?
                  AND uid = ? AND remote_id = ?
                """, arguments: key)
            if id == nil && !header.isEmpty {
                // A place the mailbox no longer holds does not count: it left and came back.
                let left = gone.isEmpty ? "" : " AND l.uid NOT IN (\(gone.map(String.init).joined(separator: ",")))"
                id = try String.fetchOne(db, sql: """
                    SELECT c.id FROM (
                      SELECT message_id AS id FROM message_location
                        WHERE account_id = ?1 AND rfc_id = ?2 AND rfc_id <> ''
                      UNION SELECT id FROM message
                        WHERE account_id = ?1 AND message_id_header = ?2 AND message_id_header <> ''
                    ) c WHERE NOT EXISTS (SELECT 1 FROM message_location l
                      WHERE l.account_id = ?1 AND l.message_id = c.id AND l.mailbox_id = ?3 AND l.uid_validity = ?4\(left)) LIMIT 1
                    """, arguments: [accountID, header, location.mailboxID, location.uidValidity])
            }
            let found = id ?? UUID().uuidString
            try Self.note(db, accountID, found, location, header)
            return found
        }
    }

    /// Another place of a message already known, e.g. where a move put it (`COPYUID`).
    public func setLocation(_ accountID: String, _ messageID: String, at location: ServerLocation) throws {
        try write { db in
            let header = try String.fetchOne(db, sql: "SELECT message_id_header FROM message WHERE account_id = ? AND id = ?",
                                             arguments: [accountID, messageID]) ?? ""
            try Self.note(db, accountID, messageID, location, header)
        }
    }

    private static func note(_ db: Database, _ accountID: String, _ messageID: String, _ location: ServerLocation,
                             _ header: String) throws {
        try db.execute(sql: """
            INSERT OR REPLACE INTO message_location
              (account_id, message_id, mailbox_id, uid_validity, uid, remote_id, change_key, flags, rfc_id)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, arguments: [accountID, messageID, location.mailboxID, location.uidValidity, location.uid,
                             location.remoteID, location.changeKey, location.flags, header])
    }

    public func locations(_ accountID: String, _ messageID: String) throws -> [ServerLocation] {
        try db.read { db in
            try Row.fetchAll(db, sql: """
                SELECT * FROM message_location WHERE account_id = ? AND message_id = ? ORDER BY mailbox_id, uid
                """, arguments: [accountID, messageID]).map(Self.location)
        }
    }

    /// The folder a message was thrown away from, which undoing it needs, also after a restart.
    func setOrigin(_ accountID: String, _ messageID: String, _ mailbox: String) throws {
        try write { db in
            try db.execute(sql: """
                INSERT OR REPLACE INTO binned_from (account_id, message_id, mailbox_id)
                SELECT account_id, id, ?3 FROM message WHERE account_id = ?1 AND id = ?2
                """, arguments: [accountID, messageID, mailbox])
        }
    }

    func origin(_ accountID: String, _ messageID: String) throws -> String? {
        try db.read { db in
            try String.fetchOne(db, sql: "SELECT mailbox_id FROM binned_from WHERE account_id = ? AND message_id = ?",
                                arguments: [accountID, messageID])
        }
    }

    /// Everything known in one mailbox, to compare with what it holds now.
    public func locations(_ accountID: String, mailbox: String) throws -> [(messageID: String, location: ServerLocation)] {
        try db.read { db in
            try Row.fetchAll(db, sql: """
                SELECT * FROM message_location WHERE account_id = ? AND mailbox_id = ? ORDER BY uid
                """, arguments: [accountID, mailbox]).map { ($0["message_id"], Self.location($0)) }
        }
    }

    /// The server labels stored for every message of one mailbox, without what is queued here.
    public func serverLabels(_ accountID: String, mailbox: String) throws -> [String: Set<String>] {
        try db.read { db in
            var labels: [String: Set<String>] = [:]
            for row in try Row.fetchAll(db, sql: """
                SELECT l.message_id, ml.label_id FROM message_location l
                JOIN message m ON m.account_id = l.account_id AND m.id = l.message_id
                LEFT JOIN message_label ml ON ml.account_id = l.account_id AND ml.message_id = l.message_id
                WHERE l.account_id = ? AND l.mailbox_id = ?
                """, arguments: [accountID, mailbox]) {
                let id: String = row[0]
                labels[id, default: []].formUnion((row[1] as String?).map { [$0] } ?? [])
            }
            return labels
        }
    }

    private static func location(_ row: Row) -> ServerLocation {
        ServerLocation(mailboxID: row["mailbox_id"], uidValidity: row["uid_validity"], uid: row["uid"],
                       remoteID: row["remote_id"], changeKey: row["change_key"], flags: row["flags"])
    }

    /// Forgets places. Returns the ids now nowhere. A move shows as one of these until the new
    /// place is seen, so report them deleted only after every mailbox has been looked at
    /// (`unlocated(_:among:)`).
    @discardableResult
    public func removeLocations(_ accountID: String, _ locations: [ServerLocation]) throws -> Set<String> {
        try write { db in
            var touched: Set<String> = []
            for l in locations {
                let key: StatementArguments = [accountID, l.mailboxID, l.uidValidity, l.uid, l.remoteID]
                let condition = "account_id = ? AND mailbox_id = ? AND uid_validity = ? AND uid = ? AND remote_id = ?"
                if let id = try String.fetchOne(db, sql: "SELECT message_id FROM message_location WHERE \(condition)",
                                                arguments: key) { touched.insert(id) }
                try db.execute(sql: "DELETE FROM message_location WHERE \(condition)", arguments: key)
            }
            return try Self.unlocated(db, accountID, touched)
        }
    }

    /// Every stored message that is nowhere. Unlike what `removeLocations` returns, this also
    /// finds those of a run that failed before it was stored.
    public func unlocated(_ accountID: String) throws -> Set<String> {
        try db.read { db in
            try String.fetchSet(db, sql: """
                SELECT id FROM message m WHERE account_id = ? AND NOT EXISTS (SELECT 1 FROM message_location l
                  WHERE l.account_id = m.account_id AND l.message_id = m.id)
                """, arguments: [accountID])
        }
    }

    public func unlocated(_ accountID: String, among ids: Set<String>) throws -> Set<String> {
        try db.read { db in try Self.unlocated(db, accountID, ids) }
    }

    private static func unlocated(_ db: Database, _ accountID: String, _ ids: Set<String>) throws -> Set<String> {
        try ids.filter {
            try Int.fetchOne(db.cachedStatement(sql: """
                SELECT 1 FROM message_location WHERE account_id = ? AND message_id = ?
                """), arguments: [accountID, $0]) == nil
        }
    }

    /// The thread of a message, from Message-ID, References and In-Reply-To, never the subject.
    /// `fallback` (the local id) names a new thread. A message that joins two threads merges them,
    /// which happens when a parent arrives after its answers.
    public func threadID(_ accountID: String, messageID header: String, references: String, inReplyTo: String = "",
                         fallback: String) throws -> String {
        let ids = Self.messageIDs(in: [header, inReplyTo, references])
        guard !ids.isEmpty else { return fallback }
        return try write { db in
            var threads: [String] = []
            for id in ids {
                if let thread = try String.fetchOne(db, sql: "SELECT thread_id FROM thread_ref WHERE account_id = ? AND rfc_id = ?",
                                                    arguments: [accountID, id]), !threads.contains(thread) {
                    threads.append(thread)
                }
            }
            // The longest stays, so that the fewest rows move.
            var sizes: [String: Int] = [:]
            for thread in threads {
                sizes[thread] = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM message WHERE account_id = ? AND thread_id = ?",
                                                 arguments: [accountID, thread]) ?? 0
            }
            let kept = threads.max { (sizes[$0]!, $1) < (sizes[$1]!, $0) } ?? fallback
            for other in threads where other != kept {
                for table in ["message", "thread_ref", "draft", "ai_review", "change_log", "follow_up"] {
                    try db.execute(sql: "UPDATE OR REPLACE \(table) SET thread_id = ? WHERE account_id = ? AND thread_id = ?",
                                   arguments: [kept, accountID, other])
                }
                try db.execute(sql: "UPDATE OR IGNORE snooze SET thread_id = ? WHERE account_id = ? AND thread_id = ?",
                               arguments: [kept, accountID, other])
                try db.execute(sql: "DELETE FROM snooze WHERE account_id = ? AND thread_id = ?", arguments: [accountID, other])
            }
            for id in ids {
                try db.execute(sql: "INSERT OR REPLACE INTO thread_ref VALUES (?, ?, ?)", arguments: [accountID, id, kept])
            }
            return kept
        }
    }

    /// The `<...>` tokens of header values.
    static func messageIDs(in headers: [String]) -> [String] {
        var found: [String] = []
        for header in headers {
            for piece in header.split(separator: "<").dropFirst(header.hasPrefix("<") ? 0 : 1) {
                guard let end = piece.firstIndex(of: ">"), end != piece.startIndex else { continue }
                let id = "<" + piece[..<end] + ">"
                if !found.contains(id) { found.append(id) }
            }
        }
        return found
    }
}
