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

extension MailModel {
    /// The HTML of a message with its own pictures in it, asking for those not here yet. `hidden`
    /// are the parts the page shows, so they need no chip.
    public func withPictures(_ html: String, of message: Message) -> (html: String, hidden: Set<String>) {
        let wanted = InlineImages.wanted(html, message.attachments)
        guard !wanted.isEmpty, let cursor else { return (html, []) }
        guard let data = pictures[message.id] else {
            if picturesAsked.insert(message.id).inserted {
                onEffect(.loadImages(accountID: cursor.accountID, messageID: message.id, wanted))
            }
            return (html, Set(wanted.map(\.partID)))
        }
        // What did not come, or is too big after all, stays a chip.
        let page = InlineImages.embed(html, message.attachments, data: data)
        return (page.html, page.shown)
    }

    /// Messages whose pictures arrived.
    public var picturesReady: Set<String> { Set(pictures.keys) }

    public func imagesLoaded(_ messageID: String, _ data: [String: Data]) {
        // The thread may have been left meanwhile.
        guard picturesAsked.contains(messageID) else { return }
        pictures[messageID] = data
        onChange()
    }
}
