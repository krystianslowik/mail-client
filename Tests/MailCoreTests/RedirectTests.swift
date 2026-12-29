import Foundation
import Testing
@testable import MailCore

/// The delegate method is optional: a wrong signature would compile and follow redirects.
struct RedirectTests {
    @Test func bareTransportStaysPut() async throws {
        let server = try LocalServer(port: 0, host: "127.0.0.1") { _, path, _, _ in
            path == "/a" ? HTTPResponse(status: 302, headers: ["Location": "/b"]) : HTTPResponse(status: 200)
        }
        defer { server.stop() }
        let url = URL(string: "http://127.0.0.1:\(server.port)/a")!
        let response = try await URLSessionTransport(followsRedirects: false)
            .send(HTTPRequest(method: "POST", url: url, body: Data("x".utf8)))
        #expect(response.status == 302)
    }
}
