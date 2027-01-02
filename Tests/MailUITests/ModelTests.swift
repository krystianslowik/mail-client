import Foundation
import Testing
import MailCore
@testable import MailUI

@MainActor
final class Harness {
    let model: MailModel
    var effects: [Effect] = []
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    init() throws {
        let date = now
        model = MailModel(store: try DemoMail.store(now: now), now: { date })
        model.language = .pl
        model.onEffect = { [unowned self] in effects.append($0) }
        model.reload()
    }

    func press(_ text: String) {
        for character in text { model.handle(.character(character)) }
    }

    var cursor: String? { model.cursor?.threadID }
    var rows: [String] { model.threads.map(\.threadID) }
    var readRequests: [Effect] {
        effects.filter { if case .markReadLater = $0 { true } else { false } }
    }
}

@MainActor
struct ModelTests {
    @Test func startsOnTheNewestThreadWithoutMarkingItRead() throws {
        let h = try Harness()
        #expect(h.cursor == "t1")
        #expect(h.readRequests.isEmpty)
    }

    @Test func readOnlyAfterTheUserOpensAndTheTimerFires() throws {
        let h = try Harness()
        h.press("j")
        #expect(h.cursor == "t2")
        #expect(h.readRequests == [.markReadLater(ThreadKey("prywatne", "t2"))])
        h.press("j")
        h.model.markOpenRead(ThreadKey("prywatne", "t2")) // the cursor already left
        #expect(h.model.threads[1].unread)
        h.model.markOpenRead(ThreadKey("projekt", "t3"))
        #expect(!h.model.threads[2].unread)
    }

    @Test func archiveMovesOnAndUndoComesBack() throws {
        let h = try Harness()
        h.press("je")
        #expect(!h.rows.contains("t2"))
        #expect(h.cursor == "t3")
        #expect(h.model.toast?.canUndo == true)
        h.press("z")
        #expect(h.rows.contains("t2"))
        #expect(h.cursor == "t2")
        #expect(h.effects.contains(.sync))
    }

    @Test func multiSelectArchives() throws {
        let h = try Harness()
        let before = h.rows.count
        h.press("xjxe")
        #expect(h.rows.count == before - 2)
        #expect(h.model.marked.isEmpty)
    }

    @Test func searchTypingDoesNotTriggerShortcuts() throws {
        let h = try Harness()
        h.press("/")
        #expect(h.model.search == "")
        #expect(!h.model.handle(.character("e"), typing: true))
        h.model.setSearch("zielinska")
        #expect(Set(h.rows) == ["t1", "t4"])
        #expect(h.model.handle(.enter, typing: true))
        #expect(h.model.threadInFront)
        h.model.handle(.escape)
        #expect(h.model.search == nil)
    }

    @Test func commandPaletteRunsAndSearches() throws {
        let h = try Harness()
        h.model.handle(.character("k"), command: true)
        h.model.setOverlayQuery("wyslane")
        h.model.handle(.enter)
        #expect(h.model.mailbox == .sent)
        #expect(h.model.overlay == nil)
        h.model.handle(.character("k"), command: true)
        h.model.setOverlayQuery("klucze")
        h.model.handle(.enter)
        #expect(h.model.search == "klucze")
        #expect(h.rows.contains("t7"))
    }

    @Test func movesBetweenFolders() throws {
        let h = try Harness()
        h.press("v")
        #expect(h.model.overlayRows.map(\.title) == ["Faktury", "Umowy"])
        h.model.handle(.down)
        h.model.handle(.enter)
        #expect(!h.rows.contains("t1"))
        h.model.go(to: .named("Umowy"))
        #expect(Set(h.rows) == ["t1", "t9"])
        h.press("v")
        h.model.handle(.enter)
        h.model.go(to: .named("Faktury"))
        #expect(h.rows.contains("t1"))
        #expect(h.model.folders(of: h.model.threads.first { $0.threadID == "t1" }!) == ["Faktury"])
    }

    @Test func togglesLabelsAndOffersToCreate() throws {
        let h = try Harness()
        h.press("l")
        #expect(h.model.overlayRows.first { $0.checked }?.title == "engagements-fde/Norwid")
        h.model.setOverlayQuery("pilne")
        h.model.handle(.enter)
        #expect(h.effects.contains(.createLabel(name: "pilne", kind: .label, accountIDs: ["praca"], keys: [ThreadKey("praca", "t1")])))
        try h.model.store.addLabel("praca", MailLabel(id: "new", name: "pilne", isSystem: false, kind: .label))
        h.model.apply(name: "pilne", as: .label)
        #expect(h.model.labelNames(of: h.model.current!).contains("pilne"))
    }

    @Test func labelBecomesFolder() throws {
        let h = try Harness()
        h.model.setKind("internal", .folder)
        #expect(h.model.names(.folder).contains("internal"))
        #expect(!h.model.names(.label).contains("internal"))
    }

    @Test func longThreadCollapsesAndExpands() throws {
        let h = try Harness()
        h.model.open(ThreadKey("praca", "t4"))
        #expect(h.model.threadItems.count == 4)
        #expect(h.model.threadItems[1] == .gap(4))
        h.press("o")
        #expect(h.model.threadItems.count == 7)
    }

    @Test func escapeUnwindsOneLevel() throws {
        let h = try Harness()
        h.model.open(ThreadKey("praca", "t1"))
        h.press("xv")
        h.model.handle(.escape)
        #expect(h.model.overlay == nil && !h.model.marked.isEmpty)
        h.model.handle(.escape)
        #expect(h.model.marked.isEmpty && h.model.threadInFront)
        h.model.handle(.escape)
        #expect(!h.model.threadInFront)
    }

    @Test func gmailLinkCarriesTheAccount() throws {
        let h = try Harness()
        h.model.openInGmail()
        #expect(h.effects.last == .open(URL(string: "https://mail.google.com/mail/u/?authuser=praca%40example%2Ecom#all/t1")!))
    }

    @Test func unreadCountFollowsReading() throws {
        let h = try Harness()
        #expect(h.model.mailboxRows[0].count == 3)
        h.model.markOpenRead(ThreadKey("praca", "t1"))
        #expect(h.model.mailboxRows[0].count == 2)
    }

    @Test func polishPlurals() {
        let text = Language.pl.strings
        #expect(text.earlierMessages(2) == "2 wcześniejsze wiadomości")
        #expect(text.earlierMessages(5) == "5 wcześniejszych wiadomości")
        #expect(text.earlierMessages(12) == "12 wcześniejszych wiadomości")
        #expect(text.earlierMessages(22) == "22 wcześniejsze wiadomości")
        #expect(text.messages(5) == "5 wiadomości")
    }

    @Test func syncStatusAndRelogin() throws {
        let h = try Harness()
        h.model.setSyncProgress("praca", 300)
        #expect(h.model.syncStatus?.hasPrefix("Synchronizuję: 300") == true)
        h.model.setSyncProgress("praca", nil)
        #expect(h.model.syncStatus == nil)
        try h.model.store.setNeedsLogin("praca", true)
        h.model.reload()
        h.model.select(account: h.model.rail.first { $0.needsLogin }!.id)
        h.model.signIn()
        #expect(h.effects.contains(.addAccount))
    }

    @Test func dates() throws {
        let h = try Harness()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        #expect(h.model.time(h.now, calendar: calendar) == "8:00")
        #expect(h.model.time(h.now - 86_400, calendar: calendar) == "wczoraj")
        #expect(h.model.time(h.now - 86_400 * 400, calendar: calendar) == "11.12.2025")
    }
}
