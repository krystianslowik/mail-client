import Foundation
import MailCore

/// What the IMAP sign-in form holds. The view only shows it and passes typing on.
public struct IMAPForm: Equatable, Sendable {
    public enum Security: String, CaseIterable, Sendable {
        case tls = "TLS", startTLS = "STARTTLS"
        var endpoint: ServerSettings.Endpoint.Security { self == .tls ? .tls : .startTLS }
    }

    public var email = "" { didSet { guess(replacing: oldValue) } }
    public var password = ""
    public var imapHost = ""
    public var imapPort = "993"
    public var imapSecurity = Security.tls {
        didSet { if imapPort == (oldValue == .tls ? "993" : "143") { imapPort = imapSecurity == .tls ? "993" : "143" } }
    }
    public var smtpHost = ""
    public var smtpPort = "465"
    public var smtpSecurity = Security.tls {
        didSet { if smtpPort == (oldValue == .tls ? "465" : "587") { smtpPort = smtpSecurity == .tls ? "465" : "587" } }
    }
    /// Empty means the address.
    public var user = ""
    /// Empty means the same as for reading.
    public var smtpPassword = ""

    /// Set once both servers took the password: the folders are then confirmed.
    public var found: IMAPSetup.Found?
    /// The folder of each role the server does not mark. Without one the role is left out.
    public var roles: [MailboxRole: String] = [:]
    public var busy = false
    public var error: String?

    public init() {}

    /// For signing in again.
    public init(account: Account) {
        email = account.email
        if let imap = account.server.imap {
            imapHost = imap.host
            imapPort = "\(imap.port)"
            imapSecurity = imap.security == .tls ? .tls : .startTLS
            imapPort = "\(imap.port)"
            user = imap.username == account.email ? "" : imap.username
        }
        if let smtp = account.server.smtp {
            smtpHost = smtp.host
            smtpSecurity = smtp.security == .tls ? .tls : .startTLS
            smtpPort = "\(smtp.port)"
        }
    }

    private static func domain(_ email: String) -> String {
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && parts[1].contains(".") && !parts[1].hasSuffix(".") ? parts[1].lowercased() : ""
    }

    /// The usual host names, as long as nothing else was typed there.
    private mutating func guess(replacing old: String) {
        let before = Self.domain(old), now = Self.domain(email)
        guard now != before else { return }
        if imapHost.isEmpty || imapHost == "imap." + before { imapHost = now.isEmpty ? "" : "imap." + now }
        if smtpHost.isEmpty || smtpHost == "smtp." + before { smtpHost = now.isEmpty ? "" : "smtp." + now }
    }

    /// Microsoft takes no password: the form says to use the Exchange sign-in.
    public var isMicrosoft: Bool {
        [imapHost, smtpHost, Self.domain(email)].contains(where: IMAPSetup.isMicrosoft)
    }

    /// Nil while something is missing or wrong.
    public var setup: IMAPSetup? {
        let email = email.trimmingCharacters(in: .whitespaces)
        let imapHost = imapHost.trimmingCharacters(in: .whitespaces), smtpHost = smtpHost.trimmingCharacters(in: .whitespaces)
        guard Address(email: email).isValid, !password.isEmpty, !isMicrosoft,
              !imapHost.isEmpty, !smtpHost.isEmpty, !(imapHost + smtpHost).contains(where: \.isWhitespace),
              let imapPort = Int(imapPort), (1...65535).contains(imapPort),
              let smtpPort = Int(smtpPort), (1...65535).contains(smtpPort) else { return nil }
        let name = user.isEmpty ? email : user
        return IMAPSetup(
            email: email,
            imap: .init(host: imapHost, port: imapPort, security: imapSecurity.endpoint, username: name),
            smtp: .init(host: smtpHost, port: smtpPort, security: smtpSecurity.endpoint, username: name),
            password: password, smtpPassword: smtpPassword)
    }

    public mutating func accept(_ found: IMAPSetup.Found) {
        self.found = found
        roles = found.suggested
        busy = false
        error = nil
    }

    /// Anything typed about the servers makes the folders stale.
    public mutating func edited() {
        found = nil
        error = nil
    }

    public mutating func failed(_ problem: any Error, _ text: any Strings) {
        busy = false
        error = switch problem as? IMAPSetup.Problem {
        case .microsoft: text.imapMicrosoft
        case .notAnAddress: text.imapNotAddress
        case .otherKind: text.imapOtherKind
        case .refused: text.imapRefused
        case nil: text.imapFailed("\(problem)")
        }
    }
}
