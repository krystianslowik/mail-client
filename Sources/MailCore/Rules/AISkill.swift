import Foundation

/// Instructions the owner keeps for writing, asked for as `/name`.
public struct AISkill: Codable, Equatable, Sendable, Identifiable {
    /// Longer than this is cut: it is sent, and paid for, with every use.
    public static let limit = 40_000

    public var id: String
    public var name: String
    public var instructions: String

    public init(id: String = UUID().uuidString, name: String, instructions: String) {
        self.id = id
        self.name = name
        self.instructions = String(instructions.prefix(Self.limit))
    }

    public var trigger: String { Snippet.trigger(name) }

    /// A SKILL.md: the name from its frontmatter, the rest as instructions. Only the text is used;
    /// scripts and other files a skill may come with mean nothing to a model that only writes.
    public static func parse(_ markdown: String, fallbackName: String) -> AISkill {
        var lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var name = fallbackName
        if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") {
            for line in lines[1..<end] where line.hasPrefix("name:") {
                let value = line.dropFirst(5).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                if !value.isEmpty { name = value }
            }
            lines.removeSubrange(0...end)
        }
        return AISkill(name: name, instructions: lines.joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

extension AISettings {
    /// The skill a wish begins with, and what was said after its name.
    public func skill(in wish: String) -> (skill: AISkill, rest: String)? {
        guard wish.hasPrefix("/") else { return nil }
        let word = wish.dropFirst().prefix { !$0.isWhitespace }
        guard let found = skills.first(where: { !$0.trigger.isEmpty && $0.trigger == word.lowercased() }) else { return nil }
        return (found, wish.dropFirst(word.count + 1).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
