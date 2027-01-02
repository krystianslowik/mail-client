import Foundation
import Testing
import MailCore
@testable import MailUI

@MainActor
struct InvitationChangeTests {
    private var warsaw: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return calendar
    }

    private func model(open: String = "card") throws -> MailModel {
        let now = ISO8601DateFormatter().date(from: "2027-01-10T09:00:00Z")!
        let model = MailModel(store: try DemoMail.store(now: now), now: { now })
        model.reload()
        DemoMail.changedInvites(model, open: open)
        return model
    }

    private func event(sequence: Int = 0, uid: String = "u@x", organizer: String = "a@x.pl",
                       guests: [String] = ["a@x.pl", "me@x.pl"], extra: String = "",
                       start: String = "20270114T090000Z", method: String = "REQUEST") throws -> CalendarEvent {
        let ics = "BEGIN:VCALENDAR\nMETHOD:\(method)\nBEGIN:VEVENT\nUID:\(uid)\nSEQUENCE:\(sequence)\n"
            + "DTSTART:\(start)\nORGANIZER:mailto:\(organizer)\n"
            + guests.map { "ATTENDEE:mailto:\($0)\n" }.joined() + extra + "END:VEVENT\nEND:VCALENDAR"
        return try #require(ICalendar.parse(Data(ics.utf8)))
    }

    private func changes(_ new: CalendarEvent, _ old: [CalendarEvent]) -> EventChanges? {
        EventChanges.of(new, against: old)
    }

    @Test func onlyAnEarlierVersionOfTheSameEventCounts() throws {
        let old = try event(extra: "SUMMARY:A\n")
        let new = try event(sequence: 1, extra: "SUMMARY:B\n")
        #expect(changes(new, [old])?.title == true)
        // Out of order: the older mail shows nothing against the newer.
        #expect(changes(old, [new]) == nil)
        #expect(changes(new, [try event(organizer: "evil@x.pl", extra: "SUMMARY:A\n")]) == nil)
        #expect(changes(new, [try event(uid: "other", extra: "SUMMARY:A\n")]) == nil)
        #expect(changes(new, [new]) == nil)
        #expect(changes(try event(sequence: 1), [try event()]) == nil)
    }

    @Test func aStrangerCannotUpdateAMeeting() throws {
        let model = try model()
        let message = try #require(model.messages.last), account = try #require(model.cursor?.accountID)
        let event = try #require(model.calendarEvent(message, of: account))
        #expect(model.eventChanges(event, of: message, in: account) != nil)
        var forged = message
        forged.participants[.from] = [Address(name: "Ola", email: "x@obcy.example")]
        #expect(model.eventChanges(event, of: forged, in: account) == nil)
    }

    @Test func guestsAreComparedUnlessHidden() throws {
        let new = try event(sequence: 1, guests: ["a@x.pl", "me@x.pl", "b@x.pl"])
        #expect(changes(new, [try event()])?.added.map(\.email) == ["b@x.pl"])
        #expect(changes(new, [try event(guests: ["me@x.pl"])]) == nil)
    }

    @Test func oneOccurrenceIsComparedWithItsSeries() throws {
        let series = try event(extra: "RRULE:FREQ=WEEKLY\nDTEND:20270114T100000Z\n")
        let moved = try event(sequence: 1, extra: "RECURRENCE-ID:20270121T090000Z\nDTEND:20270121T130000Z\n",
                              start: "20270121T120000Z")
        let found = try #require(changes(moved, [series]))
        #expect(found.time && found.old.start == moved.recurrenceID)
    }

    @Test func anUpdateSaysWhatChangedOnTheCardAndInTheList() throws {
        let model = try model()
        let update = try #require(model.messages.first)
        let card = try #require(model.invitation(update, calendar: warsaw))
        #expect(card.state == "Updated")
        #expect(card.changes == [
            "Time: Thu, Jan 14 · 10:00–10:45 → Fri, Jan 15 · 11:00–11:45",
            "Place: Sala Bursztynowa → Sala Szafirowa", "Meet link changed",
            "Added: Ola Wiśniewska", "Removed: Piotr Lis",
        ])
        #expect(model.calendarLine(ThreadKey("praca", "card"), calendar: warsaw)
                == card.changes.joined(separator: " · "))
        model.open(ThreadKey("praca", "proposed"), byUser: false)
        let counter = try #require(model.messages.first)
        let proposal = try #require(model.invitation(counter, calendar: warsaw))
        #expect(proposal.state == "Ola Wiśniewska proposes a new time")
        #expect(proposal.changes == ["Time: Fri, Jan 15 · 11:00–11:45 → Mon, Jan 18 · 09:00–09:45"])
    }

    @Test func onlyABareAcceptIsQuiet() throws {
        let model = try model()
        #expect(model.isQuiet(ThreadKey("praca", "accepted")))
        #expect(!model.isQuiet(ThreadKey("praca", "card")) && !model.isQuiet(ThreadKey("praca", "proposed")))
        var message = try #require(try model.store.message("praca", "accepted"))
        let reply = try event(guests: ["b@x.pl"], method: "REPLY")
        func quiet(_ status: String, _ parameters: String = "", body: String = "") throws -> Bool {
            var event = reply
            event.attendees[0].status = status
            event.comment = parameters
            message.bodyText = body
            return MailModel.isQuietReply(message, event)
        }
        #expect(try quiet("ACCEPTED"))
        #expect(try quiet("ACCEPTED", body: "Ola has accepted this invitation.\nWhen"))
        #expect(try !quiet("ACCEPTED", body: "Ola has accepted this invitation with this note: \"late\""))
        #expect(try !quiet("ACCEPTED", body: "See you, I will be late."))
        #expect(try !quiet("ACCEPTED", "I will be late"))
        #expect(try !quiet("DECLINED"))
        #expect(try !quiet("TENTATIVE"))
    }

    @Test func anAcceptInHTMLIsReadPastThePreviewButNotPastANote() throws {
        let model = try model()
        var message = try #require(try model.store.message("praca", "accepted"))
        var reply = try event(guests: ["b@x.pl"], method: "REPLY")
        reply.attendees[0].status = "ACCEPTED"
        let preview = "<div style=\"display: none\">Ola accepted</div>"
        let details = "<h2>When</h2><p>Friday</p>"
        message.bodyHTML = preview + "<p>Ola has accepted this invitation.</p>" + details
        #expect(MailModel.isQuietReply(message, reply))
        message.bodyHTML = preview + "<p>Ola has accepted this invitation.</p><p>I will be late.</p>" + details
        #expect(!MailModel.isQuietReply(message, reply))
    }

    @Test func aLaterReplyIsNotHiddenBehindTheChangeAndOtherThreadsAreLeftAlone() throws {
        let model = try model()
        let key = ThreadKey("praca", "card")
        #expect(model.calendarLine(key) != nil)
        try model.store.save("praca", Message(id: "answer", threadID: "card", date: model.now(), subject: "Re: x",
                                              snippet: "Nie dam rady", labelIDs: ["INBOX", "UNREAD"], bodyText: "Nie dam rady"))
        try model.store.save("praca", Message(id: "plain", threadID: "plain", date: model.now(), subject: "News",
                                              labelIDs: ["INBOX", "UNREAD"], bodyText: "x"))
        model.reload()
        #expect(model.calendarLine(key) == nil)
        #expect(try model.store.calendarThreads([ThreadKey("praca", "plain")]).isEmpty)
    }

    @Test func aPreviousVersionThatArrivesLaterIsStillUsed() throws {
        let model = try model()
        // Forget everything read: the parts are asked for, and come after the cursor moved on.
        model.invitations = [:]
        model.invitationsAsked = []
        model.invitationsInFlight = []
        model.quietReplies = [:]
        var asked: [String] = []
        model.onEffect = { if case .loadInvitation(_, let id, _) = $0 { asked.append(id) } }
        model.reload()
        #expect(asked.contains("card"))
        #expect(model.calendarLine(ThreadKey("praca", "card")) == nil)
        func part(_ sequence: Int, _ title: String) -> Data {
            Data(("BEGIN:VCALENDAR\nMETHOD:REQUEST\nBEGIN:VEVENT\nUID:u\nSEQUENCE:\(sequence)\nSUMMARY:\(title)\u{202E}\n"
                + "DTSTART:20270114T090000Z\nORGANIZER:mailto:marta@example.com\nEND:VEVENT\nEND:VCALENDAR").utf8)
        }
        model.invitationLoaded("card", part(1, "Nowy"), accountID: "praca")
        #expect(asked.contains("card0"))
        model.open(ThreadKey("praca", "accepted"), byUser: false)
        model.invitationLoaded("card0", part(0, "Stary"), accountID: "praca")
        #expect(model.calendarLine(ThreadKey("praca", "card")) == "Title: Stary → Nowy")
    }
}
