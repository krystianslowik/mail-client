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
