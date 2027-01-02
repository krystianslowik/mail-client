import Foundation
import MailCore

/// What the square beside a sender shows.
public struct Avatar: Equatable, Sendable {
    public var letters: String
    /// An index into the palette; nil for the reader.
    public var tint: Int?
    /// Set when the company's icon may be shown instead of the letters.
    public var domain: String?
    public var calendar = false
    /// Set when a colleague's photo may be shown instead of all this.
    public var photo: PhotoKey?
}

public struct PhotoKey: Equatable, Hashable, Sendable {
    public var account: String
    public var email: String
}

public enum PhotoState: Equatable, Sendable {
    case off, asking, on
    case failed(PhotoProblem)
}

extension MailModel {
    public func avatar(_ thread: ThreadSummary) -> Avatar {
        guard let name = thread.peerName, let email = thread.peerEmail else {
            return Avatar(letters: Self.letters(text.me), tint: nil, domain: nil)
        }
        var avatar = avatar(name: name, email: email, account: thread.accountID)
        avatar.calendar = Self.isInvitation(thread.subject)
        return avatar
    }

    public func avatar(_ message: Message, accountID: String) -> Avatar {
        let from = message.participants[.from]?.first
        guard let from, !isOwn(from, accountID) else {
            return Avatar(letters: Self.letters(from == nil ? "?" : text.me), tint: nil, domain: nil)
        }
        return avatar(name: from.name.isEmpty ? from.email : from.name, email: from.email, account: accountID)
    }

    public func avatar(_ person: Address) -> Avatar {
        avatar(name: person.name.isEmpty ? person.email : person.name, email: person.email, account: "")
    }

    private func avatar(name: String, email: String, account: String) -> Avatar {
        // With all accounts together the colour says whose mail it is; otherwise it tells senders apart.
        let mixed = scope == nil && accounts.count > 1
        let tint = mixed ? tint(account) : Int(Self.hash(email.lowercased()) % 6)
        let domain = senderIcons ? SenderDomain.of(email, own: accounts.map(\.email)) : nil
        let photo = photos[account] == .on ? PhotoKey(account: account, email: email.lowercased()) : nil
        return Avatar(letters: Self.letters(name), tint: tint, domain: domain, photo: photo)
    }

    /// First letters of the first and last word: "Ala Nowak" is AN.
    static func letters(_ name: String) -> String {
        let words = name.prefix { $0 != "@" }.split { !$0.isLetter && !$0.isNumber }
        let picked = words.count > 1 ? [words.first!, words.last!] : Array(words.prefix(1))
        let letters = picked.compactMap(\.first).map(String.init).joined().uppercased()
        return letters.isEmpty ? "?" : letters
    }

    /// The same colour for an address on every run.
    static func hash(_ text: String) -> UInt32 {
        text.utf8.reduce(2_166_136_261) { ($0 ^ UInt32($1)) &* 16_777_619 }
    }

    /// Calendar mail has a set form: a lead word, the event, "@" and its time.
    static func isInvitation(_ subject: String) -> Bool {
        let leads = ["Invitation:", "Invitation with note:", "Updated invitation", "Canceled event", "Accepted:",
                     "Declined:", "Tentatively Accepted:", "Zaproszenie:", "Zaktualizowane zaproszenie"]
        return subject.contains(" @ ") && leads.contains { subject.hasPrefix($0) }
    }
}
