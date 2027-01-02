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
                    INSERT INTO participant SELECT '\(account)', 'm' || i, 'to', 0,
                      'q' || (i % 5000) || '@example.com', 'Adresat ' || (i % 5000) FROM n;
                    INSERT INTO message_label SELECT '\(account)', 'm' || i, 'SENT' FROM n WHERE i % 10 = 0;
                    INSERT INTO message_label SELECT '\(account)', 'm' || i, 'INBOX' FROM n;
                    INSERT INTO message_label SELECT '\(account)', 'm' || i, 'L' || (1 + i % 39) FROM n;
                    INSERT INTO message_label SELECT '\(account)', 'm' || i, 'L40' FROM n WHERE i % 5000 = 0;
                    INSERT INTO message_label SELECT '\(account)', 'm' || i, 'UNREAD' FROM n WHERE i % 15 = 0;
                    INSERT INTO pending_label (account_id, message_id, label_id, present)
                      SELECT '\(account)', 'm' || i, 'STARRED', 1 FROM n WHERE i % 100 = 0;
                    INSERT INTO message_fts (rowid, content)
                      SELECT rowid, subject || ' ' || snippet || ' osoba ' || (CAST(substr(id, 2) AS INT) % 200)
                        || ' p' || (CAST(substr(id, 2) AS INT) % 200) || ' example com' FROM message
                      WHERE account_id = '\(account)';
                    INSERT INTO attachment SELECT '\(account)', 'm' || i, '1', 'plik-' || i || '.pdf',
                      'application/pdf', 1, NULL, '' FROM n WHERE i % 20 = 0;
                    INSERT INTO message_label SELECT '\(account)', 'm' || i, 'TRASH' FROM n WHERE i % 97 = 0;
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
        // 600 single threads of build mail on top of the inbox, as a source to bundle.
        try store.write { db in
            try db.execute(sql: """
                CREATE TEMP TABLE n AS WITH RECURSIVE r(i) AS
                  (SELECT 1 UNION ALL SELECT i + 1 FROM r WHERE i < 600) SELECT i FROM r;
                INSERT INTO message (account_id, id, thread_id, date, subject, snippet, message_id_header,
                  reference_ids, list_id, list_unsubscribe, generation)
                SELECT 'a', 'b' || i, 'b' || i, 60000 + i, 'build ' || i, 'passed', '', '', '', '', 1 FROM n;
                INSERT INTO participant SELECT 'a', 'b' || i, 'from', 0, 'builds@ci.example.org', 'CI' FROM n;
                INSERT INTO message_label SELECT 'a', 'b' || i, 'INBOX' FROM n;
                DROP TABLE n;
                """)
        }
        var bundling = BundleSettings()
        bundling.on = [BundleSource(id: "builds@ci.example.org", name: "CI")]
        try store.save(bundling)
        var folded = 0
        try time("bundles, 60k threads in the inbox") { folded = try store.bundles(.inbox).first?.threads.count ?? 0 }
        #expect(folded == 600)
        try time("list beside them") { _ = try store.threads(.inbox, limit: 650) }
        try store.save(BundleSettings())
        // Every thread with one of 800 companies, a tenth of it recent.
        start = Date()
        try store.db.write { db in
            for row in try Row.fetchAll(db, sql: "SELECT account_id, thread_id FROM thread") {
                try CompanyIndex.update(db, ThreadKey(row["account_id"], row["thread_id"]))
            }
            try db.execute(sql: """
                DELETE FROM thread_company;
                INSERT INTO thread_company SELECT account_id, thread_id, 'c' || (CAST(substr(thread_id, 2) AS INT) % 800) || '.example',
                  latest, 1, 1 FROM thread;
                INSERT INTO loose_end SELECT account_id, thread_id, 'turn', latest, NULL, NULL FROM thread WHERE latest > 49000
                  ON CONFLICT DO NOTHING;
                """)
        }
        print("BENCH index of companies, whole mailbox \(Int(-start.timeIntervalSinceNow * 1000)) ms")
        let end = Date(timeIntervalSince1970: 50_000)
        try time("loose ends") { _ = try store.looseEnds(now: end) }
        let ends = try store.looseEnds(now: end)
        try time("companies, \(ends.count) open") {
            _ = try store.companies(open: ends, now: end, since: Date(timeIntervalSince1970: 45_000))
        }
        try time("page of a company") { _ = try store.companyPage("c7.example") }
        try time("list of a company") { _ = try store.threads(.company("c7.example")) }
        try time("list rare label") { _ = try store.threads(.named("Temat-40")) }
        try time("search, broad") { _ = try store.search("skrot") }
        try time("search, narrow") { _ = try store.search("49999") }
        for query in ["from:p7", "from:me", "to:q12", "subject:temat", "subject:49999", "is:unread", "is:starred",
                      "has:attachment", "filename:plik-49999", "label:temat-40", "before:1969-01-01",
                      "before:2000-01-01 skrot", "newer_than:1y", "-skrot", "-from:p7", "skrot -subject:temat",
                      "from:p7 skrot", "subject:osoba", "subject:osoba skrot", "in:trash", "in:trash skrot", "in:anywhere 49999"] {
            var count = 0
            try time("search \(query)") { count = try store.search(query, allowBins: true).count }
            print("BENCH   \(count) rows")
        }
        try store.db.read { db in
            let walk = """
                SELECT t.thread_id FROM thread t WHERE t.account_id = 'a' AND EXISTS (SELECT 1 FROM message x
                  WHERE x.account_id = t.account_id AND x.thread_id = t.thread_id
                    AND +x.rowid IN (SELECT rowid FROM message_fts WHERE message_fts MATCH 'skrot'))
                ORDER BY t.latest DESC LIMIT 50
                """
            let text = """
                SELECT DISTINCT t.thread_id, t.latest FROM message_fts f CROSS JOIN message x ON x.rowid = f.rowid
                  CROSS JOIN thread t ON t.account_id = x.account_id AND t.thread_id = x.thread_id
                WHERE message_fts MATCH '49999' AND x.account_id = 'a' ORDER BY t.latest DESC LIMIT 50
                """
            for (name, sql) in [("walk", walk), ("text", text)] {
                for row in try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN " + sql) {
                    print("BENCH plan \(name): \(row["detail"] as String)")
                }
            }
        }
        try time("unread inbox count") { _ = try store.unreadThreadCount() }
        try time("unread counts per label") { _ = try store.unreadCountsByLabel() }
        try time("contacts for completion") { _ = try store.contacts() }
        for sql in [MailStore.writtenContactsSQL, MailStore.seenContactsSQL] {
            try store.db.read { db in
                for row in try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN " + sql) { print("BENCH plan \(row["detail"] as String)") }
            }
        }
        try time("open thread") { _ = try store.thread(ThreadKey("a", "t100")) }
        for n in 1...5 {
            start = Date()
            try store.save(Split(id: "s\(n)", name: "s", conditions: [Condition(.fromDomain, "d\(n).example"),
                                                                    Condition(.label, "temat-\(n)")]))
            print("BENCH save split \(n), inbox of 60k \(Int(-start.timeIntervalSinceNow * 1000)) ms")
        }
        try time("list split") { _ = try store.threads(split: "s5") }
        try time("list rest") { _ = try store.threads(split: Split.rest) }
        try time("unread counts per split") { _ = try store.unreadCountsBySplit() }
        var flip = false
        try time("archive and undo") {
            flip.toggle()
            _ = try MailActions(store: store).archive([ThreadKey("a", "t19999")])
            try store.apply("a", messageIDs: store.messageIDs(ThreadKey("a", "t19999")), add: ["INBOX"])
        }

        // Archiving waits for the single writer, so measure it while a sync writes.
        func incoming(_ count: Int, _ tag: String) -> [Message] {
            (0..<count).map {
                Message(id: "\(tag)\($0)", threadID: "\(tag)-\($0 / 2)", date: Date(timeIntervalSince1970: Double(100_000 + $0)),
                        subject: "nowa", snippet: "nowa", labelIDs: ["INBOX", "UNREAD"],
                        participants: [.from: [Address(name: "Osoba", email: "p@example.com")]],
                        bodyText: String(repeating: "tresc wiadomosci ", count: 200))
            }
        }
        for (name, batch) in [("page of 100", incoming(100, "p")), ("5000 changes", incoming(5000, "q"))] {
            let done = DispatchSemaphore(value: 0)
            let writer = Thread {
                try? store.applyChanges("b", upserts: batch, labels: [:], deleted: [], historyID: "2")
                done.signal()
            }
            var worst = 0.0, spent = 0.0
            let began = Date()
            writer.start()
            while done.wait(timeout: .now()) != .success {
                let one = Date()
                _ = try MailActions(store: store).archive([ThreadKey("a", "t19998")])
                try store.apply("a", messageIDs: store.messageIDs(ThreadKey("a", "t19998")), add: ["INBOX"])
                worst = max(worst, -one.timeIntervalSinceNow * 1000)
                Thread.sleep(forTimeInterval: 0.005)
            }
            spent = -began.timeIntervalSinceNow * 1000
            print("BENCH sync of \(name) takes \(Int(spent)) ms, worst archive meanwhile \(Int(worst)) ms")
        }
    }
}
