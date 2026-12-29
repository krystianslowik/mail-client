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

    private func labelTarget(copy: Bool = false) throws -> (row: SidebarRow, key: ThreadKey) {
        let rows = model.sidebarSections.first { $0.kind == .label }?.rows ?? []
        for thread in model.threads where thread.labelIDs.contains("INBOX") {
            if let row = rows.first(where: { model.drop(on: $0, of: [thread.key], copy: copy) != nil }) {
                return (row, thread.key)
            }
        }
        throw CocoaError(.featureUnsupported)
    }

    @Test func droppingOnALabelFilesTheThreadAndUndoReturnsIt() throws {
        let (target, key) = try labelTarget()
        let drop = try #require(model.drop(on: target, of: [key]))
        #expect({ if case .label = drop { true } else { false } }())
        model.drop([key], on: drop)
        #expect(!model.threads.contains { $0.key == key })
        model.undo()
        let back = try #require(model.threads.first { $0.key == key })
        #expect(back.labelIDs.contains("INBOX"))
        // The label went back with it, so the same drop is offered again.
        #expect(model.drop(on: target, of: [key]) == drop)
    }

    @Test func droppingWithOptionOnlyAddsTheLabel() throws {
        let (target, key) = try labelTarget(copy: true)
        let drop = try #require(model.drop(on: target, of: [key], copy: true))
        model.drop([key], on: drop)
        #expect(model.threads.contains { $0.key == key })
        // Once it is there ⌥ offers nothing, but it can still be moved out of the inbox.
        #expect(model.drop(on: target, of: [key], copy: true) == nil)
        #expect(model.drop(on: target, of: [key]) != nil)
    }

    @Test func nothingIsCarriedFromADraftList() {
        model.go(to: .drafts)
        for thread in model.threads { #expect(model.carried(from: thread.key).isEmpty) }
    }
}
