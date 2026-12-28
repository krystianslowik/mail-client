import Foundation
import Testing
import MailCore
@testable import MailUI

@MainActor
struct LanguageTests {
    @Test func englishIsTheDefaultAndThePaletteSwitches() throws {
        let model = MailModel(store: try DemoMail.store())
        model.reload()
        #expect(model.language == .en)
        #expect(model.title == "Inbox")
        model.toggleSection(.label)
        var saved: [Effect] = []
        model.onEffect = { saved.append($0) }
        model.handle(.character("k"), command: true)
        model.setOverlayQuery("polski")
        model.handle(.enter)
        #expect(saved.contains(.saveLanguage(.pl)))
        #expect(model.title == "Odebrane")
        // A folded section stays folded: it is not remembered by its title.
        #expect(model.sidebarSections.first { $0.kind == .label }?.open == false)
    }

    @Test func theReaderIsNamedInTheLanguage() throws {
        let model = MailModel(store: try DemoMail.store())
        model.reload()
        let thread = try #require(model.threads.first { $0.participants.contains(ThreadSummary.me) })
        #expect(model.sender(thread).contains("Me"))
        model.language = .pl
        #expect(model.sender(thread).contains("Ja"))
    }

    @Test func datesFollowTheLanguage() {
        #expect(Language.en.strings.dayMonth(3, 2) == "Feb 3")
        #expect(Language.pl.strings.dayMonth(3, 2) == "3 lut")
        #expect(Language.en.strings.fullDate(11, 12, 2025) == "Dec 11, 2025")
    }
}
