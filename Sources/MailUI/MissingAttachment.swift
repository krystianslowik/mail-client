import Foundation
import MailCore

/// Asks once when a message speaks of an attachment and carries none.
enum AttachmentMention {
    /// Words that say a file is there, not ones that ask the reader for one.
    private static let pattern = [
        "\\b(attached|attaching|attachments?|enclosed|enclosing)\\b",
        "\\b(i|i'll|i’ll|i will|i've|i’ve|we|let me) attach\\b",
        "\\b(zalaczam|zalaczamy|zalaczylem|zalaczylam|zalaczylismy|zalaczone|zalaczony|zalaczona|zalaczonym|zalaczonej)\\b",
        "\\b(zalacznik|zalaczniki|zalaczniku|zalaczeniu|zalaczeniem)\\b",
        "\\b(dolaczam|dolaczamy|dolaczylem|dolaczylam|dolaczone|dolaczony)\\b",
    ].joined(separator: "|")

    /// Only what was written: not the signature and not what is quoted.
    static func found(in body: String, signature: String) -> Bool {
        var body = body.replacingOccurrences(of: "\r\n", with: "\n")
        let signature = signature.replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !signature.isEmpty, let range = body.range(of: signature, options: .backwards) { body.removeSubrange(range) }
        let lines = body.split(separator: "\n", omittingEmptySubsequences: false)
        var own = lines.prefix { $0 != "-- " && $0 != "--" }.joined(separator: "\n")
        own = Quotes.splitText(own) ?? own
        own = own.split(separator: "\n").filter { !$0.drop(while: \.isWhitespace).hasPrefix(">") }.joined(separator: "\n")
        return Folding.fold(own).range(of: pattern, options: .regularExpression) != nil
    }
}

extension MailModel {
    /// True when the question was put, and the send waits for its answer. `later` says which send.
    func asksForAttachment(later: Bool) -> Bool {
        guard let current = composer, !attachmentAsked.contains(current.draft.id), current.draft.files.isEmpty,
              current.draft.awaiting == nil,
              AttachmentMention.found(in: current.body, signature: signature(current.draft.accountID)) else { return false }
        attachmentAsked.insert(current.draft.id)
        attachmentLater = later
        show(.missingAttachment)
        return true
    }

    var attachmentEntries: [(OverlayRow, () -> Void)] {
        let later = attachmentLater
        return [
            (OverlayRow(title: text.backToMessage, shortcut: "1"), {}),
            (OverlayRow(title: later ? text.sendLaterAnyway : text.sendAnyway, shortcut: "2"),
             { if later { self.showSendLater() } else { self.send() } }),
        ]
    }
}
