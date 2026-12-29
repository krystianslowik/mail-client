import Foundation
import MailCore
import Testing
@testable import MailUI

@MainActor
struct DraggingTests {
    private let model: MailModel

    init() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        model = MailModel(store: try DemoMail.store(now: now), now: { now })
        model.reload()
    }

    private func row(_ target: Mailbox) -> SidebarRow? {
        (model.mailboxRows + model.sidebarSections.flatMap(\.rows)).first { $0.target == target }
    }

    @Test func actionsSayWhichWayTheRowWentAndUndoBringsItBack() {
        let before = model.lastMove.serial
        model.archive()
        #expect(model.lastMove.serial == before + 1 && model.lastMove.way == .right && !model.lastMove.returning)
        model.undo()
        #expect(model.lastMove.serial == before + 2 && model.lastMove.way == .right && model.lastMove.returning)
        model.trash()
        #expect(model.lastMove.way == .left && !model.lastMove.returning)
    }

    @Test func movingTheCursorAndReloadingAreNotMoves() {
        let before = model.lastMove
        model.move(1)
        model.reload()
        model.go(to: .sent)
        #expect(model.lastMove == before)
    }

    @Test func draggingAMarkedRowCarriesAllMarked() {
        let first = model.threads[0].key, second = model.threads[1].key, third = model.threads[2].key
        model.toggleMark(first)
        model.toggleMark(second)
        #expect(model.carried(from: second) == [first, second])
        #expect(model.carried(from: third) == [third])
    }

    @Test func droppingOnTrashLeavesTheReadingPlaceAndTheMarks() throws {
        let first = model.threads[0].key, second = model.threads[1].key, third = model.threads[2].key
        model.open(first)
        model.toggleMark(third)
        let trash = try #require(row(.trash))
        #expect(model.drop(on: trash, of: [second]) == .trash)
        model.drop([second], on: .trash)
        #expect(!model.threads.contains { $0.key == second })
        #expect(model.cursor == first && model.marked == [third])
        model.undo()
        #expect(model.threads.contains { $0.key == second })
    }

    @Test func aRowThatWouldChangeNothingTakesNoDrop() throws {
        let key = model.threads[0].key
        let inbox = try #require(model.mailboxRows.first { $0.target == .inbox })
        let sent = try #require(row(.sent))
        #expect(model.drop(on: inbox, of: [key]) == nil)
        #expect(model.drop(on: sent, of: [key]) == nil)
    }

    @Test func aLabelIsOnlyAdded() throws {
        let rows = model.sidebarSections.first { $0.kind == .label }?.rows ?? []
        let key = try #require(model.threads.first { thread in
            rows.contains { if case .label? = model.drop(on: $0, of: [thread.key]) { true } else { false } }
        }).key
        let target = try #require(rows.first { if case .label? = model.drop(on: $0, of: [key]) { true } else { false } })
        let drop = try #require(model.drop(on: target, of: [key]))
        model.drop([key], on: drop)
        // Once it is there the row no longer offers it, so a second drop cannot take it off.
        #expect(model.drop(on: target, of: [key]) == nil)
    }

    @Test func nothingIsCarriedFromADraftList() {
        model.go(to: .drafts)
        for thread in model.threads { #expect(model.carried(from: thread.key).isEmpty) }
    }
}
