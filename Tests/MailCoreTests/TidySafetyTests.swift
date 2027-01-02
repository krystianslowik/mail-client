import Foundation
import GRDB
import Testing
@testable import MailCore

struct TidySafetyTests {
    private let store: MailStore, now = Date()

    init() throws {
        store = try MailStore()
        try store.addAccount(id: "me", email: "me@example.com")
        var settings = TidySettings()
        settings.days = 3
        try store.save(settings)
    }

    private func letter(_ id: String, days: Double, thread: String? = nil) throws {
        try store.save("me", Message(id: id, threadID: thread ?? id, date: now.addingTimeInterval(-days * 86_400), subject: "Nowości", labelIDs: ["INBOX"],
                                     participants: [.from: [Address(email: "news@sklep.example")]], listUnsubscribe: "<https://x.example>", bodyText: "x"))
    }
    private func inbox(_ id: String) throws -> Bool { try store.message("me", id)?.labelIDs.contains("INBOX") == true }

    @Test func whatJustCameBackIsNotTidied() throws {
        try letter("a", days: 9)
        try letter("b", days: 9)
        _ = try store.snooze([ThreadKey("me", "a")], until: now.addingTimeInterval(-1))
        #expect(try store.wakeSnoozed("me", now: now))
        #expect(try store.tidyByAge("me", now: now))
        #expect(try inbox("a") && !inbox("b"))
        // Three days later its time is up.
        #expect(try store.tidyByAge("me", now: now.addingTimeInterval(4 * 86_400)))
        #expect(try !inbox("a"))
    }

    @Test func undoGoesOnPastADeletedMessage() throws {
        for id in ["a", "b", "c"] { try letter(id, days: 9) }
        let changes = try store.tidy(["a", "b", "c"].map { ThreadKey("me", $0) }, batch: "b")
        try store.applyDeletion("me", "a")
        try store.untidy(changes)
        #expect(try inbox("b") && inbox("c"))
    }

    @Test func mailThatCameSinceTheListStays() throws {
        try letter("a", days: 9)
        let keys = [ThreadKey("me", "a")], listed = try store.newestMail(keys)
        try letter("a2", days: 0, thread: "a")
        #expect(try store.tidy(keys, batch: "b", listed: listed).isEmpty)
    }

    @Test func readingAMailDoesNotJudgeItAgain() throws {
        try store.save("me", Message(id: "q", threadID: "q", date: now.addingTimeInterval(-60), subject: "x", labelIDs: ["INBOX", "UNREAD"],
                                     participants: [.from: [Address(email: "ola@klient.example")], .to: [Address(email: "me@example.com")]], bodyText: "Czy pasuje?"))
        #expect(try store.looseEnds(now: now).count == 1)
        try store.db.write { db in try db.execute(sql: "DELETE FROM loose_end") }
        _ = try MailActions(store: store).markRead([ThreadKey("me", "q")])
        #expect(try store.looseEnds(now: now).isEmpty)
        // A label that matters does.
        _ = try store.apply("me", messageIDs: ["q"], add: ["CATEGORY_PROMOTIONS"])
        #expect(try store.db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM loose_judged") } == 1)
    }
}
