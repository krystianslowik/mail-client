import Foundation
import Testing
@testable import MailCore

private let me = "me@acme.example"

private final class Arrivals: @unchecked Sendable {
    var ids: [String] = []
}

private struct Setup {
    let gmail = FakeGmail()
    let store: MailStore
    let engine: SyncEngine
    let seen = Arrivals()
    let actions: MailActions

    init() async throws {
        store = try MailStore()
        try store.addAccount(id: me, email: me)
        actions = MailActions(store: store)
        let seen = seen
        engine = SyncEngine(accountID: me, store: store,
                            client: GmailClient(transport: gmail, tokens: StaticToken(), sleep: { _ in }),
                            arrived: { seen.ids += $0.map(\.id) })
        try await engine.sync()
    }

    func deliver(_ id: String, thread: String, from: String = "Ala <ala@acme.example>", subject: String = "Temat",
                 date: Int = 1_700_000_000) {
        gmail.deliver(.init(id: id, thread: thread, labels: ["INBOX", "UNREAD"], subject: subject, from: from, date: date))
    }

    func labels(_ id: String) throws -> Set<String> {
        Set(try store.message(me, id)?.labelIDs.map { label in
            try store.labels(me).first { $0.id == label }?.name ?? label
        } ?? [])
    }
}

private func rule(_ kind: RuleAction.Kind, value: String = "", name: String = "r") -> Rule {
    Rule(name: name, conditions: [Condition(.fromDomain, "norwid.example")], actions: [RuleAction(kind, value)])
}

struct ConditionTests {
    private func facts(from: String = "a@norwid.example", others: [String] = [], body: String? = "treść") -> Facts {
        let message = Message(id: "1", threadID: "t", date: .now, subject: "Umowa ramowa",
                              participants: [.from: [Address(email: from)], .to: [Address(email: me)]], bodyText: body)
        return Facts(message: message, everyone: ([from, me] + others).map { Address(email: $0) },
                     labels: ["engagements-fde/Norwid"], own: me)
    }

    @Test func domainsMatchOnADot() {
        let condition = Condition(.fromDomain, "norwid.example")
        #expect(facts().test(condition) == .yes)
        #expect(facts(from: "a@mail.norwid.example").test(condition) == .yes)
        #expect(facts(from: "a@zlynorwid.example").test(condition) == .no)
    }

    @Test func whatCannotBeKnownIsNotAMatch() {
        #expect(facts(body: nil).test(Condition(.body, "x")) == .unknown)
        var newer = Condition(.body, "x")
        newer.kind = "askAI"
        #expect(facts().test(newer) == .unknown)
        #expect(facts().test([], any: false) == .no)
        #expect(facts().test(Condition(.subject, "  ")) == .no)
        #expect(facts(body: nil).test([Condition(.body, "x"), Condition(.subject, "umowa")], any: false) == .unknown)
        #expect(facts(body: nil).test([Condition(.body, "x"), Condition(.subject, "umowa")], any: true) == .yes)
    }

    @Test func internalNeedsEveryoneFromOnesOwnCompany() {
        let condition = Condition(.internalOnly)
        #expect(facts(from: "b@acme.example").test(condition) == .yes)
        #expect(facts(from: "b@acme.example", others: ["x@norwid.example"]).test(condition) == .no)
        var personal = facts(from: "b@gmail.com")
        personal.own = "me@gmail.com"
        personal.everyone = [Address(email: "b@gmail.com")]
        #expect(personal.test(condition) == .no)
        #expect(facts().test(Condition(.label, "engagements-fde")) == .yes)
        #expect(facts().test(Condition(.toMe)) == .yes)
    }
}

struct RuleRunTests {
    @Test func aRuleRunsOnNewMailOnlyAndSaysWhy() async throws {
        let s = try await Setup()
        s.deliver("old", thread: "t0", from: "a@norwid.example")
        try await s.engine.sync()
        try s.store.save(rule(.addLabel, value: "engagements-fde/Norwid", name: "Norwid"))
        s.deliver("new", thread: "t1", from: "a@norwid.example")
        try await s.engine.sync()
        try await s.engine.sync()
        #expect(try s.labels("new").contains("engagements-fde/Norwid"))
        #expect(try !s.labels("old").contains("engagements-fde/Norwid"))
        #expect(s.gmail.mail["new"]!.labels.contains("Label_2"))
        let history = try s.store.history(ThreadKey(me, "t1"))
        #expect(history.count == 1 && history[0].source == .rule && history[0].ruleName == "Norwid")
        #expect(history[0].because == [Condition(.fromDomain, "norwid.example")])
    }

    @Test func archivedByARuleIsNotAnnounced() async throws {
        let s = try await Setup()
        try s.store.save(rule(.archive))
        s.deliver("quiet", thread: "t1", from: "a@norwid.example")
        s.deliver("loud", thread: "t2")
        try await s.engine.sync()
        #expect(s.seen.ids == ["loud"])
        #expect(!s.gmail.mail["quiet"]!.labels.contains("INBOX"))
    }

    @Test func theFirstFolderWinsAndLabelsAddUp() async throws {
        let s = try await Setup()
        try s.store.save(rule(.moveToFolder, value: "Umowy", name: "a"))
        try s.store.save(rule(.moveToFolder, value: "Faktury", name: "b"))
        try s.store.save(rule(.addLabel, value: "VIP", name: "c"))
        s.deliver("m", thread: "t1", from: "a@norwid.example")
        try await s.engine.sync()
        #expect(try s.labels("m") == ["Umowy", "VIP", "UNREAD"])
    }

    @Test func aManualMoveSurvivesTheNextMessage() async throws {
        let s = try await Setup()
        try s.store.save(rule(.moveToFolder, value: "Umowy"))
        s.deliver("m1", thread: "t1", from: "a@norwid.example")
        try await s.engine.sync()
        // The user takes it back to the inbox and files it elsewhere.
        try s.store.addLabel(me, MailLabel(id: "F", name: "Inne", isSystem: false, kind: .folder))
        s.gmail.madeLabels["F"] = "Inne"
        _ = try s.actions.move([ThreadKey(me, "t1")], toFolder: "Inne")
        s.deliver("m2", thread: "t1", from: "a@norwid.example")
        try await s.engine.sync()
        #expect(try !s.labels("m2").contains("Umowy"))
        #expect(try s.labels("m2").contains("INBOX"))
    }

    @Test func aFolderSetBeforeThereWasALogIsKept() async throws {
        let s = try await Setup()
        try s.store.addLabel(me, MailLabel(id: "F", name: "Inne", isSystem: false, kind: .folder))
        s.gmail.madeLabels["F"] = "Inne"
        s.gmail.deliver(.init(id: "m1", thread: "t1", labels: ["F"]))
        try await s.engine.sync()
        try s.store.save(rule(.moveToFolder, value: "Umowy"))
        s.deliver("m2", thread: "t1", from: "a@norwid.example")
        try await s.engine.sync()
        #expect(try s.labels("m2") == ["INBOX", "UNREAD"])
    }

    @Test func aReplyInAFiledThreadIsFiledToo() async throws {
        let s = try await Setup()
        try s.store.save(rule(.moveToFolder, value: "Umowy"))
        s.deliver("m1", thread: "t1", from: "a@norwid.example")
        try await s.engine.sync()
        s.deliver("m2", thread: "t1", from: "a@norwid.example")
        try await s.engine.sync()
        #expect(try s.labels("m2") == ["Umowy", "UNREAD"])
    }

    @Test func labelsAreMadeOnlyForRulesThatMatch() async throws {
        let s = try await Setup()
        try s.store.save(rule(.addLabel, value: "VIP"))
        s.deliver("m", thread: "t1")
        try await s.engine.sync()
        #expect(s.gmail.madeLabels.isEmpty)
    }

    @Test func aLabelTakenOffInGmailStaysOff() async throws {
        let s = try await Setup()
        try s.store.save(rule(.addLabel, value: "VIP"))
        s.deliver("m1", thread: "t1", from: "a@norwid.example")
        try await s.engine.sync()
        s.gmail.relabel("m1", ["INBOX", "UNREAD"])
        try await s.engine.sync()
        #expect(try s.store.history(ThreadKey(me, "t1")).map(\.source) == [.rule, .gmail])
        s.deliver("m2", thread: "t1", from: "a@norwid.example")
        try await s.engine.sync()
        #expect(try !s.labels("m2").contains("VIP"))
    }

    @Test func aCrashBeforeTheRulesRanLosesNothing() async throws {
        let s = try await Setup()
        try s.store.save(rule(.markRead))
        // Mail stored and the cursor moved, then the app died.
        let message = Message(id: "m", threadID: "t1", date: .now, labelIDs: ["INBOX", "UNREAD"],
                              participants: [.from: [Address(email: "a@norwid.example")]], bodyText: "x")
        s.gmail.deliver(.init(id: "m", thread: "t1", labels: ["INBOX", "UNREAD"]))
        try s.store.applyChanges(me, upserts: [message], labels: [:], deleted: [],
                                 historyID: String(s.gmail.historyID), arrived: ["m"])
        try await s.engine.sync()
        #expect(try s.labels("m") == ["INBOX"])
    }

    @Test func mailFoundAfterAnExpiredHistoryIsStillNew() async throws {
        let s = try await Setup()
        s.deliver("old", thread: "t0", from: "a@norwid.example")
        try await s.engine.sync()
        try s.store.save(rule(.markRead))
        s.deliver("late", thread: "t1", from: "a@norwid.example", date: 1_700_100_000)
        s.gmail.oldestHistory = s.gmail.historyID
        try await s.engine.sync()
        #expect(try s.labels("late") == ["INBOX"])
        #expect(try s.labels("old").contains("UNREAD"))
    }

    @Test func aTrialMatchesWhatApplyingDoesAndChangesNothing() async throws {
        let s = try await Setup()
        s.deliver("a", thread: "t1", from: "a@norwid.example")
        s.deliver("b", thread: "t2")
        try await s.engine.sync()
        let wanted = rule(.archive)
        let trial = try s.store.trial(wanted)
        #expect(trial.matches == [ThreadKey(me, "t1")] && trial.checked == 2 && trial.unknown == 0)
        #expect(try s.labels("a").contains("INBOX"))
        let client = GmailClient(transport: s.gmail, tokens: StaticToken(), sleep: { _ in })
        let runner = RuleRunner(store: s.store) { _, name, _ in try await client.createLabel(name) }
        let changes = try await runner.apply(wanted, to: trial.matches)
        #expect(changes.map(\.messageID) == ["a"])
        try s.store.revert(changes)
        #expect(try s.labels("a").contains("INBOX"))
    }
}

struct SplitTests {
    @Test func theFirstSplitTakesTheThreadAndTheRestIsTheRest() async throws {
        let s = try await Setup()
        s.deliver("a", thread: "t1", from: "a@norwid.example")
        s.deliver("b", thread: "t2", from: "b@acme.example")
        s.deliver("c", thread: "t3", from: "c@other.example")
        try await s.engine.sync()
        let clients = Split(name: "Klienci", conditions: [Condition(.fromDomain, "norwid.example")])
        let internalMail = Split(name: "Internal", conditions: [Condition(.internalOnly)])
        let all = Split(name: "Wszystko z .example", conditions: [Condition(.from, ".example")])
        try s.store.save(clients)
        try s.store.save(internalMail)
        func threads(_ split: String) throws -> [String] { try s.store.threads(split: split).map(\.threadID).sorted() }
        #expect(try threads(clients.id) == ["t1"])
        #expect(try threads(internalMail.id) == ["t2"])
        #expect(try threads(Split.rest) == ["t3"])
        #expect(try s.store.unreadCountsBySplit()[clients.id] == 1)
        try s.store.save(all)
        try s.store.moveSplit(all.id, by: -2)
        #expect(try threads(all.id) == ["t1", "t2", "t3"])
        try s.store.deleteSplit(all.id)
        #expect(try threads(clients.id) == ["t1"])
        // A new message sorts its thread; an archived one leaves every split.
        s.deliver("d", thread: "t4", from: "d@norwid.example")
        try await s.engine.sync()
        _ = try s.actions.archive([ThreadKey(me, "t1")])
        #expect(try threads(clients.id) == ["t4"])
    }
}

struct ResortTests {
    @Test func aSortThatWasCutShortIsFinishedLater() throws {
        let store = try MailStore()
        try store.addAccount(id: "a", email: "me@acme.example")
        try store.save("a", Message(id: "1", threadID: "t", date: Date(), subject: "Faktura", snippet: "",
                                    labelIDs: ["INBOX"], participants: [:], bodyText: "", bodyHTML: nil, attachments: []))
        try store.save(Split(id: "s", name: "Faktury", conditions: [Condition(.subject, "faktura")]))
        // As if the app had quit between the change and the sort.
        try store.write { db in
            try db.execute(sql: "UPDATE thread SET split = NULL; INSERT INTO resort DEFAULT VALUES")
        }
        #expect(try store.threads(split: "s").isEmpty)
        try store.resortIfNeeded()
        #expect(try store.threads(split: "s").count == 1)
        try store.write { db in try db.execute(sql: "UPDATE thread SET split = NULL") }
        try store.resortIfNeeded()
        #expect(try store.threads(split: "s").isEmpty, "no mark, nothing to do")
    }
}

