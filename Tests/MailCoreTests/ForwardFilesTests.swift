import Foundation
import Testing
import GRDB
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
        // As an earlier build left it: parts missing and nothing saying they are all there.
        try store.write { db in
            try db.execute(sql: "DELETE FROM attachment; UPDATE message SET parts_complete = 0")
        }

        let draft = try store.saveDraft(Draft(accountID: "me", subject: "Fwd: s"))
        try store.setAwaiting(draft.id, "m1")
        try await engine.copyAttachments(of: "m1", to: draft.id)

        #expect(try #require(try store.draft(draft.id)).files.map(\.filename) == ["image.png", "message.eml"])
        #expect(try store.message("me", "m1")?.attachments.count == 2)
    }

    @Test func aFullParseIsNotAskedForAgain() async throws {
        let gmail = FakeGmail()
        let store = try MailStore()
        try store.addAccount(id: "me", email: "me@example.com")
        gmail.deliver(.init(id: "m1", thread: "t1", body: "zwykły tekst"))
        let engine = SyncEngine(accountID: "me", store: store,
                                client: GmailClient(transport: gmail, tokens: StaticToken(), sleep: { _ in }))
        try await engine.sync()
        var stored = try #require(try store.message("me", "m1"))
        #expect(stored.partsComplete)
        // Headers alone say nothing about the parts.
        stored.bodyText = nil
        stored.partsComplete = false
        try store.save("me", stored)
        #expect(try store.message("me", "m1")?.partsComplete == true)

        let draft = try store.saveDraft(Draft(accountID: "me", subject: "Fwd: s"))
        try store.setAwaiting(draft.id, "m1")
        gmail.requests = []
        try await engine.copyAttachments(of: "m1", to: draft.id)
        #expect(gmail.requests.isEmpty)
    }

    @Test(arguments: [
        ("text/calendar; charset=UTF-8; method=REQUEST", "BEGIN:VCALENDAR", "REQUEST"),
        ("text/calendar; method=\"cancel\"", "BEGIN:VCALENDAR", "CANCEL"),
        ("text/calendar", "BEGIN:VCALENDAR\r\nMETHOD:PUBLISH\r\nEND:VCALENDAR", "PUBLISH"),
        ("text/calendar", "BEGIN:VCALENDAR\r\nX-METHOD:REQUEST\r\nEND:VCALENDAR", ""),
    ])
    func theCalendarsMethodIsStored(type: String, calendar: String, method: String) async throws {
        let gmail = FakeGmail()
        let store = try MailStore()
        try store.addAccount(id: "me", email: "me@example.com")
        let data: [String: Any] = ["data": Data(calendar.utf8).base64EncodedString(), "size": calendar.utf8.count]
        // Beside an attached copy, which carries no method, as Google sends it.
        gmail.deliver(.init(id: "m1", thread: "t1", body: "x", parts: [
            ["partId": "1", "mimeType": "text/calendar", "body": data,
             "headers": [["name": "Content-Type", "value": type]]],
            ["partId": "2", "mimeType": "application/ics", "filename": "invite.ics", "body": data],
        ]))
        try await SyncEngine(accountID: "me", store: store,
                             client: GmailClient(transport: gmail, tokens: StaticToken(), sleep: { _ in })).sync()
        #expect(try store.message("me", "m1")?.calendarMethod == method)
    }

    @Test func upgradingAUsedV9DatabaseKeepsItAndTrustsNoStoredParts() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("v9-\(UUID().uuidString).db").path
        defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) } }
        do {
            let old = try DatabaseQueue(path: path)
            try Schema.migrator.migrate(old, upTo: "v9")
            try old.write { db in
                try db.execute(sql: """
                    INSERT INTO account (id, email) VALUES ('me', 'me@example.com');
                    INSERT INTO sync_state (account_id, history_id, bins_listed) VALUES ('me', '5', 1);
                    INSERT INTO message (account_id, id, thread_id, date, subject, snippet, message_id_header,
                      reference_ids, list_id, list_unsubscribe, body_text, generation) VALUES
                      ('me', 'm1', 't1', 1, 's', 's', '', '', '', '', 'tekst', 1);
                    INSERT INTO message_label VALUES ('me', 'm1', 'INBOX');
                    INSERT INTO pending_label (account_id, message_id, label_id, present) VALUES ('me', 'm1', 'STARRED', 1);
                    INSERT INTO attachment VALUES ('me', 'm1', '1', 'a.pdf', 'application/pdf', 1, NULL, '');
                    DELETE FROM thread_dirty;
                    """)
            }
            try old.close()
        }
        let store = try MailStore(path: path)
        let message = try #require(try store.message("me", "m1"))
        #expect(message.bodyText == "tekst" && message.attachments.map(\.filename) == ["a.pdf"])
        #expect(!message.partsComplete && message.calendarMethod.isEmpty)
        #expect(try store.pendingChanges("me").map(\.add) == [["STARRED"]])
        #expect(try store.syncState("me").historyID == "5" && store.binsListed("me"))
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
