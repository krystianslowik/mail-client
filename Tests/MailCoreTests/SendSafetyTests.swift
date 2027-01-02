import Foundation
import Testing
@testable import MailCore

/// What goes out is what is on screen, whatever happened to the server's copy.
struct SendSafetyTests {
    private let gmail = FakeGmail(), store: MailStore

    init() throws {
        store = try MailStore()
        try store.addAccount(id: "me", email: "me@example.com")
    }

    private var engine: SyncEngine {
        SyncEngine(accountID: "me", store: store, client: GmailClient(transport: gmail, tokens: StaticToken(), sleep: { _ in }))
    }

    private func draft(_ body: String) throws -> Draft {
        try store.saveDraft(Draft(accountID: "me", to: [Address(email: "ola@klient.example")], subject: "Temat", body: body))
    }

    @Test func theTextHereGoesOutAfterAnEditElsewhere() async throws {
        let saved = try draft("Tekst z ekranu")
        try await engine.sync()
        let uploads = gmail.requests.filter { $0.hasPrefix("/drafts/") }.count
        try store.queueSend(saved.id, at: Date().addingTimeInterval(-1))
        try await engine.sync()
        // Sent after writing the text once more, not from what the server held.
        #expect(gmail.requests.filter { $0.hasPrefix("/drafts/") }.count > uploads)
        #expect(try store.drafts().isEmpty)
    }

    @Test func aDraftOpenInTheWindowOutlivesItsServerCopy() async throws {
        let saved = try draft("Piszę")
        try store.attach(saved.id, filename: "a.pdf", mimeType: "application/pdf", data: Data("x".utf8))
        try await engine.sync()
        let message = try #require(try store.draft(saved.id)?.gmailMessageID)
        store.held.setOpen(saved.id)
        try store.dropStaleDrafts("me", deletedMessages: [message])
        #expect(try store.draft(saved.id)?.files.count == 1)
        #expect(try store.draft(saved.id)?.gmailDraftID == nil)
        store.held.setOpen(nil)
    }

    @Test func aDraftWaitingForItsFilesIsNotUploaded() throws {
        let saved = try draft("Szkic z telefonu")
        try store.setAwaiting(saved.id, "m1")
        #expect(try store.dirtyDrafts("me").isEmpty)
        try store.setAwaiting(saved.id, nil)
        #expect(try store.dirtyDrafts("me").count == 1)
    }

    @Test func windowsLineEndsAreLineEnds() throws {
        try store.save("me", Message(id: "1", threadID: "1", date: Date(), subject: "x", labelIDs: ["INBOX"], bodyText: "raz\r\ndwa\r\n\r\ntrzy"))
        #expect(try store.message("me", "1")?.bodyText == "raz\ndwa\n\ntrzy")
        let sent = String(decoding: OutgoingMIME.build(Draft(accountID: "me", body: "raz\r\ndwa"), from: Address(email: "me@example.com"), files: [], boundary: "b"), as: UTF8.self)
        #expect(sent.contains(Data("<div dir=\"auto\">raz<br>\ndwa</div>".utf8).base64EncodedString()))
    }
}
