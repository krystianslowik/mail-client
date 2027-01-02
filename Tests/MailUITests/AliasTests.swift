import Foundation
import MailCore
import Testing
@testable import MailUI

@MainActor
struct AliasTests {
    private let h: Harness

    init() throws {
        h = try Harness()
        try add("old", from: "ja@alias.example", to: ["ktos@klient.example"], labels: ["SENT"])
    }

    private func add(_ id: String, from: String, to: [String], labels: Set<String> = ["INBOX"]) throws {
        try h.model.store.save("praca", Message(id: id, threadID: id, date: h.now, subject: "Temat", labelIDs: labels,
                                                participants: [.from: [Address(email: from)], .to: to.map { Address(email: $0) }],
                                                messageIDHeader: "<\(id)@x>", bodyText: "Hej"))
        h.model.reload()
    }

    private func open(_ id: String) { h.model.open(ThreadKey("praca", id), byUser: false) }

    @Test func aReplyLeavesFromTheAddressTheMailCameTo() throws {
        try add("a", from: "ola@klient.example", to: ["ja@alias.example", "jan@klient.example"])
        open("a")
        h.press("a")
        let draft = try #require(h.model.composer?.draft)
        #expect(draft.sender == "ja@alias.example")
        #expect(draft.recipients.map(\.email) == ["ola@klient.example", "jan@klient.example"])
        #expect(h.model.senderChoices.map(\.address) == ["", "ja@alias.example"])
        h.model.edit(.body, "Tak")
        #expect(try h.model.store.draft(draft.id)?.sender == "ja@alias.example")
        h.model.setSender("praca")
        #expect(try h.model.store.draft(draft.id)?.sender == "")
    }

    @Test func mailToTheAccountIsAnsweredFromIt() throws {
        try add("b", from: "ola@klient.example", to: ["praca@example.com", "ja@alias.example"])
        open("b")
        h.press("r")
        #expect(h.model.composer?.draft.sender == "")
    }

    @Test func anAddressNeverSentFromIsNotUsed() throws {
        try add("c", from: "ola@klient.example", to: ["grupa@klient.example"])
        open("c")
        h.press("r")
        #expect(h.model.composer?.draft.sender == "" && h.model.composer?.draft.inReplyTo == "<c@x>")
    }

    @Test func theListSaysMeForMailFromTheOtherAddress() throws {
        h.model.go(to: .sent)
        #expect(h.model.sender(try #require(h.model.threads.first { $0.threadID == "old" })) == h.model.text.me)
    }
}
