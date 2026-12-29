import Foundation
import Testing
import MailCore
@testable import MailUI

@MainActor
struct InvitationTests {
    private var warsaw: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return calendar
    }

    private func opened(cancelled: Bool = false) throws -> (MailModel, Message) {
        let now = ISO8601DateFormatter().date(from: "2027-01-10T09:00:00Z")!
        let model = MailModel(store: try DemoMail.store(now: now), now: { now })
        model.reload()
        DemoMail.invite(model, cancelled: cancelled)
        return (model, try #require(model.messages.first))
    }

    @Test func aNewInvitation() throws {
        let (model, message) = try opened()
        let card = try #require(model.invitation(message, calendar: warsaw))
        #expect(card.state == "New invitation" && card.title == "Przegląd umowy")
        #expect(card.when == "Thu, Jan 14 · 10:00–10:45")
        #expect(card.repeats == "Weekly on Thu")
        #expect(card.answers.map(\.title) == ["Yes", "Maybe", "No"])
        #expect(card.meeting?.host == "meet.google.com")
        #expect(card.guests == "Guests: Marta Zielińska, Alex Nowak")
        var opened: [URL] = []
        model.onEffect = { if case .open(let url) = $0 { opened.append(url) } }
        model.openInvitationLink(card.answers[0].url)
        model.openInvitationLink(URL(string: "https://evil.example")!)
        #expect(opened == [card.answers[0].url])
    }

    @Test func cancelledHasNoButtons() throws {
        let (model, message) = try opened(cancelled: true)
        let card = try #require(model.invitation(message, calendar: warsaw))
        #expect(card.cancelled && card.state == "Cancelled" && card.answers.isEmpty && card.meeting == nil)
        #expect(!card.answerInGmail)
    }

    @Test func aPassedOnInvitationHasNoAnswers() throws {
        var (model, message) = try opened()
        message.subject = "Fwd: \(message.subject)"
        #expect(model.invitation(message, calendar: warsaw)?.answers == [])
        // To someone who is not a guest.
        message.subject = "Invitation: x @ y"
        message.participants[.to] = [Address(email: "other@example.com")]
        let ics = "BEGIN:VCALENDAR\nMETHOD:REQUEST\nBEGIN:VEVENT\nDTSTART;VALUE=DATE:20270114\n"
            + "DTEND;VALUE=DATE:20270116\nATTENDEE:mailto:someone@example.com\nEND:VEVENT\nEND:VCALENDAR"
        model.invitationLoaded(message.id, Data(ics.utf8))
        let card = try #require(model.invitation(message, calendar: warsaw))
        #expect(card.answers.isEmpty && !card.answerInGmail)
        #expect(card.when == "Thu, Jan 14 – Fri, Jan 15 · all day")
    }

    @Test func anotherGuestsForwardedMailIsNotAnswered() throws {
        var (model, message) = try opened()
        message.participants[.to] = [Address(email: "bob@example.com")]
        func card(_ guests: [String]) throws -> InviteCard {
            let ics = "BEGIN:VCALENDAR\nMETHOD:REQUEST\nBEGIN:VEVENT\nDTSTART:20270114T090000Z\n"
                + guests.map { "ATTENDEE;PARTSTAT=ACCEPTED:mailto:\($0)\n" }.joined() + "END:VEVENT\nEND:VCALENDAR"
            model.invitationLoaded(message.id, Data(ics.utf8))
            return try #require(model.invitation(message, calendar: warsaw))
        }
        for guests in [["bob@example.com"], ["bob@example.com", "praca@example.com"]] {
            let shown = try card(guests)
            #expect(shown.answers.isEmpty && shown.answered == nil && shown.answerInGmail)
        }
    }

    @Test func theSubjectSaysNewOrUpdated() throws {
        var (model, message) = try opened()
        let ics = "BEGIN:VCALENDAR\nMETHOD:REQUEST\nBEGIN:VEVENT\nDTSTART:20270114T090000Z\nSEQUENCE:3\n"
            + "END:VEVENT\nEND:VCALENDAR"
        model.invitationLoaded(message.id, Data(ics.utf8))
        for (subject, state) in [("Invitation: a @ b", "New invitation"), ("Updated invitation: a @ b", "Updated"),
                                 ("Spotkanie", "Updated")] {
            message.subject = subject
            #expect(model.invitation(message, calendar: warsaw)?.state == state)
        }
    }

    @Test func aDocsNoticeIsWrittenMatterAndANewsletterIsNot() {
        func designed(_ sender: String) -> Bool {
            let message = Message(id: "d", threadID: "d", date: Date(), subject: "s",
                                  participants: [.from: [Address(email: sender)]])
            return MailModel.isDesigned(DemoMail.docsHTML, of: message) && !MailModel.isDocsNotice(message)
        }
        #expect(MailPage.isDesigned(DemoMail.docsHTML))
        #expect(!designed("comments-noreply@docs.google.com"))
        #expect(designed("news@example.org"))
    }

    @Test func theLocalZoneDecidesTheDay() throws {
        let (model, message) = try opened()
        var auckland = warsaw
        auckland.timeZone = TimeZone(identifier: "Pacific/Auckland")!
        #expect(model.invitation(message, calendar: auckland)?.when == "Thu, Jan 14 · 22:00–22:45")
    }

    @Test func thePartIsAskedForOnce() throws {
        let model = MailModel(store: try DemoMail.store())
        model.reload()
        var parts = 0, bodies = 0
        model.onEffect = {
            if case .loadInvitation = $0 { parts += 1 }
            if case .loadBodies = $0 { bodies += 1 }
        }
        var message = Message(id: "i", threadID: "i", date: Date(), subject: "Invitation: a @ b", bodyText: "x",
                              attachments: [MailCore.Attachment(partID: "1", filename: "a.ics", mimeType: "application/ics",
                                                                size: 10, attachmentID: "a")])
        _ = model.invitation(message)
        _ = model.invitation(message)
        #expect(parts == 1)
        model.invitationLoaded("i", Data("garbage".utf8))
        #expect(model.invitation(message) == nil && parts == 1)
        // Stored without the part by an earlier build: the message is asked for again, once.
        message.id = "j"
        message.attachments = []
        _ = model.invitation(message)
        _ = model.invitation(message)
        #expect(bodies == 1)
    }

    @Test func docsNoticesAreRecognisedBySender() {
        func from(_ email: String) -> Message {
            Message(id: "d", threadID: "d", date: Date(), subject: "s", participants: [.from: [Address(email: email)]])
        }
        for email in ["comments-noreply@docs.google.com", "drive-shares-noreply@google.com",
                      "drive-shares-dm-noreply@google.com"] {
            #expect(MailModel.isDocsNotice(from(email)))
        }
        for email in ["news@example.org", "comments-noreply@docs.google.com.example.org", "noreply@google.com"] {
            #expect(!MailModel.isDocsNotice(from(email)))
        }
    }
}
