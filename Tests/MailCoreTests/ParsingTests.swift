import Foundation
import Testing
@testable import MailCore

struct ParsingTests {
    @Test func addressList() {
        let list = MIME.addresses(#""Kurek, Ola" <Ola@Example.com>, bez@example.com, =?UTF-8?B?WmllbGnFhHNrYQ==?= <m@example.com>"#)
        #expect(list == [Address(name: "Kurek, Ola", email: "ola@example.com"), Address(email: "bez@example.com"),
                         Address(name: "Zielińska", email: "m@example.com")])
    }

    @Test func encodedWords() {
        #expect(MIME.decodeWords("=?UTF-8?Q?Za=C5=BC=C3=B3=C5=82=C4=87?= =?UTF-8?Q?_g=C4=99?=") == "Zażółć gę")
        // Foundation on Linux has no ISO-8859-2 decoder. The app ships on macOS only.
        #if os(macOS)
        #expect(MIME.decodeWords("=?ISO-8859-2?Q?=B3?= x") == "ł x")
        #endif
    }

    @Test func htmlOnlyMailStaysSearchable() async throws {
        let html = Data("<style>p{}</style><p>Cze&#39;&nbsp;Marta</p>".utf8).base64EncodedString()
        let json = #"{"id":"m","payload":{"mimeType":"multipart/mixed","parts":[{"mimeType":"text/html","body":{"attachmentId":"big"}},{"partId":"1","mimeType":"application/pdf","filename":"umowa.pdf","body":{"size":10,"attachmentId":"a"}}]}}"#
        let raw = try JSONDecoder().decode(GmailMessage.self, from: Data(json.utf8))
        let message = try await MIME.message(from: raw, includeBody: true) { _ in Data(base64Encoded: html)! }
        #expect(message.bodyText == "Cze' Marta")
        #expect(message.attachments.map(\.filename) == ["umowa.pdf"])
    }

    @Test func authorizationUsesPKCEAndChecksState() async throws {
        let oauth = OAuth(config: .init(clientID: "c", clientSecret: "s"), transport: FakeGmail())
        let attempt = oauth.authorizationRequest(redirectURI: "http://127.0.0.1:1/callback")
        let query = URLComponents(url: attempt.url, resolvingAgainstBaseURL: false)!.queryItems!
        #expect(query.first { $0.name == "code_challenge_method" }?.value == "S256")
        #expect(query.first { $0.name == "scope" }?.value == OAuth.scope)
        await #expect(throws: AuthError.stateMismatch) {
            _ = try await oauth.exchange(redirect: ["state": "other", "code": "x"], for: attempt)
        }
    }

    @Test func loopbackReturnsOnlyTheCallback() async throws {
        let listener = try LoopbackListener()
        let waiting = Task.detached { try listener.waitForRedirect(done: "ok", timeout: 20) }
        let transport = URLSessionTransport()
        let base = "http://127.0.0.1:\(listener.port)"
        let other = try await transport.send(HTTPRequest(url: URL(string: base + "/favicon.ico")!))
        #expect(other.status == 404)
        _ = try await transport.send(HTTPRequest(url: URL(string: base + "/callback?state=s&code=c%2Fd")!))
        #expect(try await waiting.value == ["state": "s", "code": "c/d"])
    }
}

struct NamelessPictureTests {
    @Test func aPictureWithAContentIDNeedsNoName() async throws {
        let json = #"{"id":"m","payload":{"mimeType":"multipart/related","parts":[{"partId":"1","mimeType":"image/png","filename":"","headers":[{"name":"Content-ID","value":"<logo@x>"}],"body":{"size":3,"data":"YWJj"}}]}}"#
        let raw = try JSONDecoder().decode(GmailMessage.self, from: Data(json.utf8))
        let message = try await MIME.message(from: raw, includeBody: true) { _ in Data() }
        #expect(message.attachments.map(\.filename) == ["image.png"])
        #expect(message.attachments.map(\.contentID) == ["logo@x"])
    }
}
