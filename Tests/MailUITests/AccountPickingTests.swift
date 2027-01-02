import Foundation
import MailCore
import Testing
@testable import MailUI

@MainActor
struct AccountPickingTests {
    private func many() throws -> Harness {
        let h = try Harness()
        DemoMail.manyAccounts(h.model)
        return h
    }

    @Test func aSenderIsFoundByAFewLetters() throws {
        let h = try many()
        h.model.compose()
        #expect(h.model.senderChoices.count == 30)
        h.model.pickSender()
        #expect(h.model.overlayRows.count == 30 && h.model.overlayRows[0].checked)
        h.model.setOverlayQuery("klient-27")
        #expect(h.model.overlayRows.count == 1)
        h.model.handle(.enter, typing: true)
        #expect(h.model.composer?.draft.accountID == "klient-27" && h.model.overlay == nil)
        #expect(h.model.senderTitle.contains("klient-27@example.com"))
    }

    @Test func thoseWrittenFromLatelyComeFirst() throws {
        let h = try many()
        try h.model.store.save("klient-19", Message(id: "s", threadID: "s", date: h.now, subject: "x", labelIDs: ["SENT"],
            participants: [.from: [Address(email: "klient-19@example.com")], .to: [Address(email: "ola@klient.example")]]))
        h.model.reload()
        h.model.compose()
        h.model.pickSender()
        #expect(h.model.overlayRows[1].title.contains("klient-19"))
    }

    @Test func anAccountIsSwitchedToByName() throws {
        let h = try many()
        h.model.pickAccount()
        h.model.setOverlayQuery("klient-8")
        h.model.choose(0)
        #expect(h.model.scope == "klient-8")
    }

    @Test func aReplyOffersNoOtherAccount() throws {
        let h = try many()
        h.press("r")
        h.model.pickSender()
        #expect(h.model.overlay == nil)
    }
}
