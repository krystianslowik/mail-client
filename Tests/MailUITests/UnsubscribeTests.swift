import Foundation
import Testing
import MailCore
@testable import MailUI

struct UnsubscribeLinkTests {
    @Test func onlyHTTPSAndMailto() throws {
        let links = try #require(UnsubscribeLinks("<http://example.org/u>, <javascript:x>,\r\n <https://example.org/u?a=1,2&\r\n b=3>, <mailto:out@example.org?subject=unsubscribe%20me&body=a+b&bcc=x@example.org>"))
        #expect(links.web?.absoluteString == "https://example.org/u?a=1,2&b=3")
        let letter = try #require(links.mail.flatMap(UnsubscribeLinks.letter))
        #expect(letter == ("out@example.org", "unsubscribe me", "a+b"))
    }

    @Test(arguments: ["", "https://example.org/bare", "<http://example.org>", "<https://localhost/x>",
                      "<https://192.168.1.1/x>", "<https://[::1]/x>", "<https://router.local/x>",
                      "<https://a@example.org/x>", "<file:///etc/passwd>", "<mailto:a@example.org,b@example.org>"])
    func refused(_ header: String) {
        #expect(UnsubscribeLinks(header) == nil)
    }

    @Test func oneClickCarriesNothingButTheForm() async throws {
        final class Spy: HTTPTransport, @unchecked Sendable {
            var sent: [HTTPRequest] = []
            var status = 200
            func send(_ request: HTTPRequest) async throws -> HTTPResponse {
                sent.append(request)
                return HTTPResponse(status: status)
            }
        }
        let spy = Spy()
        try await UnsubscribeLinks.oneClick(URL(string: "https://example.org/u")!, transport: spy)
        #expect(spy.sent.map(\.method) == ["POST"])
        #expect(spy.sent[0].headers == ["Content-Type": "application/x-www-form-urlencoded"])
        #expect(spy.sent[0].body == Data("List-Unsubscribe=One-Click".utf8))
        spy.status = 302
        await #expect(throws: URLError.self) {
            try await UnsubscribeLinks.oneClick(URL(string: "https://example.org/u")!, transport: spy)
        }
        await #expect(throws: URLError.self) {
            try await UnsubscribeLinks.oneClick(URL(string: "http://example.org/u")!, transport: spy)
        }
        #expect(spy.sent.count == 2)
    }
}

@MainActor
struct UnsubscribingTests {
    let model: MailModel

    init() throws {
        let store = try MailStore()
        try store.addAccount(id: "me", email: "me@example.com")
        try store.save("me", Message(id: "n", threadID: "n", date: Date(), subject: "Nowości", labelIDs: ["INBOX"],
                                     participants: [.from: [Address(name: "Sklep", email: "s@example.org")]],
                                     listUnsubscribe: "<https://example.org/u>, <mailto:out@example.org?subject=stop>",
                                     bodyText: "x"))
        model = MailModel(store: store)
        model.reload()
    }

    @Test func nothingHappensUntilConfirmed() throws {
        var effects: [Effect] = []
        model.onEffect = { effects.append($0) }
        let offer = try #require(model.unsubscribeOffer)
        #expect(offer.sender == "Sklep" && offer.target == "example.org")
        model.confirmUnsubscribe()
        model.askUnsubscribe()
        #expect(model.asksUnsubscribe && effects.isEmpty)
        model.handle(.escape)
        #expect(!model.asksUnsubscribe && effects.isEmpty)
        model.askUnsubscribe()
        model.confirmUnsubscribe()
        #expect(effects == [.checkUnsubscribe(accountID: "me", messageID: "n", offer.links)])
    }

    @Test func oneClickOnlyWhenTheListSaysSo() throws {
        var effects: [Effect] = []
        model.onEffect = { effects.append($0) }
        let links = try #require(model.unsubscribeOffer?.links)
        model.leave(links, post: "List-Unsubscribe=One-Click", from: "me")
        model.leave(links, post: "", from: "me")
        #expect(effects == [.unsubscribe(links.web!), .open(links.web!)])
    }

    @Test func aMailtoListGetsALetterThatIsNotSent() throws {
        let links = try #require(UnsubscribeLinks("<mailto:out@example.org?subject=stop>"))
        model.leave(links, post: "List-Unsubscribe=One-Click", from: "me")
        #expect(model.composer?.to == "out@example.org")
        #expect(model.composer?.subject == "stop")
        #expect(model.composer?.draft.state != .queued)
    }
}
