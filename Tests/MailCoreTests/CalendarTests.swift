import Foundation
import Testing
@testable import MailCore

private func ics(_ lines: [String], method: String = "REQUEST") -> Data {
    Data((["BEGIN:VCALENDAR", "METHOD:\(method)", "BEGIN:VEVENT"] + lines + ["END:VEVENT", "END:VCALENDAR"])
        .joined(separator: "\r\n").utf8)
}

private func utc(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

struct ICalendarTests {
    @Test func zonesUTCAndSummerTime() {
        func start(_ line: String) -> CalendarTime? { ICalendar.parse(ics([line]))?.start }
        #expect(start("DTSTART:20270114T090000Z") == .instant(utc("2027-01-14T09:00:00Z")))
        #expect(start("DTSTART;TZID=Europe/Warsaw:20270114T100000") == .instant(utc("2027-01-14T09:00:00Z")))
        #expect(start("DTSTART;TZID=Europe/Warsaw:20270714T100000") == .instant(utc("2027-07-14T08:00:00Z")))
        #expect(start("DTSTART;TZID=\"Pacific Standard Time\":20270114T100000") == .instant(utc("2027-01-14T18:00:00Z")))
        let parts = DateComponents(year: 2027, month: 1, day: 14, hour: 10, minute: 0, second: 0)
        #expect(start("DTSTART;TZID=Nowhere/Town:20270114T100000") == .wall(parts, zone: "Nowhere/Town"))
        #expect(start("DTSTART:20270114T100000") == .wall(parts, zone: ""))
    }

    @Test func allDayAndDuration() {
        let event = ICalendar.parse(ics(["DTSTART;VALUE=DATE:20270114", "DURATION:P2D"]))
        #expect(event?.start == .day(DateComponents(year: 2027, month: 1, day: 14)))
        #expect(event?.end == .day(DateComponents(year: 2027, month: 1, day: 16)))
        let timed = ICalendar.parse(ics(["DTSTART:20270114T090000Z", "DURATION:PT1H30M"]))
        #expect(timed?.end == .instant(utc("2027-01-14T10:30:00Z")))
    }

    @Test func foldedQuotedAndEscaped() {
        // The fold cuts "ą" between its two bytes.
        var data = Data("BEGIN:VCALENDAR\nBEGIN:VEVENT\nSUMMARY:Przegl".utf8)
        data += [0xC4, 0x0D, 0x0A, 0x20, 0x85]
        data += Data("d\\, cz. 2\r\n\t!\nORGANIZER;CN=\"Nowak; Alex: PM\":mailto:A@Example.com\nDTSTART:20270114T090000Z\nEND:VEVENT\nEND:VCALENDAR".utf8)
        let event = ICalendar.parse(data)
        #expect(event?.title == "Przegląd, cz. 2!")
        #expect(event?.organizer == CalendarPerson(name: "Nowak; Alex: PM", email: "a@example.com", status: ""))
    }

    @Test func alarmsAndZonesDoNotSpeakForTheEvent() {
        let text = """
            BEGIN:VCALENDAR
            METHOD:REQUEST
            BEGIN:VTIMEZONE
            BEGIN:STANDARD
            DTSTART:19701025T030000
            RRULE:FREQ=YEARLY;BYMONTH=10;BYDAY=-1SU
            END:STANDARD
            END:VTIMEZONE
            BEGIN:VEVENT
            RECURRENCE-ID:20270121T090000Z
            DTSTART:20270121T120000Z
            END:VEVENT
            BEGIN:VEVENT
            DTSTART:20270114T090000Z
            BEGIN:VALARM
            ATTENDEE:mailto:alarm@example.com
            LOCATION:alarm
            END:VALARM
            END:VEVENT
            END:VCALENDAR
            """
        let event = ICalendar.parse(Data(text.utf8))
        #expect(event?.start == .instant(utc("2027-01-14T09:00:00Z")))
        #expect(event?.attendeeCount == 0 && event?.location == "" && event?.repeats == false)
    }

    @Test func rules() {
        #expect(ICalendar.recurrence("FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE;COUNT=10")
                == Recurrence(frequency: .weekly, interval: 2, weekdays: [2, 4], count: 10))
        for unusual in ["FREQ=MONTHLY;BYDAY=2TU", "FREQ=YEARLY;BYMONTH=3", "FREQ=SECONDLY",
                        "FREQ=DAILY;INTERVAL=0", "FREQ=DAILY;UNTIL=soon", ""] {
            #expect(ICalendar.recurrence(unusual) == nil)
        }
        let event = ICalendar.parse(ics(["DTSTART:20270114T090000Z", "RRULE:FREQ=MONTHLY;BYSETPOS=1"]))
        #expect(event?.repeats == true && event?.recurrence == nil)
    }

    @Test func cancellation() {
        let start = "DTSTART:20270114T090000Z"
        #expect(ICalendar.parse(ics([start], method: "CANCEL"))?.cancelled == true)
        #expect(ICalendar.parse(ics([start, "STATUS:CANCELLED"]))?.cancelled == true)
        #expect(ICalendar.parse(ics([start]))?.cancelled == false)
    }

    @Test func hostileInput() {
        let start = "DTSTART:20270114T090000Z"
        #expect(ICalendar.parse(Data(count: ICalendar.sizeLimit + 1)) == nil)
        #expect(ICalendar.parse(Data([0xFF, 0x00, 0x3A, 0x0A])) == nil)
        #expect(ICalendar.parse(ics(["DTSTART:99999999999999999999"])) == nil)
        #expect(ICalendar.parse(Data(String(repeating: "BEGIN:VEVENT\n", count: 100).utf8)) == nil)
        let title = "SUMMARY:a\u{202E}b\u{0007}" + String(repeating: "x", count: 5_000)
        let guests = (0..<2_500).map { "ATTENDEE:mailto:g\($0)@example.com" }
        let event = ICalendar.parse(ics([start, title, "DURATION:P99999999999999999999W"] + guests))
        #expect(event?.title.hasPrefix("abx") == true)
        #expect(event?.title.count == ICalendar.textLimit + 1)
        #expect(event?.attendees.count == ICalendar.guestLimit && event?.attendeeCount == 2_500)
    }

    @Test func onlyKnownMeetingHosts() {
        func meeting(_ value: String) -> String? {
            ICalendar.parse(ics(["DTSTART:20270114T090000Z", "DESCRIPTION:\(value)"]))?.meeting?.absoluteString
        }
        #expect(meeting("Join: https://meet.google.com/abc-defg-hij\\nbye") == "https://meet.google.com/abc-defg-hij")
        #expect(meeting("https://evil.example/x https://us02web.zoom.us/j/1") == "https://us02web.zoom.us/j/1")
        for bad in ["http://meet.google.com/a", "https://meet.google.com.evil.example/a",
                    "https://meet.google.com@evil.example/a", "https://evilzoom.us/j/1", "https://meet.google.com:81/abc-defg-hij",
                    "https://meet.google.com/linkredirect?dest=https://evil.example"] {
            #expect(meeting(bad) == nil)
        }
    }
}

struct ReplyLinkTests {
    private let base = "https://calendar.google.com/calendar/event?action=RESPOND&amp;eid=e&amp;tok=t&amp;rst="

    @Test func googleLinksByAnswer() {
        let wrapped = "https://www.google.com/url?q=https%3A%2F%2Fcalendar.google.com%2Fcalendar%2Fevent%3Faction%3DRESPOND%26rst%3D3"
        let found = ReplyLinks.find(in: "<a href=\"\(base)1\"><span>Tak</span></a> <a class=x href='\(base)2'>No</a> <a href=\"\(wrapped)\">?</a>")
        #expect(found[.yes]?.query?.contains("rst=1") == true)
        #expect(found[.no]?.query?.contains("rst=2") == true)
        #expect(found[.maybe]?.absoluteString == "https://calendar.google.com/calendar/event?action=RESPOND&rst=3")
    }

    @Test func nothingElse() {
        for href in ["http://calendar.google.com/calendar/event?action=RESPOND&rst=1",
                     "https://calendar.google.com.evil.example/calendar/event?action=RESPOND&rst=1",
                     "https://calendar.google.com@evil.example/?action=RESPOND&rst=1",
                     "https://www.google.com/url?q=https%3A%2F%2Fevil.example%2F%3Faction%3DRESPOND%26rst%3D1",
                     "https://calendar.google.com/calendar/event?action=VIEW&rst=1",
                     "https://calendar.google.com/calendar/event?action=RESPOND&rst=1&rst=2", "javascript:alert(1)"] {
            #expect(ReplyLinks.find(in: "<a href=\"\(href)\">x</a>").isEmpty, "\(href)")
        }
        // A word that says otherwise, and two different targets for one answer.
        #expect(ReplyLinks.find(in: "<a href=\"\(base)1\">Nie</a>").isEmpty)
        #expect(ReplyLinks.find(in: "<a href=\"\(base)1\">Yes</a><a href=\"\(base)1&amp;x=2\">Yes</a>").isEmpty)
        #expect(ReplyLinks.find(in: String(repeating: "<a href=\"", count: 50_000)).isEmpty)
    }
}
