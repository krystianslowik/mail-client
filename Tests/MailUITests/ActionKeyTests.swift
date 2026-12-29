import Foundation
import MailCore
import Testing
@testable import MailUI

@MainActor
struct ActionKeyTests {
    private let model: MailModel

    init() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        model = MailModel(store: try DemoMail.store(now: now), now: { now })
        model.reload()
    }

    @Test func trashRestoreAndUndo() {
        let key = model.threads[0].key
        model.handle(.character("#"))
        #expect(!model.threads.contains { $0.key == key } && model.toast?.canUndo == true)
        model.go(to: .trash)
        #expect(model.threads.map(\.key) == [key] && !model.messages.isEmpty && model.composer == nil)
        #expect(!model.canSummarize)
        model.handle(.character("e"))
        #expect(model.threads.isEmpty)
        model.undo()
        #expect(model.threads.map(\.key) == [key])
    }

    @Test func undoOfTrashKeepsTheSnooze() {
        let key = model.threads[0].key
        model.snooze(until: Date(timeIntervalSince1970: 1_800_100_000))
        model.go(to: .snoozed)
        model.handle(.character("\u{7F}"))
        #expect(model.snoozes[key] == nil)
        model.undo()
        #expect(model.snoozes[key] != nil && model.threads.map(\.key) == [key])
    }

    @Test func starAndSelectAll() {
        let key = model.threads[0].key
        model.handle(.character("*"))
        #expect(model.current?.labelIDs.contains("STARRED") == true)
        model.go(to: .starred)
        #expect(model.threads.map(\.key).contains(key))
        model.go(to: .inbox)
        #expect(model.handle(.character("a"), command: true))
        #expect(model.marked.count == model.threads.filter { !$0.threadID.hasPrefix("draft:") }.count)
        #expect(!model.handle(.character("a"), command: true, typing: true))
    }

    @Test func unreadBeforeTheSecondPassedCancelsTheMark() throws {
        let key = try #require(model.threads.first { $0.unread }?.key)
        model.open(key)
        model.handle(.character("u"))
        model.markOpenRead(key)
        #expect(model.current?.unread == true && model.toast?.canUndo == false)
        model.handle(.character("u"))
        #expect(model.current?.unread == false)
    }

    @Test func spamDoesNotComeBackWhenItsSnoozeIsDue() throws {
        let store = try MailStore()
        try store.addAccount(id: "me", email: "me@example.com")
        let key = ThreadKey("me", "t")
        for (id, labels) in [("m1", ["INBOX"]), ("m2", ["SENT", "INBOX"])] {
            try store.save("me", Message(id: id, threadID: "t", date: Date(timeIntervalSince1970: 1), labelIDs: Set(labels)))
        }
        let model = MailModel(store: store, now: { Date(timeIntervalSince1970: 1000) })
        model.reload()
        model.snooze(until: Date(timeIntervalSince1970: 2000))
        model.go(to: .snoozed)
        model.handle(.character("!"))
        try store.wakeSnoozed("me", now: Date(timeIntervalSince1970: 3000))
        #expect(try store.threads(.inbox).isEmpty && store.threads(.spam).map(\.threadID) == [key.threadID])
    }

    @Test func markingTheOpenThreadUnreadStaysSo() {
        let key = model.threads[0].key
        model.open(key)
        model.markOpenRead(key)
        model.handle(.character("u"))
        #expect(model.current?.unread == true)
        model.markOpenRead(key)
        #expect(model.current?.unread == true)
        model.open(key)
        model.markOpenRead(key)
        #expect(model.current?.unread == false)
    }
}
