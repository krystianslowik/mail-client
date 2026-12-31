import Foundation
import Testing
import MailCore
@testable import MailUI

@MainActor
struct SendCheckTests {
    private let model: MailModel

    init() throws {
        model = MailModel(store: try DemoMail.store(now: Date()))
        model.reload()
    }

    private func questions(_ draft: Draft) -> [String] {
        model.sendConcerns(draft, body: draft.body).map(\.question)
    }

    private var account: String { model.accounts[0].id }

    /// A thread with two people of one company, and a reply to it.
    private func reply(to: [String]) throws -> Draft {
        let message = Message(id: "c1", threadID: "c1", date: Date(), subject: "Umowa", snippet: "",
                              labelIDs: ["INBOX"], participants: [.from: [Address(name: "", email: "ala@acme.example")],
                                                                 .to: [Address(name: "", email: model.accounts[0].email)]],
                              bodyText: "Cześć")
        try model.store.save(account, message)
        return Draft(accountID: account, threadID: "c1", to: to.map { Address(name: "", email: $0) },
                     body: "ok", inReplyTo: "<c1@acme.example>")
    }

    @Test func whatATemplateLeftInBracketsIsAskedAbout() {
        let to = [Address(name: "", email: "a@acme.example")]
        let draft = Draft(accountID: account, to: to, subject: "Spotkanie [data]",
                          body: "Cześć [imię], [1] [x] [sic] [tu](https://example.com)\n> [cytat]")
        #expect(questions(draft) == [model.text.unfilled("[data], [imię]")])
        #expect(questions(Draft(accountID: account, to: to, subject: "[EXT] x", body: "ok", quote: "> y")).isEmpty)
    }

    @Test func aReplyAsksOnlyAboutACompanyThatIsNewToTheThread() throws {
        #expect(questions(try reply(to: ["ala@acme.example", "jan@mail.acme.example", "kto@gmail.com"])).isEmpty)
        #expect(questions(try reply(to: ["ala@acme.example", "ewa@beta.example"]))
                == [model.text.newToThread("beta.example")])
    }

    @Test func aForwardAsksWhenItLeavesTheCompany() {
        let quote = "---------- Forwarded message ----------\nFrom: Ala <ala@acme.example>\nSubject: x\n\ntekst"
        func forward(_ to: String) -> Draft {
            Draft(accountID: account, to: [Address(name: "", email: to)], quote: quote)
        }
        #expect(questions(forward("jan@acme.example")).isEmpty)
        #expect(questions(forward("ewa@beta.example")) == [model.text.forwardOutside("beta.example")])
    }

    @Test func aNewMessageAsksAboutTwoCompanies() {
        let draft = Draft(accountID: account, to: ["a@acme.example", "b@beta.example"].map { Address(name: "", email: $0) })
        #expect(questions(draft) == [model.text.severalCompanies("acme.example, beta.example")])
    }

    @Test func whatAnAgentAddedIsAskedAboutOnceAndWaits() throws {
        model.compose()
        model.edit(.to, "ala@acme.example")
        model.edit(.subject, "Umowa")
        let id = try #require(model.composer?.draft.id)
        model.send()
        #expect(model.composer == nil)
        model.compose()
        model.edit(.to, "ala@acme.example")
        model.edit(.subject, "Druga")
        let second = try #require(model.composer?.draft.id)
        #expect(second != id)
        try model.store.noteAgentRecipients(second, ["ala@acme.example"])
        model.send()
        #expect(model.overlay == .sendCheck && model.composer != nil)
        #expect(model.overlayTitle == model.text.agentAdded("ala@acme.example"))
        model.handle(.character("2"))
        #expect(model.overlay == nil && model.composer == nil)
    }
}
