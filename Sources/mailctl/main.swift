import Foundation
import MailCore

// Exercises stage 1 against a real mailbox before the UI exists.

let usage = """
mailctl login [email]     add or re-authorize an account
mailctl accounts
mailctl sync              sync all accounts
mailctl inbox [n]         newest inbox threads
mailctl search <words>
mailctl labels
mailctl logout <email>    delete the local copy and the token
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

switch arguments.first {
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
case "accounts":
    for a in try store.accounts() { print(a.needsLogin ? "\(a.email)  (needs login)" : a.email) }
case "sync":
    let oauth = try oauth()
    var failed = false
    print("First sync can take long. Ctrl-C is safe: the next run resumes.")
    for account in try store.accounts() {
        let client = GmailClient(transport: transport,
                                 tokens: AccountTokens(accountID: account.id, oauth: oauth, store: tokens))
        do {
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
    show(try store.search(arguments.dropFirst().joined(separator: " ")))
case "labels":
    for account in try store.accounts() {
        print(account.email)
        for label in try store.labels(account.id) where !label.isSystem { print("  \(clean(label.name))") }
    }
case "logout":
    guard arguments.count > 1 else { fail(usage) }
    try tokens.delete(arguments[1].lowercased())
    try store.removeAccount(arguments[1].lowercased())
default:
    print(usage)
}
#else
fail("mailctl needs macOS: tokens are stored in the Keychain.")
#endif
