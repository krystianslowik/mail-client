import AppKit
import MailCore
import MailUI

/// Drives the app with motion on, which snapshots and benchmarks switch off:
/// `mail-client --smoke`. Fast, repeated actions on made up mail; after each group, when all is
/// at rest, the rows must match the model, no copy may be left and no display link may run.
/// Exits non-zero on a failure, and never runs longer than its time limit.
@MainActor
enum Smoke {
    private struct Failure: Error, CustomStringConvertible {
        var description: String
    }

    private static let timeLimit = 120.0

    static func run() async throws {
        // Off the main thread, so that a hang there cannot stop it.
        DispatchQueue.global().asyncAfter(deadline: .now() + timeLimit) { @Sendable in
            FileHandle.standardError.write(Data("smoke FAIL: time limit\n".utf8))
            _exit(2)
        }
        MotionSettings.full = true
        let model = MailModel(store: try store())
        let controller = AppController(model: model, demo: true)
        controller.start()
        controller.window.setContentSize(NSSize(width: 1280, height: 800))
        controller.window.orderFrontRegardless()
        try await settle(controller, "open")

        // Without this the rest could pass with nothing having moved.
        let ghosts = MotionGhost.made, ticks = SpringDriver.ticks
        model.archive()
        guard MotionGhost.made > ghosts else { throw Failure(description: "smoke FAIL: no row left as a copy") }
        // Said apart from the rest: without frames nothing ever comes to rest.
        for _ in 0..<20 where SpringDriver.ticks == ticks { try await pause(100) }
        guard SpringDriver.ticks > ticks else {
            throw Failure(description: "smoke FAIL: the display link never ticked, is the window on a screen?")
        }
        try await settle(controller, "one archive")

        for step in 0..<15 {
            model.archive()
            try await pause(step % 3 == 0 ? 0 : 30)
        }
        try await settle(controller, "rapid archive")

        for step in 0..<10 {
            model.archive()
            try await pause(step % 2 == 0 ? 0 : 40)
            model.undo()
            try await pause(step % 3 == 0 ? 0 : 25)
        }
        try await settle(controller, "archive and undo")

        for step in 0..<8 {
            if step % 3 == 0 {
                model.toggleMark()
                model.move(1)
                model.toggleMark()
            }
            model.trash()
            try await pause(step % 2 == 0 ? 0 : 35)
        }
        model.undo()
        try await settle(controller, "trash")

        for offset in [400, 0, 1500, 200, 3000, -10] as [CGFloat] {
            model.archive()
            try await pause(20)
            scroll(controller, to: offset)
            try await pause(20)
            model.move(1)
        }
        try await settle(controller, "scroll while rows move")

        for step in 0..<10 {
            model.show(step % 2 == 0 ? .commands : .folders)
            try await pause(step % 3 * 30)
            model.closeOverlay()
            try await pause(step % 2 * 20)
        }
        try await settle(controller, "overlay")

        for step in 0..<8 {
            if step % 2 == 0 { model.compose() } else { model.reply() }
            try await pause(step % 3 * 40)
            model.closeComposer()
            try await pause(step % 2 * 20)
        }
        try await settle(controller, "composer")

        controller.window.setContentSize(NSSize(width: 760, height: 520))
        try await pause(100)
        for step in 0..<9 {
            model.toggleSidebar()
            try await pause(step % 3 * 40)
        }
        if model.drawerOpen { model.toggleSidebar() }
        try await settle(controller, "drawer")
        controller.window.setContentSize(NSSize(width: 1280, height: 800))
        try await settle(controller, "wide again")

        for step in 0..<3 {
            if step == 1 { model.show(.commands) }
            if step == 2 { model.compose() }
            model.archive()
            try await pause(step * 30)
            controller.window.close()
            try await pause(150)
            controller.showWindow()
            try await pause(50)
            model.archive()
            try await settle(controller, "close and reopen \(step + 1)")
        }
        print("smoke OK: \(MotionGhost.made) copies, \(SpringDriver.ticks) frames")
    }

    /// The demo mailbox with enough more in the inbox to archive and scroll through.
    private static func store() throws -> MailStore {
        let store = try DemoMail.store()
        let now = Date()
        for number in 0..<150 {
            try store.save("praca", Message(
                id: "smoke\(number)", threadID: "smoke\(number)",
                date: now.addingTimeInterval(Double(-1_000_000 - number * 60)), subject: "Temat \(number)",
                snippet: "Skrót \(number)", labelIDs: number % 4 == 0 ? ["INBOX", "UNREAD"] : ["INBOX"],
                participants: [.from: [Address(name: "Osoba \(number)", email: "o\(number)@example.com")]],
                bodyText: "Zdanie testowe bez znaczenia."))
        }
        return store
    }

    private static func pause(_ milliseconds: Int) async throws {
        if milliseconds > 0 { try await Task.sleep(for: .milliseconds(milliseconds)) }
    }

    private static func scroll(_ controller: AppController, to offset: CGFloat) {
        guard let scroll = controller.root.list.tableView.enclosingScrollView else { return }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: offset))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    /// Waits until nothing is wrong for half a second on end; some changes come late, as the
    /// mark of a read thread does.
    private static func settle(_ controller: AppController, _ phase: String) async throws {
        FileHandle.standardError.write(Data("smoke \(phase)\n".utf8))
        let deadline = ContinuousClock.now + .seconds(10)
        var clean = 0, found: [String] = []
        while clean < 5 {
            try await pause(100)
            controller.root.layoutSubtreeIfNeeded()
            controller.window.displayIfNeeded()
            found = problems(controller)
            clean = found.isEmpty ? clean + 1 : 0
            if ContinuousClock.now > deadline {
                throw Failure(description: "smoke FAIL after \(phase): " + found.prefix(8).joined(separator: "; "))
            }
        }
    }

    private static func problems(_ controller: AppController) -> [String] {
        let model = controller.model, root = controller.root
        var found = root.list.isHidden ? [] : root.list.settledProblems
        let ghosts = copies(in: root)
        if ghosts > 0 { found.append("\(ghosts) copies are left") }
        if SpringDriver.liveLinks != 0 { found.append("\(SpringDriver.liveLinks) display links are running") }
        if root.overlay.isHidden != (model.overlay == nil) { found.append("the overlay does not match the model") }
        if root.newMessage.superview?.isHidden != (model.composer?.inline != false) {
            found.append("the new message panel does not match the model")
        }
        return found
    }

    private static func copies(in view: NSView) -> Int {
        view.subviews.reduce(view is MotionGhost ? 1 : 0) { $0 + copies(in: $1) }
    }
}
