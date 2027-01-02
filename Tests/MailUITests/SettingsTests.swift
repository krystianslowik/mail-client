import Foundation
import Testing
import MailCore
@testable import MailUI

@MainActor
struct SettingsTests {
    @Test func chosenNameAndColourShowEverywhere() throws {
        let h = try Harness()
        h.model.update(account: "praca") { $0.name = "Firma"; $0.color = 3; $0.symbol = 5 }
        #expect(h.model.rail[1].name == "Firma" && h.model.rail[1].slot == 3 && h.model.rail[1].symbol == 5)
        #expect(h.model.tint("praca") == 3)
    }

    @Test func signatureDoesNotMakeABlankMessageWorthKeeping() throws {
        let h = try Harness()
        h.model.update(account: "praca") { $0.signature = "K." }
        h.press("c")
        #expect(h.model.composer?.body == "\n\nK.")
        h.model.setSender("prywatne")
        #expect(h.model.composer?.body == "")
        h.model.setSender("praca")
        h.model.closeComposer()
        #expect(try h.model.store.drafts().isEmpty)
    }

    @Test func replyWithoutQuoteWhenTurnedOff() throws {
        let h = try Harness()
        h.model.quoteReplies = false
        h.model.open(ThreadKey("praca", "t1"), byUser: false)
        h.press("r")
        #expect(h.model.composer?.draft.quote == "")
    }

    @Test func removingAnAccountRemovesItsMail() throws {
        let h = try Harness()
        h.model.removeAccount("praca")
        #expect(h.effects.contains(.removeAccount("praca")))
        h.model.accountRemoved("praca")
        #expect(h.model.accounts.count == 2 && !h.model.threads.contains { $0.accountID == "praca" })
    }

    @Test func newNamesGoToEveryAccountWithoutMovingMail() throws {
        let h = try Harness()
        let before = h.rows
        h.model.addName("  Nowe  ", .folder)
        #expect(h.effects.contains(.createLabel(name: "Nowe", kind: .folder, accountIDs: h.model.accounts.map(\.id), apply: false)))
        #expect(h.rows == before)
        h.model.addName("umowy", .label)
        #expect(!h.effects.contains { if case .createLabel("umowy", _, _, _, _) = $0 { true } else { false } })
    }

    @Test func rebuildKeepsMailUntilTheNewListingIsDone() throws {
        let h = try Harness()
        let count = h.rows.count
        h.model.rebuild()
        #expect(h.rows.count == count && h.effects.contains(.rebuild))
        #expect(try h.model.store.syncState("praca").historyID == nil)
    }

    @Test func afterArchiveCanGoBackUp() throws {
        let h = try Harness()
        h.model.afterArchive = .previous
        h.press("jje")
        #expect(h.cursor == "t2")
    }
}

@MainActor
struct FirstRunTests {
    @Test func enterSignsInUntilThereIsAnAccount() throws {
        let h = try Harness()
        #expect(!h.model.firstRun)
        h.model.accounts.map(\.id).forEach(h.model.accountRemoved)
        #expect(h.model.firstRun)
        h.model.handle(.enter)
        h.press("c")
        #expect(h.effects.contains(.addAccount) && h.model.composer == nil)
        h.model.setLogin(.waiting)
        h.model.handle(.escape)
        #expect(h.model.login == .idle && h.effects.contains(.cancelLogin))
    }
}

@MainActor
struct SignatureImportTests {
    @Test func gmailSignatureBecomesPlainTextAndAnEmptyOneKeepsTheOld() throws {
        let h = try Harness()
        h.model.importedSignature("praca", "<div>Ala<br>Norwid</div>")
        #expect(h.model.accounts.first { $0.id == "praca" }?.signature == "Ala\nNorwid")
        h.model.importedSignature("praca", "")
        #expect(h.model.accounts.first { $0.id == "praca" }?.signature == "Ala\nNorwid")
        #expect(h.model.toast?.text == h.model.text.noGmailSignature)
    }
}
