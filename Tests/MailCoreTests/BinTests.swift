import Foundation
import GRDB
import Testing
@testable import MailCore

struct BinTests {
    let gmail = FakeGmail()
    let store: MailStore
    let actions: MailActions
    let engine: SyncEngine
    let thread = ThreadKey("me", "t1")

    init() throws {
        store = try MailStore()
        try store.addAccount(id: "me", email: "me@example.com")
        actions = MailActions(store: store)
        engine = SyncEngine(accountID: "me", store: store,
                            client: GmailClient(transport: gmail, tokens: StaticToken(), sleep: { _ in }))
    }

    private func labels(_ id: String) throws -> Set<String> { try store.message("me", id)!.labelIDs }

    @Test func trashLeavesTheDraftAndCanBeRestored() async throws {
        gmail.deliver(.init(id: "m1", thread: "t1", labels: ["INBOX", "UNREAD"], subject: "oferta", date: 1))
        gmail.deliver(.init(id: "m2", thread: "t1", labels: ["DRAFT"], subject: "szkic", date: 2))
        try await engine.sync()
        _ = try actions.trash([thread])
        #expect(try labels("m1") == ["TRASH", "UNREAD"] && labels("m2") == ["DRAFT"])
        #expect(try store.threads(.inbox).isEmpty && store.unreadThreadCount() == 0)
        #expect(try store.threads(.trash).map(\.messageCount) == [1])
        #expect(try store.thread(thread).map(\.id) == ["m2"])
        #expect(try store.thread(thread, in: .trash).map(\.id) == ["m1"])
        #expect(try store.search("oferta").isEmpty)
        try await engine.sync()
        #expect(gmail.mail["m1"]!.labels == ["TRASH", "UNREAD"] && gmail.mail["m2"]!.labels == ["DRAFT"])
        // A rebuild lists everything again and must not lose the trash.
        try store.restartSync("me")
        try await engine.sync()
        #expect(try store.threads(.trash).map(\.threadID) == ["t1"])
        _ = try actions.restore([thread], from: .trash)
        #expect(try labels("m1") == ["INBOX", "UNREAD"])
        #expect(try store.threads(.trash).isEmpty && store.threads(.inbox).count == 1)
    }

    @Test func theTrashIsUploadedWithItsOwnCalls() async throws {
        gmail.deliver(.init(id: "m1", thread: "t1"))
        try await engine.sync()
        gmail.requests = []
        _ = try actions.trash([thread])
        try await engine.sync()
        #expect(gmail.requests.contains("/messages/m1/trash") && gmail.mail["m1"]!.labels == ["TRASH"])
        _ = try actions.restore([thread], from: .trash)
        try await engine.sync()
        #expect(gmail.requests.contains("/messages/m1/untrash") && gmail.mail["m1"]!.labels == ["INBOX"])
    }

    @Test(arguments: ["TRASH", "SPAM"])
    func aRefusedBinChangeIsDroppedAndBlocksNothing(label: String) async throws {
        gmail.deliver(.init(id: "m1", thread: "t1", date: 1))
        gmail.deliver(.init(id: "m2", thread: "t2", labels: ["INBOX", "UNREAD"], date: 2))
        try await engine.sync()
        gmail.intercept = { $0.hasPrefix("/messages/m1/") ? 400 : nil }
        _ = try label == "TRASH" ? actions.trash([thread]) : actions.markSpam([thread])
        _ = try actions.markRead([ThreadKey("me", "t2")])
        try await engine.sync()
        #expect(try store.pendingChanges("me").isEmpty)
        #expect(try labels("m1") == ["INBOX"] && store.threads(.inbox).count == 2)
        #expect(try store.threads(.trash).isEmpty && store.threads(.spam).isEmpty)
        #expect(gmail.mail["m2"]!.labels == ["INBOX"])
        #expect(try store.takePushFailures().map(\.messageID) == ["m1"])
    }

    @Test func spamSparesOwnMailAndComesBack() async throws {
        gmail.deliver(.init(id: "m1", thread: "t1", date: 1))
        gmail.deliver(.init(id: "m2", thread: "t1", labels: ["SENT"], date: 2))
        try await engine.sync()
        _ = try actions.markSpam([thread])
        #expect(try labels("m1") == ["SPAM"] && labels("m2") == ["SENT"])
        #expect(try store.threads(.spam).map(\.threadID) == ["t1"])
        _ = try actions.restore([thread], from: .spam)
        #expect(try labels("m1") == ["INBOX"] && store.threads(.spam).isEmpty)
    }

    @Test func starGoesOnTheNewestAndComesOffAll() async throws {
        gmail.deliver(.init(id: "m1", thread: "t1", labels: ["INBOX", "STARRED"], date: 1))
        gmail.deliver(.init(id: "m2", thread: "t1", date: 2))
        gmail.deliver(.init(id: "m3", thread: "t2", date: 3))
        try await engine.sync()
        #expect(try store.threads(.starred).map(\.threadID) == ["t1"])
        _ = try actions.star([thread], on: false)
        #expect(try store.threads(.starred).isEmpty && labels("m1") == ["INBOX"])
        _ = try actions.star([thread], on: true)
        #expect(try labels("m2").contains("STARRED") && !labels("m1").contains("STARRED"))
        #expect(try store.threads(.allMail).map(\.threadID) == ["t2", "t1"])
    }

    @Test func unreadMarksTheNewestMessageSomebodyElseWrote() async throws {
        gmail.deliver(.init(id: "m1", thread: "t1", date: 1))
        gmail.deliver(.init(id: "m2", thread: "t1", labels: ["SENT"], date: 2))
        gmail.deliver(.init(id: "m3", thread: "t1", labels: ["DRAFT"], date: 3))
        try await engine.sync()
        #expect(try actions.markUnread([thread]).map(\.messageID) == ["m1"])
    }

    @Test func aMailboxSyncedWithoutTheBinsListsThemOnce() async throws {
        gmail.deliver(.init(id: "m1", thread: "t1"))
        try await engine.sync()
        // There before the first sync, so history never reports them.
        gmail.mail["old"] = .init(id: "old", thread: "t2", labels: ["TRASH"])
        gmail.mail["junk"] = .init(id: "junk", thread: "t3", labels: ["SPAM"])
        try store.write { db in try db.execute(sql: "UPDATE sync_state SET bins_listed = 0") }
        try await engine.sync()
        #expect(try store.threads(.trash).map(\.threadID) == ["t2"])
        #expect(try store.threads(.spam).map(\.threadID) == ["t3"])
        gmail.requests = []
        try await engine.sync()
        #expect(!gmail.requests.contains { $0.contains("labelIds") })
    }

    @Test func upgradingFromV8RebuildsThreadsWithBinnedMessages() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("v8-\(UUID().uuidString).db").path
        defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) } }
        do {
            let old = try DatabaseQueue(path: path)
            try Schema.migrator.migrate(old, upTo: "v8")
            try old.write { db in
                try db.execute(sql: """
                    INSERT INTO account (id, email) VALUES ('me', 'me@example.com');
                    INSERT INTO sync_state (account_id, history_id) VALUES ('me', '5');
                    INSERT INTO message (account_id, id, thread_id, date, subject, snippet, message_id_header,
                      reference_ids, list_id, list_unsubscribe, generation) VALUES
                      ('me', 'm1', 't1', 1, 's', 's', '', '', '', '', 1), ('me', 'm2', 't1', 2, 's', 's', '', '', '', '', 1);
                    INSERT INTO message_label VALUES ('me', 'm1', 'INBOX'), ('me', 'm2', 'TRASH'),
                      ('me', 'm2', 'UNREAD'), ('me', 'm2', 'SENT');
                    INSERT INTO pending_label (account_id, message_id, label_id, present) VALUES ('me', 'm1', 'STARRED', 1);
                    INSERT INTO thread (account_id, thread_id, latest, latest_id, total) VALUES ('me', 't1', 1, 'm1', 1);
                    INSERT INTO thread_label VALUES ('me', 't1', 'INBOX', 1), ('me', 't1', 'UNREAD', 1),
                      ('me', 't1', 'SENT', 1), ('me', 't1', 'TRASH', 1), ('me', 't1', 'STARRED', 1);
                    INSERT INTO label_unread VALUES ('me', 'INBOX', 1), ('me', 'UNREAD', 1), ('me', 'SENT', 1),
                      ('me', 'TRASH', 1), ('me', 'STARRED', 1);
                    DELETE FROM thread_dirty;
                    """)
            }
            try old.close()
        }
        let store = try MailStore(path: path)
        #expect(try store.threads(.inbox).map(\.labelIDs) == [["INBOX", "STARRED"]])
        #expect(try store.threads(.sent).isEmpty && store.unreadThreadCount() == 0)
        #expect(try store.threads(.trash).map(\.threadID) == ["t1"])
        #expect(try store.pendingChanges("me").map(\.add) == [["STARRED"]])
        #expect(try !store.binsListed("me") && store.syncState("me").historyID == "5")
    }

    private func oldDatabase(_ path: String) throws {
        let old = try DatabaseQueue(path: path)
        try Schema.migrator.migrate(old, upTo: "v8")
        try old.write { db in
            try db.execute(sql: """
                INSERT INTO account (id, email) VALUES ('me', 'me@example.com');
                INSERT INTO sync_state (account_id, generation, full_start_history_id, full_phase, full_page_token)
                  VALUES ('me', 1, '100', 'all', '2');
                INSERT INTO message (account_id, id, thread_id, date, subject, snippet, message_id_header,
                  reference_ids, list_id, list_unsubscribe, body_text, generation) VALUES
                  ('me', 'm1', 't1', 1, 's', 's', '', '', '', '', 'x', 1);
                INSERT INTO message_label VALUES ('me', 'm1', 'INBOX');
                INSERT INTO pending_label (account_id, message_id, label_id, present) VALUES ('me', 'm1', 'STARRED', 1);
                DELETE FROM thread_dirty;
                """)
            // With a split, the rebuild of v9 reads whole messages while v10's
            // columns do not exist yet: a condition on the body makes it read them.
            let split = Split(id: "s", name: "s", conditions: [Condition(.body, "nikt")])
            try db.execute(sql: "INSERT INTO split VALUES ('s', 0, ?)",
                           arguments: [String(decoding: try JSONEncoder().encode(split), as: UTF8.self)])
            try db.execute(sql: "INSERT INTO thread_dirty VALUES ('me', 't1')")
        }
        try old.close()
    }

    /// The update arrives while the first download is half done and a change waits to be uploaded.
    @Test func upgradingFromV8InTheMiddleOfAFullSyncFinishesIt() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("v8-\(UUID().uuidString).db").path
        defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) } }
        try oldDatabase(path)
        let store = try MailStore(path: path)
        #expect(try store.syncState("me").fullSync?.pageToken == nil)
        #expect(try store.pendingChanges("me").map(\.add) == [["STARRED"]])
        gmail.deliver(.init(id: "m1", thread: "t1"))
        gmail.deliver(.init(id: "m2", thread: "t2", labels: ["TRASH"]))
        gmail.deliver(.init(id: "m3", thread: "t3"))
        let engine = SyncEngine(accountID: "me", store: store,
                                client: GmailClient(transport: gmail, tokens: StaticToken(), sleep: { _ in }))
        try await engine.sync()
        #expect(try store.pendingChanges("me").isEmpty && gmail.mail["m1"]!.labels == ["INBOX", "STARRED"])
        #expect(try store.syncState("me").fullSync == nil && store.binsListed("me"))
        #expect(Set(try store.threads(.inbox).map(\.threadID)) == ["t1", "t3"])
        #expect(try store.threads(.trash).map(\.threadID) == ["t2"])
    }
}
