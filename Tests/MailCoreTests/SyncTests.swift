import Foundation
import Testing
@testable import MailCore

struct SyncTests {
    let gmail = FakeGmail()
    let store: MailStore

    init() throws {
        store = try MailStore()
        try store.addAccount(id: "me", email: "me@example.com")
    }

    func engine(_ account: String = "me", tokens: any AccessTokenProvider = StaticToken(),
                transport: FakeGmail? = nil) -> SyncEngine {
        let client = GmailClient(transport: transport ?? gmail, tokens: tokens, sleep: { _ in })
        return SyncEngine(accountID: account, store: store, client: client, pageSize: 2)
    }

    func inbox() throws -> [String] { try store.threads(labelID: "INBOX").map(\.threadID).sorted() }

    func seed(_ count: Int) {
        for i in 1...count { gmail.deliver(.init(id: "m\(i)", thread: "t\(i)")) }
    }

    @Test func firstSyncStoresBodiesForRecentMailOnly() async throws {
        seed(5)
        gmail.mail["m5"]!.recent = false
        try await engine().sync()
        #expect(try inbox() == ["t1", "t2", "t3", "t4", "t5"])
        #expect(try store.message("me", "m1")?.bodyText == "treść")
        #expect(try store.message("me", "m5")?.bodyText == nil)
        #expect(try store.syncState("me").historyID == String(gmail.historyID))
    }

    @Test func multiPageHistory() async throws {
        seed(1)
        try await engine().sync()
        for i in 2...6 { gmail.deliver(.init(id: "m\(i)", thread: "t\(i)")) }
        gmail.relabel("m1", ["Label_1"])
        try await engine().sync()
        #expect(try inbox() == ["t2", "t3", "t4", "t5", "t6"])
        #expect(try store.message("me", "m1")?.labelIDs == ["Label_1"])
    }

    @Test func failureBetweenHistoryPagesKeepsCursor() async throws {
        seed(1)
        try await engine().sync()
        let cursor = try store.syncState("me").historyID
        for i in 2...6 { gmail.deliver(.init(id: "m\(i)", thread: "t\(i)")) }
        gmail.intercept = { $0.hasPrefix("/history") && $0.contains("pageToken") ? 418 : nil }
        await #expect(throws: GmailError.self) { try await engine().sync() }
        #expect(try store.syncState("me").historyID == cursor)
        #expect(try inbox() == ["t1"])
        gmail.intercept = nil
        try await engine().sync()
        #expect(try inbox().count == 6)
    }

    @Test func replayingHistoryIsHarmless() async throws {
        seed(2)
        try await engine().sync()
        let cursor = try store.syncState("me").historyID!
        gmail.deliver(.init(id: "m3", thread: "t3"))
        gmail.delete("m1")
        try await engine().sync()
        // Rewind the cursor and apply the same records again.
        try store.applyChanges("me", upserts: [], labels: [:], deleted: [], historyID: cursor)
        try await engine().sync()
        #expect(try inbox() == ["t2", "t3"])
    }

    @Test func expiredCursorResyncsAndDropsDeletedMail() async throws {
        seed(3)
        try await engine().sync()
        gmail.mail["m2"] = nil // deleted remotely, and the history that said so is gone
        gmail.historyID += 500
        gmail.oldestHistory = gmail.historyID
        try await engine().sync()
        #expect(try inbox() == ["t1", "t3"])
        #expect(try store.message("me", "m1")?.bodyText == "treść")
    }

    @Test func interruptedFirstSyncResumes() async throws {
        seed(6)
        gmail.intercept = { $0.hasPrefix("/messages?") && $0.contains("pageToken=4") ? 418 : nil }
        await #expect(throws: GmailError.self) { try await engine().sync() }
        #expect(try store.syncState("me").fullSync?.pageToken == "4")
        #expect(try store.syncState("me").historyID == nil)
        gmail.intercept = nil
        gmail.requests = []
        try await engine().sync()
        #expect(try inbox().count == 6)
        #expect(!gmail.requests.contains { $0.hasPrefix("/messages/m1?") })
    }

    @Test func mailArrivingDuringFirstSyncIsNotLost() async throws {
        seed(4)
        var delivered = false
        gmail.before = { [unowned gmail] request in
            // Sorts before the current page, so the listing itself never returns it.
            if !delivered, request.contains("pageToken") {
                delivered = true
                gmail.deliver(.init(id: "m0", thread: "t0"))
            }
        }
        try await engine().sync()
        #expect(try inbox().contains("t0"))
    }

    @Test func rateLimitIsRetried() async throws {
        seed(1)
        var failures = 3
        gmail.intercept = { _ in
            failures -= 1
            return failures >= 0 ? 429 : nil
        }
        try await engine().sync()
        #expect(try inbox() == ["t1"])
    }

    @Test func pendingChangeSurvivesSyncAndUploads() async throws {
        seed(2)
        try await engine().sync()
        try store.queue("me", messageIDs: ["m1"], remove: ["INBOX"])
        #expect(try inbox() == ["t2"])
        // The upload fails: the local state must hold.
        gmail.intercept = { $0.hasSuffix("/modify") ? 418 : nil }
        await #expect(throws: GmailError.self) { try await engine().sync() }
        #expect(try inbox() == ["t2"])
        gmail.intercept = nil
        try await engine().sync()
        #expect(gmail.mail["m1"]!.labels.isEmpty)
        #expect(try store.pendingChanges("me").isEmpty)
        #expect(try inbox() == ["t2"])
    }

    @Test func changeMadeDuringUploadIsNotAcknowledged() async throws {
        seed(1)
        try await engine().sync()
        try store.queue("me", messageIDs: ["m1"], remove: ["INBOX"])
        let first = try store.pendingChanges("me")[0]
        try store.queue("me", messageIDs: ["m1"], add: ["INBOX"])
        try store.acknowledge("me", first, serverLabels: [])
        #expect(try inbox() == ["t1"])
        #expect(try store.pendingChanges("me")[0].add == ["INBOX"])
    }

    @Test func accountsDoNotShareIDs() async throws {
        try store.addAccount(id: "two", email: "two@example.com")
        let other = FakeGmail()
        gmail.deliver(.init(id: "m1", thread: "t1", subject: "Pierwsze"))
        other.deliver(.init(id: "m1", thread: "t1", subject: "Drugie"))
        try await engine().sync()
        try await engine("two", transport: other).sync()
        #expect(try store.threads(labelID: "INBOX").count == 2)
        #expect(try store.message("me", "m1")?.subject == "Pierwsze")
        try store.removeAccount("two")
        #expect(try store.threads(labelID: "INBOX").count == 1)
        #expect(try store.search("drugie").isEmpty)
    }

    @Test func revokedTokenMarksOnlyThatAccount() async throws {
        try store.addAccount(id: "two", email: "two@example.com")
        let tokenStore = MemoryTokenStore()
        tokenStore.save("r", for: "two")
        let other = FakeGmail()
        other.revoked = true
        let oauth = OAuth(config: .init(clientID: "c", clientSecret: "s"), transport: other)
        let tokens = AccountTokens(accountID: "two", oauth: oauth, store: tokenStore)
        await #expect(throws: AuthError.reauthorizationRequired) {
            try await engine("two", tokens: tokens, transport: other).sync()
        }
        seed(1)
        try await engine().sync()
        #expect(try store.accounts().map(\.needsLogin) == [false, true])
    }

    @Test func searchIgnoresPolishDiacritics() async throws {
        gmail.deliver(.init(id: "m1", thread: "t1", subject: "Odłożone faktury",
                            from: "Marta Zielińska <marta@example.com>"))
        try await engine().sync()
        for query in ["zielinska", "odloz", "ODŁOŻ", "marta fakt", "tresc"] {
            #expect(try store.search(query).count == 1, "\(query)")
        }
        #expect(try store.search("\"; DROP").isEmpty)
        #expect(try store.search("  ").isEmpty)
    }

    @Test func missingBodyPartIsNotAnExpiredCursor() async throws {
        seed(1)
        try await engine().sync()
        gmail.requests = []
        gmail.deliver(.init(id: "m2", thread: "t2", bodyInAttachment: true))
        gmail.deliver(.init(id: "m3", thread: "t3"))
        gmail.intercept = { $0.contains("/attachments/") ? 404 : nil }
        try await engine().sync()
        #expect(!gmail.requests.contains("/profile"))
        #expect(try store.syncState("me").historyID == String(gmail.historyID))
        #expect(try inbox() == ["t1", "t3"])
    }

    @Test func inboxStaysFastOnALargeMailbox() throws {
        let messages = (0..<20_000).map {
            Message(id: "m\($0)", threadID: "t\($0 / 3)", date: Date(timeIntervalSince1970: Double($0)),
                    subject: "s", labelIDs: $0 % 10 == 0 ? ["INBOX", "UNREAD"] : ["Label_1"])
        }
        try store.applyChanges("me", upserts: messages, labels: [:], deleted: [], historyID: "1")
        let started = Date()
        #expect(try store.threads(labelID: "INBOX").count == 50)
        let elapsed = Date().timeIntervalSince(started)
        print("inbox query over 20k messages: \(elapsed)s")
        #expect(elapsed < 1)
    }

    @Test func folderKindSurvivesLabelRefresh() async throws {
        try await engine().sync()
        try store.setLabelKind("me", "Label_1", .folder)
        try await engine().sync()
        #expect(try store.labels("me").first { $0.id == "Label_1" }?.kind == .folder)
    }
}
