import Foundation
import Testing
import MailCore
@testable import MailUI

@MainActor
struct ComposerTests {
    @Test func replyKeepsTheThread() throws {
        let h = try Harness()
        h.model.open(ThreadKey("praca", "t1"), byUser: false)
        h.press("r")
        let composer = try #require(h.model.composer)
        #expect(composer.inline && composer.draft.threadID == "t1")
        #expect(composer.subject.hasPrefix("Re: ") && !composer.to.isEmpty)
        #expect(composer.draft.quote.contains("> "))
    }

    @Test func replyAllLeavesOneselfOut() throws {
        let h = try Harness()
        h.model.open(ThreadKey("praca", "t1"), byUser: false)
        h.press("a")
        let composer = try #require(h.model.composer)
        let everyone = composer.content.recipients.map(\.email)
        #expect(!everyone.contains { h.model.accounts.map(\.email).contains($0) })
        #expect(Set(everyone).count == everyone.count)
    }

    @Test func mailKeysDoNothingWhileWriting() throws {
        let h = try Harness()
        h.press("c")
        let rows = h.rows, cursor = h.cursor
        h.press("ejxv")
        #expect(h.rows == rows && h.cursor == cursor && h.model.overlay == nil && h.model.marked.isEmpty)
        // Typed letters belong to the field.
        #expect(!h.model.handle(.character("e"), typing: true))
        #expect(!h.model.handle(.character("z"), command: true, typing: true))
    }

    @Test func blankMessageLeavesNothing() throws {
        let h = try Harness()
        h.press("c")
        h.model.edit(.body, "  ")
        h.model.handle(.escape, typing: true)
        #expect(h.model.composer == nil)
        #expect(try h.model.store.drafts().isEmpty)
    }

    @Test func closingKeepsWhatWasTyped() throws {
        let h = try Harness()
        h.press("c")
        h.model.edit(.to, "niepełny")
        h.model.edit(.body, "pół zdania")
        h.model.handle(.escape, typing: true)
        let draft = try #require(try h.model.store.drafts().first)
        #expect(draft.body == "pół zdania" && draft.to.first?.email == "niepełny")
        h.model.go(to: .drafts)
        #expect(h.rows.contains("draft:\(draft.id)"))
        h.model.open(ThreadKey(draft.accountID, "draft:\(draft.id)"))
        #expect(h.model.composer?.to == "niepełny")
    }

    @Test func sendingNeedsAnAddress() throws {
        let h = try Harness()
        h.press("c")
        h.model.edit(.subject, "Temat")
        h.model.send()
        #expect(h.model.composer?.problem == h.model.text.noRecipient)
        h.model.edit(.to, "ala")
        h.model.send()
        #expect(h.model.composer?.problem == h.model.text.badAddress("ala"))
    }

    @Test func sendCanBeTakenBackWithZ() throws {
        let h = try Harness()
        h.press("c")
        h.model.edit(.to, "Ala <ala@example.com>")
        h.model.edit(.subject, "Temat")
        h.model.handle(.enter, command: true, typing: true)
        #expect(h.model.composer == nil && h.model.toast?.canUndo == true)
        #expect(try h.model.store.drafts().first?.state == .queued)
        #expect(h.effects.contains { if case .sendDue = $0 { true } else { false } })
        h.press("z")
        #expect(h.model.composer?.subject == "Temat")
        #expect(try h.model.store.drafts().first?.state == .editing)
    }

    @Test func theCountdownOutlivesItsTicks() throws {
        let h = try Harness()
        h.press("c")
        h.model.edit(.to, "ala@example.com")
        h.model.send()
        h.model.toastExpired()
        #expect(h.model.toast?.text == h.model.text.sendingIn(10) && h.model.toast?.canUndo == true)
    }

    @Test func replyDraftComesBackWithItsThread() throws {
        let h = try Harness()
        h.model.open(ThreadKey("praca", "t1"), byUser: false)
        h.press("r")
        h.model.edit(.body, "Odpisuję")
        h.model.handle(.escape, typing: true)
        h.press("r")
        #expect(h.model.composer?.body == "Odpisuję")
        #expect(try h.model.store.drafts().count == 1)
    }

    @Test func recipientsAreReadFromOneField() {
        let list = Address.list(from: "\"Kowal, Jan\" <jan@example.com>; ala@example.com, zle")
        #expect(list.map(\.email) == ["jan@example.com", "ala@example.com", "zle"])
        #expect(list.map(\.isValid) == [true, true, false])
        #expect(Address.list(from: list.map(\.written).joined(separator: ", ")) == list)
    }
}

struct RecipientsTests {
    @Test func separatorMakesAPill() {
        var field = Recipients()
        field.type("ala@example")
        #expect(field.pills.isEmpty)
        field.type("ala@example.com,")
        #expect(field.pills.map(\.email) == ["ala@example.com"] && field.typed == "")
        field.type("zle,")
        #expect(field.pills.count == 1 && field.typed == "zle,")
        #expect(field.value == "ala@example.com, zle,")
    }

    @Test func commaInAQuotedNameDoesNotSplit() {
        var field = Recipients()
        field.type("\"Kowal,")
        #expect(field.typed == "\"Kowal,")
        field.type("\"Kowal, Jan\" <jan@example.com>")
        field.finish()
        #expect(field.pills.map(\.name) == ["Kowal, Jan"])
        #expect(Recipients(field.value) == field)
    }
}

@MainActor
struct ForwardTests {
    private func forwardWithFile(_ h: Harness) throws -> String {
        for thread in h.model.threads {
            h.model.open(thread.key, byUser: false)
            if h.model.messages.last?.attachments.isEmpty == false { break }
        }
        h.press("f")
        h.model.edit(.to, "ala@example.com")
        return try #require(h.model.composer?.draft.id)
    }

    @Test func forwardWaitsForItsFiles() throws {
        let h = try Harness()
        let id = try forwardWithFile(h)
        h.model.send()
        #expect(h.model.composer?.problem == h.model.text.filesPending)
        #expect(try h.model.store.draft(id)?.state == .editing)
        try h.model.store.attachAwaited(id, [(filename: "a.pdf", mimeType: "application/pdf", data: Data([1]))])
        // A second, late download adds nothing.
        try h.model.store.attachAwaited(id, [(filename: "a.pdf", mimeType: "application/pdf", data: Data([1]))])
        #expect(try h.model.store.draft(id)?.files.count == 1)
        h.model.send()
        #expect(try h.model.store.draft(id)?.state == .queued)
    }

    @Test func aForwardWithNothingStoredStillAsksForFiles() throws {
        let h = try Harness()
        for thread in h.model.threads {
            h.model.open(thread.key, byUser: false)
            if let last = h.model.messages.last, last.attachments.isEmpty, last.bodyText != nil { break }
        }
        h.press("f")
        #expect(h.effects.contains { if case .copyAttachments = $0 { true } else { false } })
    }

    @Test func aForwardOfAWholeMailWithoutFilesWaitsForNothing() throws {
        let h = try Harness()
        var found: Message?
        for thread in h.model.threads {
            h.model.open(thread.key, byUser: false)
            if let last = h.model.messages.last, last.attachments.isEmpty, last.bodyText != nil { found = last; break }
        }
        var whole = try #require(found)
        whole.partsComplete = true
        try h.model.store.save(try #require(h.model.cursor).accountID, whole)
        h.model.reload()
        h.press("f")
        #expect(!h.effects.contains { if case .copyAttachments = $0 { true } else { false } })
        h.model.edit(.to, "ala@example.com")
        h.model.send()
        #expect(h.model.composer?.problem == nil)
    }

    @Test func filesCanBeGivenUp() throws {
        let h = try Harness()
        let id = try forwardWithFile(h)
        h.model.dropAwaitedFiles()
        h.model.send()
        #expect(try h.model.store.draft(id)?.state == .queued)
    }

    @Test func replyStaysWhenItsThreadLeavesTheList() throws {
        let h = try Harness()
        h.model.open(ThreadKey("praca", "t1"), byUser: false)
        h.press("r")
        h.model.edit(.body, "piszę")
        try h.model.actions.archive([ThreadKey("praca", "t1")])
        h.model.reload()
        #expect(h.model.composer?.body == "piszę" && h.cursor == "t1")
    }
}
