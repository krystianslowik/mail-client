import Foundation
import Testing
@testable import MailCore

private final class Clock: @unchecked Sendable {
    var date = Date(timeIntervalSince1970: 1_800_000_000)
}

private struct Setup {
    let gmail = FakeGmail()
    let store: MailStore
    let engine: SyncEngine
    let clock = Clock()

    init() async throws {
        store = try MailStore()
        try store.addAccount(id: "me@example.com", email: "me@example.com")
        gmail.deliver(.init(id: "m1", thread: "t1"))
        let client = GmailClient(transport: gmail, tokens: StaticToken(), sleep: { _ in })
        let clock = clock
        engine = SyncEngine(accountID: "me@example.com", store: store, client: client, now: { clock.date })
        try await engine.sync()
    }

    func draft(_ body: String = "Cześć") throws -> Draft {
        try store.saveDraft(Draft(accountID: "me@example.com", to: [Address(name: "Ala", email: "ala@example.com")],
                                  subject: "Umowa", body: body))
    }

    func queue(_ draft: Draft) throws { try store.queueSend(draft.id, at: clock.date) }
}

struct OutboxTests {
    @Test func savingFromAnOlderCopyDoesNotMakeASecondDraft() async throws {
        let s = try await Setup()
        var held = try s.draft()
        try await s.engine.sync()
        // The window still holds the value from before the upload.
        held.body = "jeszcze jedno zdanie"
        try s.store.saveDraft(held)
        try await s.engine.sync()
        #expect(s.gmail.drafts.count == 1)
    }

    @Test func draftGoesUpAndKeepsOneCopy() async throws {
        let s = try await Setup()
        var draft = try s.draft()
        try await s.engine.sync()
        draft = try #require(try s.store.draft(draft.id))
        #expect(s.gmail.drafts.count == 1 && draft.syncedVersion == draft.version)
        let first = draft.gmailMessageID

        draft.body = "Cześć, poprawka"
        try s.store.saveDraft(draft)
        try await s.engine.sync()
        draft = try #require(try s.store.draft(draft.id))
        #expect(s.gmail.drafts.count == 1 && draft.gmailMessageID != first)
        #expect(s.gmail.sent.isEmpty)
    }

    @Test func waitsForTheUndoWindowThenSendsOnce() async throws {
        let s = try await Setup()
        let draft = try s.draft()
        try s.store.queueSend(draft.id, at: s.clock.date.addingTimeInterval(10))
        try await s.engine.sync()
        #expect(s.gmail.sent.isEmpty)

        s.clock.date += 11
        try await s.engine.sync()
        try await s.engine.sync()
        #expect(s.gmail.sent.count == 1)
        #expect(try s.store.draft(draft.id) == nil)
    }

    @Test func sendsUnderTheNameOfEarlierSentMail() async throws {
        let s = try await Setup()
        func mail(_ id: String, _ name: String, _ labels: Set<String>, _ age: Double) throws {
            try s.store.save("me@example.com", Message(
                id: id, threadID: id, date: s.clock.date.addingTimeInterval(-age), subject: "x", snippet: "",
                labelIDs: labels, participants: [.from: [Address(name: name, email: "me@example.com")]]))
        }
        try mail("old", "Jan Testowy", ["SENT"], 100)
        // Newer, but not sent by the owner: a forged From must not rename them.
        try mail("forged", "Ktoś Inny", ["INBOX"], 1)
        let draft = try s.draft()
        try s.queue(draft)
        try await s.engine.sync()
        let sent = try #require(s.gmail.sent.first)
        #expect(sent.contains("From: \"Jan Testowy\" <me@example.com>"))
    }

    @Test func cancelledSendStaysADraft() async throws {
        let s = try await Setup()
        let draft = try s.draft()
        try s.store.queueSend(draft.id, at: s.clock.date.addingTimeInterval(10))
        #expect(try s.store.cancelSend(draft.id))
        s.clock.date += 60
        try await s.engine.sync()
        #expect(s.gmail.sent.isEmpty)
        #expect(try s.store.draft(draft.id)?.state == .editing)
    }

    @Test func lostAnswerAfterSendingDoesNotSendAgain() async throws {
        let s = try await Setup()
        let draft = try s.draft()
        try s.queue(draft)
        s.gmail.loseAnswer = { $0.hasPrefix("POST /drafts/send") }
        try? await s.engine.sync()
        s.gmail.loseAnswer = nil
        #expect(s.gmail.sent.count == 1)
        #expect(try s.store.draft(draft.id)?.state == .sending)
        #expect(try !s.store.cancelSend(draft.id))

        // Too soon to know.
        try await s.engine.sync()
        #expect(try s.store.draft(draft.id)?.state == .sending)
        s.clock.date += 200
        try await s.engine.sync()
        #expect(s.gmail.sent.count == 1)
        #expect(try s.store.draft(draft.id) == nil)
    }

    @Test func failedRequestIsSentLaterExactlyOnce() async throws {
        let s = try await Setup()
        let draft = try s.draft()
        try s.queue(draft)
        var failures = 1
        s.gmail.intercept = { request in
            guard request.hasPrefix("/drafts/send"), failures > 0 else { return nil }
            failures -= 1
            return 503
        }
        await #expect(throws: GmailError.self) { try await s.engine.sync() }
        #expect(s.gmail.sent.isEmpty)
        s.clock.date += 200
        try await s.engine.sync()
        #expect(s.gmail.sent.count == 1)
    }

    @Test func unprovenSendIsNeverRepeated() async throws {
        let s = try await Setup()
        var draft = try s.draft()
        try await s.engine.sync()
        try s.queue(draft)
        draft = try #require(try s.store.draft(draft.id))
        // Deleted on another device before the send.
        s.gmail.delete(s.gmail.drafts.removeValue(forKey: draft.gmailDraftID!)!)
        try await s.engine.sync()
        #expect(s.gmail.sent.isEmpty)
        #expect(try s.store.draft(draft.id)?.state == .failed)
    }

    @Test func discardRemovesTheCopy() async throws {
        let s = try await Setup()
        let draft = try s.draft()
        try await s.engine.sync()
        try s.store.discardDraft(draft.id)
        try await s.engine.sync()
        #expect(s.gmail.drafts.isEmpty)
        #expect(try s.store.threads(.drafts).isEmpty)
    }

    @Test func staleWriterIsRefused() async throws {
        let s = try await Setup()
        let draft = try s.draft()
        var newer = draft
        newer.body = "człowiek"
        try s.store.saveDraft(newer, expected: draft.version)
        var agent = draft
        agent.body = "agent"
        #expect(throws: DraftError.stale(current: draft.version + 1)) {
            try s.store.saveDraft(agent, expected: draft.version)
        }
    }

    @Test func headersCannotBeInjected() {
        let draft = Draft(accountID: "me@example.com",
                          to: [Address(name: "x\r\nBcc: zly@example.com", email: "a@example.com>\r\nX: 1")],
                          subject: "temat\r\nBcc: zly@example.com", body: "treść <b>")
        let text = String(decoding: OutgoingMIME.build(draft, from: Address(email: "me@example.com"), files: [
            .init(filename: "a\"\r\nX: 2.pdf", mimeType: "text/plain\r\nX: 3", data: Data("x".utf8)),
        ]), as: UTF8.self)
        #expect(!text.contains("\r\nBcc:") && !text.contains("\r\nX:"))
        #expect(OutgoingMIME.html("a <b>\nc") == "<div dir=\"auto\">a &lt;b&gt;<br>\nc</div>")
    }

    @Test func longSubjectsStayShortPerLine() {
        let draft = Draft(accountID: "me@example.com", subject: String(repeating: "zażółć ", count: 40))
        let text = String(decoding: OutgoingMIME.build(draft, from: Address(email: "me@example.com"), files: []),
                          as: UTF8.self)
        let subject = text.components(separatedBy: "\r\nMessage-ID:")[0].components(separatedBy: "Subject: ")[1]
        #expect(("Subject: " + subject).components(separatedBy: "\r\n").allSatisfy { $0.count <= 78 })
    }
}
