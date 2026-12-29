import Foundation
import MailCore
import Testing
@testable import MailUI

@MainActor
struct SwipeTests {
    private let model: MailModel

    init() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        model = MailModel(store: try DemoMail.store(now: now), now: { now })
        model.reload()
    }

    @Test func archivingAnotherRowLeavesTheReadingPlaceAndTheMarks() {
        let first = model.threads[0].key, second = model.threads[1].key, third = model.threads[2].key
        model.open(first)
        model.toggleMark(third)
        model.swipe(second, .archive)
        #expect(!model.threads.contains { $0.key == second })
        #expect(model.threads.contains { $0.key == first } && model.threads.contains { $0.key == third })
        #expect(model.cursor == first && model.marked == [third])
        model.undo()
        #expect(model.threads.contains { $0.key == second })
    }

    @Test func readAndUnreadSwapAndCanBeUndone() {
        let key = model.threads[0].key
        let was = model.threads[0].unread
        model.swipe(key, .toggleRead)
        #expect(model.threads.first { $0.key == key }?.unread == !was)
        model.swipe(key, .toggleRead)
        #expect(model.threads.first { $0.key == key }?.unread == was)
        model.undo()
        #expect(model.threads.first { $0.key == key }?.unread == !was)
    }

    @Test func snoozeAsksWhenAboutTheSwipedRow() {
        let second = model.threads[1].key
        model.swipe(second, .snooze)
        #expect(model.overlay == .snooze && model.targets == [second])
    }

    @Test func nothingDoesNothing() {
        let before = model.threads.map(\.key)
        model.swipe(before[0], .none)
        #expect(model.threads.map(\.key) == before && model.overlay == nil)
    }
}
