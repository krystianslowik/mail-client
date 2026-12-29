import Foundation

/// A search as typed, in Gmail's syntax. Everything that is not a known operator with a usable
/// value is plain text.
public struct SearchQuery: Sendable, Equatable {
    /// Where to look. Spam and trash are searched only when `in:` asks for them.
    public enum Scope: Sendable, Equatable { case live, spam, trash, anywhere }

    /// Words are folded and hold letters and numbers only.
    enum Kind: Sendable, Equatable {
        case text([String], phrase: Bool)
        case person(role: ParticipantRole, words: [String])
        /// `from:me`, `to:me`, `cc:me`.
        case me(role: ParticipantRole)
        case subject([String])
        case filename(String)
        case attachment
        /// A label by the name the reader knows, folded as `labelKey` does.
        case label(String)
        /// A label by its Gmail id.
        case system(String)
        /// Sent before this time, or else at or after it.
        case date(before: Bool, Double)
    }

    struct Term: Sendable, Equatable {
        var kind: Kind
        var negated = false
    }

    private(set) var terms: [Term] = []
    /// The value of each term as typed, accents and all, in the order of `terms`.
    private(set) var written: [String] = []
    public private(set) var scope = Scope.live
    /// The same search for Gmail's `q`: dates become seconds, which Gmail does not read as Pacific time.
    public private(set) var gmail = ""

    /// Nothing to look for.
    public var isEmpty: Bool { terms.isEmpty && scope == .live }

    /// A query is typed by hand; more than this is a paste.
    private static let termLimit = 30

    public init(_ text: String, now: Date = Date(), calendar: Calendar = .current) {
        var sent: [String] = []
        for token in Self.tokens(text) {
            var forGmail = token.written
            if terms.count < Self.termLimit, let parsed = read(token, now: now, calendar: calendar) {
                if let term = parsed.term {
                    terms.append(term)
                    written.append(token.value)
                }
                if let rewritten = parsed.gmail { forGmail = (token.negated ? "-" : "") + rewritten }
            }
            sent.append(forGmail)
        }
        gmail = sent.joined(separator: " ")
    }

    private struct Token {
        var negated = false
        /// The operator, lower-cased; nil for plain text.
        var name: String?
        var value = ""
        var quoted = false
        var written = ""
    }

    private static let operators: Set<String> = [
        "from", "to", "cc", "subject", "label", "has", "filename", "is", "in",
        "before", "after", "older_than", "newer_than",
    ]

    /// Keyboards and text fields like to curl quotes.
    private static let quotes: Set<Character> = ["\"", "\u{201C}", "\u{201D}", "\u{201E}"]

    private static func tokens(_ text: String) -> [Token] {
        var tokens: [Token] = []
        var rest = Substring(text)
        func word() -> Substring {
            let word = rest.prefix { !$0.isWhitespace }
            rest = rest.dropFirst(word.count)
            return word
        }
        /// The inside of the quotes at the front; nil when they are never closed.
        func phrase() -> String? {
            let inside = rest.dropFirst()
            guard let end = inside.firstIndex(where: quotes.contains) else { return nil }
            rest = inside[inside.index(after: end)...]
            return String(inside[..<end])
        }
        while true {
            rest = rest.drop { $0.isWhitespace }
            guard !rest.isEmpty else { return tokens }
            var token = Token()
            if rest.first == "-", let next = rest.dropFirst().first, !next.isWhitespace {
                token.negated = true
                rest = rest.dropFirst()
            }
            let start = rest
            if let colon = rest.firstIndex(of: ":"), operators.contains(rest[..<colon].lowercased()) {
                token.name = rest[..<colon].lowercased()
                rest = rest[rest.index(after: colon)...]
            }
            if let first = rest.first, quotes.contains(first), let inside = phrase() {
                token.value = inside
                token.quoted = true
            } else {
                token.value = String(word())
            }
            let raw = String(start[..<rest.startIndex].map { quotes.contains($0) ? "\"" : $0 })
            token.written = (token.negated ? "-" : "") + raw
            tokens.append(token)
        }
    }

    private static func words(_ text: String) -> [String] {
        Folding.fold(text).split { !$0.isLetter && !$0.isNumber }
            // A quote can hide inside one character with a letter; it must not reach FTS.
            .map { String(String.UnicodeScalarView($0.unicodeScalars.filter { $0 != "\"" })) }
            .filter { !$0.isEmpty }
    }

    /// How label names are compared: Gmail writes spaces and slashes as dashes.
    static func labelKey(_ name: String) -> String {
        Folding.fold(name).replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: "/", with: "-")
    }

    private typealias Read = (term: Term?, gmail: String?)

    private mutating func read(_ token: Token, now: Date, calendar: Calendar) -> Read? {
        func term(_ kind: Kind, negated: Bool = token.negated, gmail: String? = nil) -> Read {
            (Term(kind: kind, negated: negated), gmail)
        }
        func text() -> Read? {
            let words = Self.words(token.name.map { "\($0):\(token.value)" } ?? token.value)
            return words.isEmpty ? nil : term(.text(words, phrase: token.quoted))
        }
        guard let name = token.name else { return text() }
        let value = token.value.lowercased()
        // Half typed.
        if value.isEmpty { return (nil, nil) }
        switch name {
        case "from", "to", "cc":
            let role: ParticipantRole = name == "from" ? .from : name == "to" ? .to : .cc
            if value == "me" { return term(.me(role: role)) }
            let words = Self.words(value)
            return words.isEmpty ? text() : term(.person(role: role, words: words))
        case "subject":
            let words = Self.words(value)
            return words.isEmpty ? text() : term(.subject(words))
        case "filename": return term(.filename(Folding.fold(value)))
        case "label": return term(.label(Self.labelKey(value)))
        case "has": return value == "attachment" ? term(.attachment) : text()
        case "is":
            switch value {
            case "unread": return term(.system("UNREAD"))
            case "read": return term(.system("UNREAD"), negated: !token.negated)
            case "starred": return term(.system("STARRED"))
            default: return text()
            }
        case "in":
            switch value {
            case "inbox": return term(.system("INBOX"))
            case "sent": return term(.system("SENT"))
            case "spam", "trash":
                if token.negated { return term(.system(value.uppercased())) }
                scope = value == "spam" ? .spam : .trash
                return (nil, nil)
            case "anywhere":
                if !token.negated { scope = .anywhere }
                return (nil, nil)
            default: return text()
            }
        case "before", "after":
            guard let day = Self.day(value, calendar) else { return text() }
            let time = day.timeIntervalSince1970
            return term(.date(before: name == "before", time), gmail: "\(name):\(Int(time))")
        default: // older_than, newer_than
            guard let date = Self.ago(value, from: now, calendar) else { return text() }
            return term(.date(before: name == "older_than", date.timeIntervalSince1970))
        }
    }

    /// 2025/03/31 or 2025-03-31, at the start of that day here.
    private static func day(_ value: String, _ calendar: Calendar) -> Date? {
        let parts = value.split(omittingEmptySubsequences: false) { $0 == "/" || $0 == "-" }.map { Int($0) }
        guard parts.count == 3, let year = parts[0], let month = parts[1], let day = parts[2],
              (1970...9999).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        let zone = calendar.timeZone
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              calendar.component(.day, from: date) == day else { return nil }
        return date
    }

    /// 3d, 2m, 1y.
    private static func ago(_ value: String, from now: Date, _ calendar: Calendar) -> Date? {
        guard let unit = value.last, let count = Int(value.dropLast()), (0...9999).contains(count) else { return nil }
        let component: Calendar.Component
        switch unit {
        case "d": component = .day
        case "m": component = .month
        case "y": component = .year
        default: return nil
        }
        return calendar.date(byAdding: component, value: -count, to: now)
    }
}
