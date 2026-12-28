import Foundation
import GRDB

/// What an agent did: the tool and what it touched, never any text of mail.
public struct AgentEntry: Sendable, Equatable {
    public var date: Date
    public var tool: String
    public var accountID: String
    public var target: String
}

extension MailStore {
    static let agentLogKept = 500

    public func logAgent(_ tool: String, accountID: String, target: String, date: Date = Date()) throws {
        try write { db in
            try db.execute(sql: "INSERT INTO agent_log (date, tool, account_id, target) VALUES (?, ?, ?, ?)",
                           arguments: [date.timeIntervalSince1970, tool, accountID, target])
            try db.execute(sql: "DELETE FROM agent_log WHERE id <= ?",
                           arguments: [db.lastInsertedRowID - Int64(Self.agentLogKept)])
        }
    }

    /// Newest first.
    public func agentLog(limit: Int = 20) throws -> [AgentEntry] {
        try db.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM agent_log ORDER BY id DESC LIMIT ?", arguments: [limit]).map {
                AgentEntry(date: Date(timeIntervalSince1970: $0["date"]), tool: $0["tool"],
                           accountID: $0["account_id"], target: $0["target"])
            }
        }
    }
}
