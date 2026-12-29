import Foundation
import MailCore

extension DemoMail {
    /// An invitation with its calendar part here, open, for the pictures.
    @MainActor
    public static func invite(_ model: MailModel, cancelled: Bool = false) {
        func link(_ rst: Int) -> String {
            "https://calendar.google.com/calendar/event?action=RESPOND&amp;eid=synthetic&amp;rst=\(rst)&amp;tok=none"
        }
        let ics = """
            BEGIN:VCALENDAR
            METHOD:\(cancelled ? "CANCEL" : "REQUEST")
            BEGIN:VEVENT
            SUMMARY:Przegląd umowy
            DTSTART;TZID=Europe/Warsaw:20270114T100000
            DTEND;TZID=Europe/Warsaw:20270114T104500
            RRULE:FREQ=WEEKLY;BYDAY=TH
            LOCATION:Sala Bursztynowa
            ORGANIZER;CN=Marta Zielińska:mailto:marta@example.com
            ATTENDEE;CN=Marta Zielińska;PARTSTAT=ACCEPTED:mailto:marta@example.com
            ATTENDEE;CN=Alex Nowak;PARTSTAT=NEEDS-ACTION:mailto:praca@example.com
            X-GOOGLE-CONFERENCE:https://meet.google.com/abc-defg-hij
            END:VEVENT
            END:VCALENDAR
            """
        show(model, Message(
            id: "card", threadID: "card", date: model.now(),
            subject: "\(cancelled ? "Canceled event" : "Invitation"): Przegląd umowy @ Thu Jan 14 (praca@example.com)",
            snippet: "Przegląd umowy", labelIDs: ["INBOX"],
            participants: [.from: [Address(name: "Marta Zielińska", email: "marta@example.com")],
                           .to: [Address(email: "praca@example.com")]],
            bodyHTML: "<p>Przynieś, proszę, podpisany aneks.</p><h2>Kiedy</h2><p>czwartek, 14 stycznia, 10:00</p>"
                + "<p><a href=\"\(link(1))\">Tak</a> "
                + "<a href=\"\(link(3))\">Może</a> <a href=\"\(link(2))\">Nie</a></p>",
            attachments: [Attachment(partID: "1", filename: "invite.ics", mimeType: "text/calendar",
                                     size: 2_048, attachmentID: "a")]))
        model.invitationLoaded("card", Data(ics.utf8))
    }

    /// An update to a meeting that is already here, an "accepted" and a proposed time, with the thread
    /// `open` on screen: `card`, `accepted` or `proposed`.
    @MainActor
    public static func changedInvites(_ model: MailModel, open: String = "card") {
        let marta = Address(name: "Marta Zielińska", email: "marta@example.com")
        let ola = Address(name: "Ola Wiśniewska", email: "ola@example.com")
        let piotr = Address(name: "Piotr Lis", email: "piotr@example.com")
        let me = Address(email: "praca@example.com")
        func ics(_ method: String, sequence: Int, start: String, end: String, place: String, call: String,
                 guests: [(Address, String)]) -> String {
            let lines = guests.map { "ATTENDEE;CN=\($0.0.name);PARTSTAT=\($0.1):mailto:\($0.0.email)\n" }.joined()
            return "BEGIN:VCALENDAR\nMETHOD:\(method)\nBEGIN:VEVENT\nUID:synthetic-review@example.com\n"
                + "SEQUENCE:\(sequence)\nDTSTAMP:2027010\(sequence + 1)T090000Z\nSUMMARY:Przegląd umowy\n"
                + "DTSTART;TZID=Europe/Warsaw:\(start)\nDTEND;TZID=Europe/Warsaw:\(end)\nLOCATION:\(place)\n"
                + "ORGANIZER;CN=\(marta.name):mailto:\(marta.email)\n\(lines)"
                + "X-GOOGLE-CONFERENCE:https://meet.google.com/\(call)\nEND:VEVENT\nEND:VCALENDAR"
        }
        func mail(_ id: String, _ from: Address, _ to: Address, _ subject: String, age: TimeInterval) -> Message {
            Message(id: id, threadID: id, date: model.now() - age, subject: subject,
                    snippet: id == "accepted" ? "\(from.name) has accepted this invitation." : subject,
                    labelIDs: id == "card0" ? [] : ["INBOX", "UNREAD"], participants: [.from: [from], .to: [to]],
                    bodyText: "", attachments: [Attachment(partID: "1", filename: "invite.ics",
                                                           mimeType: "text/calendar", size: 2_048, attachmentID: "a")])
        }
        let parts = [
            ("card0", ics("REQUEST", sequence: 0, start: "20270114T100000", end: "20270114T104500",
                          place: "Sala Bursztynowa", call: "abc-defg-hij",
                          guests: [(marta, "ACCEPTED"), (me, "NEEDS-ACTION"), (piotr, "NEEDS-ACTION")])),
            ("card", ics("REQUEST", sequence: 1, start: "20270115T110000", end: "20270115T114500",
                         place: "Sala Szafirowa", call: "xyz-wxyz-xyz",
                         guests: [(marta, "ACCEPTED"), (me, "NEEDS-ACTION"), (ola, "NEEDS-ACTION")])),
            ("accepted", ics("REPLY", sequence: 1, start: "20270115T110000", end: "20270115T114500",
                             place: "Sala Szafirowa", call: "xyz-wxyz-xyz", guests: [(ola, "ACCEPTED")])),
            ("proposed", ics("COUNTER", sequence: 1, start: "20270118T090000", end: "20270118T094500",
                             place: "Sala Szafirowa", call: "xyz-wxyz-xyz", guests: [(ola, "TENTATIVE")])),
        ]
        for message in [
            mail("card0", marta, me, "Invitation: Przegląd umowy @ Thu Jan 14", age: 90_000),
            mail("card", marta, me, "Updated invitation: Przegląd umowy @ Fri Jan 15", age: 60),
            mail("accepted", ola, me, "Accepted: Przegląd umowy @ Fri Jan 15", age: 30),
            mail("proposed", ola, me, "New time proposed: Przegląd umowy", age: 10),
        ] { try? model.store.save("praca", message) }
        model.reload()
        for (id, part) in parts { model.invitationLoaded(id, Data(part.utf8), accountID: "praca") }
        model.open(ThreadKey("praca", open), byUser: false)
    }

    static let docsHTML = """
        <table width="100%" style="background-color:#ffffff;color:#3c4043;font-family:Arial">
        <tr><td style="padding:16px;border:1px solid #dadce0;background:#f8f9fa">
        <p style="font-size:18px;color:#202124">Marta dodała komentarz w dokumencie</p>
        <p><a href="https://example.org/doc" style="color:#1a73e8">Plan na kwartał</a></p>
        <p style="color:#5f6368">Czy możemy przesunąć termin o tydzień?</p>
        <a href="https://example.org/open" style="background:#1a73e8;color:#fff;padding:8px 16px">Otwórz</a>
        </td></tr></table>
        """

    /// A comment notice in the shape Google sends, open, for the pictures.
    @MainActor
    public static func docsNotice(_ model: MailModel) {
        show(model, Message(
            id: "docs", threadID: "docs", date: model.now(), subject: "Marta: \"Plan na kwartał\"",
            snippet: "Marta dodała komentarz", labelIDs: ["INBOX"],
            participants: [.from: [Address(name: "Marta Zielińska (Docs)", email: "comments-noreply@docs.google.com")],
                           .to: [Address(email: "praca@example.com")]],
            bodyHTML: docsHTML))
    }

    @MainActor
    private static func show(_ model: MailModel, _ message: Message) {
        try? model.store.save("praca", message)
        model.reload()
        model.open(ThreadKey("praca", message.threadID), byUser: false)
    }
}
