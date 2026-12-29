import Foundation
import MailCore

/// A thread that offers a way off its list.
public struct UnsubscribeOffer: Equatable, Sendable {
    public var accountID: String
    public var messageID: String
    public var sender: String
    /// The host or address the request goes to.
    public var target: String
    public var links: UnsubscribeLinks
}

extension MailModel {
    /// From the latest message that offers it. Not for spam: answering tells the sender you read it.
    public var unsubscribeOffer: UnsubscribeOffer? {
        guard let cursor, !messages.contains(where: { $0.labelIDs.contains("SPAM") }) else { return nil }
        for message in messages.reversed() where !message.labelIDs.contains("SENT") {
            guard let links = UnsubscribeLinks(message.listUnsubscribe) else { continue }
            let from = message.participants[.from]?.first
            let target = links.web?.host ?? links.mail.flatMap(UnsubscribeLinks.letter)?.to ?? ""
            return UnsubscribeOffer(accountID: cursor.accountID, messageID: message.id,
                                    sender: from.map { $0.name.isEmpty ? $0.email : $0.name } ?? "",
                                    target: target, links: links)
        }
        return nil
    }

    public var asksUnsubscribe: Bool {
        unsubscribeAsked != nil && unsubscribeAsked == unsubscribeOffer?.messageID
    }

    public func askUnsubscribe() {
        unsubscribeAsked = unsubscribeOffer?.messageID
        onChange()
    }

    public func cancelUnsubscribe() {
        unsubscribeAsked = nil
        onChange()
    }

    /// The only way anything leaves: the reader said yes.
    public func confirmUnsubscribe() {
        guard asksUnsubscribe, let offer = unsubscribeOffer else { return }
        unsubscribeAsked = nil
        onEffect(.checkUnsubscribe(accountID: offer.accountID, messageID: offer.messageID, offer.links))
        onChange()
    }

    /// One click where the list allows it, else its page, else a letter left for the reader to send.
    public func leave(_ links: UnsubscribeLinks, post: String, from accountID: String) {
        if let web = links.web, UnsubscribeLinks.allowsOneClick(post) {
            onEffect(.unsubscribe(web))
        } else if let web = links.web {
            onEffect(.open(web))
        } else if let letter = links.mail.flatMap(UnsubscribeLinks.letter) {
            writeLetter(to: letter.to, subject: letter.subject, body: letter.body, from: accountID)
        }
    }

    public func unsubscribed(_ ok: Bool) {
        if ok { toast = Toast(text: text.unsubscribed, canUndo: false) }
        reportProblem(ok ? nil : text.unsubscribeFailed)
    }
}
