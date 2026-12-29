import Foundation
import GRDB

/// A rule that the way mail was filed suggests.
public struct Habit: Sendable, Equatable {
    /// An address, or "@domain" for a whole company.
    public var who: String
    public var rule: Rule
    /// What the rule would do with the newest mail.
    public var trial: RuleTrial
}

/// What the offers remember between runs. Kept with the settings, so it needs no table of its own.
public struct HabitMemory: Codable, Sendable, Equatable {
    /// Senders never to be asked about.
    public var never: Set<String> = []
    /// Senders put off, until when.
    public var later: [String: Date] = [:]
    /// When the last offer was made.
    public var offered: Date?

    public init() {}
}

/// What was done with one thread and still holds.
private struct Filing {
    var key: ThreadKey
    var sender: String
    var actions: [RuleAction]
}

public enum Habits {
    /// Threads filed the same way before a rule is offered.
    static let filed = 3
    /// Archiving says less than choosing a folder, so it takes more of it.
    static let archived = 4
    /// Of what was filed from a sender, this much has to agree.
    static let share = 0.8
    /// Between one offer and the next.
    public static let pause: TimeInterval = 86_400
    /// How long "not now" lasts.
    public static let putOff: TimeInterval = 14 * 86_400
    /// Older filing is no habit.
    static let memory: TimeInterval = 30 * 86_400
}

extension MailStore {
    public func habitMemory() throws -> HabitMemory {
        try db.read { db in
            guard let body = try String.fetchOne(db, sql: "SELECT value FROM setting WHERE key = 'habits'") else {
                return HabitMemory()
            }
            return (try? JSONDecoder().decode(HabitMemory.self, from: Data(body.utf8))) ?? HabitMemory()
        }
    }

    public func save(_ memory: HabitMemory) throws {
        let body = String(decoding: try JSONEncoder().encode(memory), as: UTF8.self)
        try write { db in
            try db.execute(sql: "INSERT OR REPLACE INTO setting (key, value) VALUES ('habits', ?)", arguments: [body])
        }
    }

    /// A rule worth offering about the senders of the threads just filed; nil most of the time.
    public func habit(after keys: [ThreadKey], now: Date = Date()) throws -> Habit? {
        let memory = try habitMemory()
        if let offered = memory.offered, now.timeIntervalSince(offered) < Habits.pause { return nil }
        let accounts = try accounts()
        let own = accounts.map(\.email)
        let ownAddresses = Set(own.map { $0.lowercased() })
        let found: (sender: [String], filings: [Filing]) = try db.read { db in
            var senders: [String] = []
            for key in keys.prefix(20) {
                if let sender = try Self.sender(db, key, not: ownAddresses), !senders.contains(sender) {
                    senders.append(sender)
                }
            }
            return (senders, senders.isEmpty ? [] : try Self.filings(db, since: now.addingTimeInterval(-Habits.memory),
                                                                      not: ownAddresses))
        }
        let rules = try rules()
        for sender in found.sender {
            let domain = SenderDomain.of(sender, own: own)
            let group = domain.map { "@" + $0 }
            if memory.never.contains(sender) || group.map(memory.never.contains) == true { continue }
            // The whole company first, when more than one person there was filed the same way.
            var scopes: [(who: String, filings: [Filing])] = []
            if let domain, let group, !memory.never.contains(where: { $0.hasSuffix("@" + domain) }) {
                let all = found.filings.filter { SenderDomain.of($0.sender, own: own) == domain }
                if Set(all.map(\.sender)).count > 1 { scopes.append((group, all)) }
            }
            scopes.append((sender, found.filings.filter { $0.sender == sender }))
            for scope in scopes {
                if let until = memory.later[scope.who], until > now { continue }
                if let habit = try offer(scope.who, scope.filings, rules: rules, accounts: accounts.count) {
                    return habit
                }
            }
        }
        return nil
    }

    private func offer(_ who: String, _ filings: [Filing], rules: [Rule], accounts: Int) throws -> Habit? {
        var counts: [String: (action: RuleAction, filings: [Filing])] = [:]
        for filing in filings {
            for action in filing.actions {
                counts["\(action.kind)\u{1F}\(action.value.lowercased())", default: (action, [])].filings.append(filing)
            }
        }
        // A folder says the most, so it goes before a label.
        let order: [RuleAction.Kind] = [.moveToFolder, .addLabel, .archive]
        let candidates = counts.values.filter { entry in
            guard let kind = entry.action.type else { return false }
            return entry.filings.count >= (kind == .archive ? Habits.archived : Habits.filed)
                && Double(entry.filings.count) >= Habits.share * Double(filings.count)
        }.sorted { a, b in
            let left = order.firstIndex { $0 == a.action.type } ?? 0, right = order.firstIndex { $0 == b.action.type } ?? 0
            return left != right ? left < right : a.filings.count != b.filings.count
                ? a.filings.count > b.filings.count : a.action.value < b.action.value
        }
        for entry in candidates {
            // A rule that is there already, switched on or off, has been decided about.
            var covered = false
            for filing in entry.filings.prefix(3) {
                guard let facts = try facts(filing.key) else { continue }
                if rules.contains(where: { rule in
                    facts.test(rule.conditions, any: rule.any) == .yes && rule.actions.contains { action in
                        action.type == entry.action.type && MailLabel.sameName(action.value, entry.action.value)
                            || entry.action.type == .archive && action.type == .moveToFolder
                    }
                }) { covered = true }
            }
            if covered { continue }
            let condition = who.hasPrefix("@") ? Condition(.fromDomain, String(who.dropFirst()))
                : Condition(.fromAddress, who)
            let used = Set(entry.filings.map(\.key.accountID))
            let rule = Rule(name: who, accountIDs: used.count < accounts ? used.sorted() : [], conditions: [condition],
                            actions: [entry.action])
            return Habit(who: who, rule: rule, trial: try trial(rule))
        }
        return nil
    }

    /// Who wrote the thread: the newest author that is not one of the owner's addresses.
    static func sender(_ db: Database, _ key: ThreadKey, not own: Set<String>) throws -> String? {
        try String.fetchAll(db.cachedStatement(sql: """
            SELECT p.email FROM message m CROSS JOIN participant p
              ON p.account_id = m.account_id AND p.message_id = m.id AND p.role = 'from'
            WHERE m.account_id = ? AND m.thread_id = ? ORDER BY m.date DESC
            """), arguments: [key.accountID, key.threadID])
            .lazy.map { $0.lowercased() }.first { !own.contains($0) }
    }

    /// The threads the owner filed by hand lately, and what of that still holds: an undo, a snooze
    /// that woke or a change back leaves nothing behind.
    private static func filings(_ db: Database, since: Date, not own: Set<String>) throws -> [Filing] {
        // Newest changes by primary key, so the cost does not grow with the log.
        let rows = try Row.fetchAll(db, sql: """
            SELECT account_id, thread_id, date, source, body FROM change_log ORDER BY id DESC LIMIT 1000
            """)
        var added: [ThreadKey: Set<String>] = [:]
        var order: [ThreadKey] = []
        for row in rows where row["source"] as String == ChangeSource.user.rawValue
            && row["date"] as Double >= since.timeIntervalSince1970 {
            let key = ThreadKey(row["account_id"], row["thread_id"])
            if added[key] == nil { order.append(key) }
            let body = try JSONDecoder().decode(ChangedNames.self, from: Data((row["body"] as String).utf8))
            added[key, default: []].formUnion(body.added)
            // Leaving the inbox is noted as a removal.
            if body.removed.contains("INBOX") { added[key, default: []].insert("") }
        }
        var result: [Filing] = []
        for key in order {
            guard let done = added[key], let sender = try sender(db, key, not: own) else { continue }
            let now = try Row.fetchAll(db.cachedStatement(sql: """
                SELECT t.label_id AS id, l.name AS name, l.kind AS kind, l.is_system AS is_system
                FROM thread_label t LEFT JOIN label l ON l.account_id = t.account_id AND l.id = t.label_id
                WHERE t.account_id = ? AND t.thread_id = ?
                """), arguments: [key.accountID, key.threadID])
            let ids = Set(now.map { $0["id"] as String })
            if !ids.isDisjoint(with: ["TRASH", "SPAM"]) { continue }
            var actions: [RuleAction] = []
            var foldered = false
            for row in now where row["is_system"] as Bool? == false {
                let name: String = row["name"]
                guard done.contains(name) else { continue }
                let folder = row["kind"] as String == LabelKind.folder.rawValue
                if folder { foldered = true }
                actions.append(RuleAction(folder ? .moveToFolder : .addLabel, name))
            }
            // Archived without being opened: what was read first says nothing about the next one.
            if !foldered, done.contains(""), !ids.contains("INBOX"), ids.contains("UNREAD"),
               try Int.fetchOne(db.cachedStatement(sql: "SELECT 1 FROM snooze WHERE account_id = ? AND thread_id = ?"),
                                arguments: [key.accountID, key.threadID]) == nil {
                actions.append(RuleAction(.archive))
            }
            // A thread with nothing left of it counts neither way.
            if !actions.isEmpty { result.append(Filing(key: key, sender: sender, actions: actions)) }
        }
        return result
    }
}

private struct ChangedNames: Decodable {
    var added: [String]
    var removed: [String]
}
