import Foundation
import MailCore

/// What a system notification says about newly arrived mail.
public struct Notice: Equatable, Sendable {
    public var id: String
    public var title: String
    public var subtitle: String
    public var body: String
    public var thread: ThreadKey?

    /// A few messages are announced one by one; a pile as one.
    public static func list(for messages: [Message], accountID: String, text: any Strings) -> [Notice] {
        guard messages.count <= 3 else {
            return [Notice(id: "\(accountID)/\(messages[0].id)", title: text.newMessages(messages.count),
                           subtitle: accountID, body: "", thread: nil)]
        }
        return messages.map { message in
            let from = message.participants[.from]?.first
            return Notice(id: "\(accountID)/\(message.id)",
                          title: from.map { $0.name.isEmpty ? $0.email : $0.name } ?? accountID,
                          subtitle: message.subject.isEmpty ? text.noSubject : message.subject,
                          body: String(message.snippet.prefix(200)),
                          thread: ThreadKey(accountID, message.threadID))
        }
    }
}
