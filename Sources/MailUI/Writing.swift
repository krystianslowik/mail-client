import Foundation
import MailCore

/// Summaries and drafts written by the model, when its owner asks.
public struct Summary: Equatable, Sendable {
    /// The newest message it covers: a later one makes it old.
    public var upTo: String
    /// Nil while it is being written.
    public var text: String?
}

extension MailModel {
    /// Whether the model may be asked about this account.
    public func canWrite(_ accountID: String) -> Bool {
        hasKey && accounts.first { $0.id == accountID }?.ai == true
    }

    public var canSummarize: Bool {
        // A model never reads trash or spam.
        guard let thread = current, marked.isEmpty, !messages.isEmpty, bin == nil else { return false }
        return canWrite(thread.accountID)
    }

    /// The summary of the thread on screen, if it still covers all of it.
    public var summary: Summary? {
        guard let cursor, let known = summaries[cursor], known.upTo == messages.last?.id else { return nil }
        return known
    }

    /// True when every body is here; otherwise they are fetched and the user is told.
    private func bodiesReady(_ accountID: String) -> Bool {
        let missing = messages.filter { $0.bodyText == nil && $0.bodyHTML == nil }.map(\.id)
        if missing.isEmpty { return true }
        toast = Toast(text: text.loadingBody, canUndo: false)
        onEffect(.loadBodies(accountID: accountID, messageIDs: missing))
        onChange()
        return false
    }

    public func summarize() {
        guard canSummarize, let cursor, let last = messages.last?.id, summary == nil,
              bodiesReady(cursor.accountID) else { return }
        summaries[cursor] = Summary(upTo: last)
        onEffect(.summarize(cursor, language: language.name))
        onChange()
    }

    public func summarized(_ key: ThreadKey, _ result: String?, problem: String? = nil) {
        if let result { summaries[key]?.text = result }
        else {
            summaries[key] = nil
            if let problem { toast = Toast(text: problem, canUndo: false) }
        }
        onChange()
    }

    public var canDraft: Bool { composer.map { canWrite($0.draft.accountID) } ?? false }

    public func showDraftWish() {
        guard canDraft, writingDraft == nil else { return }
        show(.aiDraft)
    }

    func askForDraft(_ wish: String) {
        guard let open = composer, canWrite(open.draft.accountID) else { return }
        let thread = open.draft.threadID.map { ThreadKey(open.draft.accountID, $0) }
        if thread != nil && !bodiesReady(open.draft.accountID) { return }
        // The answer needs a row to come back to, even if the window is closed meanwhile.
        guard let stored = saved(open.content) else { return }
        composer?.draft = stored
        composer?.problem = text.modelWriting
        writingDraft = stored.id
        onEffect(.writeDraft(draftID: stored.id, thread: thread, accountID: stored.accountID, wish: wish,
                             language: language.name))
    }

    /// The text goes above what is already there; nothing typed is lost.
    public func wrote(_ draftID: String, _ result: String?, problem: String? = nil) {
        writingDraft = nil
        func join(_ rest: String) -> String {
            let rest = String(rest.drop { $0 == "\n" })
            return rest.isEmpty ? result! : result! + "\n\n" + rest
        }
        if var next = composer, next.draft.id == draftID {
            next.problem = problem
            composer = next
            if result != nil { edit(.body, join(next.body)) }
            return onChange()
        }
        if let result, var draft = try? store.draft(draftID), draft.state == .editing {
            draft.body = draft.body.isEmpty ? result : join(draft.body)
            attempt { try store.saveDraft(draft, expected: draft.version) }
            onEffect(.sync)
        } else if let problem {
            toast = Toast(text: problem, canUndo: false)
        }
        reload()
    }
}
