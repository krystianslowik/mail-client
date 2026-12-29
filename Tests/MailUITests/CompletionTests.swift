import Foundation
import Testing
import MailCore
@testable import MailUI

@MainActor
struct CompletionTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func model() throws -> MailModel {
        let store = try MailStore()
        try store.addAccount(id: "me@example.com", email: "me@example.com")
        func message(_ id: String, _ labels: Set<String>, from: Address, to: [Address], days: Double = 1) -> Message {
            Message(id: id, threadID: id, date: now.addingTimeInterval(-days * 86400), subject: "s", snippet: "s",
                    labelIDs: labels, participants: [.from: [from], .to: to], bodyText: "x")
        }
        let me = Address(email: "me@example.com")
        let ola = Address(name: "Ola Żak", email: "ola.zak@example.com")
        let olek = Address(name: "Olek", email: "olek@example.com")
        try store.save("me@example.com", message("1", ["SENT"], from: me, to: [ola], days: 300))
        for index in 2...9 {
            try store.save("me@example.com", message("\(index)", ["INBOX"], from: olek, to: [me]))
        }
        try store.save("me@example.com", message("10", ["SPAM"], from: Address(name: "Ola", email: "ola@spam.example"), to: [me]))
        try store.save("me@example.com", message("11", ["DRAFT"], from: me, to: [Address(email: "olx@typo.example")]))
        let model = MailModel(store: store, now: { [now] in now })
        model.reload()
        model.compose()
        return model
    }

    private func emails(_ model: MailModel) -> [String] { model.composer?.completion?.rows.map(\.email) ?? [] }

    @Test func peopleWrittenToComeFirstAndSpamNever() throws {
        let model = try model()
        model.complete(.to, "ol", taken: [])
        #expect(emails(model) == ["ola.zak@example.com", "olek@example.com"])
        #expect(model.composer?.completion?.selected == 0)
    }

    @Test func matchesNamePartsWithoutDiacritics() throws {
        let model = try model()
        model.complete(.to, "zak", taken: [])
        #expect(emails(model) == ["ola.zak@example.com"])
        model.complete(.to, "ola z", taken: [])
        #expect(emails(model) == ["ola.zak@example.com"])
        model.complete(.to, "me", taken: [])
        #expect(emails(model).isEmpty)
        model.complete(.to, "ol", taken: ["ola.zak@example.com"])
        #expect(emails(model) == ["olek@example.com"])
    }

    @Test func escapeClosesOnlyTheList() throws {
        let model = try model()
        model.complete(.to, "ol", taken: [])
        #expect(model.moveCompletion(1) && model.composer?.completion?.selected == 1)
        #expect(model.moveCompletion(1) && model.composer?.completion?.selected == 0)
        #expect(model.handle(.escape, typing: true))
        #expect(model.composer != nil && model.composer?.completion == nil)
        #expect(!model.moveCompletion(1))
        model.handle(.escape, typing: true)
        #expect(model.composer == nil)
    }

    @Test func aFinishedAddressIsNotReplacedByEnter() throws {
        let model = try model()
        model.complete(.to, "ola.zak@example.co", taken: [])
        #expect(emails(model) == ["ola.zak@example.com"])
        #expect(model.takeCompletion() == nil)
        model.complete(.to, "ola.zak@example.com", taken: [])
        #expect(model.takeCompletion()?.email == "ola.zak@example.com")
        #expect(model.composer?.completion == nil)
    }

    @Test func takingReplacesWhatWasTyped() {
        var field = Recipients()
        field.type("zle, ol")
        #expect(field.query == "ol")
        field.take(Address(name: "Ola", email: "ola@example.com"))
        #expect(field.pills.map(\.email) == ["ola@example.com"] && field.typed == "zle")
    }

    @Test func aNameCannotAddARecipient() {
        #expect(Address.plainName("A\nevil@example.com\u{202E}") == "A evil@example.com")
    }
}
