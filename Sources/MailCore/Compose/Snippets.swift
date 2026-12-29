import Foundation
import GRDB

/// A text to reuse. `{first_name}` and its like are filled in when it is put into a message.
public struct Snippet: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var body: String

    public init(id: String = UUID().uuidString, name: String, body: String) {
        self.id = id
        self.name = name
        self.body = body
    }

    /// What is typed after ";" to get it.
    public var trigger: String { Self.trigger(name) }

    public static func isTriggerCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "-" || character == "_"
    }

    public static func trigger(_ name: String) -> String {
        let joined = name.split(whereSeparator: \.isWhitespace).joined(separator: "-").lowercased()
        return String(joined.filter(isTriggerCharacter).prefix(40))
    }
}

public struct SnippetBook: Codable, Equatable, Sendable {
    public var snippets: [Snippet]
    /// The name `{my_name}` stands for. An account has only a label of its own, not a person's name.
    public var myName: String

    public init(snippets: [Snippet] = [], myName: String = "") {
        self.snippets = snippets
        self.myName = myName
    }
}

extension MailStore {
    public func snippetBook() throws -> SnippetBook {
        let body = try db.read { db in try String.fetchOne(db, sql: "SELECT value FROM setting WHERE key = 'snippets'") }
        guard let body else { return SnippetBook() }
        return try JSONDecoder().decode(SnippetBook.self, from: Data(body.utf8))
    }

    public func saveSnippetBook(_ book: SnippetBook) throws {
        let body = String(decoding: try JSONEncoder().encode(book), as: UTF8.self)
        try write { db in
            try db.execute(sql: "INSERT OR REPLACE INTO setting (key, value) VALUES ('snippets', ?)", arguments: [body])
        }
    }
}

/// Fills a snippet in. What cannot be filled stays as ⟦name⟧, which blocks sending.
/// Values come from mail headers, so they are cleaned, and nothing filled in is read again.
public enum SnippetText {
    public struct Values: Equatable, Sendable {
        public var firstName: String?
        public var company: String?
        public var domain: String?
        public var myName: String?
        public var date: String?

        public init(recipient: Address?, myName: String, date: String) {
            firstName = recipient.flatMap { SnippetText.firstName($0) }
            domain = recipient.flatMap { SnippetText.domain($0.email) }
            company = domain.flatMap(SnippetText.company)
            self.myName = SnippetText.clean(myName)
            self.date = SnippetText.clean(date)
        }
    }

    public struct Filled: Equatable, Sendable {
        public var text: String
        /// What to select in `text`: the first blank, else where `{cursor}` was, else the end.
        public var selection: NSRange
    }

    private static let variables: Set<String> = ["first_name", "company", "domain", "my_name", "date"]
    private static let token = "\\{(first_name|company|domain|my_name|date|cursor|field:[^{}⟦⟧\\n]{1,40})\\}"
    private static let blank = "⟦(first_name|company|domain|my_name|date|field:[^⟦⟧\\n]{1,40})⟧"

    private static func matches(_ pattern: String, _ text: String) -> [NSTextCheckingResult] {
        let regex = try! NSRegularExpression(pattern: pattern)
        return regex.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
    }

    public static func expand(_ template: String, _ values: Values) -> Filled {
        let source = template as NSString
        let result = NSMutableString(string: "")
        var at = 0, cursor: Int?
        for match in matches(token, template) {
            result.append(source.substring(with: NSRange(location: at, length: match.range.location - at)))
            at = match.range.upperBound
            let name = source.substring(with: match.range(at: 1))
            let value: String? = switch name {
            case "first_name": values.firstName
            case "company": values.company
            case "domain": values.domain
            case "my_name": values.myName
            case "date": values.date
            default: nil
            }
            if name == "cursor" { cursor = cursor ?? result.length }
            else { result.append(value ?? "⟦\(name)⟧") }
        }
        result.append(source.substring(from: at))
        let text = result as String
        let selection = blanks(text).first ?? NSRange(location: cursor ?? result.length, length: 0)
        return Filled(text: text, selection: selection)
    }

    /// Where something is still to be filled in, in UTF-16 units as a text view counts.
    public static func blanks(_ text: String) -> [NSRange] {
        // Every message sent is looked through, and nearly none has a blank.
        guard text.contains("⟦") else { return [] }
        return matches(blank, text).map(\.range)
    }

    /// The blanks, and what is left of one that was half deleted or changed: none of it may be sent.
    public static func unfinished(_ text: String) -> [NSRange] {
        guard text.contains("⟦") || text.contains("⟧") else { return [] }
        return matches("⟦[^⟦⟧\\n]*⟧?|⟧", text).map(\.range)
    }

    /// The names of the blanks, each once, without "field:".
    public static func blankNames(_ text: String) -> [String] {
        var seen: [String] = []
        for range in blanks(text) {
            var name = String((text as NSString).substring(with: range).dropFirst().dropLast())
            if name.hasPrefix("field:") { name.removeFirst("field:".count) }
            if !seen.contains(name) { seen.append(name) }
        }
        return seen
    }

    /// Blanks back into variables, for text that becomes a snippet.
    public static func template(_ text: String) -> String {
        let result = NSMutableString(string: text)
        for range in blanks(text).reversed() {
            let inner = result.substring(with: NSRange(location: range.location + 1, length: range.length - 2))
            result.replaceCharacters(in: range, with: "{\(inner)}")
        }
        return result as String
    }

    /// One short line with no control or direction characters and nothing that reads as a blank.
    static func clean(_ value: String) -> String? {
        let kept = value.unicodeScalars.filter { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .unassigned: false
            default: !"{}⟦⟧<>".unicodeScalars.contains(scalar)
            }
        }
        let result = String(String(String.UnicodeScalarView(kept)).prefix(60)).trimmingCharacters(in: .whitespaces)
        return result.isEmpty ? nil : result
    }

    static func firstName(_ address: Address) -> String? {
        guard var name = clean(address.name), !name.contains("@") else { return nil }
        // "Kowalski, Jan"
        if let comma = name.firstIndex(of: ",") { name = String(name[name.index(after: comma)...]) }
        let quotes = CharacterSet(charactersIn: "\"'“”„")
        for word in name.split(whereSeparator: \.isWhitespace) {
            let word = word.trimmingCharacters(in: quotes)
            // Titles such as "Dr." and notes in brackets are not names.
            guard !word.hasSuffix("."), word.allSatisfy({ $0.isLetter || "-'’".contains($0) }),
                  word.contains(where: \.isLetter), word.count <= 40 else { continue }
            return word
        }
        return nil
    }

    /// Nil for a public mail service, which says nothing about where someone works.
    static func domain(_ email: String) -> String? {
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !Facts.isPublicAddress(email) else { return nil }
        let domain = parts[1].lowercased()
        let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, domain.count <= 80, labels.allSatisfy({ !$0.isEmpty }),
              domain.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." }) else { return nil }
        return domain
    }

    static func company(_ domain: String) -> String? {
        let labels = domain.split(separator: ".").map(String.init)
        let second: Set<String> = ["co", "com", "net", "org", "gov", "edu", "ac"]
        let suffix = labels.count >= 3 && labels.last!.count == 2 && second.contains(labels[labels.count - 2]) ? 2 : 1
        let name = labels[labels.count - suffix - 1]
        guard !name.hasPrefix("xn--") else { return nil }
        return name.prefix(1).uppercased() + name.dropFirst()
    }
}
