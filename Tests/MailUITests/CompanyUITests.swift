import Foundation
import MailCore
import Testing
@testable import MailUI

@MainActor
struct CompanyUITests {
    private func harness() throws -> Harness {
        let h = try Harness()
        DemoMail.looseEnds(h.model)
        return h
    }

    @Test func theSidebarListsCompaniesAndOpensThePage() throws {
        let h = try harness()
        let row = try #require(h.model.companyRows.first { $0.title == "Borealis" })
        #expect(row.count == 1)
        h.model.activate(row)
        #expect(h.model.showsCompany && h.model.cursor == nil && h.model.messages.isEmpty)
        #expect(h.rows.first == "le-client" && Set(h.rows) == ["le-client", "le-promise", "le-asked", "le-old0", "le-old1"])
        #expect(h.model.headings[h.model.threads[0].key] == "Do załatwienia")
        #expect(h.model.companyPage?.files.count == 2 && h.model.companyPage?.people.count == 2)
    }

    @Test func aStepGoesOntoTheFirstThreadAndEscBackToThePage() throws {
        let h = try harness()
        h.model.go(to: .company("borealis.example"))
        h.press("j")
        #expect(h.cursor == "le-client" && !h.model.showsCompany)
        h.model.reload()
        #expect(h.cursor == "le-client")
        h.model.handle(.escape)
        #expect(h.model.showsCompany)
        h.press("e")
        #expect(h.rows.count == 5)
    }

    @Test func gOpensTheCompanyOfAThread() throws {
        let h = try harness()
        h.model.go(to: .allMail)
        h.model.open(ThreadKey("projekt", "le-client"), byUser: false)
        h.press("g")
        #expect(h.model.company == "borealis.example")
        h.model.go(to: .inbox)
        h.model.open(ThreadKey("praca", "t1"), byUser: false)
        h.press("g")
        #expect(h.model.company == nil && h.model.toast?.text == "W tym wątku nie ma firmy")
    }

    @Test func aPersonIsWrittenToAndACompanyCanBeHidden() throws {
        let h = try harness()
        h.model.go(to: .company("borealis.example"))
        h.model.write(to: try #require(h.model.companyPage?.people.first?.address))
        #expect(h.model.composer?.draft.to.first?.email.hasSuffix("@borealis.example") == true)
        h.model.closeComposer()
        h.model.showMenu(sidebar: try #require(h.model.companyRows.first { $0.title == "Borealis" }))
        h.model.runMenu(try #require(h.model.menu?.rows.first { $0.title == h.model.text.hideCompany }?.id))
        #expect(!h.model.companyRows.contains { $0.title == "Borealis" })
    }

    @Test func aBriefIsAskedForOnceAndGoesStaleWithNewMail() throws {
        let h = try harness()
        h.model.go(to: .company("borealis.example"))
        #expect(!h.model.canBrief)
        h.model.setKey(true)
        for var account in h.model.accounts {
            account.ai = true
            try h.model.store.updateAccount(account)
        }
        h.model.reload()
        h.model.askBrief()
        h.model.askBrief()
        #expect(h.effects.filter { if case .brief = $0 { true } else { false } }.count == 1)
        h.model.briefed("borealis.example", "Stoi.")
        #expect(h.model.brief?.text == "Stoi.")
        try h.model.store.save("projekt", Message(id: "n", threadID: "n", date: h.now.addingTimeInterval(60), subject: "x", labelIDs: ["INBOX"],
            participants: [.from: [Address(email: "ewa@borealis.example")]], bodyText: "Nowe"))
        h.model.reload()
        #expect(h.model.brief == nil)
    }
}
