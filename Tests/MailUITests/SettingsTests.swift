import Testing
import MailCore
@testable import MailUI

@MainActor
struct SettingsTests {
    @Test func mailKeysDoNothingWhileSettingsAreOpen() throws {
        let h = try Harness()
        let rows = h.rows
        #expect(h.model.handle(.character(","), command: true))
        #expect(h.model.settings == .general)
        #expect(!h.model.handle(.character("e")))
        #expect(!h.model.handle(.character("j")))
        h.model.handle(.character("z"), command: true)
        #expect(h.rows == rows && h.cursor == "t1")
        h.model.handle(.escape)
        #expect(h.model.settings == nil)
    }

    @Test func aCommandOrAMailboxBringsTheMailBack() throws {
        let h = try Harness()
        h.model.showSettings(.reading)
        h.model.handle(.character("k"), command: true)
        h.model.handle(.escape)
        #expect(h.model.settings == .reading) // Escape closed the palette only
        h.model.handle(.character("k"), command: true)
        h.model.setOverlayQuery("archiw")
        h.model.handle(.enter)
        #expect(h.model.settings == nil)
        #expect(!h.rows.contains("t1"))
        h.model.showSettings()
        h.model.go(to: .sent)
        #expect(h.model.settings == nil)
    }

    @Test func choicesAreSaved() throws {
        let h = try Harness()
        h.model.setReading(.text)
        h.model.setLanguage(.en)
        #expect(h.effects.contains(.saveReading(.text)))
        #expect(h.effects.contains(.saveLanguage(.en)))
        #expect(h.model.title == "Inbox")
    }
}
