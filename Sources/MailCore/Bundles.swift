import Foundation
import GRDB

/// Automated mail of one origin, which the inbox may show as one row.
public struct BundleSource: Codable, Sendable, Hashable {
    /// "github:org/repo", else the sender's address in lowercase.
    public var id: String
    public var name: String
    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// What the owner decided. Nothing is bundled until asked for.
public struct BundleSettings: Codable, Sendable, Equatable {
    public var on: [BundleSource] = []
    /// Never offered again.
    public var never: Set<String> = []
    /// "Not now": not offered before this time.
    public var later: [String: Date] = [:]
    public init() {}
}

/// The inbox threads of one source in one account, newest first. None of them needs the owner.
public struct MailBundle: Sendable {
    public var accountID: String
    public var source: BundleSource
    public var threads: [ThreadSummary]
}

extension ThreadKey {
    /// The row that stands for a bundle. No server has a thread of this name.
    public static func bundle(_ accountID: String, _ source: String) -> ThreadKey {
        ThreadKey(accountID, "bundle:" + source)
    }
    public var isBundle: Bool { threadID.hasPrefix("bundle:") }
}

/// Which mail may be bundled. Anything in doubt stays out of a bundle.
enum Bundling {
    /// GitHub says in a Cc address why it writes. Only these reasons ask nothing of the reader.
    static let quietReasons: Set<String> = ["subscribed", "ci_activity", "push", "state_change", "your_activity"]

    private static let urgent = [
        "security", "alert", "critical", "urgent", "vulnerab", "suspicious", "sign-in", "sign in", "password",
        "verification code", "one-time", "2fa", "payment failed", "declined", "incident", "outage",
        "bezpiecze", "alarm", "krytycz", "pilne", "pilny", "podejrz", "logowani", "hasło", "hasła",
        "kod weryfik", "płatność odrzuc", "awaria",
    ].map(Folding.fold)

    static func isUrgent(_ subject: String) -> Bool {
        let subject = Folding.fold(subject)
        return urgent.contains { subject.contains($0) }
    }

    /// Words by which a tracker or an editor says that it waits for the reader.
    private static let asking = [
        "mentioned you", "assigned to you", "assigned you", "requested your review", "review requested",
        "action required", "wspomniał o tobie", "wspomniała o tobie", "wspomniano o tobie", "przypisano ci",
        "przypisał ci", "przypisała ci", "przypisano do ciebie", "prosi o recenzj", "prośba o recenzj",
        "wymagane działanie", "wymaga działania",
    ].map(Folding.fold)

    static func asksForYou(_ text: String) -> Bool {
        let text = Folding.fold(text)
        return asking.contains { text.contains($0) }
    }

    /// Signs that no person wrote it. A mailing list header is not one: people write to lists, and
    /// their posts carry List-Unsubscribe next to "Precedence: list".
    static func isMachine(from: String, listUnsubscribe: String, autoSubmitted: String, precedence: String) -> Bool {
        let auto = autoSubmitted.lowercased()
        let precedence = precedence.lowercased()
        if !auto.isEmpty && auto != "no" { return true }
        if !listUnsubscribe.isEmpty && precedence != "list" { return true }
        if ["bulk", "junk", "auto_reply"].contains(precedence) { return true }
        let local = from.lowercased().prefix { $0 != "@" }.filter { $0.isLetter }
        return ["noreply", "donotreply", "notifications", "notification", "notify", "builds", "ci", "alerts",
                "mailer", "automated"].contains(String(local))
    }

    static func isGitHub(_ email: String) -> Bool { email.lowercased() == "notifications@github.com" }

    /// The source of a message with this sender and List-ID, "org/repo <repo.org.github.com>" at GitHub.
    static func source(email: String, name: String, listID: String) -> BundleSource {
        if isGitHub(email) {
            let repo = listID.prefix { $0 != "<" }.trimmingCharacters(in: .whitespaces)
            if repo.contains("/") {
                return BundleSource(id: "github:" + repo.lowercased(), name: "GitHub · " + repo)
            }
        }
        return BundleSource(id: email.lowercased(), name: name.isEmpty ? email : name)
    }

    /// The source of a thread, from its newest message. nil when a person seems to have written that.
    static func source(_ db: Database, _ key: ThreadKey) throws -> BundleSource? {
        let statement = try db.cachedStatement(sql: """
            SELECT p.email, p.name, m.list_id, m.list_unsubscribe, m.auto_submitted, m.precedence,
              m.calendar_method FROM thread t
              CROSS JOIN message m ON m.account_id = t.account_id AND m.id = t.latest_id
              CROSS JOIN participant p ON p.account_id = m.account_id AND p.message_id = m.id AND p.role = 'from'
            WHERE t.account_id = ? AND t.thread_id = ?
            """)
        guard let row = try Row.fetchOne(statement, arguments: [key.accountID, key.threadID]),
              (row["calendar_method"] as String).isEmpty, isMachine(from: row["email"], listUnsubscribe: row["list_unsubscribe"],
                        autoSubmitted: row["auto_submitted"], precedence: row["precedence"]) else { return nil }
        return source(email: row["email"], name: row["name"], listID: row["list_id"])
    }

    /// Whether every message of the thread is quiet mail from one sender.
    static func isQuiet(_ db: Database, _ key: ThreadKey) throws -> Bool {
        let flagged = try db.cachedStatement(sql: """
            SELECT 1 FROM thread_label t LEFT JOIN label l ON l.account_id = t.account_id AND l.id = t.label_id
            WHERE t.account_id = ? AND t.thread_id = ? AND (t.label_id = 'STARRED' OR lower(l.name) = 'vip')
            """)
        let thread: StatementArguments = [key.accountID, key.threadID]
        if try Int.fetchOne(flagged, arguments: thread) != nil { return false }
        let messages = try db.cachedStatement(sql: """
            SELECT m.id, m.subject, m.snippet, m.list_unsubscribe, m.auto_submitted, m.precedence,
              m.calendar_method FROM message m
            WHERE m.account_id = ? AND m.thread_id = ? AND \(ThreadIndex.liveSQL)
            """)
        let people = try db.cachedStatement(sql: """
            SELECT role, email FROM participant WHERE account_id = ? AND message_id = ? AND role IN ('from', 'cc')
            """)
        var sender: String?
        for message in try Row.fetchAll(messages, arguments: thread) {
            // An invitation waits for an answer, whoever sent it.
            if !(message["calendar_method"] as String).isEmpty { return false }
            let subject: String = message["subject"], snippet: String = message["snippet"]
            if isUrgent(subject) || asksForYou(subject) || asksForYou(snippet) { return false }
            var from = ""
            var reasons: [String] = []
            for row in try Row.fetchAll(people, arguments: [key.accountID, message["id"] as String]) {
                let email = (row["email"] as String).lowercased()
                if row["role"] as String == "from" {
                    from = email
                } else if let at = email.firstIndex(of: "@"), email[email.index(after: at)...].hasPrefix("noreply.") {
                    reasons.append(String(email[..<at]))
                }
            }
            if from.isEmpty || (sender ?? from) != from { return false }
            sender = from
            guard isMachine(from: from, listUnsubscribe: message["list_unsubscribe"],
                            autoSubmitted: message["auto_submitted"], precedence: message["precedence"]) else { return false }
            if isGitHub(from) && (reasons.isEmpty || !reasons.allSatisfy(quietReasons.contains)) { return false }
        }
        return sender != nil
    }
}

extension MailStore {
    public func bundleSettings() throws -> BundleSettings {
        try db.read { db in try Self.bundleSettings(db) }
    }

    private static func bundleSettings(_ db: Database) throws -> BundleSettings {
        guard let body = try String.fetchOne(db, sql: "SELECT value FROM setting WHERE key = 'bundles'")
        else { return BundleSettings() }
        return (try? JSONDecoder().decode(BundleSettings.self, from: Data(body.utf8))) ?? BundleSettings()
    }

    public func save(_ settings: BundleSettings) throws {
        let body = String(decoding: try JSONEncoder().encode(settings), as: UTF8.self)
        try write { db in
            try db.execute(sql: "INSERT OR REPLACE INTO setting (key, value) VALUES ('bundles', ?)", arguments: [body])
        }
    }

    /// What "bundle this sender" on a thread would bundle; nil for mail a person wrote.
    public func bundleSource(of key: ThreadKey) throws -> BundleSource? {
        try db.read { db in try Bundling.source(db, key) }
    }

    /// The bundles of the inbox, or of one split of it: every thread of an enabled source that may be
    /// bundled, however far down the list. A single thread is no bundle.
    public func bundles(_ mailbox: Mailbox, accountID: String? = nil, excluding: Set<ThreadKey> = []) throws -> [MailBundle] {
        var split: String?
        switch mailbox {
        case .inbox: break
        case .split(let id): split = id
        default: return []
        }
        return try db.read { db in
            let enabled = Dictionary(try Self.bundleSettings(db).on.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            guard !enabled.isEmpty else { return [] }
            var result: [MailBundle] = []
            // Only rows of the senders in question come out of SQLite. Participants are stored in lowercase.
            let senders = Set(enabled.keys.map { $0.hasPrefix("github:") ? "notifications@github.com" : $0 }).sorted()
            // Read from whichever is smaller: all mail of these senders, or the inbox (or split).
            let fromInbox = split == nil ? """
                thread_label l CROSS JOIN thread t ON t.account_id = l.account_id AND t.thread_id = l.thread_id
                  CROSS JOIN message m ON m.account_id = t.account_id AND m.id = t.latest_id
                  CROSS JOIN participant p ON p.account_id = m.account_id AND p.message_id = m.id AND p.role = 'from'
                WHERE l.account_id = ?1 AND l.label_id = 'INBOX'
                """ : """
                thread t CROSS JOIN message m ON m.account_id = t.account_id AND m.id = t.latest_id
                  CROSS JOIN participant p ON p.account_id = m.account_id AND p.message_id = m.id AND p.role = 'from'
                WHERE t.account_id = ?1 AND t.split = ?2 AND t.split IS NOT NULL
                """
            let fromSender = """
                participant p CROSS JOIN message m ON m.account_id = p.account_id AND m.id = p.message_id
                  CROSS JOIN thread t ON t.account_id = m.account_id AND t.thread_id = m.thread_id AND t.latest_id = m.id
                  CROSS JOIN thread_label l ON l.account_id = t.account_id AND l.thread_id = t.thread_id
                    AND l.label_id = 'INBOX'
                WHERE p.account_id = ?1 AND p.role = 'from' AND (?2 IS NULL OR t.split = ?2)
                """
            // ?1 is the account, ?2 the split, the senders follow.
            let wanted = "p.email IN (\(senders.indices.map { "?\($0 + 3)" }.joined(separator: ",")))"
            let sent = try db.cachedStatement(sql: """
                SELECT COUNT(*) FROM participant p WHERE p.account_id = ?1 AND \(wanted)
                """)
            let held = try db.cachedStatement(sql: """
                SELECT COUNT(*) FROM thread_label WHERE account_id = ? AND label_id = 'INBOX'
                """)
            for account in try Self.accountIDs(db, accountID) {
                var found: [String: [ThreadKey]] = [:]
                var order: [String] = []
                let arguments = StatementArguments([account, split] + senders.map { $0 })
                let few = try Int.fetchOne(sent, arguments: arguments)! < Int.fetchOne(held, arguments: [account])!
                let inbox = try db.cachedStatement(sql: """
                    SELECT t.thread_id, p.email, m.list_id FROM \(few ? fromSender : fromInbox) AND \(wanted)
                    ORDER BY t.latest DESC
                    """)
                let rows = try Row.fetchCursor(inbox, arguments: arguments)
                var candidates: [(ThreadKey, String)] = []
                while let row = try rows.next() {
                    let source = Bundling.source(email: row["email"], name: "", listID: row["list_id"]).id
                    if enabled[source] != nil { candidates.append((ThreadKey(account, row["thread_id"]), source)) }
                }
                for (key, source) in candidates where !excluding.contains(key) {
                    guard try Bundling.isQuiet(db, key) else { continue }
                    if found[source] == nil { order.append(source) }
                    found[source, default: []].append(key)
                }
                for source in order {
                    let keys = found[source]!
                    if keys.count > 1 {
                        result.append(MailBundle(accountID: account, source: enabled[source]!,
                                                 threads: try Self.summaries(db, keys)))
                    }
                }
            }
            return result
        }
    }

    /// The source among these threads with the most mail worth one row, to be offered. nil below
    /// `atLeast`, and for what is already bundled or was refused.
    public func bundleSuggestion(among keys: [ThreadKey], atLeast: Int = 5, now: Date = Date()) throws -> (source: BundleSource, count: Int)? {
        try db.read { db in
            let settings = try Self.bundleSettings(db)
            let taken = settings.never.union(settings.on.map(\.id))
                .union(settings.later.filter { $0.value > now }.keys)
            var found: [String: (source: BundleSource, count: Int)] = [:]
            for key in keys {
                guard let source = try Bundling.source(db, key), !taken.contains(source.id),
                      try Bundling.isQuiet(db, key) else { continue }
                found[source.id, default: (source, 0)].count += 1
            }
            return found.values.filter { $0.count >= atLeast }
                .max { ($0.count, $1.source.id) < ($1.count, $0.source.id) }
        }
    }
}
