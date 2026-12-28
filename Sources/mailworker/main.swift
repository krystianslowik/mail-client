import Foundation
import MailCore

// Snooze and send later while the Mac is off. Configuration is one JSON file, mounted as a secret:
// {"secret": "...", "client_id": "...", "client_secret": "...", "accounts": {"me@example.com": "<refresh token>"}}

struct Config: Decodable {
    var secret: String
    var client_id: String
    var client_secret: String
    var accounts: [String: String]
}

let environment = ProcessInfo.processInfo.environment
let configPath = environment["MAILWORKER_CONFIG"] ?? "/etc/mailworker/config.json"
let dataPath = environment["MAILWORKER_DB"] ?? "/var/lib/mailworker/jobs.db"
let port = Int(environment["MAILWORKER_PORT"] ?? "") ?? 8080

guard let data = FileManager.default.contents(atPath: configPath),
      let config = try? JSONDecoder().decode(Config.self, from: data) else {
    FileHandle.standardError.write(Data("cannot read \(configPath)\n".utf8))
    exit(1)
}
guard config.secret.utf8.count >= 32 else {
    FileHandle.standardError.write(Data("the secret must be at least 32 characters\n".utf8))
    exit(1)
}

let transport = URLSessionTransport()
let tokens = MemoryTokenStore()
let oauth = OAuth(config: OAuthClientConfig(clientID: config.client_id, clientSecret: config.client_secret),
                  transport: transport)
var clients: [String: GmailClient] = [:]
for (address, refresh) in config.accounts {
    let email = address.lowercased()
    try tokens.save(refresh, for: email)
    clients[email] = GmailClient(transport: transport, tokens: AccountTokens(accountID: email, oauth: oauth, store: tokens))
}

let service = WorkerService(store: try WorkerStore(path: dataPath), secret: config.secret, accounts: clients)
// Behind a proxy that ends TLS; this speaks plain HTTP.
let server = try LocalServer(port: port, host: "0.0.0.0") { method, path, headers, body in
    await service.respond(method: method, path: path, headers: headers, body: body)
}
print("mailworker on \(server.port), \(clients.count) account(s)")
while true {
    await service.run()
    try await Task.sleep(for: .seconds(20))
}
