import Foundation
import GRDB

/// A label of one account, to be renamed or deleted.
public struct LabelRef: Sendable, Equatable {
    public var accountID: String
    public var id: String
    public var name: String
    /// Kept on this Mac only.
    public var isLocal: Bool
}

extension MailStore {
    /// The labels of this name in every account, with those under it ("a/b" under "a") when asked.
    public func labelRefs(named name: String, nested: Bool = false) throws -> [LabelRef] {
        try db.read { db in
            try Row.fetchAll(db, sql: "SELECT account_id, id, name, local FROM label WHERE is_system = 0 ORDER BY account_id, name")
                .map { LabelRef(accountID: $0["account_id"], id: $0["id"], name: $0["name"], isLocal: $0["local"]) }
                .filter { MailLabel.sameName($0.name, name) || nested && Self.isUnder($0.name, name) }
        }
    }

    static func isUnder(_ name: String, _ parent: String) -> Bool { name.lowercased().hasPrefix(parent.lowercased() + "/") }

    /// Renaming or deleting is only for labels. On other servers than Gmail the name is a folder that
    /// holds the mail: deleting it would delete what is inside.
    public func canEditLabel(_ name: String) throws -> Bool {
        let refs = try labelRefs(named: name, nested: true)
        let gmail = Set(try accounts().filter { $0.kind == .gmail }.map(\.id))
        return refs.contains { MailLabel.sameName($0.name, name) } && refs.allSatisfy { $0.isLocal || gmail.contains($0.accountID) }
    }

    public func threadCount(named name: String) throws -> Int {
        let refs = try labelRefs(named: name)
        return try db.read { db in
            try refs.reduce(0) { sum, ref in
                try sum + (Int.fetchOne(db, sql: "SELECT COUNT(*) FROM thread_label WHERE account_id = ? AND label_id = ?",
                                        arguments: [ref.accountID, ref.id]) ?? 0)
            }
        }
    }

    public func renameLabel(_ ref: LabelRef, to name: String) throws {
        try write { db in
            try db.execute(sql: "UPDATE label SET name = ? WHERE account_id = ? AND id = ?", arguments: [name, ref.accountID, ref.id])
        }
    }

    /// Takes the label off the mail here, a part at each call. False when it is gone.
    public func dropLabel(_ ref: LabelRef, limit: Int = 200) throws -> Bool {
        try write { db in
            // A change still waiting would be refused by the server.
            try db.execute(sql: "DELETE FROM pending_label WHERE account_id = ? AND label_id = ?", arguments: [ref.accountID, ref.id])
            try db.execute(sql: """
                DELETE FROM message_label WHERE account_id = ?1 AND label_id = ?2 AND message_id IN
                  (SELECT message_id FROM message_label WHERE account_id = ?1 AND label_id = ?2 LIMIT ?3)
                """, arguments: [ref.accountID, ref.id, limit])
            if db.changesCount > 0 { return true }
            try db.execute(sql: "DELETE FROM label WHERE account_id = ? AND id = ?", arguments: [ref.accountID, ref.id])
            return false
        }
    }

    /// Rules that file under the name or ask for it. They know labels by name.
    public func rules(using name: String) throws -> [Rule] {
        try rules().filter { rule in
            rule.actions.contains { Self.files($0, under: name) } || rule.conditions.contains { Self.asks($0, for: name) }
        }
    }

    private static func files(_ action: RuleAction, under name: String) -> Bool {
        [.addLabel, .moveToFolder].contains(action.type) && MailLabel.sameName(action.value, name)
    }

    private static func asks(_ condition: Condition, for name: String) -> Bool {
        condition.field == .label && MailLabel.sameName(condition.value, name)
    }

    /// Rules and splits follow a label to its new name, and those of the labels under it.
    public func followRename(from old: String, to new: String) throws {
        func moved(_ name: String) -> String? {
            if MailLabel.sameName(name, old) { return new }
            return Self.isUnder(name, old) ? new + name.dropFirst(old.count) : nil
        }
        func changed(_ conditions: [Condition]) -> [Condition] {
            conditions.map { condition in
                guard condition.field == .label, let name = moved(condition.value) else { return condition }
                var next = condition
                next.value = name
                return next
            }
        }
        for rule in try rules() {
            var next = rule
            next.conditions = changed(rule.conditions)
            next.actions = rule.actions.map { action in
                guard [.addLabel, .moveToFolder].contains(action.type), let name = moved(action.value) else { return action }
                var next = action
                next.value = name
                return next
            }
            if next != rule { try save(next) }
        }
        for split in try splits() {
            var next = split
            next.conditions = changed(split.conditions)
            if next != split { try save(next) }
        }
    }

    /// A rule that files under a deleted label would make it again, so it is switched off, not changed.
    @discardableResult
    public func switchOffRules(using name: String) throws -> Int {
        let found = try rules(using: name).filter(\.enabled)
        for var rule in found {
            rule.enabled = false
            try save(rule)
        }
        return found.count
    }
}
