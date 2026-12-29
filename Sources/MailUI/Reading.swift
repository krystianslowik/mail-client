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
    /// The body without the history quoted under it; nil when there is none to hide.
    public func unquoted(_ body: MessageBody, of message: Message) -> MessageBody? {
        switch body {
        case .html(let html): return unquotedHTML(html, message.id).map { .html($0) }
        case .text(let text):
            // Text made from HTML has lost the marks, so only the HTML can say.
            if let html = message.bodyHTML, !html.isEmpty, text == HTMLText.plain(html) {
                return unquotedHTML(html, message.id).map { .text(HTMLText.plain($0)) }
            }
            return Quotes.splitText(text).map { .text($0) }
        case .loading: return nil
        }
    }

    /// The pane is rebuilt often; a mail is looked through once.
    private func unquotedHTML(_ html: String, _ id: String) -> String? {
        if let known = quoteCache[id], known.html == html { return known.own }
        let own = Quotes.splitHTML(html)
        quoteCache[id] = (html, own)
        return own
    }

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
    /// Painted by its sender and kept that way. A calendar invitation is painted too, but it is plain
    /// matter, so it follows the app's colours. A calendar file alone does not make one: tickets and
    /// bookings attach theirs, published or with no method.
    public static func isDesigned(_ html: String, of message: Message) -> Bool {
        let invitation = isInvitation(message.subject)
            || !["", "PUBLISH"].contains(message.calendarMethod)
        return !invitation && MailPage.isDesigned(html)
    }

    /// The HTML of a message with its own pictures in it, asking for those not here yet. `hidden`
    /// are the parts that need no chip. `whole` is the mail when `html` is only what is above its
    /// quote: a picture in the hidden history is no attachment either.
    public func withPictures(_ html: String, of message: Message, whole: String? = nil)
        -> (html: String, hidden: Set<String>) {
        guard let cursor else { return (html, []) }
        if !message.partsComplete, InlineImages.lacksParts(whole ?? html, message.attachments),
           partsAsked.insert("\(cursor.accountID)/\(message.id)").inserted {
            onEffect(.loadBodies(accountID: cursor.accountID, messageIDs: [message.id]))
        }
        // Only a part with a content ID can be in the mail; without one there is nothing to look for.
        guard message.attachments.contains(where: { !$0.contentID.isEmpty }) else { return (html, []) }
        let wanted = InlineImages.wanted(whole ?? html, message.attachments)
        guard !wanted.isEmpty else { return (html, []) }
        let parts = Set(wanted.map(\.partID))
        // Asked again when the message turns out to hold more than was stored.
        if picturesAsked[message.id] != parts {
            picturesAsked[message.id] = parts
            pictures[message.id] = nil
        } else if let data = pictures[message.id] {
            return shown(html, message, wanted, data)
        } else {
            return (html, parts)
        }
        onEffect(.loadImages(accountID: cursor.accountID, messageID: message.id, wanted))
        return (html, parts)
    }

    private func shown(_ html: String, _ message: Message, _ wanted: [MailCore.Attachment],
                       _ data: [String: Data]) -> (html: String, hidden: Set<String>) {
        // What did not come, or is too big after all, stays a chip.
        let page = InlineImages.embed(html, message.attachments, data: data)
        let here = Set(InlineImages.wanted(html, message.attachments).map(\.partID))
        let quoted = wanted.map(\.partID).filter { !here.contains($0) && data[$0] != nil }
        return (page.html, page.shown.union(quoted))
    }

    /// Messages whose pictures arrived.
    public var picturesReady: Set<String> { Set(pictures.keys) }

    public func imagesLoaded(_ messageID: String, _ data: [String: Data]) {
        // The thread may have been left meanwhile.
        guard picturesAsked[messageID] != nil else { return }
        pictures[messageID] = data
        onChange()
    }
}
