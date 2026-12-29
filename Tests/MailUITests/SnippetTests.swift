import Foundation
import Testing
@testable import MailCore
@testable import MailUI

@MainActor
struct SnippetTests {
    private func values(_ name: String, _ email: String) -> SnippetText.Values {
        SnippetText.Values(recipient: Address(name: name, email: email), myName: "Ola", date: "1 May")
    }

    private func composing(to: String = "Marta Zielińska <marta@acme.example>") throws -> Harness {
        let h = try Harness()
        DemoMail.snippets(h.model)
        h.press("c")
        h.model.edit(.to, to)
        return h
    }

    @Test func fillsFromTheRecipient() {
        let filled = SnippetText.expand("{first_name}|{company}|{domain}|{my_name}|{date}",
                                        values("Kowalski, Jan", "jan@mail.acme.co.uk"))
        #expect(filled.text == "Jan|Acme|mail.acme.co.uk|Ola|1 May")
    }

    @Test func unknownValuesStayMarked() {
        let filled = SnippetText.expand("Hi {first_name} of {company}, {field:env} {other}",
                                        values("marta@gmail.com", "marta@gmail.com"))
        #expect(filled.text == "Hi ⟦first_name⟧ of ⟦company⟧, ⟦field:env⟧ {other}")
        #expect(SnippetText.blankNames(filled.text) == ["first_name", "company", "env"])
        #expect((filled.text as NSString).substring(with: filled.selection) == "⟦first_name⟧")
        #expect(SnippetText.template(filled.text) == "Hi {first_name} of {company}, {field:env} {other}")
    }

    @Test func recipientDataIsOnlyText() {
        for name in ["{cursor}", "⟦field:x⟧", "A\r\nBcc: x@evil.example", "<img src=x>", "\u{202E}olleH"] {
            let text = SnippetText.expand("Hi {first_name}!", values(name, "a@b.example")).text
            #expect(!text.contains("\n") && !text.contains("\r") && !text.contains("<") && !text.contains("{"))
            #expect(!text.contains("\u{202E}") && !text.contains("⟦field"))
        }
        #expect(SnippetText.domain("a@evil.example\r\nBcc: x@y.example") == nil)
    }

    @Test func cursorWhenNothingIsBlank() {
        let filled = SnippetText.expand("😀 {cursor} end", values("", "a@b.example"))
        #expect(filled.selection == NSRange(location: 3, length: 0) && filled.text == "😀  end")
    }

    @Test func typedNameIsCompletedAndReplaced() throws {
        let h = try composing()
        let body = "Hi\n;lo"
        h.model.edit(.body, body)
        h.model.bodyTyped(NSRange(location: (body as NSString).length, length: 0))
        #expect(h.model.composer?.snippetList?.rows.map(\.name) == ["logs"])
        #expect(h.model.takeSnippet())
        let composer = try #require(h.model.composer)
        #expect(composer.body.hasPrefix("Hi\nHi Marta,") && composer.body.contains("⟦field:environment⟧"))
        #expect(composer.subject.isEmpty && composer.snippetList == nil)
        #expect(try h.model.store.drafts().first?.body == composer.body)
    }

    @Test func semicolonInASentenceOffersNothing() throws {
        let h = try composing()
        h.model.edit(.body, "a;lo")
        h.model.bodyTyped(NSRange(location: 4, length: 0))
        #expect(h.model.composer?.snippetList == nil)
    }

    @Test func escapeClosesTheListFirst() throws {
        let h = try composing()
        h.model.edit(.body, ";")
        h.model.bodyTyped(NSRange(location: 1, length: 0))
        #expect(h.model.composer?.snippetList?.rows.count == 2)
        h.model.handle(.escape, typing: true)
        #expect(h.model.composer != nil && h.model.composer?.snippetList == nil)
    }

    @Test func commandKWhileWritingOffersSnippetsWithTheComposerCommands() throws {
        let h = try composing()
        h.model.handle(.character("k"), command: true, typing: true)
        #expect(h.model.overlay == .commands)
        #expect(!h.model.overlayRows.contains { $0.title == h.model.text.archive })
        #expect(h.model.overlayRows.first?.title == h.model.text.send)
        h.model.choose(try #require(h.model.overlayRows.firstIndex { $0.title.hasPrefix(";") }))
        #expect(h.model.overlay == nil && h.model.composer?.body.contains("Marta") == true)
    }

    @Test func tabGoesBetweenBlanksAndBlanksBlockBothSends() throws {
        let h = try composing(to: "x@gmail.com")
        h.model.edit(.body, "{a} ⟦field:one⟧ and ⟦field:two⟧")
        h.model.bodySelected(NSRange(location: 0, length: 0))
        let first = try #require(h.model.nextBlank()), second = try #require(h.model.nextBlank())
        #expect(first.location < second.location && h.model.nextBlank() == first)
        #expect(h.model.nextBlank(backwards: true) == second)
        h.model.send()
        #expect(h.model.composer?.problem == h.model.text.fillIn("one, two"))
        h.model.showSendLater()
        #expect(h.model.overlay == nil && h.model.composer != nil)
        h.model.edit(.body, "filled")
        h.model.send()
        #expect(h.model.composer == nil)
    }

    @Test func aHalfDeletedBlankStillBlocks() throws {
        for body in ["⟦field:environment", "field:environment⟧", "Hi ⟦frst_name⟧"] {
            let h = try composing()
            h.model.edit(.body, body)
            h.model.send()
            #expect(h.model.composer?.problem != nil, "\(body)")
        }
    }

    @Test func insertionNumbersNeverRepeat() throws {
        let h = try composing()
        let snippet = try #require(h.model.snippets.last)
        h.model.insert(snippet)
        let first = try #require(h.model.composer?.insertion?.serial)
        h.model.send()
        h.press("z")
        h.model.insert(snippet)
        #expect(try #require(h.model.composer?.insertion?.serial) > first)
    }

    @Test func savesTheSelectionAsASnippet() throws {
        let h = try composing()
        h.model.edit(.body, "say ⟦field:when⟧ now")
        h.model.bodySelected(NSRange(location: 4, length: 12))
        h.model.handle(.character("k"), command: true, typing: true)
        h.model.choose(try #require(h.model.overlayRows.firstIndex { $0.title == h.model.text.saveSelection }))
        #expect(h.model.overlay == .snippetName)
        h.model.setOverlayQuery("My Time")
        h.model.handle(.enter, typing: true)
        #expect(try h.model.store.snippetBook().snippets.last?.name == "my-time")
        #expect(try h.model.store.snippetBook().snippets.last?.body == "{field:when}")
        #expect(h.model.composer?.body == "say ⟦field:when⟧ now")
    }

    @Test func settingsPageByKeyboard() throws {
        let h = try Harness()
        h.model.showSettings(.snippets)
        h.press("n")
        let id = try #require(h.model.editedSnippet?.id)
        h.model.updateSnippet(id, name: "bye", body: "Bye")
        #expect(try h.model.store.snippetBook().snippets.map(\.body) == ["Bye"])
        #expect(h.model.handle(.escape, typing: true) && h.model.settings == .snippets)
        h.press("\u{7F}")
        #expect(h.model.snippets.isEmpty)
        h.press("z")
        #expect(h.model.snippets.map(\.name) == ["bye"])
    }

    @Test func missingAttachmentIsAskedOnce() throws {
        let h = try composing()
        h.model.edit(.body, "Przesyłam umowę w załączniku.")
        h.model.send()
        #expect(h.model.overlay == .missingAttachment && h.model.composer != nil)
        h.model.handle(.enter, typing: true) // the first row goes back
        #expect(h.model.overlay == nil && h.model.composer != nil)
        h.model.send()
        #expect(h.model.composer == nil)
    }

    @Test func sendLaterAsksAndGoesOnToTheTimes() throws {
        let h = try composing()
        h.model.edit(.body, "See the attached log.")
        h.model.handle(.enter, command: true, shift: true, typing: true)
        #expect(h.model.overlay == .missingAttachment)
        h.press("2")
        #expect(h.model.overlay == .sendLater)
        h.press("1")
        #expect(h.model.composer == nil)
    }

    @Test func mentions() {
        func found(_ body: String) -> Bool { AttachmentMention.found(in: body, signature: "Ola\nSee attached vCard") }
        for body in ["Attached is the log", "I will attach it", "W załączeniu faktura", "zalaczam plik",
                     "Dołączyłam zrzut ekranu"] {
            #expect(found(body), "\(body)")
        }
        for body in ["Could you attach the logs?", "Proszę załączyć logi", "> see attached", "ok\n\nOla\nSee attached vCard",
                     "ok\n-- \nattached", "ok\n\nOn 1 May 2026, A wrote:\n\n> attached", "Dołącz do spotkania"] {
            #expect(!found(body), "\(body)")
        }
    }

    @Test func aFileEndsTheQuestion() throws {
        let h = try composing()
        h.model.edit(.body, "attached")
        h.model.attach(filename: "a.txt", mimeType: "text/plain", data: Data([1]))
        h.model.send()
        #expect(h.model.composer == nil)
    }
}
