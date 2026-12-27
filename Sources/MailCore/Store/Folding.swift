import Foundation

/// Search normalization. FTS5 tokenizers do not map "ł" to "l", so text is folded before indexing and querying.
public enum Folding {
    public static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
            .replacingOccurrences(of: "ł", with: "l")
    }

    /// An FTS5 MATCH expression with prefix matching. Returns nil when there is nothing to search for.
    public static func matchExpression(_ query: String) -> String? {
        let terms = fold(query).split { !$0.isLetter && !$0.isNumber }
        return terms.isEmpty ? nil : terms.map { "\"\($0)\"*" }.joined(separator: " ")
    }
}
