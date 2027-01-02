import Foundation
import Testing
@testable import MailCore

struct RegressionTests {
    func make() throws -> MailStore {
        let s = try MailStore(); try s.addAccount(id: "me", email: "me@example.com"); return s
    }
    func msg(_ id: String, _ t: String, from: String, name: String = "", labels: Set<String>, at: Double,
             subject: String = "s", body: String? = "x", files: [MailCore.Attachment] = []) -> Message {
        Message(id: id, threadID: t, date: Date(timeIntervalSince1970: at), subject: subject, labelIDs: labels,
                participants: [.from: [Address(name: name, email: from)], .to: [Address(email: "z@example.com")]],
                messageIDHeader: "<\(id)@x>", bodyText: body, attachments: files)
    }
    @Test func negatedFrom() throws {
        let s = try make()
        try s.save("me", msg("a", "a", from: "janina@example.com", name: "Janina", labels: ["INBOX"], at: 1, subject: "umowa"))
        #expect(try s.search("umowa -from:jan").map(\.threadID) == ["a"])
        #expect(try s.search("umowa -jan").map(\.threadID) == ["a"])
    }
    @Test func fromMeAlias() throws {
        let s = try make()
        try s.save("me", msg("a", "a", from: "alias@firma.example", labels: ["SENT"], at: 1))
        #expect(try s.search("from:me").map(\.threadID) == ["a"])
    }
    @Test func filenameAfterRelist() throws {
        let s = try make()
        let f = MailCore.Attachment(partID: "1", filename: "faktura77.pdf", mimeType: "application/pdf", size: 1, attachmentID: "q", contentID: "")
        try s.save("me", msg("a", "a", from: "b@x.example", labels: ["INBOX"], at: 1, files: [f]))
        #expect(try s.search("faktura77").count == 1)
        let sync = try s.beginFullSync("me", startHistoryID: "1")
        try s.savePage("me", messages: [msg("a", "a", from: "b@x.example", labels: ["INBOX"], at: 1, body: nil)],
                       generation: sync.generation, nextPhase: .all, nextPageToken: nil)
        try s.finishFullSync("me", sync: sync)
        #expect(try s.search("filename:faktura77").count == 1)
        #expect(try s.search("faktura77").count == 1)
    }
    @Test func wakeTouchesSentAndFiled() throws {
        let s = try make()
        try s.save("me", msg("a", "t", from: "b@x.example", labels: ["INBOX"], at: 1))
        try s.save("me", msg("b", "t", from: "me@example.com", labels: ["SENT"], at: 2))
        _ = try s.snooze([ThreadKey("me", "t")], until: Date(timeIntervalSince1970: 100))
        try s.wakeSnoozed("me", now: Date(timeIntervalSince1970: 200))
        #expect(try s.pendingChanges("me").filter { $0.messageID == "b" && $0.add.contains("INBOX") }.isEmpty)
    }
    @Test func ruleTouchesTrash() async throws {
        let s = try make()
        try s.addLabel("me", MailLabel(id: "F", name: "Faktury", isSystem: false, kind: .folder))
        try s.save(Rule(name: "r", conditions: [Condition(.fromAddress, "b@x.example")], actions: [RuleAction(.moveToFolder, "Faktury")]))
        try s.save("me", msg("a", "t", from: "b@x.example", labels: ["INBOX"], at: 1))
        _ = try MailActions(store: s).trash([ThreadKey("me", "t")])
        for c in try s.pendingChanges("me") { try s.acknowledge("me", c, serverLabels: ["TRASH"]) }
        try s.applyChanges("me", upserts: [msg("n", "t", from: "b@x.example", labels: ["INBOX"], at: 5)], labels: [:],
                           deleted: [], historyID: "2", arrived: ["n"])
        _ = try await RuleRunner(store: s) { _, _, _ in throw CancellationError() }.run("me")
        #expect(try s.pendingChanges("me").filter { $0.messageID == "a" }.isEmpty)
    }
    @Test func archivedAfterReplyReturns() async throws {
        let gmail = FakeGmail(); let s = try make()
        let clock = Date(timeIntervalSince1970: 1_701_000_000)
        gmail.deliver(.init(id: "m1", thread: "t1", labels: ["INBOX"]))
        let e = SyncEngine(accountID: "me", store: s, client: GmailClient(transport: gmail, tokens: StaticToken(), sleep: { _ in }), now: { clock })
        try await e.sync()
        let k = ThreadKey("me", "t1")
        _ = try s.snooze([k], until: clock.addingTimeInterval(86_400))
        try await e.sync()
        gmail.deliver(.init(id: "m2", thread: "t1", labels: ["INBOX", "UNREAD"]))
        try await e.sync()
        #expect(try s.threads(.inbox).count == 1)
        _ = try MailActions(store: s).archive([k])
        try await e.sync()
        #expect(try s.snoozes().isEmpty)
        try s.wakeSnoozed("me", now: clock.addingTimeInterval(90_000))
        #expect(try s.threads(.inbox).isEmpty)
    }
}
