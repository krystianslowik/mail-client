import Foundation
import MailCore
import Testing
@testable import MailUI

/// The list changes under the owner's hands: what they do still hits what they meant.
@MainActor
struct StaleTargetTests {
    private func inbox(_ h: Harness, _ key: ThreadKey) -> Bool {
        (try? h.model.store.summary(key))??.labelIDs.contains("INBOX") == true
    }

    @Test func aNewFolderTakesTheThreadItWasMadeFor() throws {
        let h = try Harness()
        let meant = h.model.threads[0].key, next = h.model.threads[1].key
        h.press("v")
        h.model.setOverlayQuery("Nowy")
        h.model.handle(.enter)
        guard case .createLabel(let name, let kind, let accounts, let keys, _)? = h.effects.last(where: { if case .createLabel = $0 { true } else { false } })
        else { Issue.record("no folder was asked for"); return }
        h.press("j")
        #expect(h.model.cursor == next)
        for id in accounts { try h.model.store.addLabel(id, MailLabel(id: "n", name: name, isSystem: false, kind: .folder)) }
        h.model.apply(name: name, as: kind, on: keys)
        #expect(!inbox(h, meant) && inbox(h, next))
    }

    @Test func anOpenListDoesNothingToTheNeighbour() throws {
        let h = try Harness()
        let meant = h.model.threads[0].key, next = h.model.threads[1].key
        h.press("v")
        _ = try MailActions(store: h.model.store).trash([meant])
        h.model.refresh()
        h.model.choose(0)
        #expect(inbox(h, next) && h.model.overlay == nil)
    }

    @Test func theThreadBeingReadStaysWhenItIsArchivedElsewhere() throws {
        let h = try Harness()
        let read = h.model.threads[1].key
        h.model.open(read)
        _ = try MailActions(store: h.model.store).archive([read])
        h.model.refresh()
        #expect(h.model.cursor == read)
        h.press("j")
        h.model.refresh()
        #expect(!h.model.threads.contains { $0.key == read })
    }

    @Test func undoOfMoveToInboxGivesTheSnoozeBack() throws {
        let h = try Harness()
        let key = h.model.threads[0].key
        _ = try h.model.store.snooze([key], until: h.now.addingTimeInterval(86_400))
        h.model.reload()
        h.model.go(to: .snoozed)
        h.model.open(key, byUser: false)
        h.model.bringBack()
        #expect(inbox(h, key))
        h.press("z")
        #expect(try h.model.store.snoozes()[key] != nil)
    }

    @Test func undoClosesAReplyToAnotherThread() throws {
        let h = try Harness()
        h.press("e")
        let other = h.model.cursor
        h.press("r")
        h.model.edit(.body, "Odpowiedź do drugiego")
        h.model.undo()
        #expect(h.model.composer == nil && h.model.cursor != other)
        #expect(try h.model.store.drafts().contains { $0.threadID == other?.threadID })
    }

    @Test func twoEqualActionsEachHaveTheirToast() {
        #expect(Toast(text: "Archived: 1", canUndo: true) != Toast(text: "Archived: 1", canUndo: true))
    }
}
