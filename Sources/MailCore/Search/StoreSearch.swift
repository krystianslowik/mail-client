import Foundation
import GRDB

/// Local search. Every value of the query is a bound argument; the SQL is made of fixed pieces.
/// A thread is found when one of its messages satisfies all the terms.
extension MailStore {
    /// Spam and trash are searched only for `allowBins`, and then only when the query asks with `in:`.
    /// An agent's search leaves it off.
    public func search(_ query: String, accountID: String? = nil, limit: Int = 50,
                       allowBins: Bool = false) throws -> [ThreadSummary] {
        let query = SearchQuery(query)
        if query.isEmpty || (!allowBins && (query.scope == .spam || query.scope == .trash)) { return [] }
        return try db.read { db in
            let accounts = try Self.accountIDs(db, accountID)
            var found: [ThreadSummary] = []
            if query.scope == .live || query.scope == .anywhere {
                found = try Self.summaries(db, Self.liveMatches(db, query, accounts, limit: limit))
            }
            if allowBins && query.scope != .live {
                for bin in Self.bins(query.scope) {
                    var matches: [(key: ThreadKey, latest: Double)] = []
                    for account in accounts {
                        matches += try Self.binMatches(db, query, bin, account, limit: limit)
                    }
                    let keys = matches.sorted { $0.latest > $1.latest }.prefix(limit).map(\.key)
                    let seen = Set(found.map(\.key))
                    found += try Self.binSummaries(db, keys.filter { !seen.contains($0) }, bin)
                }
                found = Array(found.sorted { $0.date > $1.date }.prefix(limit))
            }
            return found
        }
    }

    private static func bins(_ scope: SearchQuery.Scope) -> [String] {
        switch scope {
        case .live: []
        case .spam: ["SPAM"]
        case .trash: ["TRASH"]
        case .anywhere: ["TRASH", "SPAM"]
        }
    }

    /// The rows for messages Gmail found, whether or not the local index would find them.
    public func hits(_ ids: [String: [String]], for query: String) throws -> [ThreadSummary] {
        let scope = SearchQuery(query).scope
        return try db.read { db in
            var live: [ThreadKey] = []
            var binned: [String: [ThreadKey]] = [:]
            var seen: Set<ThreadKey> = []
            let thread = try db.cachedStatement(sql: "SELECT thread_id FROM message WHERE account_id = ? AND id = ?")
            let labels = try db.cachedStatement(sql: """
                SELECT label_id FROM effective_label WHERE account_id = ? AND message_id = ?
                """)
            for (account, messages) in ids.sorted(by: { $0.key < $1.key }) {
                for id in messages {
                    guard let threadID = try String.fetchOne(thread, arguments: [account, id]) else { continue }
                    // What was thrown away here and Gmail does not know yet stays out.
                    let own = try String.fetchSet(labels, arguments: [account, id])
                    let bin = own.contains("TRASH") ? "TRASH" : own.contains("SPAM") ? "SPAM" : nil
                    let wanted: Bool = switch scope {
                    case .live: bin == nil
                    case .spam: bin == "SPAM"
                    case .trash: bin == "TRASH"
                    case .anywhere: true
                    }
                    guard wanted, bin == nil || !own.contains("DRAFT") else { continue }
                    let key = ThreadKey(account, threadID)
                    if let bin { binned[bin, default: []].append(key) } else if seen.insert(key).inserted { live.append(key) }
                }
            }
            var found = try Self.summaries(db, live)
            for (bin, keys) in binned.sorted(by: { $0.key > $1.key }) {
                found += try Self.binSummaries(db, keys.filter { seen.insert($0).inserted }, bin)
            }
            return found.sorted { $0.date > $1.date }
        }
    }

    // MARK: Matching

    private struct Clause {
        var sql: String
        var arguments: [any DatabaseValueConvertible] = []
    }

    /// Up to this many text matches the search starts from them; above, from the newest threads,
    /// which then soon fill the list.
    private static let fewMatches = 3000

    private static func expression(_ words: [String], prefix: Bool) -> String {
        words.map { prefix ? "\"\($0)\"*" : "\"\($0)\"" }.joined(separator: " ")
    }

    /// What FTS5 can answer for every positive term, field operators included.
    private static func matchExpression(_ query: SearchQuery) -> String? {
        let parts: [String] = query.terms.filter { !$0.negated }.compactMap {
            switch $0.kind {
            case .text(let words, let phrase):
                phrase ? "\"\(words.joined(separator: " "))\"" : expression(words, prefix: true)
            case .person(_, let words), .subject(let words): expression(words, prefix: true)
            default: nil
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// Label ids of one account that carry the name.
    private static func labelIDs(_ db: Database, _ account: String, _ key: String) throws -> [String] {
        try Row.fetchAll(db, sql: "SELECT id, name FROM label WHERE account_id = ?", arguments: [account])
            .filter { SearchQuery.labelKey($0["name"]) == key }
            .map { $0["id"] }
    }

    private static func labelled(_ ids: [String]) -> Clause {
        let marks = ids.map { _ in "?" }.joined(separator: ", ")
        return Clause(sql: """
            EXISTS (SELECT 1 FROM effective_label z WHERE z.account_id = x.account_id AND z.message_id = x.id
              AND z.label_id IN (\(marks)))
            """, arguments: ids)
    }

    /// Conditions on a message `x` of the account. `all` is nil when nothing there can match.
    /// `index` leaves positive text out when the query already runs on the text index.
    private static func clauses(_ db: Database, _ query: SearchQuery, _ account: String,
                                index: Bool) throws -> (all: [Clause]?, label: String?) {
        var clauses: [Clause] = []
        // A positive label narrows the threads to walk.
        var label: String?
        for term in query.terms {
            var clause: Clause
            switch term.kind {
            case .text(let words, let phrase):
                if !term.negated && index { continue }
                // Excluding goes by whole words, as Gmail does: -art must not drop "article".
                let match = term.negated || phrase
                    ? "\"\(words.joined(separator: " "))\"" : expression(words, prefix: true)
                // The plus keeps SQLite from looking messages up by rowid instead of by thread.
                clause = Clause(sql: "+x.rowid IN (SELECT rowid FROM message_fts WHERE message_fts MATCH ?)",
                                arguments: [match])
            case .person(let role, let words):
                clause = Clause(sql: """
                    EXISTS (SELECT 1 FROM participant p WHERE p.account_id = x.account_id AND p.message_id = x.id
                      AND p.role = ? AND \(Self.words(term))(p.name || ' ' || p.email, ?))
                    """, arguments: [role.rawValue, words.joined(separator: " ")])
            case .me(let role):
                clause = Clause(sql: """
                    EXISTS (SELECT 1 FROM participant p WHERE p.account_id = x.account_id AND p.message_id = x.id
                      AND p.role = ? AND (p.email = (SELECT lower(email) FROM account WHERE id = x.account_id)
                        OR p.email IN (SELECT email FROM own_address WHERE account_id = x.account_id)))
                    """, arguments: [role.rawValue])
            case .subject(let words):
                clause = Clause(sql: "\(Self.words(term))(x.subject, ?)", arguments: [words.joined(separator: " ")])
            case .filename(let name):
                clause = Clause(sql: """
                    EXISTS (SELECT 1 FROM attachment a WHERE a.account_id = x.account_id AND a.message_id = x.id
                      AND mail_contains(a.filename, ?))
                    """, arguments: [name])
            case .attachment:
                // Pictures shown inside the text are not attachments.
                clause = Clause(sql: """
                    EXISTS (SELECT 1 FROM attachment a WHERE a.account_id = x.account_id AND a.message_id = x.id
                      AND a.content_id = '')
                    """)
            case .system(let id):
                clause = labelled([id])
                if !term.negated && (label == nil || label == "INBOX") { label = id }
            case .label(let key):
                var ids = try labelIDs(db, account, key)
                // System labels go by their id, but spam and trash only open with in:.
                let system = key.uppercased()
                if ["INBOX", "SENT", "STARRED", "UNREAD", "IMPORTANT", "DRAFT"].contains(system) { ids.append(system) }
                if ids.isEmpty {
                    if term.negated { continue }
                    return (nil, nil)
                }
                clause = labelled(ids)
                if !term.negated && ids.count == 1 { label = ids[0] }
            case .date(let before, let time):
                clause = Clause(sql: before ? "x.date < ?" : "x.date >= ?", arguments: [time])
            }
            if term.negated { clause.sql = "NOT (\(clause.sql))" }
            clauses.append(clause)
        }
        return (clauses, label)
    }

    private static func liveMatches(_ db: Database, _ query: SearchQuery, _ accounts: [String],
                                    limit: Int) throws -> [ThreadKey] {
        let match = matchExpression(query)
        var fromText = false
        if let match {
            fromText = try Int.fetchOne(db, sql: """
                SELECT COUNT(*) FROM (SELECT 1 FROM message_fts WHERE message_fts MATCH ? LIMIT \(fewMatches))
                """, arguments: [match])! < fewMatches
        }
        // `after:` cuts off the threads that are older altogether.
        let after = query.terms.compactMap { term -> Double? in
            if case .date(false, let time) = term.kind, !term.negated { time } else { nil }
        }.max()
        let live = Clause(sql: """
            NOT EXISTS (SELECT 1 FROM effective_label z WHERE z.account_id = x.account_id
              AND z.message_id = x.id AND z.label_id IN ('SPAM', 'TRASH'))
            """)
        var found: [(key: ThreadKey, latest: Double)] = []
        for account in accounts {
            let (all, label) = try clauses(db, query, account, index: fromText)
            guard var conditions = all else { continue }
            conditions.append(live)
            let tests = conditions.map(\.sql).joined(separator: " AND ")
            var arguments: [any DatabaseValueConvertible] = []
            let sql: String
            if fromText, let match {
                sql = """
                    SELECT DISTINCT t.thread_id, t.latest FROM message_fts f
                      CROSS JOIN message x ON x.rowid = f.rowid
                      CROSS JOIN thread t ON t.account_id = x.account_id AND t.thread_id = x.thread_id
                    WHERE message_fts MATCH ? AND x.account_id = ? AND \(tests)
                    ORDER BY t.latest DESC LIMIT ?
                    """
                arguments = [match, account]
                arguments += conditions.flatMap(\.arguments)
            } else {
                var from = "thread t WHERE t.account_id = ?"
                arguments = [account]
                if let label {
                    from = "thread_label t WHERE t.account_id = ? AND t.label_id = ?"
                    arguments.append(label)
                }
                if let after {
                    from += " AND t.latest >= ?"
                    arguments.append(after)
                }
                sql = """
                    SELECT t.thread_id, t.latest FROM \(from) AND EXISTS (SELECT 1 FROM message x
                      WHERE x.account_id = t.account_id AND x.thread_id = t.thread_id AND \(tests))
                    ORDER BY t.latest DESC LIMIT ?
                    """
                arguments += conditions.flatMap(\.arguments)
            }
            arguments.append(limit)
            for row in try Row.fetchAll(db, sql: sql, arguments: StatementArguments(arguments)) {
                found.append((ThreadKey(account, row["thread_id"]), row["latest"]))
            }
        }
        return found.sorted { $0.latest > $1.latest }.prefix(limit).map(\.key)
    }

    /// Matches among the messages of the trash or of spam. Both are small.
    private static func binMatches(_ db: Database, _ query: SearchQuery, _ bin: String, _ account: String,
                                   limit: Int) throws -> [(key: ThreadKey, latest: Double)] {
        guard let conditions = try clauses(db, query, account, index: false).all else { return [] }
        let tests = conditions.map { " AND " + $0.sql }.joined()
        var arguments: [any DatabaseValueConvertible] = [bin, account]
        arguments += conditions.flatMap(\.arguments)
        arguments.append(limit)
        return try Row.fetchAll(db, sql: """
            SELECT x.thread_id, MAX(x.date) AS latest
            FROM effective_label b CROSS JOIN message x ON x.account_id = b.account_id AND x.id = b.message_id
            WHERE b.label_id = ?1 AND b.account_id = ?2 AND NOT EXISTS (SELECT 1 FROM effective_label o
              WHERE o.account_id = x.account_id AND o.message_id = x.id
                AND (o.label_id = 'DRAFT' OR (?1 = 'SPAM' AND o.label_id = 'TRASH')))\(tests)
            GROUP BY x.thread_id ORDER BY latest DESC LIMIT ?
            """, arguments: StatementArguments(arguments))
            .map { (ThreadKey(account, $0["thread_id"]), $0["latest"]) }
    }

    // MARK: SQL functions

    /// Looking for "jan" finds Janina too; leaving "jan" out must not.
    private static func words(_ term: SearchQuery.Term) -> String { term.negated ? "mail_has_whole_words" : "mail_has_words" }

    /// Folding is not something SQL can do.
    static func addSearchFunctions(_ db: Database) {
        db.add(function: DatabaseFunction("mail_has_words", argumentCount: 2, pure: true) { values in
            guard let text = String.fromDatabaseValue(values[0]), let wanted = String.fromDatabaseValue(values[1])
            else { return false }
            let words = Folding.fold(text).split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
            return (" " + words).contains(" " + wanted)
        })
        db.add(function: DatabaseFunction("mail_has_whole_words", argumentCount: 2, pure: true) { values in
            guard let text = String.fromDatabaseValue(values[0]), let wanted = String.fromDatabaseValue(values[1])
            else { return false }
            let words = Folding.fold(text).split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
            return (" " + words + " ").contains(" " + wanted + " ")
        })
        db.add(function: DatabaseFunction("mail_contains", argumentCount: 2, pure: true) { values in
            guard let text = String.fromDatabaseValue(values[0]), let wanted = String.fromDatabaseValue(values[1])
            else { return false }
            return Folding.fold(text).contains(wanted)
        })
    }
}
