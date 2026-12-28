import Foundation
import MailCore

/// How a message with HTML is shown.
public enum ReadingMode: String, CaseIterable, Sendable {
    /// HTML when the mail has formatting, its text otherwise.
    case auto, html, text
}

public enum MessageBody: Equatable, Sendable {
    case html(String)
    case text(String)
    case loading
}

extension MailModel {
    /// `asHTML` is the choice made for this one message, if any.
    public func body(of message: Message, asHTML: Bool? = nil) -> MessageBody {
        let html = message.bodyHTML ?? ""
        guard !html.isEmpty else { return message.bodyText.map { .text($0) } ?? .loading }
        if asHTML ?? (reading == .html || (reading == .auto && HTMLText.isFormatted(html))) { return .html(html) }
        // Unformatted mail comes from its HTML: the sender's text part is often hard wrapped.
        if asHTML == nil && reading == .auto { return .text(HTMLText.plain(html)) }
        return .text(message.bodyText ?? HTMLText.plain(html))
    }
}
