import Foundation
import Testing
@testable import MailCore

private final class Google: HTTPTransport, @unchecked Sendable {
    var scope: String? = "openid https://www.googleapis.com/auth/userinfo.email https://www.googleapis.com/auth/directory.readonly"
    var email = "ja@example.com"
    var refreshToken: String? = "photo-token"
    var tokenError: String?
    var directoryStatus = 200
    var directoryError = ""
    var pages = [
        #"{"people":[{"emailAddresses":[{"value":"Ala@Example.com"},{"value":"a@example.com"}],"photos":[{"url":"https://lh3.googleusercontent.com/ala=s100"}]}],"nextPageToken":"2"}"#,
        #"{"people":[{"emailAddresses":[{"value":"bez@example.com"}],"photos":[{"url":"https://lh3.googleusercontent.com/x=s100","default":true}]},{"emailAddresses":[{"value":"zly@example.com"}],"photos":[{"url":"https://evilgoogleusercontent.com/z"}]},{"emailAddresses":[{"value":"ola@example.com"}],"photos":[{"url":"https://lh3.googleusercontent.com/ola=s100"}]}]}"#,
    ]
    var imageStatus = 200
    var imageSize = 10
    var asked: [HTTPRequest] = []

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        asked.append(request)
        switch request.url.host {
        case "oauth2.googleapis.com":
            if let tokenError { return HTTPResponse(status: 400, body: Data(tokenError.utf8)) }
            var body: [String: Any] = ["access_token": "access", "expires_in": 3600]
            body["scope"] = scope
            body["refresh_token"] = refreshToken
            let claims = OAuth.base64URL(Data(#"{"email":"\#(email)"}"#.utf8))
            body["id_token"] = "header.\(claims).signature"
            return HTTPResponse(status: 200, body: try JSONSerialization.data(withJSONObject: body))
        case "people.googleapis.com":
            guard directoryStatus == 200 else {
                return HTTPResponse(status: directoryStatus, body: Data(directoryError.utf8))
            }
            let second = request.url.query?.contains("pageToken=2") == true
            return HTTPResponse(status: 200, body: Data(pages[second ? 1 : 0].utf8))
        default:
            return HTTPResponse(status: imageStatus, body: Data(count: imageSize))
        }
    }

    var images: [String] { asked.map(\.url.absoluteString).filter { $0.contains("lh3.") } }
}

/// A token store that says what was done to it.
private final class Recorded: TokenStore, @unchecked Sendable {
    private let store = MemoryTokenStore()
    var calls: [String] = []
    func refreshToken(_ accountID: String) -> String? { store.refreshToken(accountID) }
    func save(_ token: String, for accountID: String) {
        calls.append("save")
        store.save(token, for: accountID)
    }
    func delete(_ accountID: String) {
        calls.append("delete")
        store.delete(accountID)
    }
}

private final class Clock: @unchecked Sendable {
    var date = Date()
}

private struct Rig {
    let web = Google()
    let tokens = Recorded()
    let clock = Clock()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let oauth: OAuth
    let store: PhotoStore

    init(room: Int = 1_000_000) {
        oauth = OAuth(config: OAuthClientConfig(clientID: "id", clientSecret: "secret"), transport: web)
        let clock = clock
        store = PhotoStore(directory: folder, api: web, images: web, tokens: tokens, room: room, now: { clock.date })
    }

    func enable(_ account: String = "ja@example.com", query: [String: String]? = nil) async -> PhotoProblem? {
        let attempt = oauth.directoryRequest(redirectURI: "http://127.0.0.1:1/callback", loginHint: account)
        do {
            try await store.enable(account, oauth: oauth, redirect: query ?? ["state": attempt.state, "code": "c"],
                                   for: attempt)
            return nil
        } catch {
            return error as? PhotoProblem
        }
    }

    var files: [String] {
        (FileManager.default.enumerator(atPath: folder.path)?.allObjects as? [String] ?? []).filter { $0.contains("/") }
    }
}

struct PhotoTests {
    private func query(_ url: URL) -> [String: String] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
    }

    @Test func theSignInAsksForWhatItDidAndPhotosAskApart() {
        let rig = Rig()
        let login = query(rig.oauth.authorizationRequest(redirectURI: "x").url)
        #expect(login["scope"] == "https://www.googleapis.com/auth/gmail.modify")
        #expect(login["include_granted_scopes"] == nil)
        let photos = query(rig.oauth.directoryRequest(redirectURI: "x", loginHint: "ja@example.com").url)
        #expect(photos["scope"] == "openid email https://www.googleapis.com/auth/directory.readonly")
        #expect(photos["include_granted_scopes"] == "true")
        #expect(photos["login_hint"] == "ja@example.com")
    }

    @Test func noRefusalTouchesAnyToken() async {
        let cases: [(PhotoProblem, (Google) -> Void)] = [
            (.refused, { $0.scope = "openid https://www.googleapis.com/auth/gmail.modify" }),
            (.refused, { $0.scope = nil }),
            (.wrongAccount, { $0.email = "inny@example.com" }),
            (.apiDisabled, { $0.directoryStatus = 403
                $0.directoryError = #"{"error":{"status":"PERMISSION_DENIED","details":[{"reason":"SERVICE_DISABLED"}]}}"# }),
            (.consumer, { $0.directoryStatus = 400
                $0.directoryError = #"{"error":{"status":"FAILED_PRECONDITION","message":"Must be a G Suite domain user."}}"# }),
            (.noDirectory, { $0.directoryStatus = 403; $0.directoryError = #"{"error":{"status":"PERMISSION_DENIED"}}"# }),
        ]
        for (expected, break_) in cases {
            let rig = Rig()
            break_(rig.web)
            #expect(await rig.enable() == expected)
            #expect(rig.tokens.refreshToken("ja@example.com") == nil)
            #expect(!rig.store.isOn("ja@example.com"))
        }
        let rig = Rig()
        #expect(await rig.enable(query: ["error": "access_denied", "state": "wrong"]) == .refused)
        let attempt = rig.oauth.directoryRequest(redirectURI: "x", loginHint: "ja@example.com")
        for (error, expected) in [("access_denied", PhotoProblem.refused), ("admin_policy_enforced", .blocked)] {
            await #expect(throws: expected) {
                try await rig.store.enable("ja@example.com", oauth: rig.oauth,
                                           redirect: ["state": attempt.state, "error": error], for: attempt)
            }
        }
        #expect(rig.web.asked.isEmpty)
        #expect(await rig.enable("ja@gmail.com") == .consumer)
        #expect(rig.web.asked.isEmpty)
        #expect(rig.tokens.refreshToken("ja@example.com") == nil)
    }

    @Test func aBadSecondConsentKeepsTheWorkingPermission() async {
        let failures: [(Google) -> Void] = [
            { $0.scope = "openid https://www.googleapis.com/auth/gmail.modify" },
            { $0.scope = nil },
            { $0.refreshToken = nil },
            { $0.email = "inny@example.com" },
            { $0.directoryStatus = 403 },
            { $0.tokenError = #"{"error":"invalid_grant"}"# },
        ]
        for failure in failures {
            let rig = Rig()
            #expect(await rig.enable() == nil)
            #expect(await rig.store.photo("ja@example.com", "ala@example.com") != nil)
            rig.web.refreshToken = "weaker"
            failure(rig.web)
            _ = await rig.enable()
            _ = await rig.enable(query: ["error": "access_denied"])
            #expect(rig.tokens.calls == ["save"])
            #expect(rig.tokens.refreshToken("ja@example.com") == "photo-token")
            #expect(rig.store.isOn("ja@example.com"))
            #expect(await rig.store.photo("ja@example.com", "ala@example.com") != nil)
        }
    }

    @Test func picturesComeFromGooglesHostsAndStayOnDisk() async throws {
        let rig = Rig()
        #expect(await rig.enable() == nil)
        #expect(rig.tokens.refreshToken("ja@example.com") == "photo-token")
        #expect(await rig.store.photo("ja@example.com", "ALA@example.com") != nil)
        #expect(await rig.store.photo("ja@example.com", "a@example.com") != nil)
        #expect(await rig.store.photo("ja@example.com", "ola@example.com") != nil)
        #expect(await rig.store.photo("ja@example.com", "bez@example.com") == nil)
        #expect(await rig.store.photo("ja@example.com", "zly@example.com") == nil)
        #expect(await rig.store.photo("ja@example.com", "../../etc/passwd") == nil)
        #expect(rig.web.images == ["https://lh3.googleusercontent.com/ala=s96-c", "https://lh3.googleusercontent.com/ola=s96-c"])
        #expect(rig.web.asked.filter { $0.url.host == "lh3.googleusercontent.com" }.allSatisfy { $0.headers.isEmpty })

        // Expired pictures are asked for again; a redirect is not followed and not kept.
        rig.clock.date += 8 * 86_400
        rig.web.imageStatus = 302
        #expect(await rig.store.photo("ja@example.com", "ala@example.com") == nil)
        try await rig.store.remove("ja@example.com")
        #expect(rig.files.isEmpty)
        #expect(rig.tokens.refreshToken("ja@example.com") == nil)
    }

    @Test func onlyHttpsPhotoHostsAreAllowed() {
        for bad in ["http://lh3.googleusercontent.com/a", "https://evilgoogleusercontent.com/a",
                    "https://lh3.googleusercontent.com.evil.example/a", "https://u@lh3.googleusercontent.com/a",
                    "https://lh3.googleusercontent.com:8443/a", "file:///etc/passwd"] {
            #expect(PhotoStore.allowed(bad) == nil, "\(bad)")
        }
        #expect(PhotoStore.allowed("https://lh3.googleusercontent.com/a/s100/p.jpg")?.query == "sz=96")
    }

    @Test func largeOnesAreDroppedAndTheFolderIsCapped() async {
        let rig = Rig(room: 150)
        #expect(await rig.enable() == nil)
        rig.web.imageSize = 100
        #expect(await rig.store.photo("ja@example.com", "ala@example.com") != nil)
        rig.clock.date += 60
        #expect(await rig.store.photo("ja@example.com", "ola@example.com") != nil)
        #expect(rig.files.filter { !$0.hasSuffix("index.json") }.count == 1)
        rig.web.imageSize = PhotoStore.largest + 1
        #expect(await rig.store.photo("ja@example.com", "ala@example.com") == nil)
    }

    @Test func theListIsReadOnceADayAndALostPermissionIsSaid() async {
        let rig = Rig()
        #expect(await rig.enable() == nil)
        #expect(await rig.store.refresh("ja@example.com", oauth: rig.oauth) == .unchanged)
        rig.clock.date += 90_000
        #expect(await rig.store.refresh("ja@example.com", oauth: rig.oauth) == .updated)
        rig.clock.date += 90_000
        rig.web.tokenError = #"{"error":"invalid_grant"}"#
        #expect(await rig.store.refresh("ja@example.com", oauth: rig.oauth) == .failed(.expired))
        // Not again after every sync.
        #expect(await rig.store.refresh("ja@example.com", oauth: rig.oauth) == .unchanged)
    }
}
