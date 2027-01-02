import Foundation
import GRDB

/// A thread that is not finished, and why.
public struct LooseEnd: Sendable, Equatable {
    public enum Kind: String, Sendable {
        /// A person wrote last and waits for the owner.
        case turn
        /// The owner said they would do something, and has not written since.
        case promise
        /// The owner asked and nobody answered.
        case wait
        /// Only a day to keep.
        case due
        /// A message begun and left.
        case draft
    }

    /// The order of the list.
    public enum Group: Int, Sendable, CaseIterable { case soon, turn, promised, wait, later, drafts }

    public var key: ThreadKey
    public var kind: Kind
    /// When the message that made it came.
    public var since: Date
    public var due: DueDate?
    /// What is to be done, in a few words, when a model has read the mail.
    public var action = ""

    /// A day this near goes before everything else.
    static let soon = 7

    public func group(now: Date, calendar: Calendar = .current) -> Group {
        if let due {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: due.day).day ?? 0
            if days <= Self.soon { return .soon }
            if kind == .due { return .later }
        }
        switch kind {
        case .turn: return .turn
        case .promise: return .promised
        case .wait: return .wait
        case .due: return .later
        case .draft: return .drafts
        }
    }
}

/// What was closed by hand, for undo: the row as it was before, if any.
public struct ClosedEnd: Sendable, Equatable {
    public var key: ThreadKey
    var before: (latest: Double, whole: Bool)?

    public static func == (a: ClosedEnd, b: ClosedEnd) -> Bool {
        a.key == b.key && a.before?.latest == b.before?.latest && a.before?.whole == b.before?.whole
    }
}

/// Works out, for each thread a write touched, whether it is open. Runs inside that write with the
/// thread index, so the list costs one indexed read however large the mailbox is.
enum LooseEndIndex {
    /// Older threads are history.
    static let reach: TimeInterval = 120 * 86_400

    /// Not while older migrations run: judging a whole mailbox there would keep the window from opening.
    /// `judgeSome` does it afterwards.
    static func isReady(_ db: Database) throws -> Bool { try db.tableExists("loose_judged") }
    /// The migration that made the table fills it before the later column is there.
    private static func hasAction(_ db: Database) throws -> Bool { try db.tableExists("loose_end_read") }

    /// Counted from the newest mail of the account, or from now when that is earlier.
    static func start(_ db: Database, _ accountID: String, now: Date) throws -> Date {
        let newest = try Double.fetchOne(db.cachedStatement(sql: "SELECT MAX(latest) FROM thread WHERE account_id = ?"),
                                         arguments: [accountID]) ?? 0
        return Date(timeIntervalSince1970: min(newest, now.timeIntervalSince1970) - reach)
    }

    static func update(_ db: Database, _ key: ThreadKey, since start: Date) throws {
        // The newest messages that count.
        let ids = try String.fetchAll(db.cachedStatement(sql: """
            SELECT m.id FROM message m WHERE m.account_id = ?1 AND m.thread_id = ?2 AND \(ThreadIndex.liveSQL)
              AND NOT EXISTS (SELECT 1 FROM message_label d WHERE d.account_id = m.account_id
                AND d.message_id = m.id AND d.label_id = 'DRAFT')
            ORDER BY m.date DESC, m.id DESC LIMIT 5
            """), arguments: [key.accountID, key.threadID])
        let newest = try ids.first.flatMap { try MailStore.message(db, key.accountID, $0, bodies: false) }
        // Of older mail only a day still to come is kept, as it was read when the mail was new.
        let old = newest.map { $0.date <= start } ?? false
        if ids.isEmpty {
            for table in ["loose_end", "loose_judged"] {
                try db.cachedStatement(sql: "DELETE FROM \(table) WHERE account_id = ? AND thread_id = ?").execute(arguments: [key.accountID, key.threadID])
            }
            return
        }
        let mark = try mark(db, key, ids, old: old)
        let same = try Int.fetchOne(db.cachedStatement(sql: """
            SELECT 1 FROM loose_judged WHERE account_id = ? AND thread_id = ? AND version = ? AND mark = ?
            """), arguments: [key.accountID, key.threadID, wordsVersion, mark]) != nil
        if same { return }
        try db.cachedStatement(sql: "INSERT OR REPLACE INTO loose_judged (account_id, thread_id, version, mark) VALUES (?, ?, ?, ?)")
            .execute(arguments: [key.accountID, key.threadID, wordsVersion, mark])
        try db.cachedStatement(sql: "DELETE FROM loose_end WHERE account_id = ? AND thread_id = ? AND NOT (? AND COALESCE(due, 0) >= ?)")
            .execute(arguments: [key.accountID, key.threadID, old, start.addingTimeInterval(reach).timeIntervalSince1970])
        guard !old, let end = try standing(db, key, ids) else { return }
        try db.cachedStatement(sql: """
            INSERT INTO loose_end (account_id, thread_id, kind, since, due, amount) VALUES (?, ?, ?, ?, ?, ?)
            """).execute(arguments: [key.accountID, key.threadID, end.kind.rawValue, end.since.timeIntervalSince1970,
                                     end.due?.day.timeIntervalSince1970, end.due?.amount])
        if !end.action.isEmpty, try hasAction(db) {
            try db.cachedStatement(sql: "UPDATE loose_end SET action = ? WHERE account_id = ? AND thread_id = ?")
                .execute(arguments: [end.action, key.accountID, key.threadID])
        }
    }

    /// Grows when the words that are looked for change, so that mail already here is judged by them.
    static let wordsVersion = 3

    /// Everything the judgement depends on but the words themselves, which change only by arriving.
    private static func mark(_ db: Database, _ key: ThreadKey, _ ids: [String], old: Bool) throws -> String {
        let state = try db.cachedStatement(sql: """
            SELECT (m.body_text IS NOT NULL) || (m.body_html IS NOT NULL) || ':' || m.date || ':' || COALESCE((SELECT group_concat(label_id) FROM (
                SELECT label_id FROM effective_label WHERE account_id = m.account_id AND message_id = m.id
                  AND label_id IN ('SENT', 'CATEGORY_PROMOTIONS') ORDER BY label_id)), '')
              || ':' || COALESCE((SELECT r.body FROM loose_end_read r WHERE r.account_id = m.account_id AND r.message_id = m.id), '')
            FROM message m WHERE m.account_id = ? AND m.id = ?
            """)
        let sent = try String.fetchOne(db.cachedStatement(sql: """
            SELECT m.id FROM message m CROSS JOIN message_label s ON s.account_id = m.account_id AND s.message_id = m.id AND s.label_id = 'SENT'
            WHERE m.account_id = ? AND m.thread_id = ? ORDER BY m.date DESC LIMIT 1
            """), arguments: [key.accountID, key.threadID]) ?? ""
        let rest = try String.fetchOne(db.cachedStatement(sql: """
            SELECT (SELECT COUNT(*) FROM own_address) || ':' || (SELECT COUNT(*) FROM account) || ':' || (SELECT COUNT(*) > 1 FROM message WHERE account_id = ? AND thread_id = ?)
            """), arguments: [key.accountID, key.threadID]) ?? ""
        return try (["\(old)", sent, rest] + ids.map { try $0 + ":" + (String.fetchOne(state, arguments: [key.accountID, $0]) ?? "") }).joined(separator: "|")
    }

    /// How the thread stands. An automatic reply says nothing about it, and a bare "thanks" does not
    /// answer what was asked before it.
    private static func standing(_ db: Database, _ key: ThreadKey, _ ids: [String]) throws -> LooseEnd? {
        var messages: [Message] = []
        func next(after count: Int) throws -> Message? {
            for id in ids.dropFirst(count) {
                guard let message = try MailStore.message(db, key.accountID, id) else { continue }
                messages.append(message)
                if !message.isAutomaticReply { return message }
            }
            return nil
        }
        guard let last = try next(after: 0) else { return try messages.first.flatMap { try judge(db, key, $0) } }
        if let end = try judge(db, key, last) { return end }
        if let read = try MailStore.reading(db, key.accountID, last.id), read.state != .unsure { return nil }
        let own = Asking.own(words(last))
        guard Asking.closes(own), !Asking.done(own), let before = try next(after: messages.count) else { return nil }
        guard var end = try judge(db, key, before), end.kind == .turn || end.kind == .due else { return nil }
        if end.kind == .turn && last.participants[.from]?.first?.email.lowercased() == before.participants[.from]?.first?.email.lowercased() { return end }
        // Answered, but a bill is not paid by it.
        guard let due = end.due, due.day >= Calendar.current.startOfDay(for: last.date) else { return nil }
        end.kind = .due
        return end
    }

    private static func words(_ message: Message) -> String {
        message.bodyText.flatMap { $0.contains { !$0.isWhitespace } ? $0 : nil }
            ?? message.bodyHTML.map { HTMLText.plain($0, upTo: 60_000) } ?? message.snippet
    }

    private static func judge(_ db: Database, _ key: ThreadKey, _ message: Message) throws -> LooseEnd? {
        func isOwn(_ address: Address) throws -> Bool {
            try Int.fetchOne(db.cachedStatement(sql: """
                SELECT 1 WHERE EXISTS (SELECT 1 FROM own_address WHERE email = ?1)
                  OR EXISTS (SELECT 1 FROM account WHERE lower(email) = ?1)
                """), arguments: [address.email.lowercased()]) != nil
        }
        func row(_ sql: String) throws -> Bool {
            try Int.fetchOne(db.cachedStatement(sql: sql), arguments: [key.accountID, key.threadID]) != nil
        }
        guard let from = message.participants[.from]?.first else { return nil }
        func promise(_ message: Message, _ own: String) -> LooseEnd? {
            guard Promise.may(own) else { return nil }
            return Promise.find(in: words(message), sent: message.date).map {
                LooseEnd(key: key, kind: .promise, since: message.date, due: $0.due, action: $0.words)
            }
        }
        /// What the owner last promised in the thread.
        func promisedBefore() throws -> LooseEnd? {
            guard let id = try String.fetchOne(db.cachedStatement(sql: """
                SELECT m.id FROM message m CROSS JOIN message_label s ON s.account_id = m.account_id AND s.message_id = m.id AND s.label_id = 'SENT'
                WHERE m.account_id = ? AND m.thread_id = ? ORDER BY m.date DESC LIMIT 1
                """), arguments: [key.accountID, key.threadID]), let mine = try MailStore.message(db, key.accountID, id) else { return nil }
            return promise(mine, Asking.own(words(mine)))
        }
        // A model that has read it knows better than the words below.
        if let read = try MailStore.reading(db, key.accountID, message.id), read.state != .unsure {
            let due = read.day.map { DueDate(day: $0, amount: read.amount.isEmpty ? nil : read.amount) }
            switch read.state {
            case .ownerActs:
                // A bill is a day to keep, so archiving it does not end it.
                let machine = Bundling.isMachine(from: from.email, listUnsubscribe: message.listUnsubscribe,
                                                 autoSubmitted: message.autoSubmitted, precedence: message.precedence)
                if try message.labelIDs.contains("SENT") || isOwn(from) {
                    return LooseEnd(key: key, kind: .promise, since: message.date, due: due, action: read.action)
                }
                // Only thanked for: then it is the promise that is open, and archiving the thanks does not keep it.
                if !machine, Asking.closes(Asking.own(words(message))), var promised = try promisedBefore() {
                    promised.due = due ?? promised.due
                    if !read.action.isEmpty { promised.action = read.action }
                    return promised
                }
                return LooseEnd(key: key, kind: machine && due != nil ? .due : .turn, since: message.date, due: due, action: read.action)
            case .ownerWaits: return LooseEnd(key: key, kind: .wait, since: message.date, action: read.action)
            case .nothing, .unsure: return nil
            }
        }
        let text = words(message)
        let own = Asking.own(text)
        let to = (message.participants[.to] ?? []) + (message.participants[.cc] ?? []) + (message.participants[.bcc] ?? [])

        if try message.labelIDs.contains("SENT") || isOwn(from) {
            // Mail to oneself and mail to a machine get no answer.
            let others = try to.filter { try !isOwn($0) && !Bundling.isMachine(from: $0.email) }
            let first = try !row("SELECT 1 FROM thread WHERE account_id = ? AND thread_id = ? AND total > 1")
            if !others.isEmpty, let promised = promise(message, own) { return promised }
            guard !others.isEmpty, Asking.asks(own) || first && own.count > 200 else { return nil }
            return LooseEnd(key: key, kind: .wait, since: message.date)
        }

        let involved = try row("SELECT 1 FROM thread_label WHERE account_id = ? AND thread_id = ? AND label_id = 'SENT'")
        let machine = message.isAutomaticReply || !message.listID.isEmpty || Bundling.isMachine(
            from: from.email, listUnsubscribe: message.listUnsubscribe, autoSubmitted: message.autoSubmitted,
            precedence: message.precedence)
        // Gmail files a bill among promotions now and then, so those need an amount or a demand.
        let promotion = message.labelIDs.contains("CATEGORY_PROMOTIONS")
        let person = !promotion && (!machine || involved && !message.isAutomaticReply)
        var due = DueDate.find(in: message.subject + "\n" + own, sent: message.date,
                               person: person || !promotion && Bundling.asksForYou(message.subject))
        // "Action required: billing changes on January 4"
        if due == nil && !promotion && Bundling.asksForYou(message.subject) { due = DueDate.mentioned(in: message.subject, sent: message.date) }
        if promotion && due?.amount == nil { due = nil }
        due = due ?? DueDate.demand(subject: message.subject, text: own, sent: message.date)
        var turn = false
        if person && !Asking.closes(own) && !Asking.settled(own) {
            let direct = try (message.participants[.to] ?? []).contains(where: isOwn)
            let copied = try (message.participants[.cc] ?? []).contains(where: isOwn)
            turn = involved || Asking.asks(own) && (direct || !copied)
        }
        // "Thanks, I'll wait for it": what was promised before is still to come.
        if !turn && due == nil && person && involved { return try promisedBefore() }
        guard turn || due != nil else { return nil }
        return LooseEnd(key: key, kind: turn ? .turn : .due, since: message.date, due: due)
    }
}

extension Bundling {
    static func isMachine(from: String) -> Bool {
        isMachine(from: from, listUnsubscribe: "", autoSubmitted: "", precedence: "")
    }
}

extension MailStore {
    /// Judges some threads that were last judged by other words, or never. True when there may be more.
    /// The app calls it again and again in the background, so the window never waits for it.
    public func judgeSome(_ limit: Int = 25) throws -> Bool {
        try write { db in
            try db.execute(sql: """
                INSERT INTO thread_dirty SELECT account_id, thread_id FROM thread t
                  WHERE latest > CAST(strftime('%s', 'now') AS REAL) - 120 * 86400
                    AND NOT EXISTS (SELECT 1 FROM loose_judged j WHERE j.account_id = t.account_id AND j.thread_id = t.thread_id AND j.version = ?)
                    AND NOT EXISTS (SELECT 1 FROM thread_dirty d WHERE d.account_id = t.account_id AND d.thread_id = t.thread_id)
                  ORDER BY latest DESC LIMIT ?
                """, arguments: [LooseEndIndex.wordsVersion, limit])
            return db.changesCount > 0
        }
    }

    /// How long silence is normal.
    static let patience = 3

    /// What is open now, in the order of its groups.
    public func looseEnds(accountID: String? = nil, now: Date, calendar: Calendar = .current) throws -> [LooseEnd] {
        let today = calendar.startOfDay(for: now)
        func ago(_ days: Int) -> Double { today.addingTimeInterval(-Double(days) * 86_400).timeIntervalSince1970 }
        var found = try db.read { db -> [LooseEnd] in
            let rows = try Row.fetchAll(db, sql: """
                SELECT e.*, d.whole AS closed, s.wake_at AS wake_at, f.id AS awaited FROM loose_end e
                  CROSS JOIN thread t ON t.account_id = e.account_id AND t.thread_id = e.thread_id
                  LEFT JOIN loose_end_closed d ON d.account_id = e.account_id AND d.thread_id = e.thread_id AND d.latest >= e.since
                  LEFT JOIN snooze s ON s.account_id = e.account_id AND s.thread_id = e.thread_id
                  LEFT JOIN follow_up f ON f.account_id = e.account_id AND f.thread_id = e.thread_id
                WHERE (?1 IS NULL OR e.account_id = ?1) AND (e.due >= ?2 OR e.since >= ?3)
                GROUP BY e.account_id, e.thread_id
                """, arguments: [accountID, ago(14), ago(60)])
            return rows.compactMap { row in
                let closed: Bool? = row["closed"]
                if closed == true { return nil }
                var kind = LooseEnd.Kind(rawValue: row["kind"]) ?? .due
                let since = Date(timeIntervalSince1970: row["since"])
                var due = (row["due"] as Double?).map { DueDate(day: Date(timeIntervalSince1970: $0), amount: row["amount"]) }
                if let day = due?.day, day.timeIntervalSince1970 < ago(14) { due = nil }
                // Put away by hand: only the day is left of it.
                // Putting the thread away does not keep a promise.
                let promised = kind == .promise && since.timeIntervalSince1970 >= ago(60)
                if (closed == false || since.timeIntervalSince1970 < ago(60)) && !promised { kind = .due }
                // Said today, it needs no reminder yet.
                if promised && due == nil && since >= today { return nil }
                if kind == .due && due == nil { return nil }
                // A snooze hides it, unless the day would pass meanwhile.
                if let wake: Double = row["wake_at"], due.map({ $0.day.timeIntervalSince1970 > wake }) ?? true { return nil }
                if kind == .wait {
                    // The owner's own reminder on it has its own place.
                    let silent = FollowUpDelay.workingDays(Self.patience).due(from: since, calendar: calendar) <= now
                    guard silent, (row["awaited"] as String?) == nil, since.timeIntervalSince1970 >= ago(45) else { return nil }
                }
                return LooseEnd(key: ThreadKey(row["account_id"], row["thread_id"]), kind: kind, since: since, due: due,
                                action: closed == false && !promised ? "" : row["action"])
            }
        }
        let open = Set(found.map(\.key))
        found += try db.read { db in
            try Row.fetchAll(db, sql: """
                SELECT l.account_id, l.thread_id, l.latest FROM thread_label l
                  LEFT JOIN loose_end_closed d ON d.account_id = l.account_id AND d.thread_id = l.thread_id AND d.latest >= l.latest
                WHERE l.label_id = 'DRAFT' AND l.account_id IN (SELECT id FROM account WHERE ?1 IS NULL OR id = ?1) AND l.latest BETWEEN ?2 AND ?3
                  AND d.latest IS NULL
                """, arguments: [accountID, ago(60), now.timeIntervalSince1970 - 86_400])
                .map { LooseEnd(key: ThreadKey($0["account_id"], $0["thread_id"]), kind: .draft,
                                since: Date(timeIntervalSince1970: $0["latest"])) }
                .filter { !open.contains($0.key) }
        }
        return found.sorted { a, b in
            let left = a.group(now: now, calendar: calendar), right = b.group(now: now, calendar: calendar)
            if left != right { return left.rawValue < right.rawValue }
            if left == .soon || left == .later, a.due?.day != b.due?.day { return a.due!.day < b.due!.day }
            return a.since != b.since ? a.since > b.since : a.key.threadID < b.key.threadID
        }
    }

    public func summaries(_ keys: [ThreadKey]) throws -> [ThreadSummary] {
        try db.read { db in try Self.summaries(db, keys) }
    }

    /// Takes threads off the list until something new comes in them. `keepingDays`: a day to keep
    /// stays. Returns what undo needs.
    @discardableResult
    public func closeLooseEnds(_ keys: [ThreadKey], keepingDays: Bool = false) throws -> [ClosedEnd] {
        try write { db in
            try keys.compactMap { key in
                guard let latest = try Double.fetchOne(db, sql: "SELECT latest FROM thread WHERE account_id = ? AND thread_id = ?",
                                                       arguments: [key.accountID, key.threadID]) else { return nil }
                let old = try Row.fetchOne(db, sql: "SELECT latest, whole FROM loose_end_closed WHERE account_id = ? AND thread_id = ?",
                                           arguments: [key.accountID, key.threadID])
                let before = old.map { (latest: $0["latest"] as Double, whole: $0["whole"] as Bool) }
                if keepingDays, let before, before.whole, before.latest >= latest { return nil }
                try db.execute(sql: "INSERT OR REPLACE INTO loose_end_closed (account_id, thread_id, latest, whole) VALUES (?, ?, ?, ?)",
                               arguments: [key.accountID, key.threadID, latest, !keepingDays])
                return ClosedEnd(key: key, before: before)
            }
        }
    }

    public func reopenLooseEnds(_ closed: [ClosedEnd]) throws {
        try write { db in
            for end in closed {
                try db.execute(sql: "DELETE FROM loose_end_closed WHERE account_id = ? AND thread_id = ?",
                               arguments: [end.key.accountID, end.key.threadID])
                guard let before = end.before else { continue }
                try db.execute(sql: "INSERT INTO loose_end_closed (account_id, thread_id, latest, whole) VALUES (?, ?, ?, ?)",
                               arguments: [end.key.accountID, end.key.threadID, before.latest, before.whole])
            }
        }
    }

    /// Days that are here or come tomorrow and have not been announced. Each is given once.
    public func takeDueReminders(now: Date, calendar: Calendar = .current) throws -> [LooseEnd] {
        guard calendar.component(.hour, from: now) >= 9 else { return [] }
        let today = calendar.startOfDay(for: now)
        let ends = try looseEnds(now: now, calendar: calendar).filter {
            guard let day = $0.due?.day else { return false }
            return day >= today && day <= calendar.date(byAdding: .day, value: 1, to: today)!
        }
        guard !ends.isEmpty else { return [] }
        return try write { db in
            try ends.filter { end in
                try db.execute(sql: "INSERT OR IGNORE INTO due_told (account_id, thread_id, due) VALUES (?, ?, ?)",
                               arguments: [end.key.accountID, end.key.threadID, end.due!.day.timeIntervalSince1970])
                return db.changesCount > 0
            }
        }
    }
}
