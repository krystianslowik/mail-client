import Foundation
import MailCore
import Testing
@testable import MailUI

@MainActor
struct LabelEditUITests {
    /// Does here what the app does on the server and in the store.
    private func run(_ h: Harness) throws {
        for effect in h.effects {
            if case .renameLabel(let refs, let old, let new) = effect {
                for ref in refs { try h.model.store.renameLabel(ref, to: new + ref.name.dropFirst(old.count)) }
                h.model.labelRenamed(from: old, to: new)
            }
            if case .deleteLabel(let refs, let name) = effect {
                for ref in refs { while try h.model.store.dropLabel(ref) {} }
                h.model.labelDeleted(name)
            }
        }
        h.effects = []
    }

    @Test func aLabelIsRenamedEverywhereAndStaysOpen() throws {
        let h = try Harness()
        h.model.go(to: .named("Umowy"))
        let rows = h.rows
        h.model.askRename("Umowy")
        #expect(h.model.overlayQuery == "Umowy" && h.model.overlayRows.isEmpty)
        h.model.setOverlayQuery("Kontrakty")
        h.model.choose(0)
        try run(h)
        #expect(h.model.mailbox == .named("Kontrakty") && h.rows == rows)
        #expect(!h.model.namedLabels.contains { $0.name == "Umowy" })
        #expect(h.model.namedLabels.first { $0.name == "Kontrakty" }?.accountIDs.count == 3)
    }

    @Test func theOldNameIsThereWhenTheFieldOpens() throws {
        let h = try Harness()
        var first: String?
        h.model.onChange = { if first == nil { first = h.model.overlayQuery } }
        h.model.askRename("Umowy")
        #expect(first == "Umowy")
    }

    @Test func aTakenNameIsRefused() throws {
        let h = try Harness()
        h.model.askRename("Umowy")
        h.model.setOverlayQuery("faktury")
        h.model.choose(0)
        #expect(h.effects.isEmpty)
        h.model.setOverlayQuery("Umowy/Stare")
        #expect(h.model.overlayRows.isEmpty)
    }

    @Test func deletingAsksAndEnterKeeps() throws {
        let h = try Harness()
        h.model.go(to: .named("Umowy"))
        h.model.askDelete("Umowy")
        #expect(h.model.overlayTitle.contains("Umowy") && h.model.overlayRows.count == 2)
        #expect(h.model.laterNote?.contains("Bez cofania") == true)
        h.model.handle(.enter)
        #expect(h.effects.allSatisfy { if case .deleteLabel = $0 { false } else { true } })
        h.model.askDelete("Umowy")
        h.press("2")
        try run(h)
        #expect(h.model.mailbox == .inbox && !h.model.namedLabels.contains { $0.name == "Umowy" })
        #expect(try h.model.store.summary(ThreadKey("praca", "t9")) != nil)
    }
}
