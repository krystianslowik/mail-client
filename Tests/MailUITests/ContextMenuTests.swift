import Testing
import MailCore
@testable import MailUI

@MainActor
struct ContextMenuTests {
    private func titles(_ h: Harness) -> [String] { h.model.menu?.rows.map(\.title) ?? [] }

    @Test func aRightClickOnAnUnmarkedRowIsForThatRowAlone() throws {
        let h = try Harness()
        let first = h.model.threads[0].key, second = h.model.threads[1].key
        h.model.toggleMark(first)
        h.model.showMenu(row: second)
        #expect(h.model.marked.isEmpty && h.model.cursor == second && h.model.menu?.heading == nil)
        #expect(titles(h).contains(h.model.text.archive))
    }

    @Test func onAMarkedRowItIsForAllMarkedAndItsKeyRunsIt() throws {
        let h = try Harness()
        let first = h.model.threads[0].key, second = h.model.threads[1].key
        h.model.toggleMark(first)
        h.model.toggleMark(second)
        h.model.showMenu(row: first)
        #expect(h.model.menu?.heading == h.model.text.selectedCount(2))
        h.press("e")
        #expect(h.model.menu == nil)
        #expect(!h.model.threads.contains { $0.key == first || $0.key == second })
    }

    @Test func theMenuKeepsTheKeyboardUntilItIsClosed() throws {
        let h = try Harness()
        let key = h.model.threads[0].key, count = h.model.threads.count
        h.model.showMenu(row: key)
        h.press("j")
        #expect(h.model.cursor == key && h.model.menu != nil)
        h.model.handle(.down)
        #expect(h.model.menu?.selected == h.model.menu?.rows.first?.id)
        h.model.handle(.escape)
        #expect(h.model.menu == nil && h.model.threads.count == count)
    }

    @Test func aThreadThatMovedAwayIsNotReplacedByItsNeighbour() throws {
        let h = try Harness()
        h.model.showMenu(row: h.model.threads[0].key)
        let id = try #require(h.model.menu?.rows.first { $0.key == "E" }?.id)
        h.model.open(h.model.threads[1].key, byUser: false)
        let count = h.model.threads.count
        h.model.runMenu(id)
        #expect(h.model.threads.count == count && h.model.menu == nil)
    }

    @Test func aLabelsMenuMarksAllUnderItRead() throws {
        let h = try Harness()
        let row = try #require(h.model.sidebarSections.flatMap(\.rows).first { row in
            guard case .named(let name)? = row.target else { return false }
            return ((try? h.model.store.unread(named: name))?.isEmpty == false)
        })
        h.model.showMenu(sidebar: row)
        let id = try #require(h.model.menu?.rows.first { $0.title == h.model.text.markAllRead }?.id)
        h.model.runMenu(id)
        guard case .named(let name)? = row.target else { return }
        #expect(try h.model.store.unread(named: name).isEmpty)
    }
}
