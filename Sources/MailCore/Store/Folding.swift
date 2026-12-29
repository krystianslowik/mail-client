import Foundation

/// Search normalization. FTS5 tokenizers do not map "ł" to "l", so text is folded before indexing and querying.
public enum Folding {
    public static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
            .replacingOccurrences(of: "ł", with: "l")
    }
}
