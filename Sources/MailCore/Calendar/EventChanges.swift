import Foundation

/// How an event differs from the version of it that was here before.
public struct EventChanges: Equatable, Sendable {
    /// The earlier version, for its title, times, place and link.
    public var old: CalendarEvent
    public var new: CalendarEvent
    public var time = false
    public var title = false
    public var place = false
    public var link = false
    public var added: [CalendarPerson] = []
    public var removed: [CalendarPerson] = []

    public var isEmpty: Bool { !(time || title || place || link || !added.isEmpty || !removed.isEmpty) }

    /// What changed in `event` against the latest earlier version among `others`, which come from any
    /// mail on this Mac. Nil when there is none or nothing differs. A version counts only when it has
    /// the same UID and organizer, so that a stranger who knows a UID cannot make up a change.
    public static func of(_ event: CalendarEvent, against others: [CalendarEvent], reader: String) -> EventChanges? {
        let counter = event.method == "COUNTER"
        guard counter || event.method == "REQUEST", !event.cancelled, !event.uid.isEmpty,
              let organizer = event.organizer?.email, !organizer.isEmpty else { return nil }
        func version(_ one: CalendarEvent) -> (Int, Date) { (one.sequence, one.stamp ?? .distantPast) }
        let earlier = others.filter {
            ["REQUEST", "PUBLISH"].contains($0.method) && $0.uid == event.uid && $0.organizer?.email == organizer
                // A proposal answers a version; it does not follow it.
                && (counter ? $0.sequence <= event.sequence : version($0) < version(event))
        }.sorted { version($0) > version($1) }
        var old: CalendarEvent
        if let same = earlier.first(where: { $0.recurrenceID == event.recurrenceID }) {
            old = same
        } else if let id = event.recurrenceID, let series = earlier.first(where: { $0.recurrenceID == nil }) {
            // The first change to one occurrence: it stood where the series had put it.
            old = series
            old.end = series.end.flatMap { shifted($0, from: series.start, to: id) }
            old.start = id
        } else {
            return nil
        }
        var changes = EventChanges(old: old, new: event)
        changes.time = old.start != event.start || old.end != event.end
        changes.title = old.title != event.title
        changes.place = place(old) != place(event)
        changes.link = old.meeting?.absoluteString != event.meeting?.absoluteString
        // A proposal lists only who made it. A list that was cut, or that holds the reader alone
        // because the guests are hidden, would report people as gone who are not.
        func whole(_ one: CalendarEvent) -> Bool {
            !one.attendees.isEmpty && one.attendeeCount <= ICalendar.guestLimit
                && !(one.attendees.count == 1 && one.attendees[0].email == reader)
        }
        if !counter, whole(old), whole(event) {
            let before = Set(old.attendees.map(\.email)), after = Set(event.attendees.map(\.email))
            changes.added = event.attendees.filter { !before.contains($0.email) }
            changes.removed = old.attendees.filter { !after.contains($0.email) }
        }
        return changes.isEmpty ? nil : changes
    }

    /// The place, unless it only repeats the link to the call.
    private static func place(_ event: CalendarEvent) -> String {
        event.location == event.meeting?.absoluteString ? "" : event.location
    }

    /// `time` moved as far as `from` is moved to reach `to`; nil when they are not of one kind.
    private static func shifted(_ time: CalendarTime, from: CalendarTime, to: CalendarTime) -> CalendarTime? {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        func date(_ time: CalendarTime) -> Date? {
            switch time {
            case .instant(let date): date
            case .day(let parts), .wall(let parts, _): utc.date(from: parts)
            }
        }
        guard let end = date(time), let start = date(from), let new = date(to) else { return nil }
        let moved = new + end.timeIntervalSince(start)
        switch to {
        case .instant: return .instant(moved)
        case .day: return .day(utc.dateComponents([.year, .month, .day], from: moved))
        case .wall(_, let zone):
            return .wall(utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: moved), zone: zone)
        }
    }
}
