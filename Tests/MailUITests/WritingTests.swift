import Foundation
import Testing
import MailCore
@testable import MailUI

@MainActor
struct WritingTests {
    private let model: MailModel

    init() throws {
        model = MailModel(store: try DemoMail.store(now: Date()))
        model.reload()
        model.setKey(true)
    }

    private func openUp() throws {
        for var account in model.accounts {
            account.ai = true
            try model.store.updateAccount(account)
        }
        model.reload()
        model.open(model.threads[0].key, byUser: false)
    }

    @Test func nothingIsAskedForAClosedAccount() {
        model.open(model.threads[0].key, byUser: false)
        var effects = 0
        model.onEffect = { if case .summarize = $0 { effects += 1 } }
        model.summarize()
        #expect(!model.canSummarize && effects == 0)
    }

    @Test func aSummaryShowsUntilTheThreadMoves() throws {
        try openUp()
        model.handle(.character("s"))
        let key = try #require(model.cursor)
        #expect(model.summary != nil && model.summary?.text == nil)
        model.summarized(key, "krótko")
        #expect(model.summary?.text == "krótko")
    }

    @Test func theDraftGoesAboveWhatWasTyped() throws {
        try openUp()
        model.reply()
        model.edit(.body, "moje")
        #expect(model.handle(.character("j"), command: true, typing: true))
        #expect(model.overlay == .aiDraft)
        model.choose(0)
        let id = try #require(model.writingDraft)
        model.wrote(id, "Od modelu.")
        #expect(model.composer?.body == "Od modelu.\n\nmoje" && model.composer?.problem == nil)
        #expect(try model.store.draft(id)?.body == "Od modelu.\n\nmoje")
    }

    @Test func aDraftArrivingAfterTheWindowClosedIsKept() throws {
        try openUp()
        model.reply()
        model.edit(.body, "moje")
        model.showDraftWish()
        model.choose(0)
        let id = try #require(model.writingDraft)
        model.closeComposer()
        model.wrote(id, "Od modelu.")
        #expect(try model.store.draft(id)?.body.hasPrefix("Od modelu.") == true)
    }
}
