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
        /// The account is closed to the model.
        case closed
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

    /// A summary or a draft, asked for by hand: only for an account open to the model, within the limit.
    public func write(_ task: AITask, thread: ThreadKey?, accountID: String, language: String) async throws -> String {
        guard let account = try store.accounts().first(where: { $0.id == accountID }), account.ai else {
            throw Stop.closed
        }
        let settings = try store.aiSettings()
        guard try store.aiSpent() < settings.monthlyLimit else { throw Stop.limit }
        let messages = try thread.map { try store.thread($0).filter { !$0.labelIDs.contains("DRAFT") } } ?? []
        let written = try await client.write(task, thread: messages, owner: account.email, language: language,
                                             settings: settings)
        // Paid for, whole or not.
        try store.spend(written, model: settings.writeModel)
        if let problem = written.problem { throw AIError.request(problem) }
        return written.text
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
            // A model asked about a mail whose text is not here would guess.
            if !open.isEmpty && !facts.hasBody {
                for rule in open { try store.addReview(arrived.key, messageID: messageID, ruleID: rule.id) }
                try store.finishQuestions(accountID, messageID)
                continue
            }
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
                    if try await rules.apply(rule, among: all, facts, to: arrived.key) { changed = true }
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

    /// A dry run that asks about up to `limit` of the newest threads the local conditions leave open.
    /// The result speaks of what was looked at, not of all the mail.
    public func trial(_ rule: Rule, limit: Int = 20) async throws -> RuleTrial {
        let enabled = Set(try store.accounts().filter(\.ai).map(\.id))
        let local = try store.trial(rule)
        var result = RuleTrial()
        result.matches = local.matches
        result.checked = local.matches.count
        for key in local.open.filter({ enabled.contains($0.accountID) }).prefix(limit) {
            guard var facts = try store.facts(key), facts.hasBody else { continue }
            facts = try await ask(rule, facts, accountID: key.accountID)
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
