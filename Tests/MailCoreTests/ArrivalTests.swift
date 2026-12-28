import Foundation
import Testing
@testable import MailCore

private final class Arrivals: @unchecked Sendable {
    var ids: [String] = []
}

struct ArrivalTests {
    @Test func onlyNewUnreadInboxMailIsAnnounced() async throws {
        let gmail = FakeGmail()
        gmail.deliver(.init(id: "old", thread: "t0", labels: ["INBOX", "UNREAD"]))
        let store = try MailStore()
        try store.addAccount(id: "me@example.com", email: "me@example.com")
        let seen = Arrivals()
        let engine = SyncEngine(accountID: "me@example.com", store: store,
                                client: GmailClient(transport: gmail, tokens: StaticToken(), sleep: { _ in }),
                                arrived: { seen.ids += $0.map(\.id) })
        try await engine.sync()
        #expect(seen.ids.isEmpty) // the first download is not news

        gmail.deliver(.init(id: "new", thread: "t1", labels: ["INBOX", "UNREAD"]))
        gmail.deliver(.init(id: "read", thread: "t2", labels: ["INBOX"]))
        gmail.deliver(.init(id: "mine", thread: "t3", labels: ["INBOX", "UNREAD", "SENT"]))
        gmail.relabel("old", ["INBOX", "UNREAD", "STARRED"])
        try await engine.sync()
        #expect(seen.ids == ["new"])
    }

    @Test func namesFromStrangersStayInTheirFolder() {
        #expect(SafeFile.name("../../.ssh/authorized_keys") == "authorized_keys")
        #expect(SafeFile.name("..") == "attachment")
        #expect(SafeFile.name(".zshrc") == "zshrc")
        #expect(SafeFile.name("faktura\u{202E}fdp.exe") == "fakturafdp.exe")
        #expect(SafeFile.name(String(repeating: "a", count: 300) + ".pdf").hasSuffix(".pdf"))
        #expect(SafeFile.name(String(repeating: "a", count: 300) + ".pdf").utf8.count <= 200)
        #expect(SafeFile.runs("x.COMMAND") && SafeFile.runs("strona.html") && !SafeFile.runs("umowa.pdf"))
    }
}
