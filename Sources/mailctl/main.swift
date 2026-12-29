import Foundation
import MailCore

// Exercises stage 1 against a real mailbox before the UI exists.

let usage = """
mailctl login [email]     add or re-authorize a Google account
mailctl login microsoft [email]   the same for Microsoft 365 or Outlook.com
mailctl login --imap <email> <imap-host[:port]> <smtp-host[:port]>
                          add an IMAP account; asks for the password. Ports 143 and 587 use STARTTLS
mailctl accounts
mailctl sync              sync all accounts
mailctl inbox [n]         newest inbox threads
mailctl search <words>
mailctl labels
mailctl logout <email>    delete the local copy and the token
mailctl worker-login <config.json>   add an account to the worker's configuration
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

#if canImport(Security)
let arguments = Array(CommandLine.arguments.dropFirst())
let paths = try AppPaths()
let store = try MailStore(path: paths.database.path)
let tokens = KeychainTokenStore()
let transport = URLSessionTransport()

func oauth() throws -> OAuth {
    guard let data = try? Data(contentsOf: paths.config) else {
        fail("Missing \(paths.config.path). Format: {\"client_id\": \"...\", \"client_secret\": \"...\"}")
    }
    return OAuth(config: try JSONDecoder().decode(OAuthClientConfig.self, from: data), transport: transport)
}

/// Mail is attacker-controlled: keep escape sequences out of the terminal.
func clean(_ text: String) -> String {
    String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.properties.generalCategory != .control }))
}

func show(_ threads: [ThreadSummary]) {
    let format = Date.FormatStyle().day().month().hour().minute()
    for t in threads {
        let count = t.messageCount > 1 ? " (\(t.messageCount))" : ""
        print("\(t.unread ? "*" : " ") \(t.date.formatted(format))  \(clean(t.from))\(count)  \(clean(t.subject))")
    }
}

/// `host[:port]`; the plain ports mean STARTTLS, anything else TLS from the start.
func endpoint(_ text: String, port: Int, user: String) -> ServerSettings.Endpoint {
    let parts = text.split(separator: ":", maxSplits: 1).map(String.init)
    let port = parts.count > 1 ? Int(parts[1]) ?? port : port
    return .init(host: parts.first ?? "", port: port, security: [143, 587, 25].contains(port) ? .startTLS : .tls,
                 username: user)
}

switch arguments.first {
case "login" where arguments.count > 1 && arguments[1] == "microsoft":
    guard let data = try? Data(contentsOf: paths.config), let config = MicrosoftConfig.read(data) else {
        fail("Missing \"microsoft\": {\"client_id\": \"...\"} in \(paths.config.path), see the README.")
    }
    let microsoft = MicrosoftOAuth(config: config, transport: transport)
    let listener = try LoopbackListener()
    let attempt = microsoft.authorizationRequest(port: listener.port,
                                                 loginHint: arguments.count > 2 ? arguments[2] : nil)
    print("Open in the browser:\n\(attempt.url.absoluteString)")
    print("If the page asks for an administrator's approval, stop here with Ctrl-C and ask for it.")
    let open = Process()
    open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    open.arguments = [attempt.url.absoluteString]
    try? open.run()
    let grant = try await microsoft.grant(redirect: listener.waitForRedirect(done: "You can close this tab."), for: attempt)
    try microsoft.addAccount(grant, store: store, tokens: tokens)
    print("Added \(grant.email)")
case "login" where arguments.dropFirst().first == "--imap":
    guard arguments.count == 5 else { fail(usage) }
    // Not an argument: those are visible to every program on the machine.
    guard let typed = getpass("Password: ") else { fail("no password") }
    let email = arguments[2]
    let setup = IMAPSetup(email: email, imap: endpoint(arguments[3], port: 993, user: email),
                          smtp: endpoint(arguments[4], port: 465, user: email), password: String(cString: typed))
    do {
        let found = try await setup.check(store)
        var chosen = found.suggested
        for role in found.open {
            print("The server has no \(role.rawValue) folder marked. Folders:")
            for (index, folder) in found.folders.enumerated() { print("  \(index + 1) \(clean(folder.name))") }
            let offered = found.folders.firstIndex { $0.id == chosen[role] }.map { $0 + 1 } ?? 0
            print("Number of the \(role.rawValue) folder (0 for none) [\(offered)]: ", terminator: "")
            if let line = readLine(), let number = Int(line) {
                chosen[role] = found.folders.indices.contains(number - 1) ? found.folders[number - 1].id : nil
            }
        }
        try await setup.add(store, tokens: tokens, chosen: chosen)
    } catch {
        fail(clean("\(error)"))
    }
    print("Added \(email). Labels of this account stay on this Mac.")
case "login":
    let oauth = try oauth()
    let listener = try LoopbackListener()
    let attempt = oauth.authorizationRequest(redirectURI: listener.redirectURI,
                                             loginHint: arguments.count > 1 ? arguments[1] : nil)
    print("Open in the browser:\n\(attempt.url.absoluteString)")
    let open = Process()
    open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    open.arguments = [attempt.url.absoluteString]
    try? open.run()
    let granted = try await oauth.exchange(redirect: listener.waitForRedirect(done: "You can close this tab."), for: attempt)
    struct Once: AccessTokenProvider {
        let token: String
        func accessToken() async throws -> String { token }
        func invalidate() async {}
    }
    let profile = try await GmailClient(transport: transport, tokens: Once(token: granted.access)).profile()
    let id = profile.emailAddress.lowercased()
    try tokens.save(granted.refresh!, for: id)
    try store.addAccount(id: id, email: profile.emailAddress)
    print("Added \(profile.emailAddress)")
case "worker-login":
    // Adds one account to the worker's configuration file, with its own consent and token.
    guard arguments.count > 1 else { fail("usage: mailctl worker-login <config.json>") }
    let file = URL(fileURLWithPath: arguments[1])
    let config = try JSONDecoder().decode(OAuthClientConfig.self, from: Data(contentsOf: paths.config))
    let oauth = OAuth(config: config, transport: transport)
    let listener = try LoopbackListener()
    let attempt = oauth.authorizationRequest(redirectURI: listener.redirectURI, loginHint: nil)
    print("Open in the browser:\n\(attempt.url.absoluteString)")
    let open = Process()
    open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    open.arguments = [attempt.url.absoluteString]
    try? open.run()
    let granted = try await oauth.exchange(redirect: listener.waitForRedirect(done: "You can close this tab."), for: attempt)
    struct Fresh: AccessTokenProvider {
        let token: String
        func accessToken() async throws -> String { token }
        func invalidate() async {}
    }
    let email = try await GmailClient(transport: transport, tokens: Fresh(token: granted.access)).profile().emailAddress
    var worker = (try? JSONSerialization.jsonObject(with: Data(contentsOf: file))) as? [String: Any] ?? [:]
    var generator = SystemRandomNumberGenerator()
    if worker["secret"] == nil {
        worker["secret"] = (0..<4).map { _ in String(format: "%016llx", generator.next() as UInt64) }.joined()
    }
    worker["client_id"] = config.clientID
    worker["client_secret"] = config.clientSecret
    var accounts = worker["accounts"] as? [String: String] ?? [:]
    accounts[email.lowercased()] = granted.refresh!
    worker["accounts"] = accounts
    // Holds tokens: readable by its owner only, from the first byte.
    try? FileManager.default.removeItem(at: file)
    guard FileManager.default.createFile(
        atPath: file.path, contents: try JSONSerialization.data(withJSONObject: worker, options: [.prettyPrinted]),
        attributes: [.posixPermissions: 0o600]) else { fail("cannot write \(file.path)") }
    print("Added \(email) to \(file.path). The file holds tokens: keep it out of git and delete it once it is a secret.")
case "accounts":
    for a in try store.accounts() { print(a.needsLogin ? "\(a.email)  (needs login)" : a.email) }
case "sync":
    var failed = false
    print("First sync can take long. Ctrl-C is safe: the next run resumes.")
    for account in try store.accounts() {
        do {
            let client = try Providers.make(account, store: store, transport: transport, tokens: tokens,
                                            oauth: { try oauth() })
            print("\(account.email): syncing")
            try await SyncEngine(accountID: account.id, store: store, client: client) { p in
                let what = p.phase == .recent ? "recent mail with bodies" : "all mail, headers"
                print("  \(what): \(p.processed)")
                fflush(stdout)
            }.sync()
            print("\(account.email): done")
        } catch {
            // One broken account does not stop the others.
            failed = true
            print("\(account.email): \(error)")
        }
    }
    if failed { exit(1) }
case "inbox":
    show(try store.threads(.inbox, limit: arguments.count > 1 ? Int(arguments[1]) ?? 30 : 30))
case "search":
    show(try store.search(arguments.dropFirst().joined(separator: " "), allowBins: true))
case "labels":
    for account in try store.accounts() {
        print(account.email)
        for label in try store.labels(account.id) where !label.isSystem { print("  \(clean(label.name))") }
    }
case "logout":
    guard arguments.count > 1 else { fail(usage) }
    try tokens.delete(arguments[1].lowercased())
    try tokens.delete(arguments[1].lowercased() + "#smtp")
    let folder = paths.database.deletingLastPathComponent().appendingPathComponent("photos")
    try await PhotoStore(directory: folder, api: transport, images: transport,
                          tokens: KeychainTokenStore(service: PhotoStore.keychainService))
        .remove(arguments[1].lowercased())
    try store.removeAccount(arguments[1].lowercased())
default:
    print(usage)
}
#else
fail("mailctl needs macOS: tokens are stored in the Keychain.")
#endif
