import Foundation

/// Adding an IMAP account: check the servers and the password, then store what was checked.
public struct IMAPSetup: Sendable {
    public enum Problem: Error, Equatable, CustomStringConvertible {
        /// Microsoft takes no passwords: sign in with Exchange.
        case microsoft
        case notAnAddress
        /// The address is already an account of another kind.
        case otherKind(String)
        case refused

        public var description: String {
            switch self {
            case .microsoft: "Microsoft accounts need the Exchange sign-in: they do not accept a password here"
            case .notAnAddress: "Not an email address"
            case .otherKind(let kind): "This address is already added as a \(kind) account"
            case .refused: "The server refused the user name or password"
            }
        }
    }

    public struct Folder: Sendable, Equatable {
        public var id: String
        public var name: String
        public init(id: String, name: String) {
            self.id = id
            self.name = name
        }
    }

    /// What the server has.
    public struct Found: Sendable, Equatable {
        public var folders: [Folder]
        /// Folders the server marks itself.
        public var marked: [MailboxRole: String]
        /// Offers for the unmarked ones, by name.
        public var suggested: [MailboxRole: String]
        public init(folders: [Folder] = [], marked: [MailboxRole: String] = [:], suggested: [MailboxRole: String] = [:]) {
            self.folders = folders
            self.marked = marked
            self.suggested = suggested
        }
        /// Roles the owner is asked about.
        public var open: [MailboxRole] {
            [.sent, .drafts, .trash, .archive, .spam].filter { marked[$0] == nil }
        }
    }

    public var email: String
    public var imap: ServerSettings.Endpoint
    public var smtp: ServerSettings.Endpoint
    public var password: String
    /// Only when it differs from the IMAP one.
    public var smtpPassword: String?
    var dial: MailDial = NIOMail.dial()

    public init(email: String, imap: ServerSettings.Endpoint, smtp: ServerSettings.Endpoint, password: String,
                smtpPassword: String? = nil) {
        self.email = email.trimmingCharacters(in: .whitespaces)
        self.imap = imap
        self.smtp = smtp
        self.password = password
        self.smtpPassword = smtpPassword.flatMap { $0.isEmpty ? nil : $0 }
    }

    public var id: String { email.lowercased() }

    /// Hosts where a password is never accepted.
    public static func isMicrosoft(_ host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return ["outlook.com", "office365.com", "office.com", "hotmail.com", "live.com"].contains {
            host == $0 || host.hasSuffix("." + $0)
        }
    }

    private func validate(_ store: MailStore) throws {
        guard Address(email: email).isValid else { throw Problem.notAnAddress }
        guard !Self.isMicrosoft(imap.host), !Self.isMicrosoft(smtp.host) else { throw Problem.microsoft }
        // Before anything is saved: the Keychain entry of another kind would be overwritten.
        if let known = try store.accounts().first(where: { $0.id == id }), known.kind != .imap {
            throw Problem.otherKind(known.kind.rawValue)
        }
    }

    private func open() async throws -> IMAPSession {
        do { return try await IMAPSession.open(imap, password: password, dial: dial) }
        catch is AuthError { throw Problem.refused }
    }

    /// Signs in to both servers and reads the folders. Nothing is stored.
    public func check(_ store: MailStore) async throws -> Found {
        try validate(store)
        let session = try await open()
        let folders = IMAPFolders.usable(try await session.list())
        await session.logout()
        do { try await SMTPClient.check(smtp, password: smtpPassword ?? password, dial: dial) }
        catch is AuthError { throw Problem.refused }
        var marked: [MailboxRole: String] = [:]
        for (wire, role) in IMAPFolders.roles(folders, chosen: [:]) { marked[role] = wire }
        var suggested = IMAPFolders.suggested(folders)
        // Roles chosen at an earlier sign-in come first.
        for box in try store.mailboxes(id) where box.role != .other && marked[box.role] == nil {
            suggested[box.role] = box.id
        }
        return Found(folders: folders.map { Folder(id: $0.wire, name: IMAPFolders.name($0)) },
                     marked: marked, suggested: suggested)
    }

    /// Stores the account. `chosen` names the folder of each open role; a role left out has none,
    /// except sent and trash, which mail cannot do without and are created.
    public func add(_ store: MailStore, tokens: any TokenStore, chosen: [MailboxRole: String]) async throws {
        try validate(store)
        let session = try await open()
        var folders = IMAPFolders.usable(try await session.list())
        var roles = IMAPFolders.roles(folders, chosen: chosen)
        let prefix = await session.prefix()
        for (role, name) in [(MailboxRole.sent, prefix + "Sent"), (.trash, prefix + "Trash")] where !roles.values.contains(role) {
            if !folders.contains(where: { $0.wire == name }) {
                try await session.create(name)
                folders = IMAPFolders.usable(try await session.list())
                roles = IMAPFolders.roles(folders, chosen: chosen)
            }
            roles[name] = role
        }
        await session.logout()

        var missing: ProviderCapabilities = []
        if !roles.values.contains(.archive) { missing.insert(.archive) }
        if !roles.values.contains(.spam) { missing.insert(.spam) }
        if !roles.values.contains(.drafts) { missing.insert(.serverDrafts) }

        try tokens.save(password, for: id)
        if let smtpPassword, smtpPassword != password { try tokens.save(smtpPassword, for: id + "#smtp") }
        else { try tokens.delete(id + "#smtp") }
        let server = ServerSettings(imap: imap, smtp: smtp, missing: missing)
        try store.addAccount(id: id, email: email, kind: .imap, server: server)
        var known = Dictionary(try store.mailboxes(id).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for folder in folders {
            var box = known.removeValue(forKey: folder.wire) ?? ServerMailbox(id: folder.wire, name: "")
            box.name = IMAPFolders.name(folder)
            box.delimiter = folder.delimiter
            box.role = roles[folder.wire] ?? .other
            try store.saveMailbox(id, box)
        }
    }
}
