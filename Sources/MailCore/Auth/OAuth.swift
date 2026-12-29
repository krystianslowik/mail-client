import Crypto
import Foundation

public enum AuthError: Error, Equatable {
    /// The refresh token is missing, revoked or expired. Only this account is affected.
    case reauthorizationRequired
    case denied(String)
    case stateMismatch
    case missingScope
    case exchange(Int, String)
}

public struct OAuthClientConfig: Codable, Sendable {
    public var clientID: String
    /// Not confidential for installed apps, but it still stays out of git.
    public var clientSecret: String
    enum CodingKeys: String, CodingKey { case clientID = "client_id", clientSecret = "client_secret" }
    public init(clientID: String, clientSecret: String) {
        self.clientID = clientID
        self.clientSecret = clientSecret
    }

    /// Takes the two fields alone, or the file as Google gives it for a desktop client. A web client's
    /// file is refused: its redirect addresses would not let this app sign in.
    public init(from decoder: any Decoder) throws {
        enum Downloaded: String, CodingKey { case installed }
        var values = try decoder.container(keyedBy: CodingKeys.self)
        let outer = try decoder.container(keyedBy: Downloaded.self)
        if outer.contains(.installed) {
            values = try outer.nestedContainer(keyedBy: CodingKeys.self, forKey: .installed)
        }
        clientID = try values.decode(String.self, forKey: .clientID)
        clientSecret = try values.decode(String.self, forKey: .clientSecret)
    }
}

public struct OAuth: Sendable {
    public static let scope = "https://www.googleapis.com/auth/gmail.modify"
    /// Colleagues' photos. Asked for apart from the sign-in, so that a refusal leaves mail alone.
    public static let directoryScope = "https://www.googleapis.com/auth/directory.readonly"
    let config: OAuthClientConfig
    let transport: any HTTPTransport

    public init(config: OAuthClientConfig, transport: any HTTPTransport) {
        self.config = config
        self.transport = transport
    }

    public struct Attempt: Sendable {
        public let url: URL
        public let state: String
        let verifier: String
        let redirectURI: String
        var required = OAuth.scope
    }

    public func authorizationRequest(redirectURI: String, loginHint: String? = nil) -> Attempt {
        request(redirectURI: redirectURI, loginHint: loginHint, scope: Self.scope)
    }

    /// Incremental authorization for the directory. `openid email` says which account agreed.
    public func directoryRequest(redirectURI: String, loginHint: String) -> Attempt {
        var attempt = request(redirectURI: redirectURI, loginHint: loginHint,
                              scope: "openid email \(Self.directoryScope)", extra: [("include_granted_scopes", "true")])
        attempt.required = Self.directoryScope
        return attempt
    }

    private func request(redirectURI: String, loginHint: String?, scope: String,
                         extra: [(String, String)] = []) -> Attempt {
        let verifier = Self.random(), state = Self.random()
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        var items = [
            ("client_id", config.clientID), ("redirect_uri", redirectURI), ("response_type", "code"),
            ("scope", scope), ("state", state), ("code_challenge", challenge),
            ("code_challenge_method", "S256"), ("access_type", "offline"), ("prompt", "consent"),
        ]
        if let loginHint { items.append(("login_hint", loginHint)) }
        items += extra
        let url = URL(string: "https://accounts.google.com/o/oauth2/v2/auth?" + formEncode(items))!
        return Attempt(url: url, state: state, verifier: verifier, redirectURI: redirectURI)
    }

    public struct Tokens: Sendable {
        public var access: String
        public var refresh: String?
        public var expires: Date
        var identity: String? = nil
    }

    public func exchange(redirect query: [String: String], for attempt: Attempt) async throws -> Tokens {
        guard query["state"] == attempt.state else { throw AuthError.stateMismatch }
        if let error = query["error"] { throw AuthError.denied(error) }
        guard let code = query["code"] else { throw AuthError.denied("no code") }
        let tokens = try await token([
            ("grant_type", "authorization_code"), ("code", code), ("code_verifier", attempt.verifier),
            ("redirect_uri", attempt.redirectURI),
        ], requiring: attempt.required)
        guard tokens.refresh != nil else { throw AuthError.denied("no refresh token") }
        return tokens
    }

    public func refresh(_ refreshToken: String, requiring scope: String = OAuth.scope) async throws -> Tokens {
        try await token([("grant_type", "refresh_token"), ("refresh_token", refreshToken)], requiring: scope)
    }

    private func token(_ fields: [(String, String)], requiring required: String) async throws -> Tokens {
        struct Response: Decodable {
            var access_token: String
            var refresh_token: String?
            var expires_in: Double
            var scope: String?
            var id_token: String?
        }
        let form = formEncode(fields + [("client_id", config.clientID), ("client_secret", config.clientSecret)])
        let response = try await transport.send(HTTPRequest(
            method: "POST", url: URL(string: "https://oauth2.googleapis.com/token")!,
            headers: ["Content-Type": "application/x-www-form-urlencoded"], body: Data(form.utf8)))
        guard response.status == 200 else {
            let text = String(decoding: response.body.prefix(500), as: UTF8.self)
            if text.contains("invalid_grant") { throw AuthError.reauthorizationRequired }
            throw AuthError.exchange(response.status, text)
        }
        let body = try JSONDecoder().decode(Response.self, from: response.body)
        // The consent screen lets the user untick a scope.
        // The sign-in takes an answer without the list; an extra permission must be named.
        if let granted = body.scope {
            guard granted.split(separator: " ").contains(Substring(required)) else { throw AuthError.missingScope }
        } else if required != Self.scope {
            throw AuthError.missingScope
        }
        return Tokens(access: body.access_token, refresh: body.refresh_token,
                      expires: Date().addingTimeInterval(body.expires_in), identity: body.id_token)
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private static func random() -> String {
        var generator = SystemRandomNumberGenerator()
        return base64URL(Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }))
    }
}

/// Keeps the access token of one account fresh.
public actor AccountTokens: AccessTokenProvider {
    private let accountID: String
    private let oauth: OAuth
    private let store: any TokenStore
    private var cached: OAuth.Tokens?

    public init(accountID: String, oauth: OAuth, store: any TokenStore) {
        self.accountID = accountID
        self.oauth = oauth
        self.store = store
    }

    public func accessToken() async throws -> String {
        if let cached, cached.expires > Date().addingTimeInterval(60) { return cached.access }
        guard let refresh = try store.refreshToken(accountID) else { throw AuthError.reauthorizationRequired }
        let tokens = try await oauth.refresh(refresh)
        if let rotated = tokens.refresh { try store.save(rotated, for: accountID) }
        cached = tokens
        return tokens.access
    }

    public func invalidate() { cached = nil }
}
