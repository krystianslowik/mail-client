import Crypto
import Foundation

/// The `microsoft` object of the config file: a public client registered in Microsoft Entra.
/// There is no client secret.
public struct MicrosoftConfig: Sendable, Equatable {
    public var clientID: String
    /// `common`, `organizations`, `consumers`, a directory id or a verified domain.
    public var tenant: String

    public init(clientID: String, tenant: String = "common") {
        self.clientID = clientID
        self.tenant = tenant
    }

    /// nil when the file has no usable `microsoft` object. The Google fields are not needed.
    public static func read(_ data: Data) -> MicrosoftConfig? {
        struct File: Decodable {
            struct Entry: Decodable { var client_id: String; var tenant: String? }
            var microsoft: Entry
        }
        guard let entry = (try? JSONDecoder().decode(File.self, from: data))?.microsoft,
              !entry.client_id.isEmpty else { return nil }
        let tenant = entry.tenant ?? "common"
        // It becomes part of the sign-in address.
        guard !tenant.isEmpty, tenant.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == ".") })
        else { return nil }
        return MicrosoftConfig(clientID: entry.client_id, tenant: tenant)
    }
}

public enum MicrosoftSignInError: Error, Equatable {
    /// The organisation does not let its users agree to this app by themselves.
    case adminConsentRequired
}

/// OAuth 2.0 authorization code with PKCE against the Microsoft identity platform.
public struct MicrosoftOAuth: Sendable {
    /// The least that reads, changes and sends the owner's own mail. `User.Read` gives the address.
    static let permissions = ["User.Read", "Mail.ReadWrite", "Mail.Send"]
    static let scope = (["offline_access"] + permissions.map { "https://graph.microsoft.com/" + $0 })
        .joined(separator: " ")

    let config: MicrosoftConfig
    let transport: any HTTPTransport

    public init(config: MicrosoftConfig, transport: any HTTPTransport) {
        self.config = config
        self.transport = transport
    }

    public struct Attempt: Sendable {
        public let url: URL
        public let state: String
        let verifier: String
        let redirectURI: String
    }

    /// What a finished sign-in gives.
    public struct Grant: Sendable {
        public var email: String
        public var refreshToken: String
    }

    private var base: String { "https://login.microsoftonline.com/\(config.tenant)/oauth2/v2.0" }

    /// `localhost`, because Microsoft ignores the port of a localhost redirect only.
    public func authorizationRequest(port: UInt16, loginHint: String? = nil) -> Attempt {
        let verifier = Self.random(), state = Self.random()
        let redirect = "http://localhost:\(port)/callback"
        var items = [
            ("client_id", config.clientID), ("redirect_uri", redirect), ("response_type", "code"),
            ("response_mode", "query"), ("scope", Self.scope), ("state", state),
            ("code_challenge", OAuth.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))),
            ("code_challenge_method", "S256"),
        ]
        // Without a forced consent: where an administrator agreed for everybody, nothing is asked.
        if let loginHint { items.append(("login_hint", loginHint)) } else { items.append(("prompt", "select_account")) }
        return Attempt(url: URL(string: base + "/authorize?" + formEncode(items))!, state: state,
                       verifier: verifier, redirectURI: redirect)
    }

    public func exchange(redirect query: [String: String], for attempt: Attempt) async throws -> OAuth.Tokens {
        guard query["state"] == attempt.state else { throw AuthError.stateMismatch }
        if let error = query["error"] {
            let detail = query["error_description"] ?? ""
            if Self.needsAdministrator(error + " " + detail) { throw MicrosoftSignInError.adminConsentRequired }
            throw AuthError.denied(error)
        }
        guard let code = query["code"] else { throw AuthError.denied("no code") }
        let tokens = try await token([("grant_type", "authorization_code"), ("code", code),
                                      ("code_verifier", attempt.verifier), ("redirect_uri", attempt.redirectURI)])
        guard tokens.refresh != nil else { throw AuthError.denied("no refresh token") }
        return tokens
    }

    public func refresh(_ refreshToken: String) async throws -> OAuth.Tokens {
        try await token([("grant_type", "refresh_token"), ("refresh_token", refreshToken)])
    }

    /// Exchanges the redirect and asks whose mailbox it is.
    public func grant(redirect query: [String: String], for attempt: Attempt) async throws -> Grant {
        let tokens = try await exchange(redirect: query, for: attempt)
        struct Me: Decodable { var mail: String?; var userPrincipalName: String? }
        let response = try await transport.send(HTTPRequest(
            url: URL(string: "https://graph.microsoft.com/v1.0/me?$select=mail,userPrincipalName")!,
            headers: ["Authorization": "Bearer \(tokens.access)"]))
        guard response.status == 200 else {
            throw AuthError.exchange(response.status, String(decoding: response.body.prefix(500), as: UTF8.self))
        }
        let me = try JSONDecoder().decode(Me.self, from: response.body)
        guard let email = [me.mail, me.userPrincipalName].compactMap({ $0 }).first(where: { $0.contains("@") }),
              let refresh = tokens.refresh else { throw AuthError.denied("no mailbox address") }
        return Grant(email: email, refreshToken: refresh)
    }

    /// Stores a finished sign-in, new or repeated. Returns the account id.
    @discardableResult
    public func addAccount(_ grant: Grant, store: MailStore, tokens: any TokenStore) throws -> String {
        let id = grant.email.lowercased()
        // Before the token: the Keychain entry of another kind of account must not be overwritten.
        if let other = try store.accounts().first(where: { $0.id == id }), other.kind != .microsoft {
            throw ProviderError.badRequest("\(grant.email) is already added as a \(other.kind.rawValue) account")
        }
        try tokens.save(grant.refreshToken, for: id)
        try store.addAccount(id: id, email: grant.email, kind: .microsoft,
                             server: ServerSettings(tenant: config.tenant, clientID: config.clientID))
        return id
    }

    static func needsAdministrator(_ text: String) -> Bool {
        ["AADSTS90094", "AADSTS900941", "AADSTS65001", "AADSTS90097"].contains { text.contains($0) }
    }

    private func token(_ fields: [(String, String)]) async throws -> OAuth.Tokens {
        struct Response: Decodable {
            var access_token: String
            var refresh_token: String?
            var expires_in: Double
            var scope: String?
        }
        let form = formEncode(fields + [("client_id", config.clientID), ("scope", Self.scope)])
        let response = try await transport.send(HTTPRequest(
            method: "POST", url: URL(string: base + "/token")!,
            headers: ["Content-Type": "application/x-www-form-urlencoded"], body: Data(form.utf8)))
        guard response.status == 200 else {
            let text = String(decoding: response.body.prefix(2000), as: UTF8.self)
            if Self.needsAdministrator(text) && fields.first?.1 != "refresh_token" {
                throw MicrosoftSignInError.adminConsentRequired
            }
            if ["invalid_grant", "interaction_required", "consent_required"].contains(where: text.contains) {
                throw AuthError.reauthorizationRequired
            }
            throw AuthError.exchange(response.status, String(text.prefix(500)))
        }
        let body = try JSONDecoder().decode(Response.self, from: response.body)
        if let scope = body.scope {
            let granted = Set(scope.lowercased().split(separator: " ").map {
                $0.replacingOccurrences(of: "https://graph.microsoft.com/", with: "")
            })
            guard granted.isSuperset(of: ["mail.readwrite", "mail.send"]) else { throw AuthError.missingScope }
        }
        return OAuth.Tokens(access: body.access_token, refresh: body.refresh_token,
                            expires: Date().addingTimeInterval(body.expires_in))
    }

    private static func random() -> String {
        var generator = SystemRandomNumberGenerator()
        return OAuth.base64URL(Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }))
    }
}

/// Keeps the access token of one Microsoft account fresh. The refresh token rotates.
public actor MicrosoftTokens: AccessTokenProvider {
    private let accountID: String
    private let oauth: MicrosoftOAuth
    private let store: any TokenStore
    private var cached: OAuth.Tokens?

    public init(accountID: String, oauth: MicrosoftOAuth, store: any TokenStore) {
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
