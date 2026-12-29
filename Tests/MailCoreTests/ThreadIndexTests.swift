import Foundation
import Testing
import GRDB
@testable import MailCore

struct ThreadIndexTests {
    /// The index must always equal a fresh computation from the messages.
    private func expectConsistent(_ store: MailStore, _ step: String) throws {
        let (kept, fresh) = try store.db.read { db in
            let kept = try String.fetchAll(db, sql: """
                SELECT account_id || ' ' || thread_id || ' ' || latest || ' ' || total FROM thread
                UNION ALL SELECT account_id || ' ' || thread_id || ' ' || label_id || ' ' || latest FROM thread_label
                UNION ALL SELECT account_id || ' unread ' || label_id || ' ' || total FROM label_unread WHERE total <> 0
                UNION ALL SELECT 'dirty ' || thread_id FROM thread_dirty
                """)
            let visible = """
                SELECT m.account_id, m.thread_id, MAX(m.date) AS latest, COUNT(*) AS total FROM message m
                WHERE NOT EXISTS (SELECT 1 FROM effective_label z WHERE z.account_id = m.account_id
                  AND z.message_id = m.id AND z.label_id IN ('SPAM', 'TRASH'))
                GROUP BY m.account_id, m.thread_id
                """
            let fresh = try String.fetchAll(db, sql: """
                WITH t AS (\(visible)),
                l AS (SELECT DISTINCT t.account_id, t.thread_id, e.label_id FROM t
                  JOIN message m ON m.account_id = t.account_id AND m.thread_id = t.thread_id
                  JOIN effective_label e ON e.account_id = m.account_id AND e.message_id = m.id
                  WHERE \(ThreadIndex.liveSQL))
                SELECT account_id || ' ' || thread_id || ' ' || latest || ' ' || total FROM t
                UNION ALL SELECT DISTINCT t.account_id || ' ' || t.thread_id || ' ' || e.label_id || ' ' || t.latest
                FROM t JOIN message m ON m.account_id = t.account_id AND m.thread_id = t.thread_id
                  JOIN effective_label e ON e.account_id = m.account_id AND e.message_id = m.id
                WHERE \(ThreadIndex.liveSQL)
                UNION ALL SELECT account_id || ' unread ' || label_id || ' ' || COUNT(*) FROM l
                  WHERE EXISTS (SELECT 1 FROM l u WHERE u.account_id = l.account_id
                    AND u.thread_id = l.thread_id AND u.label_id = 'UNREAD')
                  GROUP BY account_id, label_id
                """)
            return (kept.sorted(), fresh.sorted())
        }
        #expect(kept == fresh, "after \(step)")
    }

    @Test func indexFollowsRandomWrites() throws {
        let store = try MailStore()
        var random = SystemRandomNumberGenerator()
        let accounts = ["a", "b"], labels = ["INBOX", "UNREAD", "SPAM", "TRASH", "L1"]
        for account in accounts { try store.addAccount(id: account, email: "\(account)@example.com") }
        func message(_ n: Int) -> Message {
            Message(id: "m\(n)", threadID: "t\(Int.random(in: 0..<5, using: &random))",
                    date: Date(timeIntervalSince1970: Double(Int.random(in: 0..<1000, using: &random))),
                    subject: "s", snippet: "s", labelIDs: Set(labels.filter { _ in Int.random(in: 0..<4, using: &random) == 0 }))
        }
        for step in 0..<600 {
            let account = accounts.randomElement()!, id = "m\(Int.random(in: 0..<20))", label = labels.randomElement()!
            switch Int.random(in: 0..<7) {
            case 0, 1: try store.save(account, message(Int.random(in: 0..<20)))
            case 2: try store.applyDeletion(account, id)
            case 3: try store.apply(account, messageIDs: [id], add: [label])
            case 4: try store.apply(account, messageIDs: [id], remove: [label])
            case 5:
                if let change = try store.pendingChanges(account).first {
                    try store.acknowledge(account, change, serverLabels: [label])
                }
            default:
                if let change = try store.pendingChanges(account).first {
                    try store.reject(account, change, reason: "no")
                }
            }
            try expectConsistent(store, "step \(step)")
        }
        try store.removeAccount("a")
        try expectConsistent(store, "account removal")
    }

    @Test func listsReadTheIndexInOrderWithoutSorting() throws {
        let store = try MailStore()
        let plan = try store.db.read { db in
            try Row.fetchAll(db, sql: """
                EXPLAIN QUERY PLAN SELECT thread_id, latest FROM thread_label WHERE account_id = 'a'
                AND label_id = 'INBOX' ORDER BY latest DESC LIMIT 50
                """).map { $0["detail"] as String }.joined(separator: "; ")
        }
        #expect(plan.contains("thread_label_latest") && !plan.contains("TEMP B-TREE"), "\(plan)")
    }
}

extension ThreadIndexTests {
    /// Writing must cost per thread, not per mailbox.
    @Test func recomputeNeverScansTheAccount() throws {
        let store = try MailStore()
        let plan = try store.db.read { db in
            try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN " + ThreadIndex.labelSQL, arguments: ["a", "t"])
                .map { $0["detail"] as String }
        }
        #expect(!plan.contains { $0.hasSuffix("(account_id=?)") || $0.hasPrefix("SCAN") }, "\(plan)")
    }
}

extension ThreadIndexTests {
    /// Sync writes in small transactions; the whole set must still arrive, then the cursor.
    @Test func batchedSyncStoresEverythingAndCanBeReplayed() throws {
        let store = try MailStore()
        try store.addAccount(id: "a", email: "a@example.com")
        let messages = (0..<95).map {
            Message(id: "m\($0)", threadID: "t\($0 / 2)", date: Date(timeIntervalSince1970: Double($0)),
                    subject: "s", labelIDs: ["INBOX", "UNREAD"])
        }
        for _ in 0..<2 {
            try store.applyChanges("a", upserts: messages, labels: ["m0": ["INBOX"], "m1": ["INBOX"]],
                                   deleted: ["m94"], historyID: "9")
        }
        #expect(try store.syncState("a").historyID == "9")
        #expect(try store.threads(.inbox, limit: 100).count == 47)
        #expect(try store.unreadThreadCount() == 46)
        try expectConsistent(store, "replay")
    }
}
