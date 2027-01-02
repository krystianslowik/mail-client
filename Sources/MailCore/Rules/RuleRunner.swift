import Foundation
import GRDB

/// Turns matching rules into queued label changes. The server learns of them through the usual queue.
public struct RuleRunner: Sendable {
    let store: MailStore
    /// Makes a label an action names but the account lacks.
    let createLabel: @Sendable (_ accountID: String, _ name: String, _ kind: LabelKind) async throws -> MailLabel

    public init(store: MailStore,
                createLabel: @escaping @Sendable (_ accountID: String, _ name: String,
                                              _ kind: LabelKind) async throws -> MailLabel) {
        self.store = store
        self.createLabel = createLabel
    }

    /// Makes the labels the rules name. Returns the rules that can run whole: one whose label the server
    /// refuses is left out, so that "label and archive" never archives without the label.
    func ready(_ accountID: String, _ rules: [Rule]) async throws -> [Rule] {
        var known = try store.labels(accountID)
        var usable: [Rule] = []
        for rule in rules {
            var whole = true
            for action in rule.actions where action.type == .addLabel || action.type == .moveToFolder {
                if known.contains(where: { MailLabel.sameName($0.name, action.value) }) { continue }
                do {
                    let kind: LabelKind = action.type == .moveToFolder ? .folder : .label
                    var label = try await createLabel(accountID, action.value, kind)
                    label.kind = kind
                    try store.addLabel(accountID, label)
                    known.append(label)
                } catch ProviderError.badRequest {
                    whole = false
                } catch ProviderError.http(409, _) {
                    whole = false
                }
            }
            if whole { usable.append(rule) }
        }
        return usable
    }

    /// Runs the queued messages of an account. Returns true when something changed.
    public func run(_ accountID: String) async throws -> Bool {
        let queued = try store.unruled(accountID)
        guard !queued.isEmpty else { return false }
        let rules = try store.rules().filter { $0.enabled && $0.applies(to: accountID) }
        var changed = false
        for message in queued {
            // Labels are made only for rules this message really matches.
            let matching = try store.matching(rules, accountID: accountID, messageID: message)
            // Before runRules marks the message done, so a quit in between asks again.
            try store.queueQuestions(rules, accountID: accountID, messageID: message)
            let usable = try await ready(accountID, matching)
            if try store.runRules(usable, accountID: accountID, messageID: message) { changed = true }
        }
        return changed
    }

    /// Applies one rule to the mail that is already there, as one batch.
    public func apply(_ rule: Rule, to threads: [ThreadKey]) async throws -> [LabelChange] {
        // With a model's choice in a name, each thread gets its own.
        var plans: [(key: ThreadKey, rule: Rule)] = []
        for key in threads {
            guard let facts = try store.facts(key) else { continue }
            let resolved = rule.resolved(facts)
            if !resolved.actions.isEmpty { plans.append((key, resolved)) }
        }
        for plan in plans {
            guard try await !ready(plan.key.accountID, [plan.rule]).isEmpty else { return [] }
        }
        let batch = UUID().uuidString
        return try plans.flatMap { try store.applyRule($0.rule, to: $0.key, batch: batch) }
    }
}

extension MailStore {
    /// Newest threads of the accounts the rule covers, tried without changing anything.
    public func trial(_ rule: Rule, limit: Int = 500) throws -> RuleTrial {
        try db.read { db in
            var result = RuleTrial()
            var newest: [(key: ThreadKey, latest: Double)] = []
            for account in try Self.accountIDs(db, nil) where rule.applies(to: account) {
                for row in try Row.fetchAll(db, sql: """
                    SELECT thread_id, latest FROM thread WHERE account_id = ? ORDER BY latest DESC LIMIT ?
                    """, arguments: [account, limit]) {
                    newest.append((ThreadKey(account, row["thread_id"]), row["latest"]))
                }
            }
            for key in newest.sorted(by: { $0.latest > $1.latest }).prefix(limit).map(\.key) {
                guard let facts = try Self.facts(db, key, deciding: nil, needs: rule.conditions) else { continue }
                result.checked += 1
                switch facts.test(rule.conditions, any: rule.any) {
                case .yes: result.matches.append(key)
                case .unknown:
                    result.unknown += 1
                    if rule.asksAI { result.open.append(key) }
                case .no: break
                }
            }
            return result
        }
    }

    /// What the actions of the rules add and remove, given the labels of the account. The first
    /// folder wins and labels add up.
    private static func plan(_ rules: [Rule], _ labels: [MailLabel], folders: Set<String>)
        -> (add: Set<String>, remove: Set<String>, archives: Bool, folder: Rule?, by: [Rule]) {
        var add: Set<String> = [], remove: Set<String> = [], archives = false, folder: Rule?, by: [Rule] = []
        func id(_ name: String) -> String? { labels.first { MailLabel.sameName($0.name, name) }?.id }
        for rule in rules {
            var used = false
            for action in rule.actions {
                switch action.type {
                case .addLabel:
                    if let label = id(action.value) { add.insert(label); used = true }
                case .moveToFolder:
                    guard folder == nil, let label = id(action.value) else { continue }
                    folder = rule
                    used = true
                    add.insert(label)
                    remove.insert("INBOX")
                    remove.formUnion(labels.filter { folders.contains($0.name.lowercased()) && $0.id != label }.map(\.id))
                case .archive:
                    archives = true
                    remove.insert("INBOX")
                    used = true
                case .markRead:
                    remove.insert("UNREAD")
                    used = true
                case nil: break
                }
            }
            if used { by.append(rule) }
        }
        return (add, remove, archives, folder, by)
    }

    /// Queues the plan of one thread and logs it, rule by rule.
    private static func perform(_ db: Database, _ key: ThreadKey, _ rules: [Rule], batch: String) throws -> [LabelChange] {
        let labels = try Row.fetchAll(db, sql: "SELECT * FROM label WHERE account_id = ?", arguments: [key.accountID]).map {
            MailLabel(id: $0["id"], name: $0["name"], isSystem: $0["is_system"],
                      kind: LabelKind(rawValue: $0["kind"]) ?? .label)
        }
        let folders = Set(try String.fetchAll(db, sql: "SELECT DISTINCT lower(name) FROM label WHERE kind = 'folder'"))
        let ids = try String.fetchAll(db, sql: "SELECT id FROM message WHERE account_id = ? AND thread_id = ?",
                                      arguments: [key.accountID, key.threadID])
        var all: [LabelChange] = []
        var plan = plan(rules, labels, folders: folders)
        // A label somebody took off by hand stays off.
        let past = try history(db, key)
        let byHand = past.filter { $0.source != .rule }
        for label in labels where plan.add.contains(label.id) && !folders.contains(label.name.lowercased()) {
            let last = byHand.last { $0.added.contains(label.name) || $0.removed.contains(label.name) }
            if last?.removed.contains(label.name) == true { plan.add.remove(label.id) }
        }
        // A folder somebody put the thread in by hand stays. That is so when the last word on folders was
        // not a rule's, and also when the thread is in a folder no rule is known to have chosen.
        if let mover = plan.folder {
            let folderLabels = labels.filter { folders.contains($0.name.lowercased()) }
            let current = try String.fetchSet(db, sql: """
                SELECT label_id FROM thread_label WHERE account_id = ? AND thread_id = ?
                """, arguments: [key.accountID, key.threadID]).intersection(folderLabels.map(\.id))
            let target = plan.add.intersection(folderLabels.map(\.id))
            let last = past.last { entry in
                (entry.added + entry.removed).contains { name in
                    folderLabels.contains { MailLabel.sameName($0.name, name) }
                }
            }
            let chosenByRule = last?.source == .rule && current.allSatisfy { id in
                last?.added.contains { name in folderLabels.first { $0.id == id }?.name == name } == true
            }
            let byHand = current.isEmpty ? last != nil && last?.source != .rule : current != target && !chosenByRule
            if byHand {
                plan.remove.subtract(folderLabels.map(\.id))
                plan.add.subtract(folderLabels.map(\.id))
                if !plan.archives { plan.remove.remove("INBOX") }
                try note(db, key, source: .rule, rule: mover, added: [], removed: [], batch: batch, date: Date())
            }
        }
        for id in ids {
            let current = try String.fetchSet(db, sql: """
                SELECT label_id FROM effective_label WHERE account_id = ? AND message_id = ?
                """, arguments: [key.accountID, id])
            // Where folders hold the mail, filing one of these would take it out of the trash or the drafts.
            if !current.isDisjoint(with: ["TRASH", "SPAM", "DRAFT"]) { continue }
            let add = plan.add.subtracting(current), remove = plan.remove.intersection(current)
            if add.isEmpty && remove.isEmpty { continue }
            try queue(db, key.accountID, id, add: add, remove: remove)
            all.append(LabelChange(accountID: key.accountID, messageID: id, added: add, removed: remove))
        }
        // Each rule gets the line about its own part.
        for rule in plan.by {
            let own = Self.plan([rule], labels, folders: folders)
            let mine = all.map {
                LabelChange(accountID: $0.accountID, messageID: $0.messageID, added: $0.added.intersection(own.add),
                            removed: $0.removed.intersection(own.remove))
            }
            try record(db, mine, source: .rule, rule: rule, batch: batch)
        }
        return all
    }

    /// The rules an arrived message matches.
    func matching(_ rules: [Rule], accountID: String, messageID: String) throws -> [Rule] {
        try db.read { db in
            guard !rules.isEmpty, let facts = try Self.arrival(db, accountID, messageID) else { return [] }
            return rules.filter { facts.facts.test($0.conditions, any: $0.any) == .yes }.map { $0.resolved(facts.facts) }
        }
    }

    /// Puts an arrived message in the model's queue when a model's answer could change what happens
    /// to it, in an account that allows that.
    func queueQuestions(_ rules: [Rule], accountID: String, messageID: String) throws {
        guard rules.contains(where: \.asksAI) else { return }
        try write { db in
            guard try Bool.fetchOne(db, sql: "SELECT ai FROM account WHERE id = ?", arguments: [accountID]) == true,
                  let facts = try Self.arrival(db, accountID, messageID)?.facts,
                  rules.contains(where: { $0.asksAI && facts.test($0.conditions, any: $0.any) == .unknown }) else { return }
            try db.execute(sql: "INSERT OR IGNORE INTO ai_queue (account_id, message_id) VALUES (?, ?)",
                           arguments: [accountID, messageID])
        }
    }

    func arrived(_ accountID: String, _ messageID: String) throws -> (key: ThreadKey, facts: Facts)? {
        try db.read { db in try Self.arrival(db, accountID, messageID) }
    }

    /// Only mail that came in. One's own, drafts, spam and trash are left alone.
    private static func arrival(_ db: Database, _ accountID: String, _ messageID: String) throws
        -> (key: ThreadKey, facts: Facts)? {
        guard let thread = try String.fetchOne(db, sql: "SELECT thread_id FROM message WHERE account_id = ? AND id = ?",
                                               arguments: [accountID, messageID]) else { return nil }
        let own = try String.fetchSet(db, sql: """
            SELECT label_id FROM effective_label WHERE account_id = ? AND message_id = ?
            """, arguments: [accountID, messageID])
        guard own.isDisjoint(with: ["SENT", "DRAFT", "SPAM", "TRASH"]) else { return nil }
        let key = ThreadKey(accountID, thread)
        return try facts(db, key, deciding: messageID).map { (key, $0) }
    }

    /// The rules for one arrived message, and its mark as done, in one transaction.
    func runRules(_ rules: [Rule], accountID: String, messageID: String) throws -> Bool {
        try write { db in
            try db.execute(sql: "UPDATE rule_queue SET done = 1 WHERE account_id = ? AND message_id = ? AND done = 0",
                           arguments: [accountID, messageID])
            guard db.changesCount == 1, let (key, facts) = try Self.arrival(db, accountID, messageID) else { return false }
            let matching = rules.filter { facts.test($0.conditions, any: $0.any) == .yes }.map { $0.resolved(facts) }
            guard !matching.isEmpty else { return false }
            return try !Self.perform(db, key, matching, batch: UUID().uuidString).isEmpty
        }
    }

    @discardableResult
    public func applyRule(_ rule: Rule, to key: ThreadKey, batch: String = UUID().uuidString) throws -> [LabelChange] {
        try write { db in try Self.perform(db, key, [rule], batch: batch) }
    }
}

extension RuleRunner {
    /// Runs one rule that a model's answer made true. An earlier rule's folder wins, as it would have
    /// had all of them run together.
    func apply(_ rule: Rule, among all: [Rule], _ facts: Facts, to key: ThreadKey) async throws -> Bool {
        var resolved = rule.resolved(facts)
        let earlier = all.prefix { $0.id != rule.id }
        if earlier.contains(where: { other in
            other.actions.contains { $0.type == .moveToFolder } && facts.test(other.conditions, any: other.any) == .yes
        }) {
            resolved.actions.removeAll { $0.type == .moveToFolder }
        }
        guard !resolved.actions.isEmpty, try await !ready(key.accountID, [resolved]).isEmpty else { return false }
        return try !store.applyRule(resolved, to: key).isEmpty
    }

    /// Takes the owner's answer to an open question. Nothing is stored unless the actions could be
    /// queued, so a failure leaves the question on screen.
    public func answer(_ item: ReviewItem, _ value: String) async throws -> Bool {
        guard AIClient.allowed(item.options).contains(value), value != AIClient.unsure else { return false }
        let question = Condition.question(item.question, item.options)
        let all = try store.rules().filter { $0.enabled && $0.applies(to: item.key.accountID) }
        var changed = false, open = false
        if let rule = all.first(where: { $0.id == item.ruleID }),
           var arrived = try store.arrived(item.key.accountID, item.messageID) {
            arrived.facts.answers[question] = value
            switch arrived.facts.test(rule.conditions, any: rule.any) {
            case .yes: changed = try await apply(rule, among: all, arrived.facts, to: arrived.key)
            // The rule has another question about this message.
            case .unknown: open = true
            case .no: break
            }
        }
        try store.settle(item, question: question, value: value, open: open)
        return changed
    }
}
