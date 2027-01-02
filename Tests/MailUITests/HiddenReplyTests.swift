import Foundation
import MailCore
import Testing
@testable import MailUI

@MainActor
struct HiddenReplyTests {
    private func signed(_ h: Harness) throws {
        for var account in h.model.accounts {
            account.signature = "Ala"
            try h.model.store.updateAccount(account)
        }
        h.model.reload()
    }

    private func proposed(_ h: Harness, alias: Bool = false) throws {
        let key = ThreadKey("projekt", "le-client")
        if alias {
            try h.model.store.save("projekt", Message(id: "al", threadID: "al", date: h.now.addingTimeInterval(-9e6), subject: "x", labelIDs: ["SENT"],
                participants: [.from: [Address(email: "ja@alias.example")], .to: [Address(email: "x@y.example")]]))
        }
        DemoMail.looseEnds(h.model)
        try h.model.store.keepProposal(key, since: try #require(h.model.looseEnd(key)?.since), "Tak, podniesiemy limit.")
        h.model.reload()
        h.model.go(to: .looseEnds)
        h.model.open(key, byUser: false)
        h.press("r")
    }

    @Test func savingARuleSendsNoReplyUnderIt() throws {
        let h = try Harness()
        h.press("r")
        h.model.edit(.body, "Jeszcze nie gotowe")
        h.model.newRule(filing: "Umowy", as: .folder)
        #expect(h.model.composer == nil && h.model.editor != nil)
        h.model.handle(.enter, command: true, typing: true)
        #expect(h.model.sends == 0)
        #expect(try h.model.store.drafts().first?.body.hasPrefix("Jeszcze") == true)
    }

    @Test func aBracketCanBeTypedOnAPage() throws {
        let h = try Harness()
        h.model.showRules()
        #expect(!h.model.handle(.character("["), typing: true))
        #expect(h.model.handle(.character("["), typing: false))
    }

    @Test func takingASendBackReturnsToItsThread() throws {
        let h = try Harness()
        let answered = h.model.cursor
        h.press("r")
        h.model.edit(.body, "Zgoda")
        h.model.send()
        h.press("jj")
        #expect(h.model.cursor != answered)
        h.press("z")
        #expect(h.model.cursor == answered && h.model.composer?.inline == true && h.model.composer?.body.hasPrefix("Zgoda") == true)
    }

    @Test func anotherSenderKeepsWhatWasWrittenAhead() throws {
        let h = try Harness()
        try signed(h)
        try proposed(h, alias: true)
        h.model.setSender("projekt", address: "ja@alias.example")
        #expect(h.model.composer?.body == "Tak, podniesiemy limit.\n\nAla")
    }

    @Test func removingTheTextLeavesTheSignatureAndNoDraft() throws {
        let h = try Harness()
        try signed(h)
        try proposed(h)
        h.model.startEmpty()
        #expect(h.model.composer?.body == "\n\nAla")
        h.model.closeComposer()
        #expect(try h.model.store.drafts().isEmpty)
    }
}
