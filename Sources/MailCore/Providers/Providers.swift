import Foundation

/// The one place that turns an account into its provider. A new protocol is a case here.
public enum Providers {
    /// `tokens` is the Keychain. `oauth` is Google's client, read only when Google is needed.
    public static func make(_ account: Account, store: MailStore, transport: any HTTPTransport,
                            tokens: any TokenStore, oauth: () throws -> OAuth) throws -> any MailProvider {
        switch account.kind {
        case .gmail:
            GmailClient(transport: transport,
                        tokens: AccountTokens(accountID: account.id, oauth: try oauth(), store: tokens))
        case .imap:
            IMAPProvider(account: account, store: store, tokens: tokens)
        case .microsoft:
            throw ProviderError.badRequest("\(account.kind.rawValue) accounts are not supported yet")
        }
    }
}
