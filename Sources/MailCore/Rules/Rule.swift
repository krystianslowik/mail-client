import Foundation

/// What a rule may do. Nothing here sends, forwards or deletes mail.
public struct RuleAction: Codable, Sendable, Equatable {
    public enum Kind: String, CaseIterable, Sendable {
        case addLabel, moveToFolder, archive, markRead
    }

    public var kind: String
    /// The label or folder name.
    public var value: String

    public init(_ kind: Kind, _ value: String = "") {
        self.kind = kind.rawValue
        self.value = value
    }

    public var type: Kind? { Kind(rawValue: kind) }
}

public struct Rule: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var enabled: Bool
    /// Empty means every account.
    public var accountIDs: [String]
    public var any: Bool
    public var conditions: [Condition]
    public var actions: [RuleAction]

    public init(id: String = UUID().uuidString, name: String, enabled: Bool = true, accountIDs: [String] = [],
                any: Bool = false, conditions: [Condition] = [], actions: [RuleAction] = []) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.accountIDs = accountIDs
        self.any = any
        self.conditions = conditions
        self.actions = actions
    }

    public func applies(to accountID: String) -> Bool { accountIDs.isEmpty || accountIDs.contains(accountID) }
}

/// A saved view of the inbox. It moves nothing.
public struct Split: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var any: Bool
    public var conditions: [Condition]
    /// Which of the split symbols it wears.
    public var symbol: Int
    /// Shown as a tile at the top of the sidebar.
    public var pinned: Bool

    public init(id: String = UUID().uuidString, name: String, any: Bool = true, conditions: [Condition] = [],
                symbol: Int = 0, pinned: Bool = false) {
        self.symbol = symbol
        self.pinned = pinned
        self.id = id
        self.name = name
        self.any = any
        self.conditions = conditions
    }

    /// The id of the threads no split takes.
    public static let rest = ""
}

/// Where a change to a thread came from.
public enum ChangeSource: String, Codable, Sendable {
    case user, gmail, rule
    /// Cleaning up, by hand or by age: it says nothing about where a sender belongs.
    case tidy
}

/// One line of "why is this here".
public struct ChangeEntry: Sendable, Equatable {
    public var date: Date
    public var accountID: String
    public var threadID: String
    public var source: ChangeSource
    public var ruleID: String?
    public var ruleName: String?
    public var added: [String]
    public var removed: [String]
    public var because: [Condition]
    /// Changes made together, so they can be undone together.
    public var batch: String
}

/// What a dry run found.
extension Rule {
    /// Stands in an action's name for what the model chose.
    public static let choice = "{ai}"

    public var asksAI: Bool { conditions.contains { $0.field == .ai } }

    /// The rule with the model's choice written into the names of its actions. An action that asks
    /// for a choice there is none of is dropped.
    func resolved(_ facts: Facts) -> Rule {
        let chosen = conditions.lazy.compactMap { condition -> String? in
            guard condition.field == .ai, let answer = facts.answers[condition.question],
                  condition.options?.contains(answer) == true else { return nil }
            return answer
        }.first
        var rule = self
        rule.actions = actions.compactMap { action in
            var action = action
            if action.value.contains(Rule.choice) {
                guard let chosen else { return nil }
                action.value = action.value.replacingOccurrences(of: Rule.choice, with: chosen)
            }
            return action
        }
        return rule
    }
}

public struct RuleTrial: Sendable, Equatable {
    public var checked = 0
    public var unknown = 0
    public var matches: [ThreadKey] = []
    /// Threads a model's answer could still decide, newest first.
    public var open: [ThreadKey] = []

    public init() {}
}
