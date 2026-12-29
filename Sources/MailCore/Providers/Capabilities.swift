import Foundation

/// Which protocol an account speaks. The raw value is stored in `account.kind`.
public enum ProviderKind: String, Sendable, CaseIterable {
    case gmail, imap
    /// Microsoft 365 through Graph.
    case microsoft

    /// What this kind can do at best. An account may have less, see `ServerSettings.missing`.
    public var capabilities: ProviderCapabilities {
        switch self {
        case .gmail: .all
        case .imap, .microsoft: [.archive, .spam, .star, .remoteSearch, .serverDrafts]
        }
    }
}

/// What an account can do. The window hides what it cannot.
public struct ProviderCapabilities: OptionSet, Sendable, Equatable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// Labels live on the server. Without it they are kept on this Mac only.
    public static let serverLabels = ProviderCapabilities(rawValue: 1 << 0)
    public static let remoteSearch = ProviderCapabilities(rawValue: 1 << 1)
    /// The worker can snooze and send later while the Mac is off. Both work on this Mac without it.
    public static let worker = ProviderCapabilities(rawValue: 1 << 2)
    public static let archive = ProviderCapabilities(rawValue: 1 << 3)
    public static let spam = ProviderCapabilities(rawValue: 1 << 4)
    public static let star = ProviderCapabilities(rawValue: 1 << 5)
    public static let serverDrafts = ProviderCapabilities(rawValue: 1 << 6)
    /// The signature set on the server can be read.
    public static let serverSignature = ProviderCapabilities(rawValue: 1 << 7)
    /// A thread can be opened in the provider's web mail.
    public static let webLink = ProviderCapabilities(rawValue: 1 << 8)
    /// Colleague photos from a Google Workspace directory.
    public static let colleaguePhotos = ProviderCapabilities(rawValue: 1 << 9)

    public static let all: ProviderCapabilities = [.serverLabels, .remoteSearch, .worker, .archive, .spam, .star,
                                                   .serverDrafts, .serverSignature, .webLink, .colleaguePhotos]
}

/// What it takes to reach an account. Stored as JSON in `account.settings`. Never a secret:
/// passwords and tokens go to the Keychain.
public struct ServerSettings: Codable, Sendable, Equatable {
    public struct Endpoint: Codable, Sendable, Equatable {
        public enum Security: String, Codable, Sendable { case tls, startTLS }
        public var host: String
        public var port: Int
        public var security: Security
        public var username: String
        public init(host: String, port: Int, security: Security, username: String) {
            self.host = host
            self.port = port
            self.security = security
            self.username = username
        }
    }

    public var imap: Endpoint?
    public var smtp: Endpoint?
    /// Microsoft 365: the directory and the app registration.
    public var tenant: String?
    public var clientID: String?
    /// Raw `ProviderCapabilities` the server turned out not to have, e.g. no junk folder.
    public var missing: Int?

    public init(imap: Endpoint? = nil, smtp: Endpoint? = nil, tenant: String? = nil, clientID: String? = nil,
                missing: ProviderCapabilities = []) {
        self.imap = imap
        self.smtp = smtp
        self.tenant = tenant
        self.clientID = clientID
        self.missing = missing.isEmpty ? nil : missing.rawValue
    }

    var json: String {
        guard self != ServerSettings(), let data = try? JSONEncoder().encode(self) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    init(json: String) {
        self = (try? JSONDecoder().decode(ServerSettings.self, from: Data(json.utf8))) ?? ServerSettings()
    }
}

extension Account {
    public var capabilities: ProviderCapabilities {
        kind.capabilities.subtracting(ProviderCapabilities(rawValue: server.missing ?? 0))
    }
}
