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

    /// A fired wait on a thread that is in Sent only.
    private func sentOnly() throws -> ThreadKey {
        let key = ThreadKey("praca", "sent")
        try model.store.save("praca", Message(
            id: "sent", threadID: "sent", date: Date().addingTimeInterval(-86_400), subject: "Pytanie",
            labelIDs: ["SENT"], participants: [.from: [Address(email: "praca@example.com")],
                                               .to: [Address(email: "ala@client.example"),
                                                     Address(email: "jan@client.example")]],
            bodyText: "?"))
        try model.store.setFollowUp(key, .workingDays(1), only: "jan@client.example", now: Date())
        try model.store.checkFollowUps("praca", now: Date().addingTimeInterval(14 * 86_400))
        model.reload()
        model.open(key, byUser: false)
        #expect(model.currentFollowUp?.firedAt != nil)
        return key
    }

    @Test func aSentOnlyThreadIsArchivedOrSnoozedAndUndone() throws {
        let key = try sentOnly()
        model.archive()
        #expect(model.followUps.isEmpty && !model.threads.contains { $0.key == key })
        press("z")
        #expect(model.followUps[key]?.firedAt != nil)
        model.open(key, byUser: false)
        model.snooze(until: Date().addingTimeInterval(3600))
        // No snooze: the wait itself moves.
        #expect(model.snoozes.isEmpty && model.followUps[key]?.firedAt == nil)
        press("z")
        #expect(model.followUps[key]?.firedAt != nil && model.snoozes.isEmpty)
    }

    @Test func waitingLongerKeepsThePersonAndTheRowCycles() throws {
        let key = try sentOnly()
        press("w")
        let row = MailModel.followUpDays.count + 1
        #expect(model.overlayRows[row].title.contains("jan@client.example"))
        model.choose(row)
        #expect(model.overlayRows[row].title == model.text.waitingForAny)
        model.handle(.enter)
        #expect(model.overlayRows[row].title.contains("ala@client.example"))
        model.choose(1)
        #expect(model.followUps[key]?.awaited == ["ala@client.example"])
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
        #expect(model.overlay == .commands)
        model.choose(try #require(model.overlayRows.firstIndex { $0.title == model.text.remindMe }))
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
