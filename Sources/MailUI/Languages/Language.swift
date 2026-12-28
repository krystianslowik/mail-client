import Foundation

/// Adding a language: one file that conforms to `Strings`, and a case here.
public enum Language: String, CaseIterable, Sendable {
    case en, pl

    public var strings: any Strings {
        switch self {
        case .en: English()
        case .pl: Polish()
        }
    }

    /// Its own name, so it can be found whatever language is on.
    public var name: String {
        switch self {
        case .en: "English"
        case .pl: "Polski"
        }
    }
}
