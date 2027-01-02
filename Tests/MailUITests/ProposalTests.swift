import Foundation
import MailCore
import Testing
@testable import MailUI

@MainActor
struct ProposalTests {
    private let key = ThreadKey("projekt", "le-client")

    private func harness() throws -> Harness {
        let h = try Harness()
        DemoMail.looseEnds(h.model)
        try h.model.store.keepProposal(key, since: try #require(h.model.looseEnd(key)?.since), "Tak, podniesiemy limit.")
        h.model.reload()
        h.model.go(to: .looseEnds)
        h.model.open(key, byUser: false)
        return h
    }

    @Test func theReplyOpensWithItAndClosingLeavesNoDraft() throws {
        let h = try harness()
        #expect(h.model.rowMark(key)?.hasPrefix("Odpowiedź gotowa") == true)
        h.press("r")
        #expect(h.model.composer?.body.hasPrefix("Tak, podniesiemy limit.") == true && h.model.composer?.problem == h.model.text.proposedNote)
        h.model.closeComposer()
        #expect(try h.model.store.drafts().isEmpty)
        #expect(h.model.hasProposal(key))
    }

    @Test func aReplyStaysInTheAccountOfItsThread() throws {
        let h = try harness()
        h.press("r")
        // This mail has no Message-ID to refer to.
        #expect(h.model.composer?.draft.inReplyTo == "" && h.model.senderChoices.isEmpty)
        h.model.setSender("praca")
        #expect(h.model.composer?.draft.accountID == "projekt")
    }

    @Test func itIsKnownAsWrittenByTheModelAlsoLater() throws {
        let h = try harness()
        h.model.openProposal()
        let composer = try #require(h.model.composer)
        _ = try h.model.store.saveDraft(composer.content)
        h.model.closeComposer()
        // Another was opened since, or the app was started again.
        h.model.proposed = nil
        h.model.editDraft(composer.draft.id)
        let before = h.model.sends
        h.model.send()
        #expect(h.model.sends == before && h.model.composer != nil)
    }

    @Test func unchangedItIsNotSentWithoutAQuestion() throws {
        let h = try harness()
        h.model.openProposal()
        h.model.send()
        #expect(h.model.overlay == .sendCheck && h.model.overlayTitle == h.model.text.unchangedProposal)
        h.model.closeOverlay()
        #expect(h.model.composer != nil)
    }

    @Test func changedItIsTheOwnersOwn() throws {
        let h = try harness()
        h.press("r")
        h.model.edit(.body, "Podniesiemy limit jutro.")
        h.model.send()
        #expect(h.model.composer == nil)
    }

    @Test func itCanBeThrownAway() throws {
        let h = try harness()
        h.press("r")
        h.model.startEmpty()
        #expect(h.model.composer?.body.contains("podniesiemy") == false && h.model.composer?.problem == nil)
        #expect(!h.model.hasProposal(key))
        h.model.closeComposer()
        #expect(try h.model.store.drafts().isEmpty)
    }
}
