import Foundation
import Testing
@testable import MailCore

struct RemoteSearchTests {
    let gmail = FakeGmail()
    let store: MailStore
    let engine: SyncEngine

    init() throws {
        store = try MailStore()
        try store.addAccount(id: "me", email: "me@example.com")
        engine = SyncEngine(accountID: "me", store: store,
                            client: GmailClient(transport: gmail, tokens: StaticToken(), sleep: { _ in }))
    }

    @Test func fetchesWhatIsMissingAndAsksWithTheSameQuery() async throws {
        gmail.deliver(.init(id: "old", thread: "t1", subject: "archiwum", body: "tylko w gmailu"))
        let query = SearchQuery("from:ala before:2025/01/01").gmail
        gmail.matching = { $0 == query ? ["old"] : [] }
        let outcome = await RemoteSearch.run("from:ala before:2025/01/01", engines: ["me": engine])
        #expect(outcome == .init(hits: ["me": ["old"]], failed: false))
        #expect(try store.message("me", "old")?.bodyText == nil)
        #expect(try store.hits(outcome.hits, for: query).map(\.threadID) == ["t1"])
        #expect(!gmail.requests.contains { $0.contains("includeSpamTrash") })
        _ = try await engine.search("in:trash")
        #expect(gmail.requests.contains { $0.hasPrefix("/messages?") && $0.contains("includeSpamTrash=true") })
    }

    @Test func oneFailingAccountKeepsTheOthers() async throws {
        let broken = FakeGmail()
        broken.intercept = { _ in 403 }
        try store.addAccount(id: "b", email: "b@example.com")
        let other = SyncEngine(accountID: "b", store: store,
                               client: GmailClient(transport: broken, tokens: StaticToken(), sleep: { _ in }))
        gmail.deliver(.init(id: "m1", thread: "t1"))
        gmail.matching = { _ in ["m1"] }
        let outcome = await RemoteSearch.run("x", engines: ["me": engine, "b": other])
        #expect(outcome == .init(hits: ["me": ["m1"]], failed: true))
    }

    @Test func cancelledSearchStoresNothing() async throws {
        gmail.deliver(.init(id: "m1", thread: "t1"))
        gmail.matching = { _ in ["m1"] }
        let engine = engine
        let task = Task { () -> [String] in
            while !Task.isCancelled { await Task.yield() }
            return try await engine.search("x")
        }
        task.cancel()
        await #expect(throws: (any Error).self) { try await task.value }
        #expect(try store.message("me", "m1") == nil)
    }

    @Test func mailFoundBeforeItWasSyncedStillArrives() async throws {
        try await engine.sync()
        gmail.deliver(.init(id: "new", thread: "t9", labels: ["INBOX", "UNREAD"], body: "świeże"))
        gmail.matching = { _ in ["new"] }
        _ = try await engine.search("x")
        #expect(try store.message("me", "new")?.bodyText == nil)
        try await engine.sync()
        #expect(try store.message("me", "new")?.bodyText == "świeże")
    }

    /// The sync stored the message while the search was still fetching it.
    @Test func aFindNeverUndoesWhatTheSyncStored() throws {
        let sync = try store.beginFullSync("me", startHistoryID: "100")
        var message = Message(id: "m1", threadID: "t1", date: Date(timeIntervalSince1970: 1), bodyText: "treść")
        try store.savePage("me", messages: [message], generation: sync.generation, nextPhase: .all, nextPageToken: nil)
        message.bodyText = nil
        try store.saveFound("me", message)
        try store.finishFullSync("me", sync: sync)
        #expect(try store.message("me", "m1")?.bodyText == "treść")
    }

    @Test func aRunningFullSyncStillFetchesTheBody() async throws {
        gmail.deliver(.init(id: "m1", thread: "t1", body: "cała treść"))
        gmail.matching = { _ in ["m1"] }
        let sync = try store.beginFullSync("me", startHistoryID: "100")
        _ = try await engine.search("x")
        #expect(try store.ids("me", among: ["m1"], generation: sync.generation).isEmpty)
        try await engine.sync()
        #expect(try store.message("me", "m1")?.bodyText == "cała treść")
    }
}
