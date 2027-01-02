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
        #expect(h.rows.first == "le-client" && Set(h.rows) == ["le-client", "le-asked", "le-old0", "le-old1"])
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
        #expect(h.rows.count == 4)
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
}
