import Foundation
import Testing
import GRDB
@testable import MailCore

/// Timings on a synthetic mailbox. Opt in: BENCH=1 swift test -c release -Xswiftc -enable-testing --filter Benchmark
@Suite(.enabled(if: ProcessInfo.processInfo.environment["BENCH"] != nil))
struct Benchmark {
    /// 3 accounts, 150k messages in 60k threads, all in the inbox, the worst case for a list.
    static func seed(_ store: MailStore) throws {
        for account in ["a", "b", "c"] {
            try store.addAccount(id: account, email: "\(account)@example.com")
            try store.saveLabels(account, (1...40).map {
                MailLabel(id: "L\($0)", name: "temat-\($0)", isSystem: false, kind: .label)
            })
            try store.write { db in
                try db.execute(sql: """
                    CREATE TEMP TABLE n AS WITH RECURSIVE r(i) AS
                      (SELECT 1 UNION ALL SELECT i + 1 FROM r WHERE i < 50000) SELECT i FROM r;
                    INSERT INTO message (account_id, id, thread_id, date, subject, snippet, message_id_header,
                      reference_ids, list_id, list_unsubscribe, body_text, generation)
                    SELECT '\(account)', 'm' || i, 't' || (i * 2 / 5), i, 'temat ' || i, 'skrot wiadomosci ' || i,
                      '', '', '', '', CASE WHEN i % 10 = 0 THEN hex(zeroblob(4000)) END, 1 FROM n;
                    INSERT INTO participant SELECT '\(account)', 'm' || i, 'from', 0,
                      'p' || (i % 200) || '@example.com', 'Osoba ' || (i % 200) FROM n;
                    INSERT INTO message_label SELECT '\(account)', 'm' || i, 'INBOX' FROM n;
                    INSERT INTO message_label SELECT '\(account)', 'm' || i, 'L' || (1 + i % 39) FROM n;
                    INSERT INTO message_label SELECT '\(account)', 'm' || i, 'L40' FROM n WHERE i % 5000 = 0;
                    INSERT INTO message_label SELECT '\(account)', 'm' || i, 'UNREAD' FROM n WHERE i % 15 = 0;
                    INSERT INTO pending_label (account_id, message_id, label_id, present)
                      SELECT '\(account)', 'm' || i, 'STARRED', 1 FROM n WHERE i % 100 = 0;
                    INSERT INTO message_fts (rowid, content)
                      SELECT rowid, subject || ' ' || snippet FROM message WHERE account_id = '\(account)';
                    DROP TABLE n;
                    """)
            }
        }
    }

    @Test func timings() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let store = try MailStore(path: path)
        var start = Date()
        try Self.seed(store)
        print("BENCH seed \(Int(-start.timeIntervalSinceNow)) s")
        func time(_ name: String, _ work: () throws -> Void) rethrows {
            var best = Double.infinity
            for _ in 0..<3 {
                start = Date()
                try work()
                best = min(best, -start.timeIntervalSinceNow * 1000)
            }
            print("BENCH \(name) \(String(format: "%.1f", best)) ms")
        }
        try time("list inbox, all accounts") { _ = try store.threads(.inbox) }
        try time("list inbox, one account") { _ = try store.threads(.inbox, accountID: "b") }
        try time("list rare label") { _ = try store.threads(.named("Temat-40")) }
        try time("search, broad") { _ = try store.search("skrot") }
        try time("search, narrow") { _ = try store.search("49999") }
        try time("unread inbox count") { _ = try store.unreadThreadCount() }
        try time("unread counts per label") { _ = try store.unreadCountsByLabel() }
        try time("open thread") { _ = try store.thread(ThreadKey("a", "t100")) }
        var flip = false
        try time("archive and undo") {
            flip.toggle()
            _ = try MailActions(store: store).archive([ThreadKey("a", "t19999")])
            try store.apply("a", messageIDs: store.messageIDs(ThreadKey("a", "t19999")), add: ["INBOX"])
        }
    }
}
