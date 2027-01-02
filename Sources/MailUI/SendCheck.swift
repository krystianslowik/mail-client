import Foundation
import MailCore

/// Asks once, before a send, about what is hard to take back: a promised file that is not there,
/// an address an agent put in, and mail that reaches a company it was not meant for.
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
        Folding.fold(own(body, signature: signature)).range(of: pattern, options: .regularExpression) != nil
    }

    /// What the sender typed, without the signature and the quote.
    static func own(_ body: String, signature: String) -> String {
        var body = body.replacingOccurrences(of: "\r\n", with: "\n")
        let signature = signature.replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !signature.isEmpty, let range = body.range(of: signature, options: .backwards) { body.removeSubrange(range) }
        let lines = body.split(separator: "\n", omittingEmptySubsequences: false)
        var own = lines.prefix { $0 != "-- " && $0 != "--" }.joined(separator: "\n")
        own = Quotes.splitText(own) ?? own
        return own.split(separator: "\n").filter { !$0.drop(while: \.isWhitespace).hasPrefix(">") }.joined(separator: "\n")
    }
}

/// "[name]" or "[data]" that a model or a template left for the sender to fill in.
enum Placeholders {
    static func found(in text: String) -> [String] {
        // Two letters or more: "[x]" is a checkbox and "[1]" a footnote. "](" is a link.
        let pattern = #"\[(?=[^\]\n]*\p{L}{2})\p{L}[^\[\]\n]{1,39}\](?![(\[])"#
        var found: [String] = [], rest = text[...]
        while let range = rest.range(of: pattern, options: .regularExpression) {
            let one = String(rest[range])
            if one != "[sic]" && !found.contains(one) { found.append(one) }
            rest = rest[range.upperBound...]
        }
        return found
    }
}

/// Which companies a message reaches. A public mail service is nobody's company.
enum Companies {
    static func of(_ email: String) -> String? {
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !Facts.isPublicAddress(email) else { return nil }
        let labels = parts[1].lowercased().split(separator: ".").map(String.init)
        guard labels.count >= 2 else { return nil }
        // "mail.acme.co.uk" and "acme.co.uk" are one company.
        let second: Set<String> = ["co", "com", "net", "org", "gov", "edu", "ac"]
        let keep = labels.count >= 3 && labels.last!.count == 2 && second.contains(labels[labels.count - 2]) ? 3 : 2
        return labels.suffix(keep).joined(separator: ".")
    }

    /// The addresses in the header a forwarded message starts with.
    static func inForwardHeader(_ quote: String) -> [String] {
        quote.split(separator: "\n", omittingEmptySubsequences: false).prefix(6).flatMap { line in
            line.split(whereSeparator: { " <>,;:\"()".contains($0) }).map(String.init).filter { $0.contains("@") }
        }
    }
}

extension MailModel {
    /// What there is to ask about `draft`, each with a key that changes when the answer should.
    func sendConcerns(_ draft: Draft, body: String) -> [(key: String, question: String)] {
        var list: [(key: String, question: String)] = []
        let recipients = (draft.to + draft.cc + draft.bcc).map { $0.email.lowercased() }
        func named(_ values: [String]) -> String {
            values.count > 2 ? "\(values.prefix(2).joined(separator: ", ")) +\(values.count - 2)" : values.joined(separator: ", ")
        }
        func ask(_ kind: String, _ values: [String], _ question: (String) -> String) {
            list.append(("\(draft.id) \(kind) \(values.joined(separator: " "))", question(named(values))))
        }

        let byAgent = (try? store.agentRecipients(draft.id)) ?? []
        let added = recipients.filter(byAgent.contains)
        if !added.isEmpty { ask("agent", added, text.agentAdded) }

        let own = Set(accounts.compactMap { Companies.of($0.email) })
        let reached = Set(recipients.compactMap(Companies.of)).subtracting(own)
        if !draft.inReplyTo.isEmpty, let thread = draft.threadID {
            let messages = (try? store.thread(ThreadKey(draft.accountID, thread))) ?? []
            let known = Set(messages.filter { !$0.labelIDs.contains("DRAFT") }
                .flatMap { $0.participants.values.flatMap { $0 } }.compactMap { Companies.of($0.email) })
            let strangers = reached.subtracting(known).sorted()
            if !known.subtracting(own).isEmpty && !strangers.isEmpty { ask("new", strangers, text.newToThread) }
        } else if !draft.quote.isEmpty {
            let source = Set(Companies.inForwardHeader(draft.quote).compactMap(Companies.of)).subtracting(own)
            let strangers = reached.subtracting(source).sorted()
            if !source.isEmpty && !strangers.isEmpty { ask("forward", strangers, text.forwardOutside) }
        } else if reached.count > 1 {
            ask("two", reached.sorted(), text.severalCompanies)
        }

        var written = AttachmentMention.own(body, signature: signature(draft.accountID))
        // The subject of a reply or a forward is somebody else's, with its "[tags]".
        if draft.inReplyTo.isEmpty && draft.quote.isEmpty { written = draft.subject + "\n" + written }
        let unfilled = Placeholders.found(in: written)
        if !unfilled.isEmpty { ask("unfilled", unfilled, text.unfilled) }

        // Two keys would send what nobody has read.
        if let ahead = (try? store.writtenAhead(draft.id)) ?? nil, body.hasPrefix(ahead) {
            list.append(("\(draft.id) proposal", text.unchangedProposal))
        }

        if draft.files.isEmpty && draft.awaiting == nil
            && AttachmentMention.found(in: body, signature: signature(draft.accountID)) {
            list.append(("\(draft.id) attachment", text.noAttachment))
        }
        return list
    }

    /// True when a question was put, and the send waits for its answer.
    func asksBeforeSending(later: Bool, then run: @escaping () -> Void) -> Bool {
        guard let current = composer,
              let concern = sendConcerns(current.draft, body: current.body).first(where: { !sendAsked.contains($0.key) })
        else { return false }
        sendAsked.insert(concern.key)
        sendQuestion = concern.question
        sendOn = (later, run)
        show(.sendCheck)
        return true
    }

    var sendCheckEntries: [(OverlayRow, () -> Void)] {
        guard let on = sendOn else { return [] }
        return [
            (OverlayRow(title: text.backToMessage, shortcut: "1"), {}),
            (OverlayRow(title: on.later ? text.sendLaterAnyway : text.sendAnyway, shortcut: "2"), on.run),
        ]
    }
}
