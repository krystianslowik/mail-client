import MailCore

extension MailModel {
    /// Google's comment and share notices paint a white card around a few lines of text. They are
    /// written matter and follow the app's colours.
    public static func isDocsNotice(_ message: Message) -> Bool {
        guard let from = message.participants[.from]?.first?.email.lowercased() else { return false }
        if from == "comments-noreply@docs.google.com" { return true }
        return from.hasPrefix("drive-shares-") && from.hasSuffix("noreply@google.com")
    }
}
