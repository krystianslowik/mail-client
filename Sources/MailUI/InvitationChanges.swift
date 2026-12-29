import Foundation
import MailCore

/// What the list says about a thread with calendar mail.
struct CalendarRow {
    var changes: EventChanges?
    var latest: CalendarEvent?
    var quiet = false
}

/// Updated meetings compared with what was here before, and the answers that need no attention.
extension MailModel {
    static func calendarPart(_ message: Message) -> MailCore.Attachment? {
        let parts = message.attachments
        return parts.first { $0.mimeType.lowercased() == "text/calendar" }
            ?? parts.first { $0.mimeType.lowercased() == "application/ics" }
            ?? parts.first { $0.filename.lowercased().hasSuffix(".ics") }
    }

    static func invitationKey(_ accountID: String, _ messageID: String) -> String { "\(accountID)/\(messageID)" }

    /// The event of a message when it has been read; otherwise its calendar part is asked for.
    func calendarEvent(_ message: Message, of accountID: String) -> CalendarEvent? {
        let key = Self.invitationKey(accountID, message.id)
        if let known = invitations[key] { return known }
        if let part = Self.calendarPart(message), part.size <= ICalendar.sizeLimit,
           invitationsAsked.insert(key).inserted {
            onEffect(.loadInvitation(accountID: accountID, messageID: message.id, part))
        }
        return nil
    }

    /// Nil data: it did not come, and it is asked for again after the next change of thread.
    public func invitationLoaded(_ messageID: String, _ data: Data?, accountID: String? = nil) {
        guard let accountID = accountID ?? cursor?.accountID else { return }
        let key = Self.invitationKey(accountID, messageID)
        guard let data else {
            invitationsFailed.insert(key)
            return
        }
        // Small, but a long session reads many; what is still shown is asked for again.
        if invitations.count >= 500 {
            invitations = [:]
            invitationsAsked = []
        }
        invitations[key] = .some(ICalendar.parse(data))
        refreshCalendarRows()
        onChange()
    }

    /// Messages whose calendar part arrived.
    public var invitationsReady: Set<String> { Set(invitations.keys) }

    func eventChanges(_ event: CalendarEvent, of message: Message, in accountID: String) -> EventChanges? {
        guard event.method == "REQUEST" || event.method == "COUNTER", !event.uid.isEmpty,
              let organizer = event.organizer?.email, !organizer.isEmpty else { return nil }
        let key = Self.invitationKey(accountID, message.id)
        if earlierMail[key] == nil {
            let senders = Set((message.participants[.from] ?? []).map { $0.email.lowercased() } + [organizer])
            let ids = (try? store.calendarMail(accountID, from: Array(senders), before: message.date,
                                               threadID: message.threadID, excluding: message.id)) ?? []
            earlierMail[key] = ids.compactMap { try? store.message(accountID, $0) }
        }
        let others = (earlierMail[key] ?? []).compactMap { calendarEvent($0, of: accountID) }
        let reader = accounts.first { $0.id == accountID }?.email.lowercased() ?? ""
        return EventChanges.of(event, against: others, reader: reader)
    }

    /// Called when the list was read again.
    func readCalendarThreads() {
        earlierMail = [:]
        calendarMessages = [:]
        calendarThreads = (try? store.calendarThreads(threads.prefix(50).map(\.key))) ?? [:]
        refreshCalendarRows()
    }

    private func refreshCalendarRows() {
        var rows: [ThreadKey: CalendarRow] = [:]
        var looked = 0
        // In the order of the list, so what is on screen comes first.
        for key in threads.prefix(50).map(\.key) {
            guard looked < 20, let found = calendarThreads[key] else { continue }
            let messages = found.mail.compactMap { id -> Message? in
                let cache = Self.invitationKey(key.accountID, id)
                if calendarMessages[cache] == nil { calendarMessages[cache] = try? store.message(key.accountID, id) }
                return calendarMessages[cache]
            }
            guard let mail = messages.first(where: { Self.calendarPart($0) != nil }) else { continue }
            looked += 1
            var row = CalendarRow()
            if let event = calendarEvent(mail, of: key.accountID) {
                if mail.id == found.latest { row.latest = event }
                row.changes = eventChanges(event, of: mail, in: key.accountID)
            }
            let unseen = messages.filter { $0.id == found.latest || $0.labelIDs.contains("UNREAD") }
            row.quiet = unseen.contains { $0.id == found.latest } && unseen.allSatisfy { message in
                Self.calendarPart(message) != nil
                    && calendarEvent(message, of: key.accountID).map { Self.isQuietReply(message, $0) } == true
            }
            rows[key] = row
        }
        calendarRows = rows
    }

    /// "Accepted" and nothing else. Whatever is not known to be that stays prominent: a note may be
    /// only in the text of the mail.
    static func isQuietReply(_ message: Message, _ event: CalendarEvent) -> Bool {
        guard event.method == "REPLY", event.attendeeCount == 1, event.attendees.first?.status == "ACCEPTED",
              event.comment.isEmpty else { return false }
        let subject = message.subject.lowercased()
        guard !["with note", "z notatką", "re:", "odp:", "fwd:", "fw:", "pd:"].contains(where: subject.contains),
              message.attachments.allSatisfy({ $0.mimeType.lowercased().contains("calendar")
                  || $0.mimeType.lowercased() == "application/ics" || $0.filename.lowercased().hasSuffix(".ics") })
        else { return false }
        let body: String
        if let html = message.bodyHTML {
            guard html.utf8.count <= 200_000 else { return false }
            body = HTMLText.plain(html)
        } else if let plain = message.bodyText {
            body = plain
        } else {
            return false
        }
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return true }
        // Google's own sentence, which grows "with this note" when there is one.
        let first = text.prefix { !$0.isNewline }.lowercased()
        return ["has accepted this invitation.", "zaakceptował to zaproszenie.", "zaakceptowała to zaproszenie.",
                "zaakceptował(a) to zaproszenie."].contains(where: first.hasSuffix)
    }

    /// The line a list row shows in place of the mail's first words.
    public func calendarLine(_ key: ThreadKey, calendar: Calendar = .current) -> String? {
        guard let row = calendarRows[key], let changes = row.changes else { return nil }
        // The new values are those of the mail the changes were read from.
        return changeLines(changes, calendar).joined(separator: " · ")
    }

    public func isQuiet(_ key: ThreadKey) -> Bool { calendarRows[key]?.quiet == true }

    func changeLines(_ changes: EventChanges, _ calendar: Calendar) -> [String] {
        let old = changes.old, new = changes.new
        var lines: [String] = []
        if changes.time { lines.append(text.changedTime(when(old, calendar), when(new, calendar))) }
        if changes.place { lines.append(text.changedPlace(old.location, new.location)) }
        if changes.link {
            let host = (new.meeting ?? old.meeting)?.host?.lowercased() ?? ""
            let service = host == "meet.google.com" ? "Meet" : host.hasPrefix("teams.") ? "Teams"
                : host.hasSuffix("zoom.us") ? "Zoom" : ""
            lines.append(new.meeting == nil ? text.callLinkRemoved(service)
                : old.meeting == nil ? text.callLinkAdded(service) : text.callLinkChanged(service))
        }
        func names(_ people: [CalendarPerson]) -> String {
            let shown = people.prefix(3).map { $0.name.isEmpty ? $0.email : $0.name }.joined(separator: ", ")
            return people.count > 3 ? "\(shown) +\(people.count - 3)" : shown
        }
        if !changes.added.isEmpty { lines.append(text.guestsAdded(names(changes.added))) }
        if !changes.removed.isEmpty { lines.append(text.guestsRemoved(names(changes.removed))) }
        if changes.title { lines.append(text.changedTitle(old.title, new.title)) }
        return lines
    }
}
