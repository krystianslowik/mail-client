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

@MainActor
struct PictureTests {
    func part(_ id: String, _ cid: String, type: String = "image/png", size: Int = 3) -> MailCore.Attachment {
        MailCore.Attachment(partID: id, filename: "a.png", mimeType: type, size: size, attachmentID: "x", contentID: cid)
    }

    @Test func picturesBecomeDataAndOnlyWherePicturesGo() {
        let html = #"<p>cid:logo@x</p><img src="CID:Logo%40x"><div style="background:url('cid:logo@x')"></div>"#
        let page = InlineImages.embed(html, [part("1", "logo@x")], data: ["1": Data("abc".utf8)])
        #expect(page.html == #"<p>cid:logo@x</p><img src="data:image/png;base64,YWJj"><div style="background:url('data:image/png;base64,YWJj')"></div>"#)
        #expect(page.shown == ["1"])
    }

    @Test func onlySmallNamedPicturesAreWanted() {
        let html = #"<img src="cid:a"><img src="cid:b"><img src="cid:c"><img src="cid:d">"#
        let parts = [part("1", "a", type: "application/pdf"), part("2", "b", type: "image/svg+xml"),
                     part("3", "c", size: InlineImages.imageLimit + 1), part("4", "d"), part("5", "unused"),
                     part("6", "a", type: "image/png\" onerror=\"x")]
        #expect(InlineImages.wanted(html, parts).map(\.partID) == ["4"])
    }

    @Test func oneMessageHasALimitCountedPerPlace() {
        let html = String(repeating: #"<img src="cid:a">"#, count: 10)
        let data = Data(count: InlineImages.imageLimit)
        let page = InlineImages.embed(html, [part("1", "a", size: data.count)], data: ["1": data])
        #expect(page.html.components(separatedBy: "data:image/png").count - 1
                == InlineImages.messageLimit / InlineImages.imageLimit)
        // A declared size may lie.
        #expect(InlineImages.embed(html, [part("1", "a", size: 1)],
                                   data: ["1": Data(count: InlineImages.imageLimit + 1)]).shown.isEmpty)
    }

    @Test func askedOnceAndAChipUnlessShown() throws {
        let model = MailModel(store: try DemoMail.store())
        model.reload()
        var asked = 0
        model.onEffect = { if case .loadImages = $0 { asked += 1 } }
        let message = Message(id: "p", threadID: "p", date: Date(), subject: "s",
                              attachments: [part("1", "a"), part("2", "b")])
        let html = #"<img src="cid:a"><img src="cid:b">"#
        #expect(model.withPictures(html, of: message).hidden == ["1", "2"])
        _ = model.withPictures(html, of: message)
        #expect(asked == 1)
        model.imagesLoaded("p", ["1": Data("abc".utf8)])
        #expect(model.withPictures(html, of: message).hidden == ["1"])
        model.move(1)
        model.imagesLoaded("p", [:])
        #expect(model.picturesReady.isEmpty)
    }

    @Test func aPictureInHiddenHistoryIsNoChip() throws {
        let model = MailModel(store: try DemoMail.store())
        model.reload()
        let message = Message(id: "p", threadID: "p", date: Date(), subject: "s", attachments: [part("1", "a")])
        let whole = #"<p>x</p><blockquote><img src="cid:a"></blockquote>"#
        #expect(model.withPictures("<p>x</p>", of: message, whole: whole).hidden == ["1"])
        model.imagesLoaded("p", ["1": Data("abc".utf8)])
        #expect(model.withPictures("<p>x</p>", of: message, whole: whole).hidden == ["1"])
    }

    @Test func remoteImagesAreNoticed() {
        #expect(MailPage.hasRemoteImages(#"<img width="1" src="https://example.org/a.gif">"#))
        #expect(MailPage.hasRemoteImages("<div style=\"background:url(//example.org/a.png)\">"))
        #expect(!MailPage.hasRemoteImages(#"<img src="cid:a"><a href="https://example.org">x</a>"#))
    }

    @Test func pageLoadsNothingButData() {
        let page = MailPage.document("<p>x</p>", designed: false, remoteImages: false)
        #expect(page.contains("default-src 'none'; style-src 'unsafe-inline'; img-src data:\">"))
    }
}
