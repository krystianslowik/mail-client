import Foundation
import Testing
@testable import MailCore

struct TidyTests {
    private let gmail = FakeGmail(), store: MailStore, now = Date()

    init() throws {
        store = try MailStore()
        try store.addAccount(id: "me", email: "me@example.com")
    }

    private func sync() async throws {
        try await SyncEngine(accountID: "me", store: store, client: GmailClient(transport: gmail, tokens: StaticToken(), sleep: { _ in })).sync()
    }

    private func add(_ id: String, days: Double, from: String = "ola@klient.example", _ body: String = "Hej", labels: Set<String> = ["INBOX"]) throws {
        try store.save("me", Message(id: id, threadID: id, date: now.addingTimeInterval(-days * 86_400), labelIDs: labels,
                                     participants: [.from: [Address(email: from)], .to: [Address(email: "me@example.com")]], bodyText: body))
    }

    private func old(machines: Bool = false) throws -> [String] {
        try store.tidyKeys(before: now.addingTimeInterval(-7 * 86_400), keeping: store.looseEnds(now: now), machines: machines).map(\.threadID)
    }

    @Test func aLargeCleanUpGoesOutInOneCallAndItsEchoCostsNothing() async throws {
        for i in 1...30 { gmail.deliver(.init(id: "m\(i)", thread: "t\(i)")) }
        try await sync()
        let changes = try store.tidy((1...30).map { ThreadKey("me", "t\($0)") }, batch: "b")
        #expect(changes.count == 30)
        gmail.requests = []
        try await sync()
        #expect(gmail.batches == [30])
        #expect(gmail.mail.values.allSatisfy { !$0.labels.contains("INBOX") })
        #expect(try store.pendingChanges("me").isEmpty && store.inboxSize() == 0)
        // Neither this sync nor the next asks about each message.
        #expect(gmail.requests.filter { $0.contains("/messages/m") }.isEmpty)
        // And back.
        try store.untidy(changes)
        #expect(try store.inboxSize() == 30)
        try await sync()
        #expect(gmail.mail.values.allSatisfy { $0.labels.contains("INBOX") })
    }

    @Test func aChangeMadeElsewhereIsStillSeen() async throws {
        for i in 1...20 { gmail.deliver(.init(id: "m\(i)", thread: "t\(i)")) }
        try await sync()
        _ = try store.tidy((1...20).map { ThreadKey("me", "t\($0)") }, batch: "b")
        try await sync()
        gmail.relabel("m3", ["INBOX", "STARRED"])
        try await sync()
        #expect(try store.message("me", "m3")?.labelIDs == ["INBOX", "STARRED"])
    }

    @Test func whatMattersStays() throws {
        try add("old", days: 20)
        try add("new", days: 2)
        try add("star", days: 20, labels: ["INBOX", "STARRED"])
        try add("asked", days: 20, "Czy to pasuje?")
        try add("wait", days: 20)
        try store.setFollowUp(ThreadKey("me", "wait"), .workingDays(5), now: now)
        #expect(try old() == ["old"])
    }

    @Test func byAgeOnlyMachinesGo() async throws {
        try add("person", days: 20)
        try add("shop", days: 20, from: "noreply@sklep.example")
        #expect(try old(machines: true) == ["shop"])
        #expect(try !store.tidyByAge("me", now: now))
        var settings = TidySettings()
        settings.days = 7
        try store.save(settings)
        #expect(try store.tidyByAge("me", now: now))
        #expect(try store.threads(.inbox).map(\.threadID) == ["person"])
        #expect(try store.history(ThreadKey("me", "shop")).map(\.source) == [.tidy])
        #expect(try !store.tidyByAge("me", now: now))
    }

    @Test func sendersAreCountedTheMostFirst() throws {
        for i in 1...3 { try add("a\(i)", days: 1, from: "noreply@sklep.example") }
        for i in 1...2 { try add("b\(i)", days: 1) }
        try add("c", days: 1, from: "raz@x.example")
        #expect(try store.inboxSenders().map(\.threads) == [3, 2])
        #expect(try store.tidyKeys(from: "NoReply@sklep.example", keeping: []).count == 3)
    }
}
