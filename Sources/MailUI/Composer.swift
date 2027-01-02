import Foundation
import MailCore

/// The message being written in the window. The fields hold what was typed; the draft is what is stored.
public struct Composer: Equatable, Sendable {
    public enum Field: Sendable { case to, cc, bcc, subject, body }

    public var draft: Draft
    public var to: String
    public var cc: String
    public var bcc: String
    public var subject: String
    public var body: String
    /// A reply sits under its thread; a new message is a window of its own.
    public var inline: Bool
    public var problem: String?
    public var completion: Completion?
    /// The selection of the body, once it has had the caret.
    public var selection: NSRange?
    public var snippetList: SnippetList?
    public var insertion: BodyInsertion?
    /// What the body held before anything was typed: the signature.
    var seed = ""

    /// It belongs to a thread of its account. Mail without a Message-ID leaves nothing to refer to,
    /// but its answer stands under the thread all the same.
    var isReply: Bool { inline || !draft.inReplyTo.isEmpty }

    /// Nothing was written beyond what the app put there.
    var isBlank: Bool {
        var content = content
        if content.body == seed { content.body = "" }
        return content.isBlank
    }

    init(_ draft: Draft, inline: Bool) {
        self.draft = draft
        self.inline = inline
        to = draft.to.map(\.written).joined(separator: ", ")
        cc = draft.cc.map(\.written).joined(separator: ", ")
        bcc = draft.bcc.map(\.written).joined(separator: ", ")
        subject = draft.subject
        body = draft.body
    }

    var content: Draft {
        var draft = draft
        draft.to = Address.list(from: to)
        draft.cc = Address.list(from: cc)
        draft.bcc = Address.list(from: bcc)
        draft.subject = subject
        draft.body = body
        return draft
    }
}

enum ReplyKind { case sender, all, forward }

extension MailModel {
    var senderAccount: String? {
        scope ?? accounts.first { $0.id == defaultSender }?.id ?? accounts.first?.id
    }

    func signature(_ accountID: String) -> String {
        let text = accounts.first { $0.id == accountID }?.signature ?? ""
        return text.isEmpty ? "" : "\n\n" + text
    }

    public func compose() {
        guard let account = senderAccount else { return }
        var composer = Composer(Draft(accountID: account, body: signature(account)), inline: false)
        composer.seed = composer.body
        open(composer: composer)
    }

    /// A new message already filled in, from the account that got the mail. Nothing is sent.
    func writeLetter(to: String, subject: String, body: String, from accountID: String) {
        let draft = Draft(accountID: accountID, to: Address.list(from: to), subject: subject, body: body)
        open(composer: Composer(saved(draft) ?? draft, inline: false))
    }

    /// A mailto: link, clicked in a mail or handed over by another app. It only fills the window;
    /// nothing is stored until the user changes it, and sending is theirs.
    public func compose(link: URL, account: String? = nil) {
        guard let mailto = Mailto(link), let account = account ?? senderAccount else { return }
        let signed = signature(account)
        let draft = Draft(accountID: account, to: mailto.to, cc: mailto.cc, bcc: mailto.bcc,
                          subject: mailto.subject, body: mailto.body + signed)
        var composer = Composer(draft, inline: false)
        composer.seed = signed
        open(composer: composer)
    }

    public func reply() { answer(.sender) }
    public func replyAll() { answer(.all) }
    public func forward() { answer(.forward) }
    /// The same for one message of the thread rather than its last.
    func reply(to id: String) { answer(.sender, to: id) }
    func replyAll(to id: String) { answer(.all, to: id) }
    func forward(_ id: String) { answer(.forward, to: id) }

    private func answer(_ kind: ReplyKind, to id: String? = nil) {
        guard let thread = current, marked.isEmpty,
              let message = messages.last(where: { !$0.labelIDs.contains("DRAFT") && (id == nil || $0.id == id) })
        else { return }
        if kind != .forward, let existing = localDraft(of: thread.key) {
            // A scheduled answer is changed from its card, not by pressing reply.
            if existing.state == .queued {
                toast = Toast(text: text.scheduledFor(due(existing.sendAt ?? now())), canUndo: false)
                return onChange()
            }
            return editDraft(existing.id)
        }
        // Quoting or forwarding a message that is only headers so far would lose its text and files.
        guard message.bodyText != nil || message.bodyHTML != nil else {
            toast = Toast(text: text.loadingBody, canUndo: false)
            onEffect(.loadBodies(accountID: thread.accountID, messageIDs: [message.id]))
            return onChange()
        }
        let account = thread.accountID
        var draft = replyDraft(kind, to: message, thread: thread.key)
        // What was written ahead answers the last mail, not one picked from the thread.
        let ahead = kind != .forward && message.id == messages.last(where: { !$0.labelIDs.contains("DRAFT") })?.id ? proposals[thread.key] : nil
        if let ahead { draft.body = ahead + (draft.body.hasPrefix("\n") || draft.body.isEmpty ? "" : "\n\n") + draft.body }
        var composer = Composer(draft, inline: kind != .forward)
        // As the seed it is no work of the owner's: closing the reply leaves no draft behind.
        composer.seed = composer.body
        if let ahead {
            proposed = (draft.id, ahead)
            attempt { try store.markAhead(draft.id, ahead) }
            composer.problem = text.proposedNote
        }
        // A mail stored with all its parts and none of them a file has nothing to wait for. What an
        // earlier build stored may lack some, so it is asked for.
        if kind == .forward && (!message.partsComplete || !message.attachments.isEmpty) {
            // The draft must exist before its attachments can be added.
            guard let saved = saved(composer.content) else { return }
            attempt { try store.setAwaiting(saved.id, message.id) }
            composer.draft = (try? store.draft(saved.id)) ?? saved
            onEffect(.copyAttachments(draftID: saved.id, accountID: account, messageID: message.id))
        }
        open(composer: composer)
    }

    /// The draft that answers or passes on a message.
    func replyDraft(_ kind: ReplyKind, to message: Message, thread: ThreadKey) -> Draft {
        let account = thread.accountID
        func own(_ address: Address) -> Bool { isOwn(address, account) }
        let from = message.participants[.from] ?? []
        let original = message.participants[.to] ?? []
        var to: [Address] = [], cc: [Address] = []
        if kind != .forward {
            // Answering one's own message goes to the same people again.
            if from.first.map(own) == true { to = original }
            else { to = message.participants[.replyTo] ?? from }
            if kind == .all {
                var seen = Set(to.map { $0.email.lowercased() })
                cc = (original + (message.participants[.cc] ?? []))
                    .filter { !own($0) && seen.insert($0.email.lowercased()).inserted }
            }
        }
        let came = (from.first.map(own) == true ? from : original + (message.participants[.cc] ?? [])).map { $0.email.lowercased() }
        let sender = came.first { $0 == accounts.first { $0.id == account }?.email.lowercased() || aliases[account]?.contains($0) == true }
        let prefix = kind == .forward ? "Fwd: " : "Re: "
        let subject = message.subject.lowercased().hasPrefix(prefix.lowercased()) ? message.subject : prefix + message.subject
        let text = message.bodyText ?? HTMLText.plain(message.bodyHTML ?? "")
        let body = (text.isEmpty ? message.snippet : text).trimmingCharacters(in: .whitespacesAndNewlines)
        let date = self.text.fullDate(Calendar.current.component(.day, from: message.date),
                                      Calendar.current.component(.month, from: message.date),
                                      Calendar.current.component(.year, from: message.date))
        var draft = Draft(accountID: account, to: to, cc: cc, subject: subject, body: signature(account))
        if let sender, aliases[account]?.contains(sender) == true { draft.sender = sender }
        if kind == .forward {
            let author = from.first?.written ?? ""
            let recipients = original.map(\.written).joined(separator: ", ")
            draft.quote = self.text.forwardHeader(from: author, date: date, subject: message.subject, to: recipients)
                + "\n\n" + body
        } else {
            draft.threadID = thread.threadID
            draft.inReplyTo = message.messageIDHeader
            draft.references = [message.references, message.messageIDHeader]
                .filter { !$0.isEmpty }.joined(separator: " ")
            let author = from.first.map { $0.shown } ?? ""
            if quoteReplies {
                draft.quote = self.text.wrote(date: date, name: author) + "\n"
                    + body.split(separator: "\n", omittingEmptySubsequences: false).map { "> " + $0 }.joined(separator: "\n")
            }
        }
        return draft
    }

    /// An agent wrote this draft. An open window shows the new text at once, and says so: what is
    /// sent is what is on screen.
    func agentWrote(_ draft: Draft) {
        if let open = composer, open.draft.id == draft.id {
            var next = Composer(draft, inline: open.inline)
            next.seed = open.seed
            next.problem = text.agentEdited
            composer = next
        }
        onEffect(.sync)
        reload()
    }

    func open(composer next: Composer) {
        closeComposer()
        overlay = nil
        settings = nil
        editor = nil
        composer = next
        if next.inline { threadInFront = true }
        onChange()
    }

    /// The stored draft of a thread that is not on its way out.
    func localDraft(of key: ThreadKey) -> Draft? {
        drafts.first { $0.accountID == key.accountID && $0.threadID == key.threadID && $0.state != .sending }
    }

    /// A new message has a thread too once the server holds it, but nothing else is in that.
    private func isReply(_ draft: Draft) -> Bool {
        guard let thread = draft.threadID else { return false }
        return !draft.inReplyTo.isEmpty
            || ((try? store.thread(ThreadKey(draft.accountID, thread))) ?? []).contains { !$0.labelIDs.contains("DRAFT") }
    }

    public func editDraft(_ id: String) {
        attempt {
            guard var draft = try store.draft(id), draft.state != .sending else { return }
            if draft.state == .queued {
                guard try store.cancelSend(id) else { return }
                draft = try store.draft(id) ?? draft
            }
            var next = Composer(draft, inline: isReply(draft))
            proposed = try store.writtenAhead(id).map { (id, $0) }
            next.problem = draft.error.map {
                text.notSent($0 == "unconfirmed" ? text.checkSent : $0 == "missed" ? text.sendMissed : $0)
            }
            composer = next
            settings = nil
            editor = nil
            overlay = nil
            // A download that never finished is tried again.
            if let source = draft.awaiting {
                onEffect(.copyAttachments(draftID: draft.id, accountID: draft.accountID, messageID: source))
            }
        }
        onChange()
    }

    /// The draft of the thread on screen, if it is waiting to be finished.
    public var currentDraft: Draft? {
        current.flatMap { localDraft(of: $0.key) }.flatMap { $0.state == .queued ? nil : $0 }
    }

    /// A draft written elsewhere, shown in the thread.
    public func editRemoteDraft(_ messageID: String) {
        guard let cursor else { return }
        onEffect(.importDraft(accountID: cursor.accountID, messageID: messageID))
    }

    /// A draft of Gmail's that has no local copy yet was fetched.
    public func imported(_ draft: Draft) {
        reload()
        editDraft(draft.id)
    }

    func saved(_ draft: Draft) -> Draft? {
        var draft = draft
        // The row can vanish under an open window (its Gmail copy was deleted elsewhere). It is then
        // a new draft, not a synced one.
        if draft.gmailDraftID != nil, (try? store.draft(draft.id)) == nil {
            draft.gmailDraftID = nil
            draft.gmailMessageID = nil
            draft.syncedVersion = 0
        }
        var result: Draft?
        attempt { result = try store.saveDraft(draft) }
        return result
    }

    public func edit(_ field: Composer.Field, _ value: String) {
        guard var next = composer else { return }
        switch field {
        case .to: next.to = value
        case .cc: next.cc = value
        case .bcc: next.bcc = value
        case .subject: next.subject = value
        case .body: next.body = value
        }
        next.problem = nil
        // Saved as it is typed; a blank new message is not worth a row.
        let content = next.content
        if !next.isBlank || (try? store.draft(content.id)) != nil, let stored = saved(content) {
            next.draft = stored
        }
        let repaint = composer?.problem != nil
        composer = next
        if repaint { onChange() }
    }

    /// What the message can leave from: for a reply the addresses of its account, else every account as well.
    public var senderChoices: [(title: String, accountID: String, address: String)] {
        guard let composer else { return [] }
        let draft = composer.draft
        let others = (aliases[draft.accountID] ?? []).map { (title: $0, accountID: draft.accountID, address: $0) }
        let own = accounts.first { $0.id == draft.accountID }?.email ?? draft.accountID
        if composer.isReply { return others.isEmpty ? [] : [(own, draft.accountID, "")] + others }
        let all = accounts.map { (title: displayName($0), accountID: $0.id, address: "") } + others
        return all.count > 1 ? all : []
    }

    public func setSender(_ accountID: String, address: String = "") {
        guard var next = composer, !next.isReply || next.draft.accountID == accountID else { return }
        next.draft.accountID = accountID
        next.draft.sender = address
        // An untouched signature follows the sender.
        if next.body == next.seed {
            // What the model wrote ahead stays; only the signature under it changes.
            let ahead = opensWithProposal ? proposed?.text ?? "" : ""
            next.seed = ahead + signature(accountID)
            next.body = next.seed
        }
        if (try? store.draft(next.draft.id)) != nil, let stored = saved(next.content) { next.draft = stored }
        composer = next
        onChange()
    }

    public func attach(filename: String, mimeType: String, data: Data) {
        guard var next = composer, let stored = saved(next.content) else { return }
        do {
            try store.attach(stored.id, filename: filename, mimeType: mimeType, data: data)
            next.problem = nil
        } catch DraftError.tooLarge {
            next.problem = text.tooLarge
        } catch {
            next.problem = text.databaseError("\(error)")
        }
        next.draft = (try? store.draft(stored.id)) ?? stored
        composer = next
        onChange()
    }

    public func detach(_ file: Int64) {
        guard var next = composer else { return }
        attempt {
            try store.detach(next.draft.id, file: file)
            next.draft = try store.draft(next.draft.id) ?? next.draft
        }
        composer = next
        onChange()
    }

    /// The user sends the forward without the files it was waiting for.
    public func dropAwaitedFiles() {
        guard var next = composer else { return }
        attempt {
            try store.setAwaiting(next.draft.id, nil)
            next.draft = try store.draft(next.draft.id) ?? next.draft
        }
        next.problem = nil
        composer = next
        onChange()
    }

    public func filesFailed(_ id: String) {
        guard composer?.draft.id == id else { return reportProblem(text.downloadFailed) }
        composer?.problem = text.downloadFailed
        onChange()
    }

    /// Attachments arrived in the background.
    public func draftFilesChanged(_ id: String) {
        guard var next = composer, next.draft.id == id, let stored = try? store.draft(id) else { return reload() }
        next.draft = stored
        composer = next
        reload()
    }

    /// Keeps what was written and leaves.
    public func closeComposer() {
        guard let current = composer else { return }
        composer = nil
        attempt {
            if current.isBlank {
                try store.discardDraft(current.draft.id)
            } else if try store.draft(current.draft.id) != nil {
                try store.saveDraft(current.content)
            }
        }
        onEffect(.sync)
        reload()
    }

    public func discardDraft() {
        guard let current = composer else { return }
        composer = nil
        attempt { try store.discardDraft(current.draft.id) }
        onEffect(.sync)
        reload()
    }

    /// Whether the message can go; if not, the window says why.
    func readyToSend() -> Bool {
        guard var next = composer else { return false }
        // What was wrong last time is judged afresh.
        next.problem = nil
        let content = next.content
        if (try? store.draft(content.id))?.awaiting != nil {
            next.problem = text.filesPending
        } else if content.recipients.isEmpty {
            next.problem = text.noRecipient
        } else if let bad = content.recipients.first(where: { !$0.isValid }) {
            next.problem = text.badAddress(bad.email)
        }
        composer = next
        if next.problem == nil { _ = refuseBlanks() }
        if composer?.problem != nil { onChange() }
        return composer?.problem == nil
    }

    public func send() { send(at: nil) }

    /// Without a time the message goes after the seconds in which it can be taken back.
    func send(at date: Date?) {
        guard readyToSend(), !asksBeforeSending(later: date != nil, then: { self.send(at: date) }), let content = composer?.content else { return }
        let due = date ?? now().addingTimeInterval(Double(undoSeconds))
        attempt {
            try store.saveDraft(content)
            try store.queueSend(content.id, at: due)
            // Should it fail again, that is news again.
            reportedFailures.remove(content.id)
            composer = nil
            sends += 1
            if date != nil {
                toast = Toast(text: text.scheduledFor(self.due(due)), canUndo: false)
            } else if undoSeconds > 0 {
                pendingSend = content.id
                sendDue = due
                toast = Toast(text: text.sendingIn(undoSeconds), canUndo: true, seconds: 1)
            }
        }
        onEffect(.sendDue(due))
        reload()
    }

    /// The toast's time is up: a countdown moves on, anything else goes away.
    public func toastExpired() {
        let left = Int(sendDue.timeIntervalSince(now()).rounded(.up))
        guard pendingSend != nil, left > 0 else { return dismissToast() }
        toast = Toast(text: text.sendingIn(left), canUndo: true, seconds: 1)
        onChange()
    }

    /// True when a send was taken back.
    func undoSend() -> Bool {
        guard let id = pendingSend else { return false }
        pendingSend = nil
        toast = nil
        guard (try? store.cancelSend(id)) == true else {
            reload()
            return true
        }
        reload()
        // Back under the thread it answers, which may not be the one on screen any more.
        if let draft = try? store.draft(id), isReply(draft), let thread = draft.threadID { bringUp(ThreadKey(draft.accountID, thread)) }
        editDraft(id)
        return true
    }
}
