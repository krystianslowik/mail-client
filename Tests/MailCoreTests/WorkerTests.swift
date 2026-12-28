import Foundation
import Testing
@testable import MailCore

/// Carries the app's requests straight to the worker, and can lose an answer on the way back.
private final class Wire: HTTPTransport, @unchecked Sendable {
    var service: WorkerService
    var down = false
    var loseAnswer = false
    init(_ service: WorkerService) { self.service = service }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        if down { throw URLError(.cannotConnectToHost) }
        let headers = Dictionary(uniqueKeysWithValues: request.headers.map { ($0.key.lowercased(), $0.value) })
        let response = await service.respond(method: request.method, path: request.url.path, headers: headers,
                                             body: request.body ?? Data())
        if loseAnswer {
            loseAnswer = false
            throw URLError(.networkConnectionLost)
        }
        return response
    }
}

private final class Clock: @unchecked Sendable {
    var date = Date(timeIntervalSince1970: 1_800_000_000)
}

private struct Setup {
    static let secret = String(repeating: "s", count: 32)
    let gmail = FakeGmail()
    let store: MailStore
    let jobs: WorkerStore
    let engine: SyncEngine
    let wire: Wire
    let worker: WorkerClient
    let clock = Clock()

    init() async throws {
        store = try MailStore()
        try store.addAccount(id: "me@example.com", email: "me@example.com")
        var account = try store.accounts()[0]
        account.worker = true
        try store.updateAccount(account)
        gmail.deliver(.init(id: "m1", thread: "t1"))
        let client = GmailClient(transport: gmail, tokens: StaticToken(), sleep: { _ in })
        jobs = try WorkerStore()
        wire = Wire(WorkerService(store: jobs, secret: Self.secret, accounts: ["me@example.com": client]))
        let made = try #require(WorkerClient(address: "https://worker.example", secret: Self.secret, transport: wire))
        worker = made
        let clock = clock
        engine = SyncEngine(accountID: "me@example.com", store: store, client: client, now: { clock.date },
                            worker: { made })
        try await engine.sync()
    }

    /// The worker starts again with what it wrote down.
    func restart() {
        let client = GmailClient(transport: gmail, tokens: StaticToken(), sleep: { _ in })
        wire.service = WorkerService(store: jobs, secret: Self.secret, accounts: ["me@example.com": client])
    }

    func later(_ hours: Double = 1) throws -> Draft {
        let draft = try store.saveDraft(Draft(accountID: "me@example.com",
                                              to: [Address(name: "Ala", email: "ala@example.com")],
                                              subject: "Umowa", body: "Cześć"))
        try store.queueSend(draft.id, at: clock.date.addingTimeInterval(hours * 3600))
        return draft
    }

    func pass(_ hours: Double) { clock.date = clock.date.addingTimeInterval(hours * 3600) }
    func work() async { await wire.service.run(now: clock.date) }
}

struct WorkerTests {
    @Test func theWorkerSendsOnceEvenWhenTheMacWakesToo() async throws {
        let s = try await Setup()
        let draft = try s.later()
        try await s.engine.sync()
        #expect(try s.store.draft(draft.id)?.workerJob != nil)
        s.pass(2)
        // Both are awake at the due time.
        try await s.engine.sync()
        #expect(s.gmail.sent.isEmpty)
        await s.work()
        await s.work()
        try await s.engine.sync()
        #expect(s.gmail.sent.count == 1)
        #expect(try s.store.draft(draft.id) == nil)
    }

    @Test func aLostAnswerLeavesNobodyGuessing() async throws {
        let s = try await Setup()
        let draft = try s.later()
        s.wire.down = true
        try await s.engine.sync()
        s.pass(2)
        try await s.engine.sync()
        // Offered and unanswered: this Mac does not send it on its own.
        #expect(s.gmail.sent.isEmpty)
        #expect(try s.store.draft(draft.id)?.workerJob != nil)
        s.wire.down = false
        try await s.engine.sync()
        await s.work()
        try await s.engine.sync()
        #expect(s.gmail.sent.count == 1)
    }

    @Test func aCancelThatWinsStopsTheSend() async throws {
        let s = try await Setup()
        let draft = try s.later()
        try await s.engine.sync()
        #expect(try !s.store.cancelSend(draft.id))
        var handover = Handover(accountID: "me@example.com", email: "me@example.com", store: s.store, worker: s.worker)
        handover.now = { s.clock.date }
        #expect(try await handover.release(draft.id))
        #expect(try s.store.cancelSend(draft.id))
        s.pass(2)
        await s.work()
        #expect(s.gmail.sent.isEmpty)
    }

    @Test func aCancelAfterTheSendSaysSo() async throws {
        let s = try await Setup()
        let draft = try s.later()
        try await s.engine.sync()
        s.pass(2)
        await s.work()
        let handover = Handover(accountID: "me@example.com", email: "me@example.com", store: s.store, worker: s.worker)
        #expect(try await !handover.release(draft.id))
        #expect(try s.store.draft(draft.id) == nil && s.gmail.sent.count == 1)
    }

    @Test func aRestartInTheMiddleOfASendDoesNotSendAgain() async throws {
        let s = try await Setup()
        _ = try s.later()
        try await s.engine.sync()
        s.pass(2)
        s.gmail.loseAnswer = { $0.hasSuffix("/drafts/send") }
        await s.work()
        s.gmail.loseAnswer = nil
        s.restart()
        await s.work()
        await s.work()
        #expect(s.gmail.sent.count == 1)
    }

    @Test func aDraftChangedElsewhereIsNotSent() async throws {
        let s = try await Setup()
        let draft = try s.later()
        try await s.engine.sync()
        let remote = try #require(try s.store.draft(draft.id)?.gmailDraftID)
        s.gmail.drafts[remote] = "m1"
        s.pass(2)
        await s.work()
        try await s.engine.sync()
        #expect(s.gmail.sent.isEmpty)
        #expect(try s.store.draft(draft.id)?.error == "changed")
    }

    @Test func theWorkerWakesAThreadAndTheAppForgets() async throws {
        let s = try await Setup()
        _ = try s.store.snooze([ThreadKey("me@example.com", "t1")], until: s.clock.date.addingTimeInterval(3600))
        try await s.engine.sync()
        #expect(s.gmail.mail["m1"]?.labels.contains("INBOX") == false)
        s.pass(2)
        await s.work()
        #expect(s.gmail.mail["m1"]?.labels.isSuperset(of: ["INBOX", "UNREAD"]) == true)
        try await s.engine.sync()
        #expect(try s.store.snoozes().isEmpty)
    }

    @Test func aDroppedSnoozeIsDroppedThereToo() async throws {
        let s = try await Setup()
        let key = ThreadKey("me@example.com", "t1")
        _ = try s.store.snooze([key], until: s.clock.date.addingTimeInterval(3600))
        try await s.engine.sync()
        try s.store.unsnooze([key])
        try await s.engine.sync()
        s.pass(2)
        await s.work()
        #expect(s.gmail.mail["m1"]?.labels.contains("INBOX") == false)
    }

    @Test func aRefusedHandOverIsSentByTheMacOnce() async throws {
        let s = try await Setup()
        s.wire.service = WorkerService(store: s.jobs, secret: Setup.secret, accounts: [:])
        let draft = try s.later()
        try await s.engine.sync()
        #expect(try s.store.draft(draft.id)?.workerJob == nil)
        s.pass(2)
        try await s.engine.sync()
        try await s.engine.sync()
        #expect(s.gmail.sent.count == 1)
    }

    @Test func aSilentWorkerCanBeTakenBackFromWithoutSending() async throws {
        let s = try await Setup()
        let draft = try s.later()
        try await s.engine.sync()
        s.wire.down = true
        s.pass(2)
        try s.store.reclaim(draft.id)
        try await s.engine.sync()
        #expect(s.gmail.sent.isEmpty)
        #expect(try s.store.draft(draft.id)?.state == .editing)
        // When it comes back it is told not to.
        s.wire.down = false
        try await s.engine.sync()
        await s.work()
        #expect(s.gmail.sent.isEmpty)
    }

    @Test func onlyTheSecretOpensTheWorker() async throws {
        let s = try await Setup()
        let stranger = try #require(WorkerClient(address: "https://worker.example", secret: "x", transport: s.wire))
        await #expect(throws: WorkerError.unauthorized) { try await stranger.health() }
        #expect(try await s.worker.health() == ["me@example.com"])
        #expect(WorkerClient(address: "http://worker.example", secret: "x", transport: s.wire) == nil)
    }
}
