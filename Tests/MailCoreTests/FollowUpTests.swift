import Foundation
import GRDB
import Testing
@testable import MailCore

private let me = "me@example.com"
private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
    return calendar
}()

private func day(_ day: Int, _ month: Int, _ hour: Int = 9, year: Int = 2026) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
}

private func at(_ hours: Double) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + hours * 3600) }

private struct Box {
    let store: MailStore
    let key = ThreadKey(me, "t")

    init() throws {
        store = try MailStore()
        try store.addAccount(id: me, email: me)
    }

    /// A message of the thread; from `me` it is in Sent only.
    func deliver(_ id: String, from: String, to: [String] = [me], cc: [String] = [], hours: Double,
                 thread: String = "t", subject: String = "Umowa", auto: String = "") throws {
        var message = Message(id: id, threadID: thread, date: at(hours), subject: subject,
                              labelIDs: from == me ? ["SENT"] : ["INBOX"],
                              participants: [.from: [Address(email: from)], .to: to.map { Address(email: $0) },
                                             .cc: cc.map { Address(email: $0) }],
                              messageIDHeader: "<\(id)@example.com>", bodyText: "x")
        message.autoSubmitted = auto
        try store.save(me, message)
    }

    /// My question to Ala, waited on for a working day.
    func ask(cc: [String] = []) throws {
        try deliver("q", from: me, to: ["ala@client.example"], cc: cc, hours: 0)
        #expect(try store.setFollowUp(key, .workingDays(1), now: at(0)))
    }

    func check(hours: Double) throws { try store.checkFollowUps(me, now: at(hours)) }
    var wait: FollowUp? { (try? store.followUps())?.first }
    var fired: Bool { wait?.firedAt != nil }
    func inbox() throws -> [String] { try store.threads(.inbox).map(\.threadID) }
}

private let week = 7.0 * 24

struct FollowUpTests {
    @Test func workingDaysSkipWeekendsAndSurviveTheClockChange() {
        func due(_ from: Date, _ days: Int) -> Date { FollowUpDelay.workingDays(days).due(from: from, calendar: calendar) }
        // Friday 8 January 2027.
        #expect(due(day(8, 1, 16, year: 2027), 1) == day(11, 1, year: 2027))
        #expect(due(day(9, 1, year: 2027), 2) == day(12, 1, year: 2027))
        #expect(due(day(8, 1, year: 2027), 5) == day(15, 1, year: 2027))
        // Summer time starts on Sunday 29 March 2026.
        #expect(due(day(27, 3, 17), 1) == day(30, 3))
    }

    @Test func aSentOnlyThreadComesBackToTheTopOfTheInbox() throws {
        let box = try Box()
        try box.ask()
        try box.deliver("other", from: "ola@example.com", hours: 5 * week, thread: "newer")
        try box.check(hours: 1)
        #expect(!box.fired)
        #expect(try box.inbox() == ["newer"])
        try box.check(hours: week)
        #expect(box.fired)
        #expect(try box.inbox() == ["t", "newer"])
        #expect(try box.store.threads(.followUps).map(\.threadID) == ["t"])
        // Nothing went to the server.
        #expect(try box.store.pendingChanges(me).isEmpty)
        #expect(try box.store.threads(split: Split.rest).map(\.threadID).first == "t")
    }

    @Test func onlyTheAwaitedEndTheWaitBeforeAndAfterItFires() throws {
        for after in [false, true] {
            let box = try Box()
            try box.ask(cc: ["colleague@example.com"])
            if after { try box.check(hours: week) }
            try box.deliver("cc", from: "colleague@example.com", hours: week + 1)
            try box.deliver("ooo", from: "ala@client.example", hours: week + 2, auto: "auto-replied")
            try box.deliver("ooo2", from: "ala@client.example", hours: week + 3, subject: "Automatic reply: Umowa")
            try box.check(hours: week + 4)
            #expect(box.fired)
            try box.deliver("reply", from: "Ala@Client.example", hours: week + 5)
            try box.check(hours: week + 6)
            #expect(box.wait == nil)
        }
    }

    @Test func theWaitCanBeNarrowedToOneOfTo() throws {
        let box = try Box()
        try box.deliver("q", from: me, to: ["ala@client.example", "jan@client.example", me], hours: 0)
        #expect(try box.store.followUpCandidates(box.key).map(\.email) == ["ala@client.example", "jan@client.example"])
        try box.store.setFollowUp(box.key, .workingDays(1), only: "Jan@client.example", now: at(0))
        try box.deliver("a", from: "ala@client.example", hours: 1)
        try box.check(hours: 2)
        #expect(box.wait?.awaited == ["jan@client.example"])
        try box.deliver("j", from: "jan@client.example", hours: 3)
        try box.check(hours: 4)
        #expect(box.wait == nil)
    }

    @Test func aColleagueInToDoesNotAnswerForSomeoneOutside() throws {
        for domain in ["example.com", "gmail.com"] {
            let own = "me@\(domain)", colleague = "colleague@\(domain)"
            let store = try MailStore()
            try store.addAccount(id: own, email: own)
            func deliver(_ id: String, _ from: String, _ to: [String], _ hours: Double) throws {
                try store.save(own, Message(id: id, threadID: "t", date: at(hours),
                                            labelIDs: from == own ? ["SENT"] : ["INBOX"],
                                            participants: [.from: [Address(email: from)],
                                                           .to: to.map { Address(email: $0) }]))
            }
            try deliver("q", own, ["ala@client.example", colleague], 0)
            try store.setFollowUp(ThreadKey(own, "t"), .workingDays(1), now: at(0))
            try deliver("c", colleague, [own], 1)
            try store.checkFollowUps(own, now: at(2))
            // At a public domain a shared domain says nothing: both are awaited.
            #expect(try store.followUps().isEmpty == (domain == "gmail.com"))
            try deliver("a", "ala@client.example", [own], 3)
            try store.checkFollowUps(own, now: at(4))
            #expect(try store.followUps().isEmpty)
        }
    }

    @Test func anOwnLaterMessageEndsAFiredWaitButNotAPendingOne() throws {
        let box = try Box()
        try box.ask()
        try box.deliver("more", from: me, to: ["ala@client.example"], hours: 1)
        try box.check(hours: 2)
        #expect(box.wait != nil)
        try box.check(hours: week)
        try box.deliver("again", from: me, to: ["ala@client.example"], hours: week + 1)
        try box.check(hours: week + 2)
        #expect(box.wait == nil)
    }

    @Test func aSnoozedThreadIsAskedAboutOnceItIsBack() throws {
        let box = try Box()
        try box.deliver("a", from: "ala@client.example", hours: 0)
        try box.ask()
        _ = try box.store.snooze([box.key], until: at(2 * week))
        try box.check(hours: week)
        #expect(!box.fired)
        try box.store.wakeSnoozed(me, now: at(2 * week))
        try box.check(hours: 2 * week)
        #expect(box.fired)
    }

    @Test func aBinnedThreadIsForgotten() throws {
        let box = try Box()
        try box.ask()
        _ = try MailActions(store: box.store).trash([box.key])
        try box.check(hours: 1)
        #expect(box.wait == nil)
    }

    @Test func theChoiceStaysWithTheDraftAndStartsWhenItGoesOut() throws {
        let box = try Box()
        let draft = try box.store.saveDraft(Draft(accountID: me, to: [Address(email: "ala@client.example")],
                                                  cc: [Address(email: "colleague@example.com")], subject: "Nowa"))
        try box.store.setDraftFollowUp(draft.id, .workingDays(2), only: "")
        // Send later, taken back, then sent after all.
        try box.store.queueSend(draft.id, at: at(100))
        #expect(try box.store.cancelSend(draft.id))
        var again = try #require(try box.store.draft(draft.id))
        again.body = "poprawka"
        try box.store.saveDraft(again)
        #expect(try box.store.draft(draft.id)?.followUp == .workingDays(2))
        try box.store.sent(draft.id, at: at(100))
        // Its thread is not known until the sent copy is here.
        #expect(box.wait == nil)
        var copy = Message(id: "s", threadID: "n", date: at(100), subject: "Nowa", labelIDs: ["SENT"],
                           participants: [.from: [Address(email: me)]], messageIDHeader: again.rfcMessageID)
        copy.bodyText = ""
        try box.store.save(me, copy)
        try box.check(hours: 101)
        #expect(box.wait?.threadID == "n" && box.wait?.awaited == ["ala@client.example"])
        #expect(box.wait?.due == FollowUpDelay.workingDays(2).due(from: at(100)))
    }

    @Test func aMergedThreadKeepsItsWait() throws {
        let box = try Box()
        try box.ask()
        try box.deliver("p", from: "ala@client.example", hours: -2, thread: "old")
        try box.deliver("p2", from: "ala@client.example", hours: -1, thread: "old")
        let kept = try box.store.threadID(me, messageID: "<q@example.com>", references: "<p@example.com>", fallback: "t")
        _ = try box.store.threadID(me, messageID: "<p@example.com>", references: "", fallback: "old")
        _ = kept
        let joined = try box.store.threadID(me, messageID: "<z@example.com>",
                                            references: "<p@example.com> <q@example.com>", fallback: "z")
        #expect(box.wait?.threadID == joined)
    }

    @Test func aReplyThatCameWhileAsleepIsReadBeforeAnyReminder() async throws {
        let gmail = FakeGmail()
        let store = try MailStore()
        try store.addAccount(id: me, email: me)
        gmail.deliver(.init(id: "m1", thread: "t1", labels: ["SENT"], from: me))
        let client = GmailClient(transport: gmail, tokens: StaticToken(), sleep: { _ in })
        let now = Date(timeIntervalSince1970: 1_701_000_000)
        let engine = SyncEngine(accountID: me, store: store, client: client, now: { now })
        try await engine.sync()
        var draft = try store.saveDraft(Draft(accountID: me, threadID: "t1", to: [Address(email: "ala@example.com")]))
        draft.followUp = nil
        try store.setDraftFollowUp(draft.id, .workingDays(1))
        try store.sent(draft.id, at: Date(timeIntervalSince1970: 1_700_000_000))
        gmail.deliver(.init(id: "m2", thread: "t1", date: 1_700_000_500))
        try await engine.sync()
        #expect(try store.followUps().isEmpty)
    }

    @Test func aUsedV11DatabaseUpgrades() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("v11-\(UUID().uuidString).db").path
        defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) } }
        do {
            let old = try DatabaseQueue(path: path)
            try Schema.migrator.migrate(old, upTo: "v11")
            try old.write { db in
                try db.execute(sql: """
                    INSERT INTO account (id, email, kind) VALUES ('me', 'me@example.com', 'imap');
                    INSERT INTO message (account_id, id, thread_id, date, subject, snippet, message_id_header,
                      reference_ids, list_id, list_unsubscribe, body_text, generation) VALUES
                      ('me', 'm1', 't1', 1, 's', 's', '<a@example.com>', '', '', '', 'tekst', 1);
                    INSERT INTO message_label VALUES ('me', 'm1', 'INBOX');
                    INSERT INTO snooze (account_id, thread_id, wake_at) VALUES ('me', 't2', 5);
                    INSERT INTO draft (id, account_id, recipients, subject, body, quote, in_reply_to, reference_ids,
                      rfc_message_id, updated) VALUES ('d', 'me', '{"to":[],"cc":[],"bcc":[]}', 's', 'b', '', '', '',
                      '<d@example.com>', 1);
                    DELETE FROM thread_dirty;
                    """)
            }
            try old.close()
        }
        let store = try MailStore(path: path)
        let draft = try #require(try store.draft("d"))
        #expect(draft.body == "b" && draft.followUp == nil && draft.followUpFrom.isEmpty)
        #expect(try store.followUps().isEmpty && store.message("me", "m1")?.labelIDs == ["INBOX"])
        #expect(try store.snoozes().count == 1)
        #expect(try store.setFollowUp(ThreadKey("me", "t1"), .workingDays(1), now: Date()) == false)
    }
}
