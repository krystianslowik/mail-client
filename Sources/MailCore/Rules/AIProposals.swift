import Foundation
import GRDB

/// Answers written ahead of time for mail that waits for the owner. They stay on this Mac beside the
/// mail: no draft is made on the server and nothing is sent until the owner opens one.
extension MailStore {
    /// Mail older than this is not answered ahead: whoever left it that long has a reason.
    static let proposalReach: TimeInterval = 3 * 86_400
    /// The stronger model writes them, so only a few at each sync.
    static let proposalBatch = 3

    /// What is the owner's turn from people they have written to before, newest first, and has no answer begun.
    func awaitingProposal(_ accountID: String, now: Date) throws -> [(key: ThreadKey, since: Date)] {
        let turns = try looseEnds(accountID: accountID, now: now).filter {
            $0.kind == .turn && $0.since > now.addingTimeInterval(-Self.proposalReach)
        }.sorted { $0.since > $1.since }
        return try db.read { db in
            let wanted = try db.cachedStatement(sql: """
                SELECT 1 WHERE NOT EXISTS (SELECT 1 FROM reply_proposal p WHERE p.account_id = ?1 AND p.thread_id = ?2 AND p.since = ?3
                    AND (p.body <> '' OR p.attempts >= 3))
                  AND NOT EXISTS (SELECT 1 FROM draft d WHERE d.account_id = ?1 AND d.thread_id = ?2)
                  AND NOT EXISTS (SELECT 1 FROM thread_label l WHERE l.account_id = ?1 AND l.thread_id = ?2 AND l.label_id = 'DRAFT')
                  AND (EXISTS (SELECT 1 FROM thread_label l WHERE l.account_id = ?1 AND l.thread_id = ?2 AND l.label_id = 'SENT')
                    OR EXISTS (SELECT 1 FROM thread_company c JOIN thread_company k ON k.domain = c.domain AND k.sent = 1
                      WHERE c.account_id = ?1 AND c.thread_id = ?2 AND c.person = 1)
                    OR EXISTS (SELECT 1 FROM thread t
                      JOIN participant p ON p.account_id = t.account_id AND p.message_id = t.latest_id AND p.role = 'from'
                      JOIN participant q ON q.account_id = p.account_id AND q.email = p.email AND q.role = 'to'
                      JOIN message_label s ON s.account_id = q.account_id AND s.message_id = q.message_id AND s.label_id = 'SENT'
                      WHERE t.account_id = ?1 AND t.thread_id = ?2))
                """)
            return try turns.filter {
                try Int.fetchOne(wanted, arguments: [accountID, $0.key.threadID, $0.since.timeIntervalSince1970]) != nil
            }.prefix(Self.proposalBatch).map { ($0.key, $0.since) }
        }
    }

    public func keepProposal(_ key: ThreadKey, since: Date, _ body: String) throws {
        try write { db in
            try db.execute(sql: """
                INSERT OR REPLACE INTO reply_proposal (account_id, thread_id, since, body, attempts) VALUES (?, ?, ?, ?, 0)
                """, arguments: [key.accountID, key.threadID, since.timeIntervalSince1970, body])
        }
    }

    func failProposal(_ key: ThreadKey, since: Date) throws {
        try write { db in
            try db.execute(sql: """
                INSERT INTO reply_proposal (account_id, thread_id, since, body, attempts) VALUES (?1, ?2, ?3, '', 1)
                ON CONFLICT(account_id, thread_id) DO UPDATE SET attempts = CASE WHEN since = ?3 THEN attempts + 1 ELSE 1 END,
                  since = ?3, body = ''
                """, arguments: [key.accountID, key.threadID, since.timeIntervalSince1970])
        }
    }

    /// Answers that still fit: nothing has been written in their threads since.
    public func proposals(accountID: String? = nil) throws -> [ThreadKey: String] {
        try db.read { db in
            var found: [ThreadKey: String] = [:]
            for row in try Row.fetchAll(db, sql: """
                SELECT p.* FROM reply_proposal p JOIN loose_end e ON e.account_id = p.account_id AND e.thread_id = p.thread_id
                  AND e.since = p.since AND e.kind = 'turn'
                WHERE p.body <> '' AND (?1 IS NULL OR p.account_id = ?1)
                """, arguments: [accountID]) { found[ThreadKey(row["account_id"], row["thread_id"])] = row["body"] }
            return found
        }
    }

    public func dropProposal(_ key: ThreadKey) throws {
        try write { db in
            // The row stays, so that it is not written again for the same mail.
            try db.execute(sql: "UPDATE reply_proposal SET body = '', attempts = 3 WHERE account_id = ? AND thread_id = ?",
                           arguments: [key.accountID, key.threadID])
        }
    }
}

extension AIRunner {
    /// Writes answers ahead for the mail that waits. Off unless the owner asked for it. True when there is a new one.
    public func proposeReplies(_ accountID: String, language: String, now: Date = Date()) async throws -> Bool {
        func allowed() throws -> Bool {
            try store.accounts().first { $0.id == accountID }?.ai == true && store.aiSettings().proposesReplies
        }
        guard try allowed() else { return false }
        var changed = false
        var doubt = Doubt()
        for (key, since) in try store.awaitingProposal(accountID, now: now) {
            guard try allowed() else { break }
            do {
                let text = try await write(.draft(wish: ""), thread: key, accountID: accountID, language: language)
                try store.keepProposal(key, since: since, text)
                changed = true
                try doubt.cleared()
            } catch let error as AIError where error != .key {
                try doubt.failed(error) { try store.failProposal(key, since: since) }
            }
        }
        try doubt.end()
        return changed
    }
}

/// Which drafts began with an answer of the model, so that none goes out unread, whatever else was
/// opened since and also after a restart.
extension MailStore {
    public func markAhead(_ draftID: String, _ text: String) throws {
        try write { db in
            // Opened and closed without a draft left behind.
            try db.execute(sql: "DELETE FROM written_ahead WHERE draft_id NOT IN (SELECT id FROM draft)")
            try db.execute(sql: "INSERT OR REPLACE INTO written_ahead (draft_id, body) VALUES (?, ?)", arguments: [draftID, text])
        }
    }

    public func writtenAhead(_ draftID: String) throws -> String? {
        try db.read { db in try String.fetchOne(db, sql: "SELECT body FROM written_ahead WHERE draft_id = ?", arguments: [draftID]) }
    }

    public func forgetAhead(_ draftID: String) throws {
        try write { db in try db.execute(sql: "DELETE FROM written_ahead WHERE draft_id = ?", arguments: [draftID]) }
    }
}
