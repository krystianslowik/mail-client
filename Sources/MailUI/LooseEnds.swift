import Foundation
import MailCore

/// "Loose ends": what is not finished, whatever folder it lies in.
extension MailModel {
    /// What calls for the owner now, for the number in the sidebar.
    var looseEndCount: Int {
        ends.values.filter { [.soon, .turn, .promised].contains($0.group(now: now())) }.count
    }

    public func looseEnd(_ key: ThreadKey) -> LooseEnd? { ends[key] }

    /// What is to be done with the thread on screen: a day or a few words.
    public var currentEnd: LooseEnd? {
        guard let cursor, marked.isEmpty, bin == nil, let end = ends[cursor], end.due != nil || !end.action.isEmpty || hasProposal(cursor) else { return nil }
        return end
    }

    private func daysLeft(_ due: DueDate) -> Int {
        let calendar = Calendar.current
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now()), to: due.day).day ?? 0
    }

    /// "Due tomorrow · 249,00 zł"
    public func dueText(_ due: DueDate) -> String {
        let parts = Calendar.current.dateComponents([.day, .month, .weekday], from: due.day)
        let date = text.dayMonth(parts.day!, parts.month!)
        let when = switch daysLeft(due) {
        case ..<0: text.overdue(date)
        case 0: text.dueToday
        case 1: text.dueTomorrow
        case 2..<7: text.dueOn("\(text.weekday(parts.weekday!)) \(date)")
        default: text.dueOn(date)
        }
        return due.amount.map { "\(when)  ·  \($0)" } ?? when
    }

    /// Today or gone by.
    public func isPressing(_ key: ThreadKey) -> Bool {
        ends[key]?.due.map { daysLeft($0) <= 0 } ?? false
    }

    /// Takes the place of a row's first words: a wait, else a day that is near.
    public func rowMark(_ key: ThreadKey) -> String? {
        if let wait = followUpMark(key) { return wait }
        guard let end = ends[key] else { return nil }
        if mailbox == .looseEnds || company != nil {
            let parts = [hasProposal(key) ? text.replyReady : nil, end.due.map(dueText), end.action.isEmpty ? nil : end.action].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: "  ·  ")
        }
        return end.group(now: now()) == .soon ? end.due.map(dueText) : nil
    }

    /// A message of the owner's own says whom it went to, where "Me" would say nothing.
    func addressed(_ threads: [ThreadSummary]) throws -> [ThreadSummary] {
        try threads.map { thread in
            guard [.wait, .promise].contains(ends[thread.key]?.kind), thread.peerName == nil,
                  let first = try store.followUpCandidates(thread.key).first else { return thread }
            var shown = thread
            let name = first.name.isEmpty ? first.email : first.name
            (shown.from, shown.participants, shown.peerName, shown.peerEmail) = (text.to(name), [text.to(name)], name, first.email)
            return shown
        }
    }

    /// The list, with a heading over the first thread of each group.
    func listLooseEnds() throws {
        let order = try store.looseEnds(accountID: scope, now: now())
        threads = try addressed(store.summaries(order.prefix(limit).map(\.key)))
        headings = [:]
        var last: LooseEnd.Group?
        for thread in threads {
            guard let group = ends[thread.key]?.group(now: now()), group != last else { continue }
            last = group
            headings[thread.key] = switch group {
            case .soon: text.dueSoon
            case .turn: text.yourTurn
            case .promised: text.promised
            case .wait: text.noAnswer
            case .later: text.dueLater
            case .drafts: text.drafts
            }
        }
    }

    public var canFinish: Bool {
        !listsWriting && targets.contains { ends[$0] != nil } && !targetsBinned
    }

    /// Done with it: off the list until something new comes. From the list itself `archiving` also
    /// takes it out of the inbox.
    public func finish(archiving: Bool = false) {
        let keys = targets.filter { ends[$0] != nil }
        guard !keys.isEmpty, canFinish else { return }
        leaving {
            attempt {
                let inInbox = archiving ? keys.filter { can($0.accountID, .archive) } : []
                let closed = try store.closeLooseEnds(keys)
                let changes = inInbox.isEmpty ? [] : try actions.archive(inInbox)
                let waits = archiving ? try store.cancelFollowUps(keys, firedOnly: true) : []
                remember(changes)
                lastClosed = closed
                lastFollowUps = waits
                if mailbox == .looseEnds { lastMove.note(.right) }
                toast = Toast(text: text.finished(keys.count), canUndo: true)
                marked = []
                if !changes.isEmpty { onEffect(.sync) }
            }
            reload()
            return mailbox == .looseEnds
        }
    }

    /// Days to announce, as notifications.
    public func dueNotices() -> [Notice] {
        var notices: [Notice] = []
        attempt {
            for end in try store.takeDueReminders(now: now()) {
                guard let due = end.due, let thread = try store.summary(end.key) else { continue }
                notices.append(Notice(id: "due/\(end.key.accountID)/\(end.key.threadID)/\(Int(due.day.timeIntervalSince1970))",
                                      title: dueText(due), subtitle: thread.subject.isEmpty ? text.noSubject : thread.subject,
                                      body: thread.peerName ?? thread.from, thread: end.key))
            }
        }
        return notices
    }
}
