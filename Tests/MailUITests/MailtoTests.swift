import Foundation
import Testing
import MailCore
@testable import MailUI

@MainActor
struct MailtoTests {
    private func parse(_ text: String) throws -> Mailto { try #require(URL(string: text).flatMap(Mailto.init)) }

    @Test func readsTheFiveFields() throws {
        let link = try parse("MAILTO:ala@example.com,ola%40example.com?CC=c@example.com&bcc=b@example.com"
            + "&to=d@example.com&subject=Za%C5%BC%C3%B3%C5%82%C4%87%20a%26b+c&body=raz%0D%0Adwa&subject=other")
        #expect(link.to.map(\.email) == ["ala@example.com", "ola@example.com", "d@example.com"])
        #expect(link.cc.map(\.email) == ["c@example.com"] && link.bcc.map(\.email) == ["b@example.com"])
        #expect(link.subject == "Zażółć a&b+c")
        #expect(link.body == "raz\ndwa")
    }

    @Test func dropsEverythingElse() throws {
        let link = try parse("mailto:a@example.com?attach=/etc/passwd&attachment=x&from=z@example.com&body=%00x")
        #expect(link == (try parse("mailto:a@example.com?body=x")))
        #expect(try parse("mailto:?subject=%0AInjected%3A%20x").subject == "Injected: x")
        #expect(URL(string: "https://example.com").flatMap(Mailto.init) == nil)
    }

    @Test func opensTheComposerAndSendsNothing() throws {
        let h = try Harness()
        h.model.compose(link: try #require(URL(string: "mailto:a@example.com?bcc=b@example.com&body=hej")))
        let composer = try #require(h.model.composer)
        #expect(!composer.inline && composer.to == "a@example.com" && composer.bcc == "b@example.com")
        #expect(composer.body.hasPrefix("hej"))
        #expect(!h.effects.contains { if case .sendDue = $0 { true } else { false } })
        // Untouched, it leaves no draft behind.
        h.model.handle(.escape, typing: true)
        #expect(try h.model.store.drafts().isEmpty)
    }
}
