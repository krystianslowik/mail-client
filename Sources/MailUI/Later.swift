import Foundation
import MailCore

/// Snooze and send later: the offered times, a typed one, and what waits.
public enum WorkerState: Equatable, Sendable {
    case unknown
    /// The accounts it has tokens for.
    case reachable([String])
    case failed(String)
}

public enum AfterRelease: Equatable, Sendable { case edit, reschedule, sendNow }

public enum Later: CaseIterable, Sendable {
    case today, tomorrow, weekend, nextWeek

    /// The offered times after `now`. "Later today" is not offered late in the evening.
    public static func times(_ now: Date, calendar: Calendar = .current) -> [(Later, Date)] {
        let day = calendar.startOfDay(for: now)
        let weekday = calendar.component(.weekday, from: now) // Sunday is 1
        let hour = calendar.component(.hour, from: now)
        func at(_ days: Int, _ hour: Int) -> Date {
            calendar.date(bySettingHour: hour, minute: 0, second: 0,
                          of: calendar.date(byAdding: .day, value: days, to: day)!)!
        }
        let toSaturday = (7 - weekday + 7) % 7, toMonday = (2 - weekday + 7) % 7
        var result: [(Later, Date)] = []
        if hour < 17 { result.append((.today, at(0, 18))) }
        else if hour < 21 { result.append((.today, now.addingTimeInterval(3 * 3600))) }
        result.append((.tomorrow, at(1, 8)))
        result.append((.weekend, at(toSaturday == 0 ? 7 : toSaturday, 9)))
        result.append((.nextWeek, at(toMonday == 0 ? 7 : toMonday, 8)))
        return result
    }

    /// "14:00", "12.01" or "12.01 9:00". A time or day already past means the next one.
    public static func parse(_ typed: String, now: Date, calendar: Calendar = .current) -> Date? {
        let words = typed.split(whereSeparator: \.isWhitespace)
        var day: (Int, Int)?, time: (Int, Int)?
        for word in words {
            let dot = word.split(separator: "."), colon = word.split(separator: ":", omittingEmptySubsequences: false)
            if word.contains("."), day == nil, dot.count == 2, let d = Int(dot[0]), let m = Int(dot[1]) { day = (d, m) }
            else if time == nil, colon.count == 2, colon[1].count == 2, let h = Int(colon[0]), let m = Int(colon[1]),
                    (0..<24).contains(h), (0..<60).contains(m) { time = (h, m) }
            else { return nil }
        }
        if let (d, m) = day {
            let year = calendar.component(.year, from: now)
            for year in [year, year + 1] {
                var parts = DateComponents(year: year, month: m, day: d)
                parts.hour = time?.0 ?? 8
                parts.minute = time?.1 ?? 0
                // The calendar would turn 31.02 into a day in March.
                guard let date = calendar.date(from: parts), calendar.component(.day, from: date) == d,
                      calendar.component(.month, from: date) == m else { continue }
                if date > now { return date }
            }
            return nil
        }
        guard let time, let today = calendar.date(bySettingHour: time.0, minute: time.1, second: 0, of: now) else { return nil }
        return today > now ? today : calendar.date(byAdding: .day, value: 1, to: today)
    }
}

extension MailModel {
    /// A time to come, as short as it can be said.
    public func due(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.month, .day, .hour, .minute, .weekday], from: date)
        let clock = String(format: "%d:%02d", parts.hour!, parts.minute!)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now()),
                                           to: calendar.startOfDay(for: date)).day ?? 0
        if days <= 0 { return clock }
        if days == 1 { return "\(text.tomorrow) \(clock)" }
        if days < 7 { return "\(text.weekday(parts.weekday!)) \(clock)" }
        return "\(text.dayMonth(parts.day!, parts.month!)) \(clock)"
    }

    private func name(_ time: Later) -> String {
        switch time {
        case .today: text.laterToday
        case .tomorrow: text.tomorrow.capitalizedFirst
        case .weekend: text.thisWeekend
        case .nextWeek: text.nextWeek
        }
    }

    public func showSnooze() {
        rescheduling = nil
        customTime = false
        show(.snooze)
    }

    public func showSendLater() {
        guard composer != nil, readyToSend(),
              !asksBeforeSending(later: true, then: { self.showSendLater() }) else { return }
        rescheduling = nil
        customTime = false
        show(.sendLater)
    }

    var laterEntries: [(OverlayRow, () -> Void)] {
        let kind = overlay, waiting = rescheduling
        func act(_ date: Date) -> () -> Void {
            {
                if kind == .snooze { self.snooze(until: date) }
                else if let waiting { self.reschedule(waiting, to: date) }
                else { self.send(at: date) }
            }
        }
        if customTime {
            guard let date = Later.parse(overlayQuery, now: now()) else { return [] }
            return [(OverlayRow(title: due(date), shortcut: "↩"), act(date))]
        }
        var list: [(OverlayRow, () -> Void)] = Later.times(now()).enumerated().map { index, entry in
            (OverlayRow(title: "\(name(entry.0))  ·  \(due(entry.1))", shortcut: "\(index + 1)"), act(entry.1))
        }
        list.append((OverlayRow(title: text.otherTime, shortcut: "\(list.count + 1)"), {
            self.show(kind!)
            self.customTime = true
        }))
        return list
    }

    public func snooze(until date: Date) {
        let index = threads.firstIndex { $0.key == cursor } ?? 0
        let single = marked.isEmpty
        // Without an archive the server has nowhere to keep it meanwhile.
        let keys = targets.filter { !$0.threadID.hasPrefix("draft:") && can($0.accountID, .archive) }
        guard !keys.isEmpty else { return }
        var postponed: [FollowUp] = []
        attempt { postponed = try store.postponeFollowUps(keys, until: date) }
        let rest = keys.filter { key in !postponed.contains { $0.key == key } }
        let ended = endFollowUps(rest, firedOnly: true) + postponed
        attempt {
            let changes = try store.snooze(rest, until: date)
            // Nothing to move when it was already away; undo must not reach for an older action.
            remember(changes)
            lastFollowUps = ended
            if !changes.isEmpty { lastMove.note(.left) }
            toast = Toast(text: text.snoozedUntil(due(date)), canUndo: !changes.isEmpty || !ended.isEmpty)
            marked = []
            onEffect(.sync)
        }
        reload()
        if single, mailbox != .snoozed, afterArchive == .list, index >= 0 { back() }
    }

    /// Takes a thread out of the snoozed ones, back into the inbox.
    public func bringBack() {
        let due = snoozes.filter { targets.contains($0.key) }
        let done = perform({ self.text.movedToInbox($0) }, way: .right) { keys in
            try store.unsnooze(keys)
            return try actions.toInbox(keys)
        }
        // For undo: without its time it would be neither here nor in the inbox.
        if done { lastSnoozes = due }
    }

    /// The message of the thread on screen that waits for its time.
    public var scheduled: Draft? {
        guard let cursor else { return nil }
        return drafts.first {
            $0.state == .queued && $0.id != pendingSend && $0.accountID == cursor.accountID
                && ($0.threadID ?? "draft:\($0.id)") == cursor.threadID
        }
    }

    var waiting: [Draft] { drafts.filter { $0.state == .queued && $0.id != pendingSend } }

    /// True when the worker has it: it is asked to give it up first.
    private func held(then: AfterRelease) -> Bool {
        guard let scheduled, scheduled.workerJob != nil else { return false }
        onEffect(.release(draftID: scheduled.id, then: then))
        return true
    }

    /// The worker's answer; `ok` is false when it was too late or it could not be asked.
    public func released(_ draftID: String, then: AfterRelease, ok: Bool) {
        reload()
        guard ok else {
            toast = Toast(text: text.workerKeepsIt, canUndo: false)
            return onChange()
        }
        guard scheduled?.id == draftID else { return }
        switch then {
        case .edit: editScheduled()
        case .reschedule: reschedule()
        case .sendNow: sendScheduledNow()
        }
    }

    /// The time has passed and the worker has not said what happened.
    public var workerSilent: Bool {
        guard let scheduled, scheduled.workerJob != nil, let at = scheduled.sendAt else { return false }
        return now().timeIntervalSince(at) > 300
    }

    public func reclaimScheduled() {
        guard workerSilent, let id = scheduled?.id else { return }
        attempt { try store.reclaim(id) }
        reload()
        editDraft(id)
    }

    public func editScheduled() {
        guard let scheduled, !held(then: .edit) else { return }
        editDraft(scheduled.id)
    }

    /// The message keeps waiting while the new time is picked, and keeps its old one if none is.
    public func reschedule() {
        guard let scheduled, !held(then: .reschedule) else { return }
        customTime = false
        show(.sendLater)
        rescheduling = scheduled.id
    }

    private func reschedule(_ id: String, to date: Date) {
        rescheduling = nil
        attempt {
            guard try store.reschedule(id, at: date) else {
                // The worker has it meanwhile, with the old time.
                toast = Toast(text: text.workerKeepsIt, canUndo: false)
                return
            }
            toast = Toast(text: text.scheduledFor(due(date)), canUndo: false)
            onEffect(.sendDue(date))
        }
        reload()
    }

    public func sendScheduledNow() {
        guard !held(then: .sendNow) else { return }
        editScheduled()
        send()
    }

    /// Under the picker: without the worker a later message needs this app.
    public var laterNote: String? {
        if overlay == .deleteLabel { return deleteLabelNote }
        guard overlay == .sendLater else { return nil }
        let account = composer?.draft.accountID ?? drafts.first { $0.id == rescheduling }?.accountID
        let delegated = accounts.first { $0.id == account }?.worker == true && can(account, .worker) && !workerAddress.isEmpty && hasWorkerSecret
        return delegated ? nil : text.appMustRun
    }

    public func setWorkerAddress(_ address: String) {
        attempt { try store.saveWorkerAddress(address) }
        workerAddress = address
        workerStatus = .unknown
    }

    public func checkWorker() { onEffect(.checkWorker) }
    public func askWorkerSecret() { onEffect(.askWorkerSecret) }

    public func setWorker(_ state: WorkerState) {
        workerStatus = state
        onChange()
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
