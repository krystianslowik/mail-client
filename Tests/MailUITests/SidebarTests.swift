import Foundation
import Testing
import MailCore
@testable import MailUI

@MainActor
struct SidebarTests {
    private func section(_ h: Harness, _ title: String) -> SidebarSection? {
        h.model.sidebarSections.first { $0.title == title }
    }

    @Test func designWidthsFollowTheGoldenRatio() {
        let layout = WindowLayout(width: 1280, sidebarVisible: true)
        #expect(WindowLayout.sidebar == 289)
        #expect(layout.cardX == 299)
        #expect(layout.listWidth == 371)
        let thread = layout.cardWidth - layout.listWidth
        #expect(abs(layout.listWidth / WindowLayout.panel - 1.618) < 0.01)
        #expect(abs(thread / layout.listWidth - 1.618) < 0.01)
    }

    @Test func draggedWidthsStayWithinBoundsAndGiveWayToASmallWindow() {
        let wide = WindowLayout(width: 1600, sidebarVisible: true, panes: PaneWidths(panel: 900, list: 900))
        #expect(wide.panelWidth == 340 && wide.listWidth == 560)
        let thin = WindowLayout(width: 1600, sidebarVisible: true, panes: PaneWidths(panel: 10, list: 10))
        #expect(thin.panelWidth == 200 && thin.listWidth == 320)
        // Just wide enough for the column: the panel cannot push the card under its minimum.
        let tight = WindowLayout(width: 1029, sidebarVisible: true, panes: PaneWidths(panel: 340, list: 560))
        #expect(!tight.narrow && !tight.compact && tight.panelWidth == 229)
        #expect(tight.cardWidth - tight.listWidth >= 400)
        // A drawer keeps the design's width, and a dragged panel does not make the window narrow.
        #expect(WindowLayout(width: 900, sidebarVisible: true, panes: PaneWidths(panel: 340)).panelWidth == 229)
    }

    @Test func draggedWidthsAreKeptOverARestart() throws {
        let h = try Harness()
        h.model.resize(PaneWidths(panel: 260, list: 420))
        h.model.keepPanes()
        #expect(MailModel(store: h.model.store).panes == PaneWidths(panel: 260, list: 420))
    }

    @Test func sidebarBecomesADrawerWhenTheCardWouldBeUnder720() {
        #expect(!WindowLayout(width: 1029, sidebarVisible: true).narrow)
        let small = WindowLayout(width: 1028, sidebarVisible: true)
        #expect(small.narrow && !small.column && !small.compact)
        #expect(small.listWidth == 371)
        #expect(WindowLayout(width: 1600, sidebarVisible: true).listWidth == 371)
        #expect(!WindowLayout(width: 1600, sidebarVisible: false).column)
    }

    @Test func drawerOpensWithBracketAndClosesOnEscapeAndOnChoice() throws {
        let h = try Harness()
        h.model.setNarrow(true)
        #expect(!h.model.sidebarShown)
        h.press("[")
        #expect(h.model.sidebarShown)
        h.model.handle(.escape)
        #expect(!h.model.sidebarShown)
        h.press("[")
        h.model.select(account: "projekt")
        #expect(!h.model.sidebarShown)
        h.model.setNarrow(false)
        #expect(h.model.sidebarShown) // the column setting is its own
    }

    @Test func railAndTitleFollowTheAccount() throws {
        let h = try Harness()
        #expect(h.model.rail.map(\.slot) == [nil, 0, 1, 2])
        #expect(h.model.sidebarTitle == "Wszystkie")
        #expect(h.model.sidebarSubtitle == "3 konta razem")
        h.model.select(account: "prywatne")
        #expect(h.model.sidebarTitle == "Prywatne")
        #expect(h.model.sidebarSubtitle == "prywatne@example.com")
        #expect(h.model.rail.filter(\.selected).map(\.id) == ["prywatne"])
    }

    @Test func colourStaysWithTheAccountNotWithItsPlaceInTheAlphabet() throws {
        let h = try Harness()
        try h.model.store.addAccount(id: "aaa", email: "aaa@example.com")
        h.model.reload()
        #expect(h.model.tint("praca") == 0)
        #expect(h.model.tint("aaa") == 3)
        try h.model.store.removeAccount("prywatne")
        try h.model.store.addAccount(id: "bbb", email: "bbb@example.com")
        h.model.reload()
        #expect(h.model.tint("bbb") == 1)
        #expect(h.model.tint("projekt") == 2)
    }

    @Test func foldersOfAllAccountsMergeByNameAndAddUp() throws {
        let h = try Harness()
        try h.model.store.saveLabels("projekt", [MailLabel(id: "X", name: "faktury", isSystem: false, kind: .label)])
        h.model.reload()
        let folders = try #require(section(h, "Foldery")).rows
        #expect(folders.map { $0.title.lowercased() } == ["faktury", "umowy"])
        // The differently spelled copy counts as the same folder and is not repeated as a label.
        #expect(section(h, "Etykiety")?.rows.contains { $0.title.lowercased() == "faktury" } == false)
        h.model.go(to: .named("Faktury"))
        #expect(h.model.sidebarSections.last?.rows.first?.selected == true)
    }

    @Test func nestedLabelsGroupUnderTheirParentAndCollapse() throws {
        let h = try Harness()
        let rows = try #require(section(h, "Etykiety")).rows
        let group = try #require(rows.first { $0.kind == .group })
        #expect(group.title == "engagements-fde")
        #expect(rows.filter(\.nested).map(\.title) == ["Borealis", "Norwid"])
        h.model.activate(group)
        #expect(section(h, "Etykiety")?.rows.contains(where: \.nested) == false)
        h.model.toggleSection(.label)
        #expect(section(h, "Etykiety")?.rows.isEmpty == true)
    }

    @Test func longListsFoldButKeepTheSelectedLabel() throws {
        let h = try Harness()
        let many = (1...9).map { MailLabel(id: "T\($0)", name: "temat-\($0)", isSystem: false, kind: .label) }
        try h.model.store.saveLabels("praca", many)
        h.model.select(account: "praca")
        var rows = try #require(section(h, "Etykiety")).rows
        #expect(rows.map(\.title) == ["temat-1", "temat-2", "temat-3", "Jeszcze 6"])
        h.model.go(to: .named("temat-8"))
        rows = try #require(section(h, "Etykiety")).rows
        #expect(rows.map(\.title) == ["temat-1", "temat-2", "temat-3", "temat-8", "Jeszcze 5"])
        h.model.activate(rows.last!)
        #expect(section(h, "Etykiety")?.rows.count == 10)
        #expect(section(h, "Etykiety")?.rows.last?.title == "Pokaż mniej")
    }

    @Test func signedOutAccountAsksToSignIn() throws {
        let h = try Harness()
        try h.model.store.setNeedsLogin("praca", true)
        h.model.reload()
        #expect(h.model.loginNotice?.accountID == "praca")
        h.model.select(account: "praca")
        #expect(!h.effects.contains(.addAccount)) // reading the account is not signing in
        h.model.signIn()
        #expect(h.effects.contains(.addAccount))
    }
}

extension SidebarTests {
    @Test func movingKeepsOneFolderWhenAccountsDisagreeOnTheKind() throws {
        let h = try Harness()
        // projekt has the name "faktury" only as a plain label.
        try h.model.store.saveLabels("projekt", [
            MailLabel(id: "X", name: "faktury", isSystem: false, kind: .label),
            MailLabel(id: "Y", name: "Umowy", isSystem: false, kind: .label),
        ])
        let key = ThreadKey("projekt", "t10")
        let actions = MailActions(store: h.model.store)
        _ = try actions.move([key], toFolder: "Faktury")
        _ = try actions.move([key], toFolder: "Umowy")
        let thread = try #require(try h.model.store.threads(.named("Umowy"), accountID: "projekt").first)
        #expect(try actions.folders(of: thread) == ["Umowy"])
        h.model.reload()
        #expect(h.model.folders(of: thread) == ["Umowy"])
    }
}
