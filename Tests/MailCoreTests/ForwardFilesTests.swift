import Foundation
import Testing
@testable import MailCore

struct ForwardFilesTests {
    @Test func forwardTakesFilesAndUnnamedPictures() async throws {
        let gmail = FakeGmail()
        let store = try MailStore()
        try store.addAccount(id: "me@example.com", email: "me@example.com")
        func data(_ text: String) -> [String: Any] { ["data": Data(text.utf8).base64EncodedString(), "size": text.utf8.count] }
        gmail.deliver(.init(id: "m1", thread: "t1", body: "<img src=\"cid:logo\">", parts: [
            ["partId": "1", "mimeType": "image/png", "filename": "", "body": data("picture"),
             "headers": [["name": "Content-ID", "value": "<logo>"]]],
            // Small enough to come inside the message, with no id of its own.
            ["partId": "2", "mimeType": "text/csv", "filename": "a.csv", "body": data("a,b")],
        ]))
        let client = GmailClient(transport: gmail, tokens: StaticToken(), sleep: { _ in })
        let engine = SyncEngine(accountID: "me@example.com", store: store, client: client)
        try await engine.sync()

        let draft = try store.saveDraft(Draft(accountID: "me@example.com", subject: "Fwd: s"))
        try store.setAwaiting(draft.id, "m1")
        try await engine.copyAttachments(of: "m1", to: draft.id)

        let files = try #require(try store.draft(draft.id)).files
        #expect(files.map(\.filename) == ["image.png", "a.csv"])
        #expect(try store.fileData(files[0].id) == Data("picture".utf8))
    }

    @Test func forwardFindsPartsAnEarlierBuildDidNotStoreAndAnAttachedMail() async throws {
        let gmail = FakeGmail()
        let store = try MailStore()
        try store.addAccount(id: "me", email: "me@example.com")
        func data(_ text: String) -> [String: Any] { ["data": Data(text.utf8).base64EncodedString(), "size": text.utf8.count] }
        gmail.deliver(.init(id: "m1", thread: "t1", body: "<img src=\"cid:logo\">", parts: [
            ["partId": "1", "mimeType": "image/png", "filename": "", "body": data("picture"),
             "headers": [["name": "Content-ID", "value": "<logo>"]]],
            ["partId": "2", "mimeType": "message/rfc822", "filename": "", "body": data("Subject: x")],
        ]))
        let engine = SyncEngine(accountID: "me", store: store,
                                client: GmailClient(transport: gmail, tokens: StaticToken(), sleep: { _ in }))
        try await engine.sync()
        try store.write { db in try db.execute(sql: "DELETE FROM attachment") }

        let draft = try store.saveDraft(Draft(accountID: "me", subject: "Fwd: s"))
        try store.setAwaiting(draft.id, "m1")
        try await engine.copyAttachments(of: "m1", to: draft.id)

        #expect(try #require(try store.draft(draft.id)).files.map(\.filename) == ["image.png", "message.eml"])
        #expect(try store.message("me", "m1")?.attachments.count == 2)
    }

    @Test func anAttachedMailStaysWholeAndALoneInvitationIsKept() async throws {
        func data(_ text: String) -> [String: Any] { ["data": Data(text.utf8).base64EncodedString(), "size": text.utf8.count] }
        let inner: [String: Any] = ["partId": "1.0", "mimeType": "text/plain", "body": data("inner")]
        let file: [String: Any] = ["partId": "1.1", "mimeType": "text/csv", "filename": "in.csv", "body": data("a")]
        func files(_ parts: [[String: Any]]) async throws -> ([String], String) {
            let gmail = FakeGmail()
            let store = try MailStore()
            try store.addAccount(id: "me", email: "me@example.com")
            gmail.deliver(.init(id: "m1", thread: "t1", body: "outer", parts: parts))
            try await SyncEngine(accountID: "me", store: store,
                                 client: GmailClient(transport: gmail, tokens: StaticToken(), sleep: { _ in })).sync()
            let message = try #require(try store.message("me", "m1"))
            return (message.attachments.map(\.filename), message.bodyText ?? "")
        }
        let whole = try await files([["partId": "1", "mimeType": "message/rfc822", "body": data("raw"),
                                      "parts": [inner, file]]])
        #expect(whole.0 == ["message.eml"] && !whole.1.contains("inner"))
        let empty = try await files([["partId": "1", "mimeType": "message/rfc822", "parts": [inner, file]]])
        #expect(empty.0 == ["in.csv"] && empty.1.contains("inner"))
        let invitation: [String: Any] = ["partId": "1", "mimeType": "text/calendar", "body": data("BEGIN:VCALENDAR")]
        #expect(try await files([invitation]).0 == ["invite.ics"])
    }
}
