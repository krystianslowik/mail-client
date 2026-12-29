import Foundation
import MailCore
import Testing
@testable import MailUI

@MainActor
struct HabitTests {
    private func mail(_ h: Harness, _ ids: [String], from: String, account: String = "praca",
                      labels: Set<String> = ["INBOX"]) throws -> [ThreadKey] {
        for (index, id) in ids.enumerated() {
            try h.model.store.save(account, Message(
                id: id, threadID: id, date: h.now.addingTimeInterval(Double(-index - 1) * 60), subject: id,
                snippet: id, labelIDs: labels,
                participants: [.from: [Address(email: from)], .to: [Address(email: "\(account)@example.com")]]))
        }
        h.model.reload()
        return ids.map { ThreadKey(account, $0) }
    }

    private func move(_ h: Harness, _ key: ThreadKey, to folder: String = "Faktury") {
        h.model.open(key, byUser: false)
        h.model.apply(name: folder, as: .folder)
    }

    @Test func offeredAfterThreeAndMadeOnlyOnAClick() throws {
        let h = try Harness()
        let keys = try mail(h, ["a1", "a2", "a3", "a4"], from: "bill@shop.test")
        move(h, keys[0])
        move(h, keys[1])
        #expect(h.model.habit == nil)
        move(h, keys[2])
        let habit = try #require(h.model.habit)
        #expect(habit.who == "bill@shop.test" && habit.trial.matches.count == 4)
        #expect(habit.rule.actions == [RuleAction(.moveToFolder, "Faktury")])
        #expect(h.model.rules.isEmpty)
        h.model.createHabit()
        #expect(h.model.rules.count == 1 && h.model.habit == nil)
    }

    @Test func twoPeopleOfACompanyMakeItTheDomain() throws {
        let h = try Harness()
        let keys = try mail(h, ["a1", "a2"], from: "ola@firma.test") + mail(h, ["b1"], from: "jan@firma.test")
        for key in keys { move(h, key) }
        #expect(h.model.habit?.who == "@firma.test")
        #expect(h.model.habit?.rule.conditions == [Condition(.fromDomain, "firma.test")])
    }

    @Test(arguments: ["gmail.com", "example.com"])
    func openProvidersAndOnesOwnCompanyAreOfferedByAddressOnly(domain: String) throws {
        let h = try Harness()
        for name in ["a", "b", "c"] { move(h, try mail(h, [name], from: "\(name)@\(domain)")[0]) }
        #expect(h.model.habit == nil)
        for name in ["a2", "a3"] { move(h, try mail(h, [name], from: "a@\(domain)")[0]) }
        #expect(h.model.habit?.who == "a@\(domain)")
    }

    @Test func notNowAndNeverAreKept() throws {
        let h = try Harness()
        let keys = try mail(h, ["a1", "a2", "a3", "a4"], from: "bill@shop.test")
        for key in keys.prefix(3) { move(h, key) }
        h.model.putOffHabit()
        var memory = try h.model.store.habitMemory()
        #expect(memory.later["bill@shop.test"] == h.now.addingTimeInterval(Habits.putOff))
        memory.offered = nil
        try h.model.store.save(memory)
        #expect(try h.model.store.habit(after: keys, now: h.now) == nil)
        memory.later = [:]
        try h.model.store.save(memory)
        #expect(try h.model.store.habit(after: keys, now: h.now) != nil)
        memory.never = ["bill@shop.test"]
        try h.model.store.save(memory)
        #expect(try h.model.store.habit(after: keys, now: h.now) == nil)
    }

    @Test func onlyUnopenedMailArchivedCountsAndUndoTakesTheOfferBack() throws {
        let h = try Harness()
        let read = try mail(h, ["r1", "r2", "r3", "r4"], from: "read@shop.test")
        for key in read {
            h.model.open(key, byUser: false)
            h.model.archive()
        }
        #expect(h.model.habit == nil)
        let unread = try mail(h, ["u1", "u2", "u3", "u4"], from: "news@shop.test", labels: ["INBOX", "UNREAD"])
        for key in unread {
            h.model.open(key, byUser: false)
            h.model.archive()
        }
        // The company has read mail that was archived too; only the unopened says anything.
        #expect(h.model.habit?.rule.actions == [RuleAction(.archive)])
        h.model.undo()
        #expect(h.model.habit == nil)
    }

    @Test func aSnoozeIsNoFiling() throws {
        let h = try Harness()
        let keys = try mail(h, ["s1", "s2", "s3", "s4"], from: "later@shop.test", labels: ["INBOX", "UNREAD"])
        _ = try h.model.store.snooze(keys, until: h.now.addingTimeInterval(3600))
        #expect(try h.model.store.habit(after: keys) == nil)
    }

    @Test func aRuleFromTheThreadFillsTheEditor() throws {
        let h = try Harness()
        let key = try mail(h, ["a1"], from: "Bill@Shop.test")[0]
        h.model.open(key, byUser: false)
        h.model.show(.commands)
        h.model.setOverlayQuery(h.model.text.ruleFromThread)
        h.model.choose(0)
        #expect(h.model.editingRule?.conditions == [Condition(.fromAddress, "bill@shop.test")])
        #expect(h.model.rules.isEmpty)
    }

    @Test func theWholeAddressHasToAgree() {
        let message = Message(id: "m", threadID: "t", date: Date(), subject: "", snippet: "", labelIDs: [],
                              participants: [.from: [Address(email: "karola@firma.test")]])
        let facts = Facts(message: message, everyone: [], labels: [], own: "me@example.com")
        #expect(facts.test(Condition(.fromAddress, "ola@firma.test")) == .no)
        #expect(facts.test(Condition(.fromAddress, "Karola@Firma.test")) == .yes)
    }
}

@MainActor
struct HabitDemoTests {
    @Test func theDemoScenarioShowsTheOffer() throws {
        let h = try Harness()
        DemoMail.habit(h.model)
        #expect(h.model.shownHabit?.trial.matches.count == 5)
    }
}
