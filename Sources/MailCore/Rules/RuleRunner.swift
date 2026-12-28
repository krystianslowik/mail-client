import Foundation
import GRDB

/// Turns matching rules into queued label changes. Gmail learns of them through the usual queue.
public struct RuleRunner: Sendable {
    let store: MailStore
    /// Makes a label an action names but the account lacks.
    let createLabel: @Sendable (_ accountID: String, _ name: String) async throws -> MailLabel

    public init(store: MailStore,
                createLabel: @escaping @Sendable (_ accountID: String, _ name: String) async throws -> MailLabel) {
        self.store = store
        self.createLabel = createLabel
    }

    private func ensureLabels(_ accountID: String, _ rules: [Rule]) async throws {
        var known = try store.labels(accountID)
        for rule in rules {
            for action in rule.actions where action.type == .addLabel || action.type == .moveToFolder {
                if known.contains(where: { MailLabel.sameName($0.name, action.value) }) || action.value.isEmpty { continue }
                // A name Gmail will not take must not stop the rest.
                var label: MailLabel
                do { label = try await createLabel(accountID, action.value) } catch GmailError.badRequest { continue }
                label.kind = action.type == .moveToFolder ? .folder : .label
                try store.addLabel(accountID, label)
                known.append(label)
            }
        }
    }

    /// Runs the queued messages of an account. Returns true when something changed.
    public func run(_ accountID: String) async throws -> Bool {
        let queued = try store.unruled(accountID)
        guard !queued.isEmpty else { return false }
        let rules = try store.rules().filter { $0.enabled && $0.applies(to: accountID) }
        try await ensureLabels(accountID, rules)
        var changed = false
        for message in queued {
            if try store.runRules(rules, accountID: accountID, messageID: message) { changed = true }
        }
        return changed
    }

    /// Applies one rule to the mail that is already there, as one batch.
    public func apply(_ rule: Rule, to threads: [ThreadKey]) async throws -> [LabelChange] {
        for account in Set(threads.map(\.accountID)) { try await ensureLabels(account, [rule]) }
        let batch = UUID().uuidString
        return try threads.flatMap { try store.applyRule(rule, to: $0, batch: batch) }
    }
}

extension MailStore {
    /// Newest threads of the accounts the rule covers, tried without changing anything.
    public func trial(_ rule: Rule, limit: Int = 500) throws -> RuleTrial {
        try db.read { db in
            var result = RuleTrial()
            let keys = try Row.fetchAll(db, sql: "SELECT account_id, thread_id FROM thread ORDER BY latest DESC LIMIT ?",
                                        arguments: [limit]).map { ThreadKey($0["account_id"], $0["thread_id"]) }
            for key in keys where rule.applies(to: key.accountID) {
                guard let facts = try Self.facts(db, key, deciding: nil) else { continue }
                result.checked += 1
                switch facts.test(rule.conditions, any: rule.any) {
                case .yes: result.matches.append(key)
                case .unknown: result.unknown += 1
                case .no: break
                }
            }
            return result
        }
    }

    /// What the actions of the rules add and remove, given the labels of the account. The first
    /// folder wins and labels add up.
    private static func plan(_ rules: [Rule], _ labels: [MailLabel], folders: Set<String>)
        -> (add: Set<String>, remove: Set<String>, folder: Rule?, by: [Rule]) {
        var add: Set<String> = [], remove: Set<String> = [], folder: Rule?, by: [Rule] = []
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
        return (add, remove, folder, by)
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
        // A folder somebody put the thread in by hand stays.
        if let mover = plan.folder {
            let folderIDs = Set(labels.filter { folders.contains($0.name.lowercased()) }.map(\.id))
            let folderNames = Set(labels.filter { folderIDs.contains($0.id) }.map { $0.name.lowercased() })
            let manual = past.last {
                ($0.added + $0.removed).contains { folderNames.contains($0.lowercased()) }
            }.map { $0.source != .rule } ?? false
            if manual {
                plan.remove.subtract(folderIDs)
                plan.add.subtract(folderIDs)
                plan.remove.remove("INBOX")
                try note(db, key, source: .rule, rule: mover, added: [], removed: [], batch: batch, date: Date())
            }
        }
        for id in ids {
            let current = try String.fetchSet(db, sql: """
                SELECT label_id FROM effective_label WHERE account_id = ? AND message_id = ?
                """, arguments: [key.accountID, id])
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

    /// The rules for one arrived message, and its mark as done, in one transaction.
    func runRules(_ rules: [Rule], accountID: String, messageID: String) throws -> Bool {
        try write { db in
            try db.execute(sql: "UPDATE rule_queue SET done = 1 WHERE account_id = ? AND message_id = ? AND done = 0",
                           arguments: [accountID, messageID])
            guard db.changesCount == 1,
                  let thread = try String.fetchOne(db, sql: "SELECT thread_id FROM message WHERE account_id = ? AND id = ?",
                                                   arguments: [accountID, messageID]) else { return false }
            let own = try String.fetchSet(db, sql: """
                SELECT label_id FROM effective_label WHERE account_id = ? AND message_id = ?
                """, arguments: [accountID, messageID])
            // Only mail that came in. One's own, drafts, spam and trash are left alone.
            guard own.isDisjoint(with: ["SENT", "DRAFT", "SPAM", "TRASH"]) else { return false }
            let key = ThreadKey(accountID, thread)
            guard let facts = try Self.facts(db, key, deciding: messageID) else { return false }
            let matching = rules.filter { facts.test($0.conditions, any: $0.any) == .yes }
            guard !matching.isEmpty else { return false }
            return try !Self.perform(db, key, matching, batch: UUID().uuidString).isEmpty
        }
    }

    func applyRule(_ rule: Rule, to key: ThreadKey, batch: String) throws -> [LabelChange] {
        try write { db in try Self.perform(db, key, [rule], batch: batch) }
    }
}
