import Foundation
import MailCore

/// Snooze and send later: the offered times, a typed one, and what waits.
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
        guard composer != nil, readyToSend() else { return }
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
        let keys = targets.filter { !$0.threadID.hasPrefix("draft:") }
        guard !keys.isEmpty else { return }
        attempt {
            let changes = try store.snooze(keys, until: date)
            // Nothing to move when it was already away; undo must not reach for an older action.
            remember(changes)
            toast = Toast(text: text.snoozedUntil(due(date)), canUndo: !changes.isEmpty)
            marked = []
            onEffect(.sync)
        }
        reload()
        if single, mailbox != .snoozed, afterArchive == .list, index >= 0 { back() }
    }

    /// Takes a thread out of the snoozed ones, back into the inbox.
    public func bringBack() {
        perform({ self.text.movedToInbox($0) }) { keys in
            try store.unsnooze(keys)
            return try keys.flatMap {
                try store.apply($0.accountID, messageIDs: store.messageIDs($0), add: ["INBOX"], source: .user)
            }
        }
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

    public func editScheduled() {
        guard let scheduled else { return }
        editDraft(scheduled.id)
    }

    /// The message keeps waiting while the new time is picked, and keeps its old one if none is.
    public func reschedule() {
        guard let scheduled else { return }
        customTime = false
        show(.sendLater)
        rescheduling = scheduled.id
    }

    private func reschedule(_ id: String, to date: Date) {
        rescheduling = nil
        attempt {
            guard try store.reschedule(id, at: date) else { return }
            toast = Toast(text: text.scheduledFor(due(date)), canUndo: false)
            onEffect(.sendDue(date))
        }
        reload()
    }

    public func sendScheduledNow() {
        editScheduled()
        send()
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
