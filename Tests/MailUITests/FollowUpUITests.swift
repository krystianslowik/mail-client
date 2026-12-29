import Foundation
import Testing
@testable import MailCore
@testable import MailUI

@MainActor
struct FollowUpUITests {
    private let model: MailModel

    init() throws {
        model = MailModel(store: try DemoMail.store(now: Date()))
        model.reload()
    }

    private func press(_ character: Character) { model.handle(.character(character)) }

    /// Makes the thread under the cursor a waiting one whose time has passed.
    private func fire() throws -> ThreadKey {
        let thread = try #require(model.current)
        model.open(thread.key, byUser: false)
        press("w")
        #expect(model.overlay == .followUp)
        press("1")
        #expect(model.overlay == nil && model.currentFollowUp != nil)
        try model.store.checkFollowUps(thread.accountID, now: Date().addingTimeInterval(14 * 86_400))
        model.reload()
        #expect(model.followUpMark(thread.key) == model.text.noReplyYet)
        return thread.key
    }

    @Test func pickingAWaitListsItAndItCanBeStopped() throws {
        let key = try fire()
        model.go(to: .followUps)
        #expect(model.threads.map(\.key) == [key])
        model.open(key, byUser: false)
        model.stopWaiting()
        #expect(model.threads.isEmpty && model.followUps.isEmpty)
    }

    @Test func archivingAFiredThreadEndsTheWaitAndUndoBringsItBack() throws {
        let key = try fire()
        model.open(key, byUser: false)
        model.archive()
        #expect(model.followUps.isEmpty)
        press("z")
        #expect(model.followUps[key]?.firedAt != nil)
    }

    @Test func aFollowUpIsOnlyWrittenNeverSent() throws {
        let key = try fire()
        model.open(key, byUser: false)
        model.writeFollowUp()
        let composer = try #require(model.composer)
        #expect(composer.body.hasPrefix(model.text.followUpTemplate) && !composer.to.isEmpty)
        #expect(model.drafts.allSatisfy { $0.state != .queued })
    }

    @Test func theComposerOffersItOnTheKeyboard() throws {
        model.compose()
        model.edit(.to, "ala@example.com, jan@example.com")
        model.handle(.character("k"), command: true)
        #expect(model.overlay == .commands && model.overlayRows.count <= 4)
        model.choose(2)
        #expect(model.overlay == .followUp)
        // Past the presets and "other time": the one waited for.
        let people = MailModel.followUpDays.count + 1
        model.choose(people)
        #expect(model.overlayRows[people].title.contains("ala@example.com"))
        model.choose(1)
        #expect(model.composer?.draft.followUp == .workingDays(2))
        #expect(model.composer?.draft.followUpFrom == "ala@example.com")
        #expect(model.followUpButton == model.text.remindAfter(model.text.workingDays(2)))
    }
}
