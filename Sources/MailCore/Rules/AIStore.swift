import Foundation
import GRDB

/// A message the model could not decide for a rule.
public struct ReviewItem: Sendable, Equatable {
    public var key: ThreadKey
    public var messageID: String
    public var ruleID: String
    public var ruleName: String
    /// The question and the choices; empty choices mean yes or no.
    public var question: String
    public var options: [String]
    public var from: String
    public var subject: String
    public var date: Date
}

extension MailStore {
    public func aiSettings() throws -> AISettings {
        try db.read { db in try Self.settings(db) }
    }

    private static func settings(_ db: Database) throws -> AISettings {
        guard let body = try String.fetchOne(db.cachedStatement(sql: "SELECT value FROM setting WHERE key = 'ai'"))
        else { return AISettings() }
        return (try? JSONDecoder().decode(AISettings.self, from: Data(body.utf8))) ?? AISettings()
    }

    public func save(_ settings: AISettings) throws {
        let body = String(decoding: try JSONEncoder().encode(settings), as: UTF8.self)
        try write { db in
            try db.execute(sql: "INSERT INTO setting (key, value) VALUES ('ai', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                           arguments: [body])
        }
    }

    private static func month(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM"
        return format.string(from: date)
    }

    /// Dollars spent on questions in the month of `date`.
    public func aiSpent(_ date: Date = Date()) throws -> Double {
        try db.read { db in
            Double(try Int.fetchOne(db, sql: "SELECT microusd FROM ai_usage WHERE month = ?",
                                    arguments: [Self.month(date)]) ?? 0) / 1_000_000
        }
    }

    /// Keeps the answer and counts what it cost, so the same question is not paid for twice.
    func keep(_ answer: AIAnswer, question: String, model: String, accountID: String, messageID: String) throws {
        let price = AIModel.named(model)
        // Dollars per million tokens is the same number as millionths of a dollar per token.
        let cost = Int((Double(answer.inputTokens) * price.input + Double(answer.outputTokens) * price.output).rounded(.up))
        try write { db in
            try Self.verdict(db, accountID, messageID, question, model, answer.value)
            try db.execute(sql: """
                INSERT INTO ai_usage (month, microusd) VALUES (?, ?)
                ON CONFLICT(month) DO UPDATE SET microusd = microusd + excluded.microusd
                """, arguments: [Self.month(Date()), cost])
        }
    }

    func spend(_ written: AIText, model: String) throws {
        let price = AIModel.named(model)
        let cost = Int((Double(written.inputTokens) * price.input + Double(written.outputTokens) * price.output).rounded(.up))
        try write { db in
            try db.execute(sql: """
                INSERT INTO ai_usage (month, microusd) VALUES (?, ?)
                ON CONFLICT(month) DO UPDATE SET microusd = microusd + excluded.microusd
                """, arguments: [Self.month(Date()), cost])
        }
    }

    static func verdict(_ db: Database, _ accountID: String, _ messageID: String, _ question: String,
                        _ model: String, _ answer: String) throws {
        try db.execute(sql: """
            INSERT INTO ai_verdict (account_id, message_id, question, model, answer) VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(account_id, message_id, question, model) DO UPDATE SET answer = excluded.answer
            """, arguments: [accountID, messageID, question, model, answer])
    }

    /// What is known about a message: what the chosen model said, and over that the owner's answers.
    static func answers(_ db: Database, _ accountID: String, _ messageID: String) throws -> [String: String] {
        let model = try settings(db).model
        var result: [String: String] = [:]
        for row in try Row.fetchAll(db.cachedStatement(sql: """
            SELECT question, answer FROM ai_verdict
            WHERE account_id = ? AND message_id = ? AND model IN ('user', ?) ORDER BY model = 'user'
            """), arguments: [accountID, messageID, model]) {
            result[row["question"]] = row["answer"]
        }
        return result
    }

    // MARK: Queue

    func queuedQuestions(_ accountID: String) throws -> [String] {
        try db.read { db in
            try String.fetchAll(db, sql: """
                SELECT q.message_id FROM ai_queue q CROSS JOIN message m
                  ON m.account_id = q.account_id AND m.id = q.message_id
                WHERE q.account_id = ? AND q.done = 0 ORDER BY m.date
                """, arguments: [accountID])
        }
    }

    func finishQuestions(_ accountID: String, _ messageID: String) throws {
        try write { db in
            try db.execute(sql: "UPDATE ai_queue SET done = 1 WHERE account_id = ? AND message_id = ?",
                           arguments: [accountID, messageID])
        }
    }

    /// Counts a failed try and says how many there have been.
    func failQuestions(_ accountID: String, _ messageID: String) throws -> Int {
        try write { db in
            try db.execute(sql: "UPDATE ai_queue SET attempts = attempts + 1 WHERE account_id = ? AND message_id = ?",
                           arguments: [accountID, messageID])
            return try Int.fetchOne(db, sql: "SELECT attempts FROM ai_queue WHERE account_id = ? AND message_id = ?",
                                    arguments: [accountID, messageID]) ?? 0
        }
    }

    // MARK: Review

    public func addReview(_ key: ThreadKey, messageID: String, ruleID: String) throws {
        try write { db in
            try db.execute(sql: """
                INSERT OR IGNORE INTO ai_review (account_id, thread_id, message_id, rule_id) VALUES (?, ?, ?, ?)
                """, arguments: [key.accountID, key.threadID, messageID, ruleID])
        }
    }

    /// Keeps the owner's answer; the question leaves the review unless the rule still `open`.
    func settle(_ item: ReviewItem, question: String, value: String, open: Bool) throws {
        try write { db in
            try Self.verdict(db, item.key.accountID, item.messageID, question, "user", value)
            if open { return }
            try db.execute(sql: "DELETE FROM ai_review WHERE account_id = ? AND message_id = ? AND rule_id = ?",
                           arguments: [item.key.accountID, item.messageID, item.ruleID])
        }
    }

    /// The open questions, newest mail first. One whose rule or message is gone is left out.
    public func reviews(accountID: String? = nil) throws -> [ReviewItem] {
        let rules = try rules()
        return try db.read { db in
            try Row.fetchAll(db, sql: """
                SELECT r.account_id, r.thread_id, r.message_id, r.rule_id FROM ai_review r CROSS JOIN message m
                  ON m.account_id = r.account_id AND m.id = r.message_id
                WHERE (?1 IS NULL OR r.account_id = ?1) AND NOT EXISTS (SELECT 1 FROM effective_label z
                  WHERE z.account_id = m.account_id AND z.message_id = m.id AND z.label_id IN ('SPAM', 'TRASH'))
                ORDER BY m.date DESC
                """, arguments: [accountID]).compactMap { row -> ReviewItem? in
                let account: String = row["account_id"], id: String = row["message_id"]
                guard let rule = rules.first(where: { $0.id == row["rule_id"] as String }),
                      let message = try Self.message(db, account, id, bodies: false) else { return nil }
                let known = try Self.answers(db, account, id)
                guard let condition = rule.conditions.first(where: {
                    $0.field == .ai && (known[$0.question] ?? AIClient.unsure) == AIClient.unsure
                }) else { return nil }
                let from = message.participants[.from]?.first
                return ReviewItem(key: ThreadKey(account, row["thread_id"]), messageID: id, ruleID: rule.id,
                                  ruleName: rule.name, question: condition.value, options: condition.options ?? [],
                                  from: from.map { $0.name.isEmpty ? $0.email : $0.name } ?? "",
                                  subject: message.subject, date: message.date)
            }
        }
    }
}
