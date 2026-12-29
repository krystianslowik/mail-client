import Foundation

/// The one place that turns an account into its provider. A new protocol is a case here.
public enum Providers {
    /// `tokens` is the Keychain. `oauth` is Google's client, read only when Google is needed.
    public static func make(_ account: Account, store: MailStore, transport: any HTTPTransport,
                            tokens: any TokenStore, oauth: () throws -> OAuth) throws -> any MailProvider {
        switch account.kind {
        case .gmail:
            return GmailClient(transport: transport,
                        tokens: AccountTokens(accountID: account.id, oauth: try oauth(), store: tokens))
        case .microsoft:
            guard let clientID = account.server.clientID else { throw ProviderError.badRequest("no client id") }
            let config = MicrosoftConfig(clientID: clientID, tenant: account.server.tenant ?? "common")
            return GraphProvider(accountID: account.id, email: account.email, capabilities: account.capabilities,
                          store: store, transport: transport,
                          tokens: MicrosoftTokens(accountID: account.id,
                                                  oauth: MicrosoftOAuth(config: config, transport: transport),
                                                  store: tokens))
        case .imap:
            throw ProviderError.badRequest("\(account.kind.rawValue) accounts are not supported yet")
        }
    }
}
