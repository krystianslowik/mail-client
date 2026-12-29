import Foundation

/// Search normalization. FTS5 tokenizers do not map "ł" to "l", so text is folded before indexing and querying.
public enum Folding {
    public static func fold(_ text: String) -> String {
        // Nothing to take off plain ASCII, and search folds a field of every message it tests.
        if text.utf8.allSatisfy({ $0 < 128 }) { return text.lowercased() }
        return text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
            .replacingOccurrences(of: "ł", with: "l")
    }
}
