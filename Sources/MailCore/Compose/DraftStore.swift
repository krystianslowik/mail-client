import Foundation
import GRDB

public enum DraftError: Error, Equatable {
    /// Someone else changed the draft since it was read.
    case stale(current: Int)
    case missing
    /// Already on its way.
    case notEditable
    case tooLarge
}

private struct Recipients: Codable {
    var to: [[String]]
    var cc: [[String]]
    var bcc: [[String]]
}

extension MailStore {
    /// Gmail's limit for attachments of one message.
    public static let attachmentLimit = 25 * 1024 * 1024

    private static func pack(_ list: [Address]) -> [[String]] { list.map { [$0.name, $0.email] } }
    private static func unpack(_ list: [[String]]) -> [Address] { list.map { Address(name: $0[0], email: $0[1]) } }

    private static func draft(_ db: Database, _ row: Row) throws -> Draft {
        let people = try JSONDecoder().decode(Recipients.self, from: Data((row["recipients"] as String).utf8))
        var draft = Draft(id: row["id"], accountID: row["account_id"], threadID: row["thread_id"],
                          to: unpack(people.to), cc: unpack(people.cc), bcc: unpack(people.bcc),
                          subject: row["subject"], body: row["body"], quote: row["quote"],
                          inReplyTo: row["in_reply_to"], references: row["reference_ids"])
        draft.rfcMessageID = row["rfc_message_id"]
        draft.gmailDraftID = row["gmail_draft_id"]
        draft.gmailMessageID = row["gmail_message_id"]
        draft.state = Draft.State(rawValue: row["state"]) ?? .editing
        draft.sendAt = (row["send_at"] as Double?).map(Date.init(timeIntervalSince1970:))
        draft.error = row["error"]
        draft.workerJob = row["worker_job"]
        draft.version = row["version"]
        draft.syncedVersion = row["synced_version"]
        draft.updated = Date(timeIntervalSince1970: row["updated"])
        draft.awaiting = row["awaiting"]
        draft.followUp = FollowUpDelay(code: row["follow_up"])
        draft.followUpFrom = row["follow_up_from"]
        draft.sender = row["sender"]
        draft.files = try Row.fetchAll(db, sql: """
            SELECT id, filename, mime_type, length(data) AS size FROM draft_attachment WHERE draft_id = ? ORDER BY id
            """, arguments: [draft.id]).map {
            Draft.File(id: $0["id"], filename: $0["filename"], mimeType: $0["mime_type"], size: $0["size"])
        }
        return draft
    }

    public func draft(_ id: String) throws -> Draft? {
        try db.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM draft WHERE id = ?", arguments: [id]).map { try Self.draft(db, $0) }
        }
    }

    /// Newest first. nil account means all accounts.
    public func drafts(accountID: String? = nil) throws -> [Draft] {
        try db.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM draft WHERE ?1 IS NULL OR account_id = ?1 ORDER BY updated DESC",
                             arguments: [accountID]).map { try Self.draft(db, $0) }
        }
    }

    /// Writes the content. With `expected`, refuses to overwrite a newer version.
    @discardableResult
    public func saveDraft(_ draft: Draft, expected: Int? = nil) throws -> Draft {
        let recipients = String(decoding: try JSONEncoder().encode(Recipients(
            to: Self.pack(draft.to), cc: Self.pack(draft.cc), bcc: Self.pack(draft.bcc))), as: UTF8.self)
        try write { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM draft WHERE id = ?", arguments: [draft.id]) else {
                if expected != nil { throw DraftError.missing }
                try db.execute(sql: """
                    INSERT INTO draft (id, account_id, thread_id, recipients, subject, body, quote, in_reply_to,
                      reference_ids, rfc_message_id, gmail_draft_id, gmail_message_id, synced_version, updated,
                      follow_up, follow_up_from, sender)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """, arguments: [draft.id, draft.accountID, draft.threadID, recipients, draft.subject, draft.body,
                                     draft.quote, draft.inReplyTo, draft.references, draft.rfcMessageID,
                                     draft.gmailDraftID, draft.gmailMessageID, draft.syncedVersion,
                                     Date().timeIntervalSince1970, draft.followUp?.code ?? "", draft.followUpFrom, draft.sender])
                return
            }
            let old = try Self.draft(db, row)
            if let expected, expected != old.version { throw DraftError.stale(current: old.version) }
            guard old.state == .editing || old.state == .failed else { throw DraftError.notEditable }
            guard old.accountID != draft.accountID || old.sender != draft.sender || old.to != draft.to || old.cc != draft.cc || old.bcc != draft.bcc
                    || old.subject != draft.subject || old.body != draft.body || old.quote != draft.quote else { return }
            // Another sender means another mailbox: the copy in the old one is removed.
            if old.accountID != draft.accountID {
                if let remote = old.gmailDraftID { try Self.forget(db, old.accountID, remote, old.gmailMessageID) }
                try db.execute(sql: "UPDATE draft SET gmail_draft_id = NULL, gmail_message_id = NULL, thread_id = NULL WHERE id = ?",
                               arguments: [draft.id])
            }
            try db.execute(sql: """
                UPDATE draft SET account_id = ?, sender = ?, recipients = ?, subject = ?, body = ?, quote = ?, version = version + 1,
                  state = 'editing', error = NULL, updated = ? WHERE id = ?
                """, arguments: [draft.accountID, draft.sender, recipients, draft.subject, draft.body, draft.quote,
                                 Date().timeIntervalSince1970, draft.id])
        }
        guard let saved = try self.draft(draft.id) else { throw DraftError.missing }
        return saved
    }

    public func attach(_ draftID: String, filename: String, mimeType: String, data: Data) throws {
        try write { db in
            let used = try Int.fetchOne(db, sql: "SELECT COALESCE(SUM(length(data)), 0) FROM draft_attachment WHERE draft_id = ?",
                                        arguments: [draftID]) ?? 0
            guard used + data.count <= Self.attachmentLimit else { throw DraftError.tooLarge }
            try db.execute(sql: "INSERT INTO draft_attachment (draft_id, filename, mime_type, data) VALUES (?, ?, ?, ?)",
                           arguments: [draftID, filename, mimeType, data])
            try db.execute(sql: "UPDATE draft SET version = version + 1 WHERE id = ?", arguments: [draftID])
        }
    }

    /// Marks a draft as waiting for the attachments of a message; nil gives up on them.
    public func setAwaiting(_ draftID: String, _ messageID: String?) throws {
        try write { db in
            try db.execute(sql: "UPDATE draft SET awaiting = ? WHERE id = ?", arguments: [messageID, draftID])
        }
    }

    /// All of them or none. Nothing happens if the draft no longer waits, so a late download adds no copies.
    public func attachAwaited(_ draftID: String, _ files: [(filename: String, mimeType: String, data: Data)]) throws {
        try write { db in
            guard try String.fetchOne(db, sql: "SELECT awaiting FROM draft WHERE id = ?", arguments: [draftID]) != nil
            else { return }
            let used = try Int.fetchOne(db, sql: "SELECT COALESCE(SUM(length(data)), 0) FROM draft_attachment WHERE draft_id = ?",
                                        arguments: [draftID]) ?? 0
            guard files.reduce(used, { $0 + $1.data.count }) <= Self.attachmentLimit else { throw DraftError.tooLarge }
            for file in files {
                try db.execute(sql: "INSERT INTO draft_attachment (draft_id, filename, mime_type, data) VALUES (?, ?, ?, ?)",
                               arguments: [draftID, file.filename, file.mimeType, file.data])
            }
            try db.execute(sql: "UPDATE draft SET awaiting = NULL, version = version + 1 WHERE id = ?", arguments: [draftID])
        }
    }

    public func detach(_ draftID: String, file: Int64) throws {
        try write { db in
            try db.execute(sql: "DELETE FROM draft_attachment WHERE draft_id = ? AND id = ?", arguments: [draftID, file])
            try db.execute(sql: "UPDATE draft SET version = version + 1 WHERE id = ?", arguments: [draftID])
        }
    }

    public func fileData(_ file: Int64) throws -> Data {
        try db.read { db in
            try Data.fetchOne(db, sql: "SELECT data FROM draft_attachment WHERE id = ?", arguments: [file]) ?? Data()
        }
    }

    /// Queues the removal of Gmail's copy and hides its message at once.
    private static func forget(_ db: Database, _ accountID: String, _ remote: String, _ message: String?) throws {
        try db.execute(sql: "INSERT OR IGNORE INTO draft_deletion VALUES (?, ?)", arguments: [accountID, remote])
        if let message {
            try db.execute(sql: "DELETE FROM message WHERE account_id = ? AND id = ?", arguments: [accountID, message])
        }
    }

    public func discardDraft(_ id: String) throws {
        try write { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM draft WHERE id = ?", arguments: [id]) else { return }
            guard (row["state"] as String) != Draft.State.sending.rawValue else { throw DraftError.notEditable }
            if let remote: String = row["gmail_draft_id"] {
                try Self.forget(db, row["account_id"], remote, row["gmail_message_id"])
            }
            try db.execute(sql: "DELETE FROM draft WHERE id = ?", arguments: [id])
        }
    }

    // MARK: Sending

    public func queueSend(_ id: String, at: Date) throws {
        try write { db in
            try db.execute(sql: """
                UPDATE draft SET state = 'queued', send_at = ?, error = NULL
                WHERE id = ? AND state IN ('editing', 'failed') AND awaiting IS NULL
                """, arguments: [at.timeIntervalSince1970, id])
            guard db.changesCount == 1 else { throw DraftError.notEditable }
        }
    }

    /// Another time for a waiting message. False when it is no longer waiting.
    public func reschedule(_ id: String, at: Date) throws -> Bool {
        try write { db in
            try db.execute(sql: "UPDATE draft SET send_at = ? WHERE id = ? AND state = 'queued' AND worker_job IS NULL",
                           arguments: [at.timeIntervalSince1970, id])
            return db.changesCount == 1
        }
    }

    /// False when it is too late.
    public func cancelSend(_ id: String) throws -> Bool {
        try write { db in
            try db.execute(sql: "UPDATE draft SET state = 'editing', send_at = NULL WHERE id = ? AND state = 'queued' AND worker_job IS NULL",
                           arguments: [id])
            return db.changesCount == 1
        }
    }

    /// Takes a due draft for sending. Only one caller gets true, also across processes.
    func claimSend(_ id: String, now: Date) throws -> Bool {
        try write { db in
            try db.execute(sql: """
                UPDATE draft SET state = 'sending', claimed_at = ? WHERE id = ? AND state = 'queued' AND send_at <= ? AND worker_job IS NULL
                """, arguments: [now.timeIntervalSince1970, id, now.timeIntervalSince1970])
            return db.changesCount == 1
        }
    }

    /// Sends whose answer never came and whose request has surely ended.
    func unresolvedSends(_ accountID: String, before: Date) throws -> [String] {
        try db.read { db in
            try String.fetchAll(db, sql: """
                SELECT id FROM draft WHERE account_id = ? AND state = 'sending' AND claimed_at < ?
                """, arguments: [accountID, before.timeIntervalSince1970])
        }
    }

    public func nextSend() throws -> Date? {
        try db.read { db in
            try Double.fetchOne(db, sql: "SELECT MIN(send_at) FROM draft WHERE state = 'queued'")
                .map(Date.init(timeIntervalSince1970:))
        }
    }

    func setSendState(_ id: String, _ state: Draft.State, error: String? = nil) throws {
        try write { db in
            try db.execute(sql: "UPDATE draft SET state = ?, error = ? WHERE id = ?",
                           arguments: [state.rawValue, error, id])
        }
    }

    /// `at` is when it went out, which a wait for the answer counts from.
    func sent(_ id: String, at: Date = Date()) throws {
        try write { db in
            if let row = try Row.fetchOne(db, sql: "SELECT * FROM draft WHERE id = ?", arguments: [id]) {
                try Self.armFollowUp(db, try Self.draft(db, row), at: at)
            }
            if let row = try Row.fetchOne(db, sql: "SELECT account_id, gmail_message_id FROM draft WHERE id = ?", arguments: [id]),
               let message: String = row["gmail_message_id"] {
                try db.execute(sql: "DELETE FROM message WHERE account_id = ? AND id = ?",
                               arguments: [row["account_id"] as String, message])
            }
            try db.execute(sql: "DELETE FROM draft WHERE id = ?", arguments: [id])
        }
    }

    // MARK: Gmail copies

    /// Drafts whose content Gmail does not have yet.
    func dirtyDrafts(_ accountID: String) throws -> [Draft] {
        try drafts(accountID: accountID).filter { $0.state == .editing && $0.version > $0.syncedVersion && !$0.isBlank
            // Without the files it waits for, the copy would replace one that has them.
            && $0.awaiting == nil }
    }

    /// Records the copy. False when the draft was discarded meanwhile.
    @discardableResult
    func setRemoteDraft(_ id: String, accountID: String, draftID: String, messageID: String, version: Int) throws -> Bool {
        try write { db in
            let old = try String.fetchOne(db, sql: "SELECT gmail_message_id FROM draft WHERE id = ? AND account_id = ?",
                                          arguments: [id, accountID])
            try db.execute(sql: """
                UPDATE draft SET gmail_draft_id = ?, gmail_message_id = ?, synced_version = ? WHERE id = ? AND account_id = ?
                """, arguments: [draftID, messageID, version, id, accountID])
            guard db.changesCount == 1 else {
                try Self.forget(db, accountID, draftID, messageID)
                return false
            }
            if let old, old != messageID {
                try db.execute(sql: "DELETE FROM message WHERE account_id = ? AND id = ?", arguments: [accountID, old])
            }
            return true
        }
    }

    func forgetRemoteDraft(_ id: String) throws {
        try write { db in
            try db.execute(sql: "UPDATE draft SET gmail_draft_id = NULL, gmail_message_id = NULL, synced_version = 0 WHERE id = ?", arguments: [id])
        }
    }

    func draftDeletions(_ accountID: String) throws -> [String] {
        try db.read { db in
            try String.fetchAll(db, sql: "SELECT gmail_draft_id FROM draft_deletion WHERE account_id = ?", arguments: [accountID])
        }
    }

    func deletedDraft(_ accountID: String, _ remote: String) throws {
        try write { db in
            try db.execute(sql: "DELETE FROM draft_deletion WHERE account_id = ? AND gmail_draft_id = ?",
                           arguments: [accountID, remote])
        }
    }

    /// Unchanged local copies of drafts that Gmail no longer has are dropped.
    func dropStaleDrafts(_ accountID: String, deletedMessages: Set<String>) throws {
        guard !deletedMessages.isEmpty else { return }
        try write { db in
            for message in deletedMessages {
                // One open in the window keeps its text and its files, and becomes a draft of its own.
                if let id = try String.fetchOne(db, sql: "SELECT id FROM draft WHERE account_id = ? AND gmail_message_id = ?",
                                                arguments: [accountID, message]), held.contains(id) {
                    try db.execute(sql: "UPDATE draft SET gmail_draft_id = NULL, gmail_message_id = NULL, synced_version = 0 WHERE id = ?",
                                   arguments: [id])
                    continue
                }
                try db.execute(sql: """
                    DELETE FROM draft WHERE account_id = ? AND gmail_message_id = ? AND state = 'editing'
                      AND version = synced_version
                    """, arguments: [accountID, message])
            }
        }
    }
}
