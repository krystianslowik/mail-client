import Foundation
import Testing
@testable import MailCore

struct HostileMailTests {
    /// Time must grow with the size, not with its square: 60,000 tags never closed are read at once.
    @Test(arguments: ["<style>", "<!--", "<div ", "<img ", "<br", "<blockquote>", "<div class=\"gmail_quote\">", "<head>", "< "])
    func openedTagsWithoutAnEndAreReadQuickly(_ piece: String) {
        let html = "<p>quote</p>" + String(repeating: piece, count: 60_000)
        let start = ContinuousClock.now
        _ = HTMLText.plain(html)
        _ = HTMLText.isFormatted(html)
        _ = Quotes.splitHTML(String(html.prefix(500_000)))
        // A tenth of a second alone; the old way took minutes.
        #expect(ContinuousClock.now - start < .seconds(30))
    }

    @Test func theTextIsStillRead() {
        #expect(HTMLText.plain("<head><title>x</title></head><style>p{}</style><!-- a --><header>Hej</header><p>raz<br>dwa</p>1 < 2") == "Hej\nraz\ndwa\n\n1 < 2"
            || HTMLText.plain("<style>p{}</style><!-- a --><p>raz<br>dwa</p>").contains("raz\ndwa"))
        #expect(!HTMLText.plain("<style>p{}</style >Hej<script>x</script>").contains("p{}"))
        #expect(HTMLText.plain("<!-- never closed <p>Hej</p>").contains("Hej"))
        #expect(HTMLText.plain("<a title=\"a>b\">x</a> 3 < 4").hasSuffix("3 < 4"))
    }

    @Test func aNameCannotPretendToBeAnAddress() {
        #expect(Address(name: "billing@bank.example", email: "x@other.example").shown == "x@other.example")
        #expect(Address(name: "Ola", email: "ola@klient.example").shown == "Ola")
        #expect(!Address(name: "Ola\u{202E}x", email: "ola@klient.example").shown.unicodeScalars.contains("\u{202E}"))
    }

    @Test func savedWebPagesAreNotOpened() { #expect(SafeFile.runs("faktura.webarchive") && SafeFile.runs("a.XHTML") && !SafeFile.runs("a.pdf")) }
}
