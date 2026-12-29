import Foundation
import Testing
@testable import MailCore

struct OAuthConfigTests {
    private func read(_ json: String) throws -> OAuthClientConfig {
        try JSONDecoder().decode(OAuthClientConfig.self, from: Data(json.utf8))
    }

    @Test func readsTheShortFileAndTheDownloadedOne() throws {
        let short = try read(#"{"client_id": "a", "client_secret": "b"}"#)
        let downloaded = try read(#"{"installed": {"client_id": "a", "project_id": "p", "client_secret": "b", "redirect_uris": ["http://localhost"]}}"#)
        #expect(short.clientID == "a" && short.clientSecret == "b")
        #expect(downloaded.clientID == "a" && downloaded.clientSecret == "b")
    }

    @Test func refusesAWebClient() {
        #expect(throws: (any Error).self) { try read(#"{"web": {"client_id": "a", "client_secret": "b"}}"#) }
    }
}
