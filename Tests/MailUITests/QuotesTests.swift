import Foundation
import Testing
import MailCore
@testable import MailUI

struct QuotesTests {
    @Test(arguments: [
        ("Dzięki.\n\nOn Tue, 3 Nov 2026 at 10:00, Jan <jan@example.com> wrote:\n> a\n>\n> b", "Dzięki."),
        ("Ok\n\nOn Tue, 3 Nov 2026 at 10:00, Jan Kowalski <\njan@example.com> wrote:\n\n> a", "Ok"),
        ("Ok\n\nwt., 3 lis 2026 o 10:00 Jan <jan@example.com> napisał(a):\n> a", "Ok"),
        ("Ok\n\n> a\n> b", "Ok"),
        ("Ok\n\n-----Original Message-----\nFrom: a\nrest", "Ok"),
        ("Ok\n\n________________________________\nOd: Jan\nWysłano: wtorek\nDo: Ola\nTemat: Plan\n\ntreść", "Ok"),
    ])
    func textIsCut(_ text: String, _ own: String) {
        #expect(Quotes.splitText(text) == own)
    }

    @Test(arguments: [
        "> pytanie?\ntak\n> drugie?\nnie",
        "On 3 Nov 2026, Jan wrote:\n> a\n\nodpowiedź pod spodem",
        "Hej\n\nOn 3 Nov 2026, Jan wrote:\n> a\n\nodpowiedź pod spodem",
        "Jan pisze:\nże wszystko gra",
        "W 2026 Jan pisze:\nże wszystko gra",
        "---------- Forwarded message ----------\nFrom: a@example.com\n\ntreść",
        "-- \nOla\n\n---------- Forwarded message ----------\ntreść",
        "> tylko cytat",
        "From: the start\nnothing else",
        "Ok\n\nOn 3 Nov 2026, Jan wrote:\nbez znaków",
    ])
    func textStays(_ text: String) {
        #expect(Quotes.splitText(text) == nil)
    }

    @Test(arguments: [Language.en, .pl])
    func ownQuotesAreFound(_ language: Language) {
        let text = language.strings
        let reply = "Tak.\n\n" + text.wrote(date: text.fullDate(3, 11, 2026), name: "Marta") + "\n> a"
        let forward = "Zobacz.\n\n" + text.forwardHeader(from: "a@example.com", date: text.fullDate(3, 11, 2026),
                                                          subject: "s", to: "b@example.com") + "\n\ntreść"
        #expect(Quotes.splitText(reply) == "Tak.")
        #expect(Quotes.splitText(forward) == "Zobacz.")
    }

    @Test(arguments: [
        #"<div dir="ltr">Ok</div><br><div class="gmail_quote gmail_quote_container"><div class="gmail_attr">On Tue, 3 Nov 2026, Jan wrote:<br></div><blockquote class="gmail_quote">a</blockquote></div>"#,
        #"<div>Ok</div><div>On Tue, 3 Nov 2026, Jan &lt;<a href="mailto:j@example.com">j@example.com</a>&gt; wrote:<br></div><blockquote>a<blockquote>b</blockquote></blockquote>"#,
        #"<p>Ok</p><blockquote type="cite">a</blockquote><br>"#,
        #"<p>Ok</p><hr><div id="divRplyFwdMsg"><b>From:</b> Jan</div><div>a</div>"#,
        #"<p>Ok</p><div style="border-top:solid #e1e1e1 1pt"><p><b>Od:</b> Jan<br><b>Wysłano:</b> wtorek<br><b>Do:</b> Ola<br><b>Temat:</b> Plan</p></div><p>a</p>"#,
        #"<div>Ok</div><div class="gmail_quote"><div>---------- Forwarded message ---------<br>From: Jan</div>a</div>"#,
    ])
    func htmlIsCut(_ html: String) throws {
        let own = try #require(Quotes.splitHTML(html))
        #expect(HTMLText.plain(own) == "Ok")
    }

    @Test(arguments: [
        // A forward with no note, with and without a signature.
        #"<div dir="ltr"><br><div class="gmail_quote">---------- Forwarded message ---------<br>From: Jan<br>treść</div></div>"#,
        #"<div dir="ltr"><br><div class="gmail_signature">Ola<br>Firma</div><br><div class="gmail_quote">treść</div></div>"#,
        // Answered under the quote, and an indent that quotes nothing.
        #"<p>Hej</p><blockquote type="cite">pytanie</blockquote><p>odpowiedź</p>"#,
        #"<p>Lista:</p><blockquote style="margin:0 0 0 40px">punkt</blockquote>"#,
        #"<p>Ok</p><!-- <blockquote type="cite"> --><style>.gmail_quote{color:red}</style>"#,
        #"<p>Ok <b>bez cytatu</b></p>"#,
    ])
    func htmlStays(_ html: String) {
        #expect(Quotes.splitHTML(html) == nil)
    }

    @Test(arguments: [
        // Answers between the quoted lines, inside Gmail's wrapper.
        #"<div>Hej, niżej</div><div class="gmail_quote"><div class="gmail_attr">On 3 Nov 2026, Jan wrote:</div><blockquote class="gmail_quote">pytanie</blockquote><div>ODPOWIEDŹ</div><blockquote class="gmail_quote">reszta</blockquote></div>"#,
        // An Outlook header that is part of what is quoted, answered below.
        #"<p>Hej</p><blockquote type="cite"><p>x</p><p>From: A</p><p>Sent: wt</p><p>Subject: S</p></blockquote><p>ODPOWIEDŹ</p>"#,
        #"<p>Hej</p><blockquote type="cite"><div id="divRplyFwdMsg">x</div></blockquote><p>ODPOWIEDŹ</p>"#,
    ])
    func answersStay(_ html: String) {
        #expect(HTMLText.plain(Quotes.splitHTML(html) ?? html).contains("ODPOWIEDŹ"))
    }

    @MainActor
    @Test func textFromHTMLKeepsAnAnswerUnderTheQuote() throws {
        let model = MailModel(store: try DemoMail.store())
        let html = #"<div>Hej</div><div>On 3 Nov 2026, Jan wrote:</div><blockquote>> a</blockquote><div>ODPOWIEDŹ</div>"#
        let message = Message(id: "x", threadID: "x", date: Date(), subject: "s", bodyHTML: html)
        #expect(model.unquoted(.text(HTMLText.plain(html)), of: message) == nil)
    }

    @Test func aPictureCountsAndLaterStylesStay() throws {
        let own = try #require(Quotes.splitHTML(
            #"<img src="cid:a"><blockquote type="cite">a</blockquote><style>p{color:red}</style>"#))
        #expect(own == #"<img src="cid:a"><style>p{color:red}</style>"#)
    }

    @MainActor
    @Test func textMadeFromHTMLIsCutByTheHTML() throws {
        let model = MailModel(store: try DemoMail.store())
        let html = #"<div>Ok</div><div class="gmail_quote"><div>cytat</div></div>"#
        let message = Message(id: "x", threadID: "x", date: Date(), subject: "s", bodyText: "Ok", bodyHTML: html)
        #expect(model.unquoted(.text(HTMLText.plain(html)), of: message) == .text("Ok"))
    }
}
