import Foundation
import Testing
import MailCore
@testable import MailUI

@MainActor
struct ReadingTests {
    @Test(arguments: [
        #"<div dir="ltr">Cześć,<div><br></div><div>do jutra</div></div>"#,
        #"<html><head><meta charset="utf-8"></head><body style="word-wrap: break-word;"><p>Ok</p></body></html>"#,
        #"<!-- <table> --><div><span>tak</span><br></div>"#,
        #"<body style="overflow-wrap: break-word; -webkit-nbsp-mode: space; line-break: after-white-space;"><div>ok</div></body>"#,
    ])
    func unformatted(_ html: String) {
        #expect(!HTMLText.isFormatted(html))
    }

    @Test(arguments: [
        "<div>to jest <b>ważne</b></div>",
        "<ul><li>raz</li></ul>",
        #"<div><a href="https://example.org">link</a></div>"#,
        #"<span style="color:#c00">uwaga</span>"#,
        #"<div class="gmail_quote"><blockquote>wcześniej</blockquote></div>"#,
        #"<table width="600"><tr><td>Newsletter</td></tr></table>"#,
        "<div>urwane <b",
        "<div style=\"white-space:pre-wrap\">a\nb</div>",
        #"<div style='display:none'>zajawka</div>"#,
        "<div hidden>zajawka</div>",
        "<div style=color:red>bez cudzysłowu</div>",
    ])
    func formatted(_ html: String) {
        #expect(HTMLText.isFormatted(html))
    }

    @Test func textKeepsTheLines() {
        #expect(HTMLText.plain(#"<div dir="ltr">Cześć,<div><br></div><div>do<br>jutra</div></div>"#) == "Cześć,\n\ndo\njutra")
        #expect(HTMLText.plain("<div>a</div>\n<div>b<br></div>") == "a\nb")
        #expect(HTMLText.plain("<p>Jeden\nakapit.</p><p>Drugi.</p>") == "Jeden akapit.\n\nDrugi.")
        #expect(HTMLText.plain("<style>p{}</style><ul><li>raz</li><li>dwa</li></ul>") == "• raz\n• dwa")
    }

    @Test func entities() {
        #expect(HTMLText.unescape("&#347;roda &#x17C; &oacute; &ndash; &amp;lt; & &nieznane; a&b") == "środa ż ó – &lt; & &nieznane; a&b")
    }

    @Test func modeDecidesAndOneMessageCanDiffer() throws {
        let model = MailModel(store: try DemoMail.store())
        var message = Message(id: "x", threadID: "x", date: Date(), subject: "s", bodyText: "tekst zawinięty\ntwardo",
                              bodyHTML: "<div>tekst zawinięty twardo</div>")
        #expect(model.body(of: message) == .text("tekst zawinięty twardo"))
        #expect(model.body(of: message, asHTML: true) == .html(message.bodyHTML!))
        model.reading = .html
        #expect(model.body(of: message) == .html(message.bodyHTML!))
        model.reading = .text
        #expect(model.body(of: message) == .text("tekst zawinięty\ntwardo"))
        message.bodyHTML = nil
        message.bodyText = nil
        #expect(model.body(of: message) == .loading)
    }
}
