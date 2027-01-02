import Foundation
import MailCore

/// What the list says about a thread with calendar mail.
struct CalendarRow {
    var changes: EventChanges?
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

    /// The event of a message when it has been read; otherwise its calendar part is asked for. The
    /// list asks for a few at a time and goes on as they come.
    func calendarEvent(_ message: Message, of accountID: String, forList: Bool = false) -> CalendarEvent? {
        let key = Self.invitationKey(accountID, message.id)
        if let known = invitations[key] { return known }
        if let part = Self.calendarPart(message), part.size <= ICalendar.sizeLimit,
           !(forList && invitationsInFlight.count >= 6), invitationsAsked.insert(key).inserted {
            invitationsInFlight.insert(key)
            onEffect(.loadInvitation(accountID: accountID, messageID: message.id, part))
        }
        return nil
    }

    /// Nil data: it did not come, and it is asked for again after the next change of thread.
    public func invitationLoaded(_ messageID: String, _ data: Data?, accountID: String? = nil) {
        guard let accountID = accountID ?? cursor?.accountID else { return }
        let key = Self.invitationKey(accountID, messageID)
        invitationsInFlight.remove(key)
        guard let data else {
            invitationsFailed.insert(key)
            // It stays asked for, so this only moves on to the next.
            refreshCalendarRows()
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

    func eventChanges(_ event: CalendarEvent, of message: Message, in accountID: String,
                      forList: Bool = false) -> EventChanges? {
        guard event.method == "REQUEST" || event.method == "COUNTER", !event.uid.isEmpty,
              let organizer = event.organizer?.email, !organizer.isEmpty else { return nil }
        let key = Self.invitationKey(accountID, message.id)
        let limit = forList ? 4 : 12
        let found = "\(key)#\(limit)"
        if earlierMail[found] == nil {
            let senders = Set((message.participants[.from] ?? []).map { $0.email.lowercased() } + [organizer])
            let ids = (try? store.calendarMail(accountID, from: Array(senders), before: message.date,
                                               threadID: message.threadID, excluding: message.id,
                                               limit: limit)) ?? []
            earlierMail[found] = ids.compactMap { try? store.messageHeaders(accountID, $0) }
        }
        // The organizer named in the event is the sender's own word. A change counts when the mail is from
        // that organizer, or from whoever sent the version before it, such as a calendar service.
        let from = message.participants[.from]?.first?.email.lowercased()
        let trusted = event.method == "COUNTER" || from == organizer.lowercased()
        let others = (earlierMail[found] ?? []).filter {
            trusted || from != nil && $0.participants[.from]?.first?.email.lowercased() == from
        }.compactMap { calendarEvent($0, of: accountID, forList: forList) }
        return EventChanges.of(event, against: others)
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
                if calendarMessages[cache] == nil {
                    calendarMessages[cache] = try? store.messageHeaders(key.accountID, id)
                }
                return calendarMessages[cache]
            }
            guard let mail = messages.first(where: { Self.calendarPart($0) != nil }) else { continue }
            looked += 1
            var row = CalendarRow()
            // Only for the newest mail: an older change must not stand over what was written since.
            if mail.id == found.latest, let event = calendarEvent(mail, of: key.accountID, forList: true) {
                row.changes = eventChanges(event, of: mail, in: key.accountID, forList: true)
            }
            let unseen = messages.filter { $0.id == found.latest || $0.labelIDs.contains("UNREAD") }
            row.quiet = unseen.contains { $0.id == found.latest } && unseen.allSatisfy { isQuiet($0, key.accountID) }
            rows[key] = row
        }
        calendarRows = rows
    }

    /// `message` without its text, which is read once, when its event turns out to be a reply.
    private func isQuiet(_ message: Message, _ accountID: String) -> Bool {
        let key = Self.invitationKey(accountID, message.id)
        if let known = quietReplies[key] { return known }
        guard Self.calendarPart(message) != nil,
              let event = calendarEvent(message, of: accountID, forList: true) else { return false }
        guard event.method == "REPLY" else { return false }
        guard let whole = try? store.message(accountID, message.id),
              whole.bodyHTML != nil || whole.bodyText != nil else { return false }
        let quiet = Self.isQuietReply(whole, event)
        quietReplies[key] = quiet
        return quiet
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
            body = HTMLText.plain(visible(html))
        } else if let plain = message.bodyText {
            body = plain
        } else {
            return false
        }
        let lines = body.split(whereSeparator: \.isNewline).map { words(String($0)) }.filter { !$0.isEmpty }
        if lines.isEmpty { return true }
        func heading(_ line: String) -> String {
            line.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " :"))
        }
        // Google's own sentence, which grows "with this note" when there is one, and nothing else
        // above the details of the event.
        let details = lines.firstIndex { detailHeadings.contains(heading($0)) } ?? lines.endIndex
        let call = event.meeting?.absoluteString.replacingOccurrences(of: "https://", with: "")
        let above = lines[..<details].filter { line in
            !callHeadings.contains(heading(line)) && line != words(event.title)
                && line.replacingOccurrences(of: "https://", with: "") != call
        }
        guard above.count == 1 else { return false }
        return ["has accepted this invitation.", "zaakceptował to zaproszenie.", "zaakceptowała to zaproszenie.",
                "zaakceptował(a) to zaproszenie."].contains(where: above[0].lowercased().hasSuffix)
    }

    /// The line a list row shows in place of the mail's first words.
    public func calendarLine(_ key: ThreadKey, calendar: Calendar = .current) -> String? {
        // A draft's row shows the draft's own words.
        guard mailbox != .drafts, mailbox != .scheduled, let changes = calendarRows[key]?.changes else { return nil }
        let lines = changeLines(changes, calendar)
        return lines.isEmpty ? nil : lines.joined(separator: " · ")
    }

    public func isQuiet(_ key: ThreadKey) -> Bool { calendarRows[key]?.quiet == true }

    func changeLines(_ changes: EventChanges, _ calendar: Calendar) -> [String] {
        let old = changes.old, new = changes.new
        var lines: [String] = []
        let before = when(old, calendar), after = when(new, calendar)
        if changes.time && before != after { lines.append(text.changedTime(before, after)) }
        if changes.place { lines.append(text.changedPlace(old.location, new.location)) }
        if changes.link {
            let host = (new.meeting ?? old.meeting)?.host?.lowercased() ?? ""
            let service = host == "meet.google.com" ? "Meet" : host.hasPrefix("teams.") ? "Teams"
                : host.hasSuffix("zoom.us") ? "Zoom" : ""
            lines.append(new.meeting == nil ? text.callLinkRemoved(service)
                : old.meeting == nil ? text.callLinkAdded(service) : text.callLinkChanged(service))
        }
        func names(_ people: [CalendarPerson]) -> String {
            let shown = people.prefix(3).map { $0.shown }.joined(separator: ", ")
            return people.count > 3 ? "\(shown) +\(people.count - 3)" : shown
        }
        if !changes.added.isEmpty { lines.append(text.guestsAdded(names(changes.added))) }
        if !changes.removed.isEmpty { lines.append(text.guestsRemoved(names(changes.removed))) }
        if changes.title { lines.append(text.changedTitle(old.title, new.title)) }
        return lines
    }
}
