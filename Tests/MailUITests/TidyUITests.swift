import Foundation
import MailCore
import Testing
@testable import MailUI

@MainActor
struct TidyUITests {
    /// Does what the app does in the background.
    private func run(_ h: Harness) throws {
        for effect in h.effects {
            if case .tidy(let keys) = effect { h.model.tidied(try h.model.store.tidy(keys, batch: "b"), threads: keys.count) }
            if case .untidy(let changes) = effect {
                try h.model.store.untidy(changes)
                h.model.untidied()
            }
        }
        h.effects = []
    }

    @Test func oldMailGoesAndComesBack() throws {
        let h = try Harness()
        h.model.showSettings(.tidy)
        let before = h.model.tidyPage.inbox
        h.model.setTidyAge(7)
        let old = try #require(h.model.tidyPage.older[7])
        #expect(before > 0)
        h.model.tidyOld()
        if old > 0 {
            #expect(h.model.tidying?.total == old)
            try run(h)
            #expect(h.model.tidyPage.inbox == before - old && h.model.tidying == nil)
            h.model.undo()
            try run(h)
        }
        #expect(h.model.tidyPage.inbox == before)
    }

    @Test func alwaysMakesARuleAndClearsTheSender() throws {
        let h = try Harness()
        for i in 1...3 {
            try h.model.store.save("praca", Message(id: "n\(i)", threadID: "n\(i)", date: h.now, labelIDs: ["INBOX"],
                participants: [.from: [Address(name: "Sklep", email: "noreply@sklep.example")]], bodyText: "x"))
        }
        h.model.reload()
        h.model.showSettings(.tidy)
        let sender = try #require(h.model.tidyPage.senders.first { $0.address.name == "Sklep" })
        #expect(sender.threads == 3 && !h.model.hasArchiveRule(sender))
        h.model.alwaysArchive(sender)
        try run(h)
        #expect(h.model.hasArchiveRule(sender))
        #expect(!h.model.tidyPage.senders.contains { $0.address.name == "Sklep" })
    }
}
