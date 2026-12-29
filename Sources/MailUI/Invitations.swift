import Foundation
import MailCore

/// What the card above an invitation shows.
public struct InviteCard: Equatable, Sendable {
    public struct Answer: Equatable, Sendable {
        public var title: String
        public var url: URL
    }
    public var state: String
    public var cancelled: Bool
    public var title: String
    public var when: String
    public var repeats: String?
    public var place: String?
    public var meeting: URL?
    public var organizer: String?
    public var guests: String?
    /// What differs from the version that was here before.
    public var changes: [String] = []
    /// What the guest wrote with their answer.
    public var comment: String?
    /// An "accepted" with nothing written: shown without weight.
    public var quiet = false
    /// The reader's answer as the mail had it.
    public var answered: String?
    public var answers: [Answer] = []
    /// An invitation without links of its own is answered in Gmail.
    public var answerInGmail = false
}

/// An invitation whose mail only repeats its card.
public struct InviteFold: Equatable, Sendable {
    /// What the organizer wrote, which the card does not say. It stays in sight.
    public var note: String?
}

extension MailModel {
    /// The headings under which Google's mail begins to repeat the event. Whole lines only: a note
    /// may well begin with one of these words.
    static let detailHeadings: Set<String> = ["when", "kiedy"]
    /// May stand above them. The card has a button for the call.
    static let callHeadings: Set<String> = [
        "join with google meet", "dołącz przez google meet", "dołącz w google meet",
    ]

    /// Without what is set not to be seen, such as a preview line, whatever is nested in it.
    static func visible(_ html: String) -> String {
        var html = html
        let hidden = "(?i)<(div|span)\\b[^>]*display\\s*:\\s*none[^>]*>"
        var from = html.startIndex
        for _ in 0..<50 {
            guard let open = html.range(of: hidden, options: .regularExpression, range: from..<html.endIndex)
            else { break }
            let name = html[open].dropFirst().prefix { $0.isLetter }.lowercased()
            var depth = 1, end = open.upperBound
            while depth > 0, let tag = html.range(of: "</?\(name)\\b[^>]*>", options: [.regularExpression, .caseInsensitive],
                                                  range: end..<html.endIndex) {
                depth += html[tag].hasPrefix("</") ? -1 : 1
                end = tag.upperBound
            }
            // Never closed: better shown than lost.
            if depth > 0 {
                from = open.upperBound
                continue
            }
            let offset = html.distance(from: html.startIndex, to: open.lowerBound)
            html.removeSubrange(open.lowerBound..<end)
            from = html.index(html.startIndex, offsetBy: offset)
        }
        return html
    }

    static func words(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Nil: the whole mail is shown. It is folded only under a card that has all three answers, and
    /// only when the place where the details begin is known, so nothing written above them is lost.
    public func invitationFold(_ card: InviteCard, of message: Message) -> InviteFold? {
        guard card.answers.count == 3, let html = message.bodyHTML, html.utf8.count <= 600_000,
              let cursor, let event = invitations[Self.invitationKey(cursor.accountID, message.id)] ?? nil
        else { return nil }
        let lines = HTMLText.plain(Self.visible(html)).split(separator: "\n", omittingEmptySubsequences: false)
        func heading(_ line: Substring) -> String {
            line.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " :\u{a0}"))
        }
        guard let details = lines.firstIndex(where: { Self.detailHeadings.contains(heading($0)) }) else { return nil }
        // The card says the title and has the call; everything else above the details stays.
        let call = event.meeting.map { $0.absoluteString.replacingOccurrences(of: "https://", with: "") }
        let above = lines[..<details].filter { line in
            let text = Self.words(String(line))
            return !Self.callHeadings.contains(heading(line)) && text != Self.words(event.title)
                && (call == nil || text.replacingOccurrences(of: "https://", with: "") != call)
        }.joined(separator: "\n").replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard above.count <= 4_000 else { return nil }
        var parts = above.isEmpty ? [] : [above]
        if !event.note.isEmpty && !Self.words(above).contains(Self.words(event.note)) { parts.append(event.note) }
        return InviteFold(note: parts.isEmpty ? nil : parts.joined(separator: "\n\n"))
    }

    /// The card of a message, asking for its calendar part when that is not here yet.
    public func invitation(_ message: Message, calendar: Calendar = .current) -> InviteCard? {
        guard let cursor else { return nil }
        let key = Self.invitationKey(cursor.accountID, message.id)
        if let known = invitations[key] { return known.map { card($0, message, calendar) } }
        guard Self.calendarPart(message) != nil else {
            // An earlier build did not keep a calendar part without a name.
            if Self.isInvitation(message.subject), message.bodyHTML != nil || message.bodyText != nil,
               partsAsked.insert("\(cursor.accountID)/\(message.id)").inserted {
                onEffect(.loadBodies(accountID: cursor.accountID, messageIDs: [message.id]))
            }
            return nil
        }
        _ = calendarEvent(message, of: cursor.accountID)
        return nil
    }

    /// Opens Google Calendar with the answer, or the meeting.
    public func openInvitationLink(_ url: URL) {
        guard ReplyLinks.isReply(url) || ICalendar.isMeeting(url) else { return }
        onEffect(.open(url))
    }

    private func card(_ event: CalendarEvent, _ message: Message, _ calendar: Calendar) -> InviteCard {
        let own = accounts.first { $0.id == cursor?.accountID }?.email.lowercased() ?? ""
        let sender = message.participants[.from]?.first
        // Google's subject says which it is: a guest added late gets a new invitation to an edited event.
        let updated: Bool = if ["Updated invitation", "Zaktualizowane zaproszenie"].contains(where: message.subject.hasPrefix) {
            true
        } else if ["Invitation", "Zaproszenie"].contains(where: message.subject.hasPrefix) {
            false
        } else {
            event.sequence > 0
        }
        let state = if event.cancelled {
            text.inviteCancelled
        } else if event.method == "REPLY" {
            text.inviteReply(Self.shown(event.attendees.first) ?? sender.map { $0.name.isEmpty ? $0.email : $0.name } ?? "",
                             status: event.attendees.first?.status ?? "")
        } else if event.method == "COUNTER" {
            // The part may list every guest; the mail's sender is the one who proposes.
            text.inviteProposed(sender.map { $0.name.isEmpty ? $0.email : $0.name } ?? Self.shown(event.attendees.first) ?? "")
        } else if event.method == "REQUEST" {
            updated ? text.inviteUpdated : text.inviteNew
        } else {
            text.inviteEvent
        }
        var card = InviteCard(state: state, cancelled: event.cancelled,
                              title: event.title.isEmpty ? text.noSubject : event.title,
                              when: when(event, calendar), meeting: event.cancelled ? nil : event.meeting)
        if let cursor, let changes = eventChanges(event, of: message, in: cursor.accountID) {
            card.changes = changeLines(changes, calendar)
            // Outlook's subject does not say that it is an update.
            if event.method == "REQUEST" { card.state = text.inviteUpdated }
        }
        if !event.comment.isEmpty { card.comment = "“\(event.comment)”" }
        card.quiet = Self.isQuietReply(message, event)
        if event.repeats {
            card.repeats = event.recurrence.map(text.repeats) ?? text.repeatsSomehow
        } else if event.oneOccurrence {
            card.repeats = text.oneOccurrence
        }
        let placeSaid = !card.changes.isEmpty && card.changes.contains { !event.location.isEmpty && $0.hasSuffix(event.location) }
        if !placeSaid && !event.location.isEmpty && event.location != event.meeting?.absoluteString {
            card.place = event.location
        }
        card.organizer = Self.shown(event.organizer).map(text.organizedBy)
        let names = event.attendees.prefix(4).compactMap(Self.shown)
        if !names.isEmpty && event.method != "REPLY" && event.method != "COUNTER" {
            card.guests = text.guests(names.joined(separator: ", "), more: event.attendeeCount - names.count)
        }
        guard event.method == "REQUEST", !event.cancelled else { return card }
        // An invitation passed on, by hand or by a filter, carries the first guest's links, which answer
        // in their name. Buttons are only for mail addressed to the reader, who is a guest.
        let to = Set((message.participants[.to] ?? []).map { $0.email.lowercased() })
        guard let me = event.attendees.first(where: { $0.email == own }), to.contains(own) else {
            // An alias or a group may be the guest: Gmail knows.
            card.answerInGmail = canOpenOnWeb && event.attendees.contains { to.contains($0.email) || $0.email == own }
            return card
        }
        if ["ACCEPTED", "DECLINED", "TENTATIVE"].contains(me.status) { card.answered = text.yourAnswer(me.status) }
        guard !["re:", "fwd:", "fw:", "odp:", "pd:"].contains(where: { message.subject.lowercased().hasPrefix($0) })
        else { return card }
        let html = message.bodyHTML ?? ""
        let links = ReplyLinks.find(in: Quotes.splitHTML(html) ?? html)
        card.answers = [(InviteAnswer.yes, text.answerYes), (.maybe, text.answerMaybe), (.no, text.answerNo)]
            .compactMap { answer, title in links[answer].map { InviteCard.Answer(title: title, url: $0) } }
        card.answerInGmail = canOpenOnWeb && card.answers.isEmpty
        return card
    }

    static func shown(_ person: CalendarPerson?) -> String? {
        person.map { $0.name.isEmpty ? $0.email : $0.name }
    }

    /// In the reader's zone. A time whose zone is not known is shown as written, with the zone's name.
    func when(_ event: CalendarEvent, _ calendar: Calendar) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        var utc = gregorian
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let year = gregorian.component(.year, from: now())
        func day(_ parts: DateComponents) -> String {
            let weekday = utc.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day))
                .map { utc.component(.weekday, from: $0) } ?? 1
            let date = parts.year == year ? text.dayMonth(parts.day!, parts.month!)
                : text.fullDate(parts.day!, parts.month!, parts.year!)
            return "\(text.weekday(weekday)), \(date)"
        }
        func clock(_ parts: DateComponents) -> String { String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0) }
        /// The clock in the reader's zone, or as written.
        func local(_ time: CalendarTime) -> (parts: DateComponents, zone: String) {
            switch time {
            case .instant(let date):
                return (gregorian.dateComponents([.year, .month, .day, .hour, .minute], from: date), "")
            case .wall(let parts, let zone): return (parts, zone)
            case .day(let parts): return (parts, "")
            }
        }
        if case .day(let first) = event.start {
            var last = first
            // The end of whole days is the day after.
            if case .day(let after) = event.end, let date = utc.date(from: after), let begin = utc.date(from: first),
               date.timeIntervalSince(begin) > 86_400 {
                last = utc.dateComponents([.year, .month, .day], from: date - 86_400)
            }
            let range = last.day == first.day && last.month == first.month && last.year == first.year
                ? day(first) : "\(day(first)) – \(day(last))"
            return "\(range) · \(text.allDay)"
        }
        let start = local(event.start)
        var result = "\(day(start.parts)) · \(clock(start.parts))"
        if let end = event.end.map(local), event.end != event.start {
            let same = end.parts.day == start.parts.day && end.parts.month == start.parts.month
                && end.parts.year == start.parts.year
            result += same ? "–\(clock(end.parts))" : " – \(day(end.parts)) · \(clock(end.parts))"
        }
        return start.zone.isEmpty ? result : "\(result) (\(start.zone))"
    }
}
