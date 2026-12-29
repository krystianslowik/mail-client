import Foundation
import MailCore
import Testing
@testable import MailUI

@MainActor
struct BundleTests {
    private let github = ThreadKey.bundle("praca", "github:acme/web")
    private let ci = ThreadKey.bundle("praca", "builds@ci.example.org")

    private func harness(bundle: Bool = true) throws -> Harness {
        let h = try Harness()
        DemoMail.bundles(h.model, bundle: bundle)
        return h
    }

    private func members(_ h: Harness, _ key: ThreadKey) -> [String] {
        h.model.bundles[key]?.threads.map(\.threadID) ?? []
    }

    private func save(_ h: Harness, _ id: String, thread: String? = nil, from: String = "notifications@github.com",
                      reason: String? = "subscribed", subject: String? = nil, labels: Set<String> = ["INBOX"],
                      ago: Double = 60, unsubscribe: String = "<https://example.org/u>") throws {
        try h.model.store.save("praca", Message(
            id: id, threadID: thread ?? id, date: h.now.addingTimeInterval(-ago), subject: subject ?? id,
            labelIDs: labels,
            participants: [.from: [Address(name: "Bot", email: from)],
                           .cc: reason.map { [Address(email: "\($0)@noreply.github.com")] } ?? []],
            listID: "acme/web <web.acme.github.com>", listUnsubscribe: unsubscribe, bodyText: id))
    }

    @Test func nothingIsBundledUntilAsked() throws {
        let h = try harness(bundle: false)
        #expect(!h.model.threads.contains { $0.key.isBundle })
        #expect(h.rows.contains("gh1"))
    }

    @Test func aSourceIsOneRowAndAReviewRequestStaysOut() throws {
        let h = try harness()
        #expect(members(h, github) == ["gh1", "gh2", "gh3", "gh4", "gh5"])
        #expect(members(h, ci) == ["ci1", "ci2", "ci3", "ci4", "ci5"])
        #expect(h.rows.contains("gh6") && !h.rows.contains("gh1"))
        let row = try #require(h.model.threads.first { $0.key == github })
        #expect(row.messageCount == 5 && row.unread && h.model.sender(row) == "GitHub · acme/web")
    }

    @Test(arguments: ["mention", "team_mention", "assign", "author", "comment", "security_alert", "brand_new_reason"])
    func anOlderReasonThatNeedsYouKeepsTheThreadOut(reason: String) throws {
        let h = try harness()
        try save(h, "old", thread: "x", reason: reason, ago: 90)
        try save(h, "new", thread: "x", ago: 30)
        h.model.reload()
        #expect(!members(h, github).contains("x") && h.rows.contains("x"))
    }

    @Test func starredVipUrgentPeopleAndRepliesStayOut() throws {
        let h = try harness()
        try save(h, "star", labels: ["INBOX", "STARRED"])
        try save(h, "vip", labels: ["INBOX", "L5"])
        try save(h, "alarm", subject: "Critical: disk almost full")
        try save(h, "noreason", reason: nil)
        try save(h, "a", thread: "talk", ago: 90)
        try save(h, "b", thread: "talk", from: "ola@example.com", ago: 80, unsubscribe: "")
        try save(h, "c", thread: "talk", ago: 30)
        h.model.reload()
        for key in ["star", "vip", "alarm", "noreason", "talk"] {
            #expect(!members(h, github).contains(key) && h.rows.contains(key), "\(key)")
        }
    }

    @Test func peopleOnAListInvitationsAndAskingMailStayOut() throws {
        let h = try harness(bundle: false)
        func add(_ id: String, _ from: String, precedence: String = "", calendar: String = "",
                 subject: String = "news", auto: String = "") throws {
            var message = Message(id: id, threadID: id, date: h.now, subject: subject, labelIDs: ["INBOX"],
                                  participants: [.from: [Address(email: from)]],
                                  listUnsubscribe: "<https://example.org/u>")
            message.precedence = precedence
            message.calendarMethod = calendar
            message.autoSubmitted = auto
            try h.model.store.save("praca", message)
        }
        try add("post", "ola@example.com", precedence: "list")
        try add("invite", "cal@example.com", calendar: "REQUEST", auto: "auto-generated")
        #expect(try h.model.store.bundleSource(of: ThreadKey("praca", "post")) == nil)
        #expect(try h.model.store.bundleSource(of: ThreadKey("praca", "invite")) == nil)
        for (id, subject) in [("j1", "Ola mentioned you in ABC-1"), ("j2", "ABC-2 assigned to you"),
                              ("j3", "Kuba przypisał ci zadanie"), ("j4", "ABC-4 moved"), ("j5", "ABC-5 moved")] {
            try add(id, "jira@tracker.example", subject: subject, auto: "auto-generated")
        }
        var settings = BundleSettings()
        settings.on = [BundleSource(id: "jira@tracker.example", name: "Jira")]
        try h.model.store.save(settings)
        h.model.reload()
        #expect(members(h, .bundle("praca", "jira@tracker.example")).sorted() == ["j4", "j5"])
    }

    @Test func aNarrowWindowShowsTheListWhenABundleIsNext() throws {
        let h = try harness()
        h.model.setNarrow(true)
        h.model.open(ThreadKey("praca", "gh6"), byUser: false)
        #expect(h.model.threadInFront)
        h.model.open(github, byUser: false)
        #expect(!h.model.threadInFront && h.model.shownBundle?.messageCount == 5)
    }

    @Test func aMarkedBundleIsNotReportedAsSpam() throws {
        let h = try harness()
        h.model.open(github, byUser: false)
        h.press("x!")
        #expect(members(h, github).count == 5)
    }

    @Test func notNowIsRemembered() throws {
        let h = try harness(bundle: false)
        let id = try #require(h.model.bundleOffer?.source.id)
        h.model.answerOffer(.later)
        h.model.go(to: .inbox)
        #expect(h.model.bundleOffer?.source.id != id)
        #expect(try h.model.store.bundleSettings().later[id] != nil)
    }

    @Test func spaceAndArrowsOpenAndCloseWithoutReading() throws {
        let h = try harness()
        h.model.open(github, byUser: false)
        #expect(h.model.messages.isEmpty && h.model.current == nil)
        h.press(" ")
        #expect(h.rows.contains("gh1") && h.model.isBundled(ThreadKey("praca", "gh1")))
        h.model.handle(.down)
        #expect(h.cursor == "gh1")
        h.model.handle(.left)
        #expect(h.model.cursor == github && !h.rows.contains("gh1"))
        h.model.handle(.right)
        #expect(h.rows.contains("gh1"))
        h.model.handle(.enter)
        #expect(!h.rows.contains("gh1") && !h.model.threadInFront)
        #expect(!h.readRequests.contains(.markReadLater(github)))
    }

    @Test func oneKeyArchivesTheWholeBundleAndUndoBringsItBack() throws {
        let h = try harness()
        let before = h.rows
        h.model.open(github, byUser: false)
        h.press("e")
        #expect(h.model.toast?.text == h.model.text.archived(5))
        #expect(!h.rows.contains(github.threadID) && h.model.habit == nil)
        h.press("z")
        #expect(h.rows == before && h.model.cursor == github)
    }

    @Test func oneKeyMarksTheWholeBundleReadAndBack() throws {
        let h = try harness()
        h.model.open(github, byUser: false)
        h.press("u")
        #expect(h.model.bundles[github]?.threads.contains(where: \.unread) == false)
        h.press("z")
        #expect(h.model.bundles[github]?.threads.filter(\.unread).count == 3)
    }

    @Test func countsAndArchivingReachPastTheLoadedPage() throws {
        let h = try harness()
        for index in 0..<80 { try save(h, "many\(index)", ago: 10_000 + Double(index)) }
        h.model.reload()
        #expect(members(h, github).count == 85)
        // What is not folded away is all there.
        #expect(h.rows.contains("t8") && !h.model.hasMore)
        h.model.open(github, byUser: false)
        h.press("e")
        #expect(try !h.model.store.threads(.inbox, limit: 500).contains { $0.threadID.hasPrefix("many") })
        h.press("z")
        #expect(members(h, github).count == 85)
    }

    @Test func searchIsFlatAndSidebarCountsDoNotChange() throws {
        let plain = try harness(bundle: false), h = try harness()
        #expect(h.model.mailboxRows.map(\.count) == plain.model.mailboxRows.map(\.count))
        h.model.startSearch("Build")
        #expect(!h.model.threads.contains { $0.key.isBundle } && h.rows.contains("ci1"))
    }

    @Test func bundlesStayWithinTheirSplit() throws {
        let h = try harness()
        try h.model.store.save(Split(id: "builds", name: "Builds", conditions: [Condition(.subject, "Build 8")]))
        h.model.reload()
        h.model.go(to: .split("builds"))
        #expect(members(h, ci).count == 5 && h.model.bundles[github] == nil)
        h.model.go(to: .split(Split.rest))
        #expect(h.model.bundles[ci] == nil && members(h, github).count == 5)
    }

    @Test func revealOpensTheBundle() throws {
        let h = try harness()
        h.model.reveal(ThreadKey("praca", "gh3"))
        #expect(h.cursor == "gh3" && h.model.isBundled(ThreadKey("praca", "gh3")))
    }

    @Test func theKeyBundlesASenderAndStops() throws {
        let h = try harness(bundle: false)
        h.model.open(ThreadKey("praca", "gh2"), byUser: false)
        h.press("b")
        #expect(h.model.cursor == github && members(h, github).count == 5)
        h.press("b")
        #expect(h.cursor != github.threadID && h.rows.contains("gh2"))
        #expect(try h.model.store.bundleSettings().never == ["github:acme/web"])
    }

    @Test func aPersonCannotBeBundled() throws {
        let h = try harness(bundle: false)
        h.model.open(ThreadKey("praca", "t8"), byUser: false)
        h.press("b")
        #expect(h.model.toast?.text == h.model.text.cannotBundle)
        #expect(try h.model.store.bundleSettings().on.isEmpty)
    }

    @Test func aBusySenderIsOfferedAndNeverMeansNever() throws {
        let h = try harness(bundle: false)
        let offer = try #require(h.model.bundleOffer)
        #expect(h.model.shownOffer?.id == "bundle:" + offer.source.id)
        h.model.answerOffer(.never)
        // The next one waits for the list to be looked at again.
        #expect(h.model.bundleOffer == nil)
        h.model.go(to: .inbox)
        #expect(h.model.bundleOffer?.source != offer.source)
        h.model.answerOffer(.yes)
        #expect(h.model.threads.filter(\.key.isBundle).count == 1)
    }
}
