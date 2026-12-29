import Foundation
import MailCore

/// "Remind me if nobody replies": choosing the wait, seeing it, and writing the follow-up.
extension MailModel {
    /// Offered waits, in working days.
    static let followUpDays = [1, 2, 3, 5, 10]

    /// The wait on the thread on screen.
    public var currentFollowUp: FollowUp? {
        guard let cursor, marked.isEmpty else { return nil }
        return followUps[cursor]
    }

    /// From the composer the wait is for the message being written, else for the threads at hand.
    public func showFollowUp() {
        if composer == nil {
            guard bin == nil, !listsWriting, targets.contains(where: { !$0.threadID.hasPrefix("draft:") }) else { return }
        }
        customTime = false
        // Waiting longer for one person stays a wait for that one.
        let kept = currentFollowUp.flatMap { $0.awaited.count == 1 && followUpCandidates.count > 1 ? $0.awaited[0] : nil }
        followUpOnly = composer.map(\.draft.followUpFrom) ?? kept ?? ""
        show(.followUp)
    }

    private func delayName(_ days: Int) -> String {
        days % 5 == 0 ? text.weeks(days / 5) : text.workingDays(days)
    }

    /// Who can be waited for.
    private var followUpCandidates: [Address] {
        if let composer {
            let content = composer.content
            return (content.to.isEmpty ? content.cc + content.bcc : content.to)
                .filter { !isOwn($0, content.accountID) }
        }
        guard let cursor, targets.count == 1 else { return [] }
        return (try? store.followUpCandidates(cursor)) ?? []
    }

    var followUpEntries: [(OverlayRow, () -> Void)] {
        func entry(_ title: String, _ delay: FollowUpDelay) -> (OverlayRow, () -> Void) {
            (OverlayRow(title: title), { self.await(delay) })
        }
        if customTime {
            let typed = overlayQuery.trimmingCharacters(in: .whitespaces)
            let delay: FollowUpDelay
            if let days = Int(typed), (1...260).contains(days) { delay = .workingDays(days) }
            else if let date = Later.parse(typed, now: now()) { delay = .at(date) }
            else { return [] }
            return [(OverlayRow(title: due(delay.due(from: now())), shortcut: "↩"), { self.await(delay) })]
        }
        var list = Self.followUpDays.map {
            // A message not sent yet has no date to count from.
            let delay = FollowUpDelay.workingDays($0)
            return entry(composer == nil ? "\(delayName($0))  ·  \(due(delay.due(from: now())))" : delayName($0), delay)
        }
        list.append((OverlayRow(title: text.otherTime), {
            self.show(.followUp)
            self.customTime = true
        }))
        let people = followUpCandidates
        if people.count > 1 {
            let chosen = people.first { $0.email.lowercased() == followUpOnly }
            let title = chosen.map { text.waitingOnlyFor($0.name.isEmpty ? $0.email : $0.name) } ?? text.waitingForAny
            // Each press takes the next one, and after the last all of them again.
            let row = list.count
            list.append((OverlayRow(title: title), {
                let at = people.firstIndex { $0.email.lowercased() == self.followUpOnly }.map { $0 + 1 } ?? 0
                self.followUpOnly = at < people.count ? people[at].email.lowercased() : ""
                self.show(.followUp)
                self.overlayIndex = row
            }))
        }
        if composer.map({ $0.draft.followUp != nil }) ?? (currentFollowUp != nil) {
            list.append((OverlayRow(title: text.stopWaiting), { self.stopWaiting() }))
        }
        return list.enumerated().map { index, entry in
            var row = entry.0
            row.shortcut = "\(index + 1)"
            return (row, entry.1)
        }
    }

    private func await(_ delay: FollowUpDelay) {
        customTime = false
        if var next = composer {
            guard let stored = saved(next.content) else { return }
            attempt {
                try store.setDraftFollowUp(stored.id, delay, only: followUpOnly)
                next.draft = try store.draft(stored.id) ?? stored
            }
            composer = next
            return onChange()
        }
        let keys = targets.filter { !$0.threadID.hasPrefix("draft:") }
        attempt {
            var set = 0
            for key in keys where try store.setFollowUp(key, delay, only: keys.count == 1 ? followUpOnly : "",
                                                          now: now()) { set += 1 }
            toast = Toast(text: set > 0 ? text.waitingUntil(due(delay.due(from: now()))) : text.nobodyToWaitFor,
                          canUndo: false)
            marked = []
        }
        reload()
    }

    public func stopWaiting() {
        if var next = composer {
            attempt {
                try store.setDraftFollowUp(next.draft.id, nil)
                next.draft = try store.draft(next.draft.id) ?? next.draft
            }
            composer = next
            return onChange()
        }
        let keys = targets
        attempt {
            _ = try store.cancelFollowUps(keys)
            toast = Toast(text: text.stoppedWaiting, canUndo: false)
        }
        reload()
    }

    /// The composer's button, saying what was chosen.
    public var followUpButton: String {
        switch composer?.draft.followUp {
        case nil: text.remindButton
        case .workingDays(let days): text.remindAfter(delayName(days))
        case .at(let date): text.remindAfter(due(date))
        }
    }

    /// Beside a row of the list.
    public func followUpMark(_ key: ThreadKey) -> String? {
        guard let wait = followUps[key] else { return nil }
        if wait.firedAt != nil { return text.noReplyYet }
        return mailbox == .followUps && search == nil ? text.waitingFor(wait.awaited.joined(separator: ", ")) : nil
    }

    /// A draft of a follow-up in the composer: written by the model where the account allows it, else a
    /// few words to fill in. Nothing is sent.
    public func writeFollowUp() {
        guard let cursor, marked.isEmpty else { return }
        if let existing = localDraft(of: cursor) { return editDraft(existing.id) }
        // The owner's own last message: the newest may be an out-of-office.
        guard let message = messages.last(where: {
            !$0.labelIDs.contains("DRAFT")
                && ($0.labelIDs.contains("SENT") || $0.participants[.from]?.first.map { isOwn($0, cursor.accountID) } == true)
        }) ?? messages.last else { return }
        guard message.bodyText != nil || message.bodyHTML != nil else {
            toast = Toast(text: text.loadingBody, canUndo: false)
            onEffect(.loadBodies(accountID: cursor.accountID, messageIDs: [message.id]))
            return onChange()
        }
        var draft = replyDraft(.all, to: message, thread: cursor)
        let writes = canWrite(cursor.accountID)
        if !writes { draft.body = text.followUpTemplate + draft.body }
        var next = Composer(draft, inline: true)
        next.seed = signature(cursor.accountID)
        open(composer: next)
        if writes { askForDraft(text.followUpWish) }
    }

    /// Ends the waits of threads being put away and returns them, for undo.
    func endFollowUps(_ keys: [ThreadKey], firedOnly: Bool) -> [FollowUp] {
        var ended: [FollowUp] = []
        attempt { ended = try store.cancelFollowUps(keys, firedOnly: firedOnly) }
        return ended
    }

    /// Runs an action that puts threads away. A fired wait is over with it; on a thread the server
    /// has only in Sent that is all there is to do.
    @discardableResult
    func puttingAway(_ keys: [ThreadKey], firedOnly: Bool = true, saying: (Int) -> String,
                     _ action: () -> Bool) -> Bool {
        let before = cursor
        let ended = endFollowUps(keys, firedOnly: firedOnly)
        if action() {
            lastFollowUps = ended
            return true
        }
        guard !ended.isEmpty else { return false }
        remember([])
        lastFollowUps = ended
        cursorBeforeAction = before
        lastMove.note(.right)
        toast = Toast(text: saying(keys.count), canUndo: true)
        marked = []
        reload()
        return true
    }
}
