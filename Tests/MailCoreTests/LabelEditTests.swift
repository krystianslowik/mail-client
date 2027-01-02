import Foundation
import Testing
@testable import MailCore

struct LabelEditTests {
    private let gmail = FakeGmail(), store: MailStore

    init() throws {
        store = try MailStore()
        try store.addAccount(id: "me", email: "me@example.com")
    }

    private var client: GmailClient { GmailClient(transport: gmail, tokens: StaticToken(), sleep: { _ in }) }
    private func sync() async throws { try await SyncEngine(accountID: "me", store: store, client: client).sync() }

    @Test func aDeletedLabelLeavesTheMailAndStaysAway() async throws {
        let made = try await client.createLabel("Projekt")
        for i in 1...5 { gmail.deliver(.init(id: "m\(i)", thread: "t\(i)", labels: ["INBOX", made.id])) }
        try await sync()
        #expect(try store.threadCount(named: "projekt") == 5)
        let ref = try #require(try store.labelRefs(named: "Projekt").first)
        // A change still on its way to the server.
        _ = try store.apply("me", messageIDs: ["m1"], remove: [made.id])
        try await client.deleteLabel(ref.id)
        while try store.dropLabel(ref, limit: 2) {}
        #expect(try store.labelRefs(named: "Projekt").isEmpty && store.pendingChanges("me").isEmpty)
        #expect(try store.inboxSize() == 5)
        try await sync()
        #expect(try store.labelRefs(named: "Projekt").isEmpty)
        // Gone elsewhere already is as good.
        try await client.deleteLabel(ref.id)
    }

    @Test func aNewNameHoldsAfterASync() async throws {
        let made = try await client.createLabel("Projekt")
        try await sync()
        let ref = try #require(try store.labelRefs(named: "Projekt").first)
        try await client.renameLabel(made.id, to: "Klienci")
        try store.renameLabel(ref, to: "Klienci")
        try await sync()
        #expect(try store.labelRefs(named: "Klienci").map(\.id) == [made.id])
    }

    @Test func rulesAndSplitsFollowTheName() throws {
        try store.save(Rule(id: "r", name: "r", conditions: [Condition(.label, "praca/Acme")], actions: [RuleAction(.addLabel, "Praca")]))
        try store.save(Rule(id: "o", name: "o", conditions: [Condition(.subject, "praca")], actions: [RuleAction(.addLabel, "Pracownia")]))
        try store.save(Split(id: "s", name: "s", conditions: [Condition(.label, "praca")]))
        try store.followRename(from: "praca", to: "Robota")
        let rule = try #require(try store.rules().first { $0.id == "r" })
        #expect(rule.conditions[0].value == "Robota/Acme" && rule.actions[0].value == "Robota")
        #expect(try store.rules().first { $0.id == "o" }?.actions[0].value == "Pracownia")
        #expect(try store.splits()[0].conditions[0].value == "Robota")
    }

    @Test func aRuleThatWouldMakeItAgainGoesOff() throws {
        try store.save(Rule(id: "r", name: "r", conditions: [Condition(.subject, "x")], actions: [RuleAction(.moveToFolder, "Faktury")]))
        try store.save(Rule(id: "o", name: "o", conditions: [Condition(.subject, "x")], actions: [RuleAction(.archive)]))
        #expect(try store.switchOffRules(using: "faktury") == 1)
        #expect(try store.rules().filter(\.enabled).map(\.id) == ["o"])
    }

    @Test func aFolderThatHoldsMailIsNotForThis() throws {
        try store.addAccount(id: "imap", email: "ja@imap.example", kind: .imap)
        try store.saveLabels("me", [MailLabel(id: "L1", name: "Faktury", isSystem: false, kind: .label),
                                    MailLabel(id: "L2", name: "Inne", isSystem: false, kind: .label)])
        try store.saveLabels("imap", [MailLabel(id: "f", name: "Faktury", isSystem: false, kind: .folder)])
        try store.addLabel("imap", .local("Pilne", kind: .label))
        #expect(try !store.canEditLabel("Faktury"))
        #expect(try store.canEditLabel("Inne") && store.canEditLabel("Pilne") && !store.canEditLabel("INBOX"))
    }
}
