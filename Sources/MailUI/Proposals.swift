import Foundation
import MailCore

/// Answers the model wrote before the owner came to the mail.
extension MailModel {
    public func hasProposal(_ key: ThreadKey) -> Bool { proposals[key] != nil }

    /// The open reply still begins with what the model wrote.
    public var opensWithProposal: Bool {
        guard let proposed, let composer else { return false }
        return composer.draft.id == proposed.draftID && composer.body.hasPrefix(proposed.text)
    }

    /// Throws the proposal away and leaves what the owner has written under it.
    public func startEmpty() {
        guard opensWithProposal, let proposed, var next = composer else { return }
        let rest = next.body.dropFirst(proposed.text.count)
        next.seed = signature(next.draft.accountID)
        next.problem = nil
        composer = next
        self.proposed = nil
        attempt { try store.forgetAhead(next.draft.id) }
        if let thread = next.draft.threadID { attempt { try store.dropProposal(ThreadKey(next.draft.accountID, thread)) } }
        let own = String(rest.drop { $0 == "\n" })
        // Nothing of the owner's in it yet: then there is nothing to save.
        func bare(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        if bare(own) == bare(next.seed), (try? store.draft(next.draft.id)) == nil { composer?.body = next.seed } else { edit(.body, own) }
        reload()
    }

    /// The reply the card of a loose end opens: to everyone when several were written to.
    public func openProposal() {
        guard let current, hasProposal(current.key), let message = messages.last(where: { !$0.labelIDs.contains("DRAFT") }) else { return }
        let others = ((message.participants[.to] ?? []) + (message.participants[.cc] ?? [])).filter { !isOwn($0, current.accountID) }
        if others.isEmpty { reply() } else { replyAll() }
    }
}
