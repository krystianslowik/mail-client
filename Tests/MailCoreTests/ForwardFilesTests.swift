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
        #expect(files.map(\.filename) == ["a.csv", "image1.png"])
        #expect(try store.fileData(files[1].id) == Data("picture".utf8))
    }
}
