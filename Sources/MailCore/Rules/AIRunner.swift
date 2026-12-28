import Foundation
import GRDB

/// Answers what the rules could not decide without a model, and runs the rules that then match.
/// Kept apart from the plain rules, so that mail and notifications never wait for a model.
public struct AIRunner: Sendable {
    let rules: RuleRunner
    let client: AIClient
    var store: MailStore { rules.store }

    public init(rules: RuleRunner, client: AIClient) {
        self.rules = rules
        self.client = client
    }

    /// Tries of one message before it goes to the review.
    static let attempts = 3

    public enum Stop: Error, Equatable {
        case limit
    }

    /// Asks every unanswered question of the rule about the message.
    private func ask(_ rule: Rule, _ facts: Facts, accountID: String) async throws -> Facts {
        var facts = facts
        for condition in rule.conditions where condition.field == .ai && facts.answers[condition.question] == nil {
            let settings = try store.aiSettings()
            guard try store.aiSpent() < settings.monthlyLimit else { throw Stop.limit }
            let answer = try await client.ask(condition.value, options: condition.options ?? [],
                                              about: facts.message, settings: settings)
            try store.keep(answer, question: condition.question, model: settings.model, accountID: accountID,
                           messageID: facts.message.id)
            facts.answers[condition.question] = answer.value
        }
        return facts
    }

    /// Returns true when something changed. Stops at the first failure and keeps the rest queued.
    public func run(_ accountID: String) async throws -> Bool {
        guard try store.accounts().first(where: { $0.id == accountID })?.ai == true else { return false }
        var changed = false
        for messageID in try store.queuedQuestions(accountID) {
            let all = try store.rules().filter { $0.enabled && $0.applies(to: accountID) }
            guard let arrived = try store.arrived(accountID, messageID) else {
                try store.finishQuestions(accountID, messageID)
                continue
            }
            var facts = arrived.facts
            let open = all.filter { $0.asksAI && facts.test($0.conditions, any: $0.any) == .unknown }
            do {
                for rule in open { facts = try await ask(rule, facts, accountID: accountID) }
            } catch let error as AIError where error != .key {
                // One message must not hold the queue for good. A bad key is not the message's fault.
                if try store.failQuestions(accountID, messageID) >= Self.attempts {
                    for rule in open { try store.addReview(arrived.key, messageID: messageID, ruleID: rule.id) }
                    try store.finishQuestions(accountID, messageID)
                }
                throw error
            }
            for rule in open {
                switch facts.test(rule.conditions, any: rule.any) {
                case .yes:
                    if try await apply(rule, among: all, facts, to: arrived.key) { changed = true }
                case .unknown:
                    try store.addReview(arrived.key, messageID: messageID, ruleID: rule.id)
                case .no:
                    break
                }
            }
            try store.finishQuestions(accountID, messageID)
        }
        return changed
    }

    /// Runs one rule that a model's answer made true. An earlier rule's folder wins, as it would have
    /// had all of them run together.
    private func apply(_ rule: Rule, among all: [Rule], _ facts: Facts, to key: ThreadKey) async throws -> Bool {
        var resolved = rule.resolved(facts)
        let earlier = all.prefix { $0.id != rule.id }
        if earlier.contains(where: { other in
            other.actions.contains { $0.type == .moveToFolder } && facts.test(other.conditions, any: other.any) == .yes
        }) {
            resolved.actions.removeAll { $0.type == .moveToFolder }
        }
        guard !resolved.actions.isEmpty, try await !rules.ready(key.accountID, [resolved]).isEmpty else { return false }
        return try !store.applyRule(resolved, to: key).isEmpty
    }

    /// Takes the owner's answer to an open question.
    public func answer(_ item: ReviewItem, _ value: String) async throws -> Bool {
        guard AIClient.allowed(item.options).contains(value) else { return false }
        let question = Condition.question(item.question, item.options)
        try store.write { db in
            try MailStore.verdict(db, item.key.accountID, item.messageID, question, "user", value)
        }
        var changed = false
        let all = try store.rules().filter { $0.enabled && $0.applies(to: item.key.accountID) }
        if let rule = all.first(where: { $0.id == item.ruleID }),
           let arrived = try store.arrived(item.key.accountID, item.messageID),
           arrived.facts.test(rule.conditions, any: rule.any) == .yes {
            changed = try await apply(rule, among: all, arrived.facts, to: arrived.key)
        }
        try store.removeReview(item)
        return changed
    }

    /// A dry run that asks about up to `limit` of the newest threads the local conditions leave open.
    public func trial(_ rule: Rule, limit: Int = 20) async throws -> RuleTrial {
        let enabled = Set(try store.accounts().filter(\.ai).map(\.id))
        var asked = 0
        for key in try store.trial(rule).open where asked < limit && enabled.contains(key.accountID) {
            guard let facts = try store.facts(key) else { continue }
            _ = try await ask(rule, facts, accountID: key.accountID)
            asked += 1
        }
        return try store.trial(rule)
    }
}
