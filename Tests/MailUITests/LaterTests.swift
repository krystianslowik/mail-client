import Foundation
import Testing
@testable import MailCore
@testable import MailUI

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
    return calendar
}()

private func date(_ day: Int, _ month: Int, _ hour: Int, _ minute: Int = 0, year: Int = 2026) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

struct LaterTimeTests {
    @Test func theOfferedTimes() {
        // Monday 28 December 2026.
        let morning = Later.times(date(28, 12, 9), calendar: calendar).map(\.1)
        #expect(morning == [date(28, 12, 18), date(29, 12, 8), date(2, 1, 9, year: 2027), date(4, 1, 8, year: 2027)])
        // On a Saturday night the next weekend is a week away and today is over.
        let night = Later.times(date(2, 1, 22, year: 2027), calendar: calendar)
        #expect(night.map(\.0) == [.tomorrow, .weekend, .nextWeek])
        #expect(night[1].1 == date(9, 1, 9, year: 2027))
    }

    @Test func typedTimes() {
        let now = date(28, 12, 9)
        func parse(_ text: String) -> Date? { Later.parse(text, now: now, calendar: calendar) }
        #expect(parse("14:30") == date(28, 12, 14, 30))
        #expect(parse("8:00") == date(29, 12, 8))
        #expect(parse("12.01") == date(12, 1, 8, year: 2027))
        #expect(parse("31.12 9:15") == date(31, 12, 9, 15))
        for bad in ["", "31.02", "25:00", "9", "jutro", "12.01 rano", "12:5"] { #expect(parse(bad) == nil) }
    }
}

@MainActor
struct LaterTests {
    private let model: MailModel

    init() throws {
        model = MailModel(store: try DemoMail.store(now: Date()))
        model.reload()
    }

    private func press(_ character: Character) { model.handle(.character(character)) }

    @Test func aSnoozedThreadLeavesAndComesBackUnread() throws {
        let thread = model.threads[0]
        model.open(thread.key, byUser: false)
        press("h")
        #expect(model.overlay == .snooze)
        press("2")
        #expect(model.overlay == nil && !model.threads.contains { $0.key == thread.key })
        model.go(to: .snoozed)
        #expect(model.threads.map(\.key) == [thread.key])
        #expect(try !model.store.wakeSnoozed(thread.accountID, now: Date()))
        #expect(try model.store.wakeSnoozed(thread.accountID, now: Date().addingTimeInterval(40 * 3600)))
        let back = try model.store.thread(thread.key)
        #expect(back.allSatisfy { $0.labelIDs.contains("INBOX") != $0.labelIDs.contains("SENT") } && back.last?.labelIDs.contains("UNREAD") == true)
        model.reload()
        #expect(model.threads.isEmpty && model.snoozes.isEmpty)
    }

    @Test func undoingASnoozeForgetsIt() throws {
        let thread = model.threads[0]
        model.open(thread.key, byUser: false)
        model.snooze(until: Date().addingTimeInterval(3600))
        press("z")
        #expect(model.snoozes.isEmpty && model.threads.contains { $0.key == thread.key })
        model.open(thread.key, byUser: false)
        model.archive()
        // The forgotten time does not bring it back.
        #expect(try !model.store.wakeSnoozed(thread.accountID, now: Date()))
        #expect(try !model.store.wakeSnoozed(thread.accountID, now: Date().addingTimeInterval(7200)))
    }

    @Test func aScheduledMessageWaitsAndCanBeRead() throws {
        model.compose()
        model.edit(.to, "marta@example.com")
        model.edit(.body, "później")
        #expect(model.handle(.enter, command: true, shift: true, typing: true))
        #expect(model.overlay == .sendLater)
        press("2")
        #expect(model.composer == nil && model.overlay == nil)
        model.go(to: .scheduled)
        #expect(model.threads.count == 1)
        model.open(model.threads[0].key)
        #expect(model.composer == nil && model.scheduled?.state == .queued)
        model.go(to: .drafts)
        #expect(!model.threads.contains { $0.snippet == "później" })
        model.go(to: .scheduled)
        model.open(model.threads[0].key)
        model.editScheduled()
        #expect(model.composer?.body == "później" && model.composer?.draft.state == .editing)
    }

    @Test func leavingThePickerKeepsTheOldTime() throws {
        model.compose()
        model.edit(.to, "marta@example.com")
        model.edit(.body, "później")
        model.showSendLater()
        press("2")
        model.go(to: .scheduled)
        model.open(model.threads[0].key)
        let due = try #require(model.scheduled?.sendAt)
        model.reschedule()
        model.handle(.escape)
        #expect(model.composer == nil && model.scheduled?.sendAt == due)
        model.reschedule()
        press("3")
        #expect(model.scheduled?.state == .queued && model.scheduled?.sendAt != due && model.composer == nil)
    }

    @Test func aHeldMessageIsAskedBackBeforeItChanges() throws {
        model.compose()
        model.edit(.to, "marta@example.com")
        model.edit(.body, "później")
        model.showSendLater()
        press("2")
        model.go(to: .scheduled)
        model.open(model.threads[0].key)
        let id = try #require(model.scheduled?.id)
        try model.store.write { db in
            try db.execute(sql: "UPDATE draft SET worker_job = 'j' WHERE id = ?", arguments: [id])
        }
        model.reload()
        var asked: AfterRelease?
        model.onEffect = { if case .release(_, let then) = $0 { asked = then } }
        model.editScheduled()
        #expect(asked == .edit && model.composer == nil)
        model.released(id, then: .edit, ok: false)
        #expect(model.composer == nil && model.scheduled?.state == .queued)
        try model.store.write { db in try db.execute(sql: "UPDATE draft SET worker_job = NULL WHERE id = ?", arguments: [id]) }
        model.released(id, then: .edit, ok: true)
        #expect(model.composer?.draft.id == id)
    }

    @Test func oneThrownAwayMessageDoesNotDropTheSnooze() throws {
        let thread = try #require(model.threads.first { $0.messageCount > 1 })
        let first = try #require(try model.store.thread(thread.key).first)
        _ = try model.store.apply(thread.accountID, messageIDs: [first.id], add: ["TRASH"], remove: ["INBOX"])
        _ = try model.store.snooze([thread.key], until: Date().addingTimeInterval(3600))
        #expect(try !model.store.wakeSnoozed(thread.accountID, now: Date()))
        #expect(try model.store.snoozes().count == 1)
        #expect(try model.store.wakeSnoozed(thread.accountID, now: Date().addingTimeInterval(7200)))
        #expect(try model.store.message(thread.accountID, first.id)?.labelIDs.contains("INBOX") == false)
    }

    @Test func nothingIsScheduledWithoutARecipient() {
        model.compose()
        model.edit(.body, "x")
        model.showSendLater()
        #expect(model.overlay == nil && model.composer?.problem == model.text.noRecipient)
    }
}
