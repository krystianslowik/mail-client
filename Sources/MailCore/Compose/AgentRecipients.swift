import Foundation
import GRDB

extension MailStore {
    /// Addresses an agent put on a draft that the thread did not already have. Kept beside the draft
    /// so that the send can ask about them, also after a restart.
    public func noteAgentRecipients(_ draftID: String, _ emails: Set<String>) throws {
        guard !emails.isEmpty else { return }
        let all = try agentRecipients(draftID).union(emails)
        try write { db in
            try db.execute(sql: "INSERT OR REPLACE INTO setting (key, value) VALUES (?, ?)",
                           arguments: ["agent_recipients:" + draftID, all.sorted().joined(separator: "\n")])
        }
    }

    public func agentRecipients(_ draftID: String) throws -> Set<String> {
        let value = try db.read { db in
            try String.fetchOne(db, sql: "SELECT value FROM setting WHERE key = ?",
                                arguments: ["agent_recipients:" + draftID])
        }
        return Set((value ?? "").split(separator: "\n").map(String.init))
    }
}
