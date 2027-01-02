import Foundation
import GRDB

/// Another company the owner writes with, known by its domain.
public struct Company: Sendable, Equatable {
    public var domain: String
    public var latest: Date
    /// What of it waits for the owner.
    public var open: Int

    /// "Borealis" of "borealis.example".
    public static func name(_ domain: String) -> String {
        let first = domain.prefix { $0 != "." }
        return first.count <= 3 ? first.uppercased() : first.prefix(1).uppercased() + first.dropFirst()
    }
}

/// Everything about one company that is not the list of its threads.
public struct CompanyPage: Sendable, Equatable {
    public struct Person: Sendable, Equatable {
        public var address: Address
        /// Last seen on a mail, whoever wrote it.
        public var latest: Date
    }
    public struct File: Sendable, Equatable {
        public var accountID: String
        public var messageID: String
        public var date: Date
        public var attachment: Attachment
    }
    public var domain: String
    public var people: [Person]
    public var files: [File]
    public var threads: Int
}

/// The owner's say about the list of companies. Kept with the settings.
public struct CompanyChoice: Codable, Sendable, Equatable {
    public var hidden: Set<String> = []
    /// On top, however old.
    public var pinned: [String] = []
    public init() {}
}

/// Notes which companies take part in each thread a write touched.
enum CompanyIndex {
    static func isReady(_ db: Database) throws -> Bool { try db.tableExists("thread_company") }

    static func update(_ db: Database, _ key: ThreadKey) throws {
        try db.cachedStatement(sql: "DELETE FROM thread_company WHERE account_id = ? AND thread_id = ?")
            .execute(arguments: [key.accountID, key.threadID])
        let rows = try Row.fetchCursor(db.cachedStatement(sql: """
            SELECT p.role, p.email, m.date, m.list_id, m.list_unsubscribe, m.auto_submitted, m.precedence,
              EXISTS (SELECT 1 FROM message_label s WHERE s.account_id = m.account_id AND s.message_id = m.id
                AND s.label_id = 'SENT') AS sent
            FROM message m CROSS JOIN participant p ON p.account_id = m.account_id AND p.message_id = m.id
            WHERE m.account_id = ?1 AND m.thread_id = ?2 AND p.role IN ('from', 'to', 'cc') AND \(ThreadIndex.liveSQL)
            """), arguments: [key.accountID, key.threadID])
        var found: [String: (latest: Double, person: Bool, sent: Bool)] = [:]
        while let row = try rows.next() {
            guard let domain = SenderDomain.of(row["email"]) else { continue }
            let role: String = row["role"], sent: Bool = row["sent"]
            let person = role == "from" && !sent && (row["list_id"] as String).isEmpty && !Bundling.isMachine(
                from: row["email"], listUnsubscribe: row["list_unsubscribe"], autoSubmitted: row["auto_submitted"],
                precedence: row["precedence"])
            var entry = found[domain] ?? (0, false, false)
            entry.latest = max(entry.latest, row["date"])
            entry.person = entry.person || person
            entry.sent = entry.sent || sent && role != "from"
            found[domain] = entry
        }
        for (domain, entry) in found {
            try db.cachedStatement(sql: """
                INSERT INTO thread_company (account_id, thread_id, domain, latest, person, sent) VALUES (?, ?, ?, ?, ?, ?)
                """).execute(arguments: [key.accountID, key.threadID, domain, entry.latest, entry.person, entry.sent])
        }
    }
}

extension MailStore {
    /// The owner's own companies, which are nobody's client.
    private static func ownDomains(_ db: Database) throws -> Set<String> {
        Set(try String.fetchAll(db, sql: "SELECT email FROM account UNION SELECT email FROM own_address")
            .compactMap { SenderDomain.of($0) })
    }

    /// Companies the owner has written to, or whose people wait for an answer, newest first.
    /// A shop that only sends mail is none.
    public func companies(accountID: String? = nil, open: [LooseEnd], now: Date, since: Date) throws -> [Company] {
        let choice = try companyChoice()
        return try db.read { db in
            let own = try Self.ownDomains(db)
            var waiting: [String: Int] = [:]
            let domains = try db.cachedStatement(sql: "SELECT domain FROM thread_company WHERE account_id = ? AND thread_id = ? AND (person = 1 OR ? AND sent = 1)")
            // A promise may stand in a thread where nobody there has written yet.
            for end in open where end.kind == .turn || end.kind == .promise || end.group(now: now) == .soon {
                for domain in try String.fetchAll(domains, arguments: [end.key.accountID, end.key.threadID, end.kind == .promise]) { waiting[domain, default: 0] += 1 }
            }
            // Only what is recent is read, not the whole mailbox: this runs at every refresh.
            var latest: [String: Double] = [:]
            for row in try Row.fetchAll(db, sql: """
                SELECT domain, MAX(latest) AS latest FROM thread_company
                WHERE latest >= ?2 AND (?1 IS NULL OR account_id = ?1) GROUP BY domain
                """, arguments: [accountID, since.timeIntervalSince1970]) { latest[row["domain"]] = row["latest"] }
            for domain in choice.pinned where latest[domain] == nil {
                latest[domain] = try Double.fetchOne(db, sql: """
                    SELECT latest FROM thread_company WHERE domain = ?1 AND (?2 IS NULL OR account_id = ?2) ORDER BY latest DESC LIMIT 1
                    """, arguments: [domain, accountID])
            }
            let known = try db.cachedStatement(sql: """
                SELECT EXISTS (SELECT 1 FROM thread_company WHERE domain = ?1 AND person = 1)
                  AND EXISTS (SELECT 1 FROM thread_company WHERE domain = ?1 AND sent = 1)
                """)
            let found = try latest.compactMap { domain, date -> Company? in
                guard !own.contains(domain), !choice.hidden.contains(domain),
                      try choice.pinned.contains(domain) || waiting[domain] != nil || Bool.fetchOne(known, arguments: [domain]) == true
                else { return nil }
                return Company(domain: domain, latest: Date(timeIntervalSince1970: date), open: waiting[domain] ?? 0)
            }
            return found.sorted { a, b in
                let left = choice.pinned.contains(a.domain), right = choice.pinned.contains(b.domain)
                return left != right ? left : a.latest != b.latest ? a.latest > b.latest : a.domain < b.domain
            }
        }
    }

    static func companyKeys(_ db: Database, _ domain: String, accountID: String?, limit: Int) throws -> [ThreadKey] {
        try Row.fetchAll(db, sql: """
            SELECT account_id, thread_id FROM thread_company WHERE domain = ?1 AND (?2 IS NULL OR account_id = ?2)
            ORDER BY latest DESC LIMIT ?3
            """, arguments: [domain, accountID, limit]).map { ThreadKey($0["account_id"], $0["thread_id"]) }
    }

    /// The company of a thread: of its newest mail, else any. Nil when everyone is of the owner's own.
    public func company(of key: ThreadKey) throws -> String? {
        try db.read { db in
            let own = try Self.ownDomains(db)
            return try String.fetchAll(db, sql: """
                SELECT domain FROM thread_company WHERE account_id = ? AND thread_id = ? ORDER BY person DESC, latest DESC, domain
                """, arguments: [key.accountID, key.threadID]).first { !own.contains($0) }
        }
    }

    public func companyPage(_ domain: String, accountID: String? = nil) throws -> CompanyPage {
        try db.read { db in
            let keys = try Self.companyKeys(db, domain, accountID: accountID, limit: 200)
            var people: [String: CompanyPage.Person] = [:], files: [CompanyPage.File] = []
            let addresses = try db.cachedStatement(sql: """
                SELECT p.email, p.name, m.date FROM message m CROSS JOIN participant p
                  ON p.account_id = m.account_id AND p.message_id = m.id AND p.role IN ('from', 'to', 'cc')
                WHERE m.account_id = ? AND m.thread_id = ?
                """)
            let parts = try db.cachedStatement(sql: """
                SELECT a.*, m.date FROM message m CROSS JOIN attachment a ON a.account_id = m.account_id AND a.message_id = m.id
                WHERE m.account_id = ?1 AND m.thread_id = ?2 AND a.filename <> '' AND a.content_id = '' AND \(ThreadIndex.liveSQL)
                """)
            for key in keys {
                for row in try Row.fetchAll(addresses, arguments: [key.accountID, key.threadID]) {
                    let email: String = row["email"]
                    guard SenderDomain.of(email) == domain, !Bundling.isMachine(from: email) else { continue }
                    let date = Date(timeIntervalSince1970: row["date"]), name: String = row["name"]
                    var person = people[email] ?? .init(address: Address(email: email), latest: date)
                    person.latest = max(person.latest, date)
                    if person.address.name.isEmpty, name.lowercased() != email { person.address.name = name }
                    people[email] = person
                }
                for row in try Row.fetchAll(parts, arguments: [key.accountID, key.threadID]) {
                    files.append(.init(accountID: key.accountID, messageID: row["message_id"], date: Date(timeIntervalSince1970: row["date"]),
                                       attachment: Attachment(partID: row["part_id"], filename: row["filename"], mimeType: row["mime_type"],
                                                              size: row["size"], attachmentID: row["attachment_id"])))
                }
            }
            let calendar = ["text/calendar", "application/ics"]
            // The same file quoted on in a thread is listed once, from its newest mail.
            var seen: Set<String> = []
            files = files.filter { !calendar.contains($0.attachment.mimeType) }.sorted { $0.date != $1.date ? $0.date > $1.date : $0.attachment.filename < $1.attachment.filename }
                .filter { seen.insert("\($0.attachment.filename)/\($0.attachment.size)").inserted }
            return CompanyPage(domain: domain, people: people.values.sorted {
                $0.latest != $1.latest ? $0.latest > $1.latest : $0.address.email < $1.address.email
            }, files: files, threads: keys.count)
        }
    }

    public func companyChoice() throws -> CompanyChoice {
        try db.read { db in
            guard let body = try String.fetchOne(db, sql: "SELECT value FROM setting WHERE key = 'companies'") else { return CompanyChoice() }
            return (try? JSONDecoder().decode(CompanyChoice.self, from: Data(body.utf8))) ?? CompanyChoice()
        }
    }

    public func save(_ choice: CompanyChoice) throws {
        let body = String(decoding: try JSONEncoder().encode(choice), as: UTF8.self)
        try write { db in
            try db.execute(sql: "INSERT OR REPLACE INTO setting (key, value) VALUES ('companies', ?)", arguments: [body])
        }
    }
}
