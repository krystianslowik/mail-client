import Foundation
import GRDB

/// How long to wait for an answer.
public enum FollowUpDelay: Sendable, Equatable {
    /// Monday to Friday; due at 9:00 of the last one.
    case workingDays(Int)
    case at(Date)

    /// The form kept with a draft.
    var code: String {
        switch self {
        case .workingDays(let days): "d\(days)"
        case .at(let date): "t\(date.timeIntervalSince1970)"
        }
    }

    init?(code: String) {
        let rest = String(code.dropFirst())
        if code.hasPrefix("d"), let days = Int(rest) { self = .workingDays(days) }
        else if code.hasPrefix("t"), let time = Double(rest) { self = .at(Date(timeIntervalSince1970: time)) }
        else { return nil }
    }

    public func due(from start: Date, calendar: Calendar = .current) -> Date {
        switch self {
        case .at(let date):
            return date
        case .workingDays(let days):
            var day = calendar.startOfDay(for: start), left = max(days, 1)
            while left > 0 {
                day = calendar.date(byAdding: .day, value: 1, to: day)!
                let weekday = calendar.component(.weekday, from: day) // Sunday is 1
                if weekday != 1 && weekday != 7 { left -= 1 }
            }
            return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day)!
        }
    }
}

/// A thread waited on: someone of `awaited` is to answer by `due`.
public struct FollowUp: Sendable, Equatable {
    public var accountID: String
    public var id: String
    public var threadID: String
    var rfcID: String
    public var subject: String
    var since: Date
    public var due: Date
    public var awaited: [String]
    /// Set when the time passed without an answer: the thread is back at the top of the inbox.
    public var firedAt: Date?

    public var key: ThreadKey { ThreadKey(accountID, threadID) }
}

extension Message {
    /// Sent by a machine: an out-of-office or a ticket's receipt is nobody's answer. The subjects
    /// are for servers that leave the headers out.
    var isAutomaticReply: Bool {
        if isAutomatic { return true }
        let subject = subject.lowercased()
        return ["automatic reply:", "auto-reply:", "autoreply:", "out of office", "out-of-office",
                "odpowiedź automatyczna", "automatyczna odpowiedź"].contains { subject.hasPrefix($0) }
    }
}

extension MailStore {
    private static func followUp(_ row: Row) -> FollowUp {
        FollowUp(accountID: row["account_id"], id: row["id"], threadID: row["thread_id"], rfcID: row["rfc_id"],
                 subject: row["subject"], since: Date(timeIntervalSince1970: row["since"]),
                 due: Date(timeIntervalSince1970: row["due"]),
                 awaited: (row["awaited"] as String).split(separator: "\n").map(String.init),
                 firedAt: (row["fired_at"] as Double?).map(Date.init(timeIntervalSince1970:)))
    }

    private static func insert(_ db: Database, _ wait: FollowUp) throws {
        // A thread is waited on once.
        if !wait.threadID.isEmpty {
            try db.execute(sql: "DELETE FROM follow_up WHERE account_id = ? AND thread_id = ?",
                           arguments: [wait.accountID, wait.threadID])
        }
        try db.execute(sql: """
            INSERT OR REPLACE INTO follow_up (account_id, id, thread_id, rfc_id, subject, since, due, awaited, fired_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, arguments: [wait.accountID, wait.id, wait.threadID, wait.rfcID, wait.subject,
                             wait.since.timeIntervalSince1970, wait.due.timeIntervalSince1970,
                             wait.awaited.joined(separator: "\n"), wait.firedAt?.timeIntervalSince1970])
    }

    /// The waits of threads that are known, soonest first.
    public func followUps(accountID: String? = nil) throws -> [FollowUp] {
        try db.read { db in
            try Row.fetchAll(db, sql: """
                SELECT * FROM follow_up WHERE (?1 IS NULL OR account_id = ?1) AND thread_id <> '' ORDER BY due
                """, arguments: [accountID]).map(Self.followUp)
        }
    }

    /// The fired waits, newest first, for the top of the inbox. With a split, those of that split;
    /// a thread the inbox does not hold counts as the rest.
    static func firedKeys(_ db: Database, accountID: String?, split: String? = nil) throws -> [ThreadKey] {
        try Row.fetchAll(db, sql: """
            SELECT f.account_id, f.thread_id FROM follow_up f
              CROSS JOIN thread t ON t.account_id = f.account_id AND t.thread_id = f.thread_id
            WHERE f.fired_at IS NOT NULL AND (?1 IS NULL OR f.account_id = ?1)
              AND (?2 IS NULL OR COALESCE(t.split, ?3) = ?2)
            GROUP BY f.account_id, f.thread_id ORDER BY MAX(f.fired_at) DESC
            """, arguments: [accountID, split, Split.rest]).map { ThreadKey($0["account_id"], $0["thread_id"]) }
    }

    /// Whom to wait for among the lower-cased addresses: the one chosen, else all of them, except that
    /// colleagues cannot answer for someone outside the company.
    private static func awaited(_ all: [String], only: String, own: String) -> [String] {
        if all.contains(only.lowercased()) { return [only.lowercased()] }
        guard !Facts.isPublicAddress(own) else { return all }
        let company = Facts.domain(own)
        let outside = all.filter { !Facts.within(Facts.domain($0), company) }
        return outside.isEmpty ? all : outside
    }

    /// The fired waits of threads the inbox does not hold are moved to another time instead of
    /// snoozed: a snooze would bring back a sent message, which not every server can file there.
    /// Returns them as they were, for undo.
    public func postponeFollowUps(_ keys: [ThreadKey], until: Date) throws -> [FollowUp] {
        try write { db in
            try keys.flatMap { key -> [FollowUp] in
                let found = try Row.fetchAll(db, sql: """
                    SELECT * FROM follow_up f WHERE account_id = ? AND thread_id = ? AND fired_at IS NOT NULL
                      AND NOT EXISTS (SELECT 1 FROM thread_label l WHERE l.account_id = f.account_id
                        AND l.thread_id = f.thread_id AND l.label_id = 'INBOX')
                    """, arguments: [key.accountID, key.threadID]).map(Self.followUp)
                try db.execute(sql: """
                    UPDATE follow_up SET due = ?, fired_at = NULL WHERE account_id = ? AND thread_id = ?
                      AND fired_at IS NOT NULL AND NOT EXISTS (SELECT 1 FROM thread_label l
                        WHERE l.account_id = follow_up.account_id AND l.thread_id = follow_up.thread_id
                          AND l.label_id = 'INBOX')
                    """, arguments: [until.timeIntervalSince1970, key.accountID, key.threadID])
                return found
            }
        }
    }

    /// Whom a wait on this thread is for: To of the owner's last message, else whoever wrote last.
    public func followUpCandidates(_ key: ThreadKey) throws -> [Address] {
        try db.read { db in try Self.candidates(db, key).awaited }
    }

    private static func candidates(_ db: Database, _ key: ThreadKey) throws -> (awaited: [Address], latest: Message?) {
        let own = try String.fetchOne(db, sql: "SELECT lower(email) FROM account WHERE id = ?",
                                      arguments: [key.accountID]) ?? ""
        let messages = try live(db, key)
        func others(_ list: [Address]?) -> [Address] {
            var seen: Set<String> = [own]
            return (list ?? []).filter { seen.insert($0.email.lowercased()).inserted }
        }
        func mine(_ message: Message) -> Bool {
            message.labelIDs.contains("SENT") || message.participants[.from]?.first?.email.lowercased() == own
        }
        var awaited: [Address] = []
        if let sent = messages.last(where: mine) {
            awaited = others(sent.participants[.to])
            if awaited.isEmpty { awaited = others((sent.participants[.cc] ?? []) + (sent.participants[.bcc] ?? [])) }
        }
        if awaited.isEmpty {
            awaited = others(messages.last { !mine($0) && !$0.isAutomaticReply }?.participants[.from])
        }
        return (awaited, messages.last)
    }

    /// Messages of a thread that are neither thrown away nor being written, oldest first.
    private static func live(_ db: Database, _ key: ThreadKey) throws -> [Message] {
        let ids = try String.fetchAll(db, sql: "SELECT id FROM message WHERE account_id = ? AND thread_id = ? ORDER BY date, id",
                                      arguments: [key.accountID, key.threadID])
        return try ids.compactMap { try message(db, key.accountID, $0, bodies: false) }
            .filter { $0.labelIDs.isDisjoint(with: ["DRAFT", "SPAM", "TRASH"]) }
    }

    /// Waits on a thread that is here already, from its newest message on. `only` narrows the wait
    /// to one address. False when there is nobody to wait for.
    @discardableResult
    public func setFollowUp(_ key: ThreadKey, _ delay: FollowUpDelay, only: String = "", now: Date,
                            calendar: Calendar = .current) throws -> Bool {
        try write { db in
            let found = try Self.candidates(db, key)
            let own = try String.fetchOne(db, sql: "SELECT lower(email) FROM account WHERE id = ?",
                                          arguments: [key.accountID]) ?? ""
            let awaited = Self.awaited(found.awaited.map { $0.email.lowercased() }, only: only, own: own)
            guard let latest = found.latest, !awaited.isEmpty else { return false }
            try Self.insert(db, FollowUp(accountID: key.accountID, id: UUID().uuidString, threadID: key.threadID,
                                         rfcID: latest.messageIDHeader, subject: latest.subject, since: latest.date,
                                         due: delay.due(from: now, calendar: calendar), awaited: awaited))
            return true
        }
    }

    /// The wait that starts when the draft goes out; nil takes it off. The content does not change.
    public func setDraftFollowUp(_ draftID: String, _ delay: FollowUpDelay?, only: String = "") throws {
        try write { db in
            try db.execute(sql: "UPDATE draft SET follow_up = ?, follow_up_from = ? WHERE id = ?",
                           arguments: [delay?.code ?? "", only.lowercased(), draftID])
        }
    }

    /// Called as a sent draft is removed, in the same write.
    static func armFollowUp(_ db: Database, _ draft: Draft, at sent: Date, calendar: Calendar = .current) throws {
        // Answering a thread that had come back ends that wait.
        if let thread = draft.threadID {
            try db.execute(sql: "DELETE FROM follow_up WHERE account_id = ? AND thread_id = ? AND fired_at IS NOT NULL",
                           arguments: [draft.accountID, thread])
        }
        guard let delay = draft.followUp else { return }
        let own = try String.fetchOne(db, sql: "SELECT lower(email) FROM account WHERE id = ?",
                                      arguments: [draft.accountID]) ?? ""
        func others(_ list: [Address]) -> [String] {
            var seen: Set<String> = [own]
            return list.map { $0.email.lowercased() }.filter { seen.insert($0).inserted }
        }
        var all = others(draft.to)
        if all.isEmpty { all = others(draft.cc + draft.bcc) }
        let awaited = Self.awaited(all, only: draft.followUpFrom, own: own)
        guard !awaited.isEmpty else { return }
        try insert(db, FollowUp(accountID: draft.accountID, id: draft.id, threadID: draft.threadID ?? "",
                                rfcID: draft.rfcMessageID, subject: draft.subject, since: sent,
                                due: delay.due(from: sent, calendar: calendar), awaited: awaited))
    }

    /// Ends the waits of the threads and returns them, so that undo can bring them back.
    public func cancelFollowUps(_ keys: [ThreadKey], firedOnly: Bool = false) throws -> [FollowUp] {
        try write { db in
            try keys.flatMap { key -> [FollowUp] in
                let found = try Row.fetchAll(db, sql: """
                    SELECT * FROM follow_up WHERE account_id = ? AND thread_id = ?
                      AND (fired_at IS NOT NULL OR ? = 0)
                    """, arguments: [key.accountID, key.threadID, firedOnly]).map(Self.followUp)
                for wait in found {
                    try db.execute(sql: "DELETE FROM follow_up WHERE account_id = ? AND id = ?",
                                   arguments: [wait.accountID, wait.id])
                }
                return found
            }
        }
    }

    public func restoreFollowUps(_ waits: [FollowUp]) throws {
        try write { db in for wait in waits { try Self.insert(db, wait) } }
    }

    /// Run after new mail has been read, never before: an answer may be what arrived while the Mac
    /// slept. Ends the waits that were answered and fires those that are due. True when the window
    /// has something new to show.
    @discardableResult
    public func checkFollowUps(_ accountID: String, now: Date) throws -> Bool {
        try write { db in
            var changed = false
            let waits = try Row.fetchAll(db, sql: "SELECT * FROM follow_up WHERE account_id = ?",
                                         arguments: [accountID]).map(Self.followUp)
            for var wait in waits {
                func drop() throws {
                    try db.execute(sql: "DELETE FROM follow_up WHERE account_id = ? AND id = ?",
                                   arguments: [accountID, wait.id])
                    changed = true
                }
                let sent = wait.rfcID.isEmpty ? nil : try Row.fetchOne(db, sql: """
                    SELECT thread_id, date FROM message WHERE account_id = ? AND message_id_header = ?
                    ORDER BY date LIMIT 1
                    """, arguments: [accountID, wait.rfcID])
                if wait.threadID.isEmpty {
                    // A server that gave the message another Message-ID: known by subject and time.
                    let known: String? = sent?["thread_id"]
                    let found = try known ?? String.fetchOne(db, sql: """
                        SELECT m.thread_id FROM message m CROSS JOIN message_label l
                          ON l.account_id = m.account_id AND l.message_id = m.id AND l.label_id = 'SENT'
                        WHERE m.account_id = ? AND m.subject = ? AND m.date BETWEEN ? AND ? ORDER BY m.date LIMIT 1
                        """, arguments: [accountID, wait.subject, wait.since.timeIntervalSince1970 - 120,
                                         wait.since.timeIntervalSince1970 + 600])
                    guard let found else {
                        if now.timeIntervalSince(wait.due) > 30 * 86_400 { try drop() }
                        continue
                    }
                    wait.threadID = found
                    try Self.insert(db, wait)
                    changed = true
                }
                // Gmail puts an answer under a new subject into a thread of its own, and so goes what comes back.
                if let moved: String = sent?["thread_id"], moved != wait.threadID {
                    wait.threadID = moved
                    try Self.insert(db, wait)
                    changed = true
                }
                let messages = try Self.live(db, wait.key)
                // The sent copy may not be here yet; anything older than the send is no answer.
                let anchor = sent.map { Date(timeIntervalSince1970: $0["date"]) } ?? wait.since
                let awaited = Set(wait.awaited)
                let answered = messages.contains {
                    $0.date > anchor && !$0.labelIDs.contains("SENT") && !$0.isAutomaticReply
                        && awaited.contains($0.participants[.from]?.first?.email.lowercased() ?? "")
                }
                // Thrown away or deleted, all of it: nothing to be reminded of.
                if answered || messages.isEmpty {
                    try drop()
                } else if let fired = wait.firedAt {
                    // The owner wrote again.
                    if messages.contains(where: { $0.labelIDs.contains("SENT") && $0.date > fired }) { try drop() }
                } else if wait.due <= now {
                    // A snoozed thread is asked about once it is back.
                    let snoozed = try Int.fetchOne(db, sql: "SELECT 1 FROM snooze WHERE account_id = ? AND thread_id = ?",
                                                   arguments: [accountID, wait.threadID]) != nil
                    if !snoozed {
                        try db.execute(sql: "UPDATE follow_up SET fired_at = ? WHERE account_id = ? AND id = ?",
                                       arguments: [now.timeIntervalSince1970, accountID, wait.id])
                        changed = true
                    }
                }
            }
            return changed
        }
    }
}
