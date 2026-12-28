import Foundation
import Testing
@testable import MailCore

struct ActionTests {
    let gmail = FakeGmail()
    let store: MailStore
    let actions: MailActions
    let engine: SyncEngine

    init() throws {
        store = try MailStore()
        try store.addAccount(id: "me", email: "me@example.com")
        actions = MailActions(store: store)
        engine = SyncEngine(accountID: "me", store: store,
                            client: GmailClient(transport: gmail, tokens: StaticToken(), sleep: { _ in }))
    }

    let thread = ThreadKey("me", "t1")

    @Test func refusedChangeDoesNotBlockTheQueue() async throws {
        gmail.deliver(.init(id: "m1", thread: "t1"))
        gmail.deliver(.init(id: "m2", thread: "t2"))
        try await engine.sync()
        _ = try actions.archive([thread, ThreadKey("me", "t2")])
        gmail.intercept = { $0 == "/messages/m1/modify" ? 400 : nil }
        try await engine.sync()
        #expect(gmail.mail["m2"]!.labels.isEmpty)
        #expect(try store.pendingChanges("me").isEmpty)
        #expect(try store.threads(.inbox).map(\.threadID) == ["t1"])
        #expect(try store.takePushFailures().map(\.messageID) == ["m1"])
        #expect(try store.takePushFailures().isEmpty)
    }

    @Test func overlappingSyncsShareOneRun() async throws {
        gmail.deliver(.init(id: "m1", thread: "t1"))
        async let first: Void = engine.sync()
        async let second: Void = engine.sync()
        _ = try await (first, second)
        #expect(gmail.requests.filter { $0 == "/profile" }.count == 1)
    }

    @Test func undoRestoresOnlyWhatChanged() async throws {
        gmail.deliver(.init(id: "m1", thread: "t1", labels: []))
        gmail.deliver(.init(id: "m2", thread: "t1", labels: ["INBOX"]))
        try await engine.sync()
        let changes = try actions.archive([thread])
        #expect(try store.threads(.inbox).isEmpty)
        try store.revert(changes)
        #expect(try store.message("me", "m1")?.labelIDs == [])
        #expect(try store.message("me", "m2")?.labelIDs == ["INBOX"])
    }

    @Test func movingBetweenFoldersLeavesOne() async throws {
        gmail.deliver(.init(id: "m1", thread: "t1"))
        try await engine.sync()
        try store.addLabel("me", MailLabel(id: "F1", name: "Umowy", isSystem: false, kind: .folder))
        try store.addLabel("me", MailLabel(id: "F2", name: "Faktury", isSystem: false, kind: .folder))
        _ = try actions.move([thread], toFolder: "Umowy")
        _ = try actions.move([thread], toFolder: "Faktury")
        #expect(try store.message("me", "m1")?.labelIDs == ["F2"])
        let summary = try store.threads(.named("Faktury"))[0]
        #expect(try actions.folders(of: summary) == ["Faktury"])
    }

    @Test func oldThreadFetchesItsBodyOnDemand() async throws {
        gmail.deliver(.init(id: "m1", thread: "t1", body: "stara treść", recent: false))
        try await engine.sync()
        #expect(try store.thread(thread)[0].bodyText == nil)
        try await engine.loadBody("m1")
        #expect(try store.thread(thread)[0].bodyText == "stara treść")
    }

    @Test func spamAndTrashStayOut() async throws {
        gmail.deliver(.init(id: "m1", thread: "t1", subject: "oferta"))
        try await engine.sync()
        gmail.relabel("m1", ["SPAM"])
        gmail.deliver(.init(id: "m2", thread: "t2", labels: ["TRASH"], subject: "oferta"))
        try await engine.sync()
        #expect(try store.search("oferta").isEmpty)
        #expect(try store.thread(thread).isEmpty)
    }

    @Test func participantsUseFirstNamesAndMarkTheOwner() async throws {
        gmail.deliver(.init(id: "m1", thread: "t1", from: "Marta Zielińska <marta@example.com>"))
        gmail.deliver(.init(id: "m2", thread: "t1", from: "Me Myself <me@example.com>"))
        try await engine.sync()
        #expect(Set(try store.threads(.inbox)[0].participants) == ["Marta", ThreadSummary.me])
    }
}
