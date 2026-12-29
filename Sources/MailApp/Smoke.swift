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

        try await dragToFolders(controller)
        try await swipes(controller)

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

    private enum Release { case drop, cancel }

    /// Carries the first row. The events wait in the queue, where the drag's own loop takes them.
    private static func dragToFolders(_ controller: AppController) async throws {
        let model = controller.model, sidebar = controller.root.sidebar
        for (name, release) in [("trash", Release.drop), ("folder", .drop), ("nowhere", .drop), ("escape", .cancel)] {
            scroll(controller, to: -10)
            try await settle(controller, "before drag to \(name)")
            let (key, row) = try firstRow(controller)
            let start = row.convert(NSPoint(x: row.bounds.midX, y: row.bounds.midY), to: nil)
            let found = sidebar.dropPoints.first { entry in
                switch model.drop(on: entry.row, of: [key]) {
                case .trash?: name == "trash" || name == "escape"
                case .folder?: name == "folder"
                default: false
                }
            }
            // Over the list itself nothing takes it.
            guard let end = name == "nowhere" ? NSPoint(x: start.x, y: start.y - 120) : found?.point else {
                throw Failure(description: "smoke FAIL: no sidebar row in sight for a drag to \(name)")
            }
            let number = controller.window.windowNumber, now = ProcessInfo.processInfo.systemUptime
            func mouse(_ type: NSEvent.EventType) -> NSEvent? {
                NSEvent.mouseEvent(with: type, location: end, modifierFlags: [], timestamp: now, windowNumber: number,
                                   context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            }
            let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: now,
                                          windowNumber: number, context: nil, characters: "\u{1b}",
                                          charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)
            for event in [mouse(.leftMouseDragged), release == .cancel ? escape : nil, mouse(.leftMouseUp)] {
                if let event { NSApp.postEvent(event, atStart: false) }
            }
            let ghosts = MotionGhost.made, listed = model.threads.map(\.key)
            guard controller.root.list.onDrag(key, row, start), MotionGhost.made > ghosts else {
                throw Failure(description: "smoke FAIL: the row was not carried to \(name)")
            }
            let moved = name == "trash" || name == "folder"
            guard moved ? !model.threads.contains(where: { $0.key == key }) : model.threads.map(\.key) == listed else {
                throw Failure(description: "smoke FAIL: drag to \(name) \(moved ? "left the thread" : "changed the list")")
            }
            try await settle(controller, "drag to \(name)")
        }
    }

    /// Both edges offer an action; what it runs is then called for the actions that differ in kind.
    private static func swipes(_ controller: AppController) async throws {
        let model = controller.model, list = controller.root.list
        for action in [SwipeAction.archive, .trash, .toggleRead, .snooze] {
            scroll(controller, to: -10)
            try await settle(controller, "before swipe \(action)")
            let (key, _) = try firstRow(controller)
            let table: NSTableView = list.tableView
            guard let index = (0..<table.numberOfRows).first(where: {
                !list.tableView(table, rowActionsForRow: $0, edge: .leading).isEmpty
            }), !list.tableView(table, rowActionsForRow: index, edge: .trailing).isEmpty else {
                throw Failure(description: "smoke FAIL: a row offers no swipe")
            }
            let unread = model.threads.first { $0.key == key }?.unread
            list.swiped(key, action)
            let after = model.threads.first { $0.key == key }
            let done = switch action {
            case .toggleRead: after != nil && after?.unread != unread
            // Asks first: nothing has moved yet, and closing it leaves the thread.
            case .snooze: after != nil && model.overlay != nil
            default: after == nil
            }
            guard done else { throw Failure(description: "smoke FAIL: swipe \(action) did not do its work") }
            if action == .snooze { model.closeOverlay() }
            try await settle(controller, "swipe \(action)")
        }
    }

    /// The first thread of the list and the view that draws its row.
    private static func firstRow(_ controller: AppController) throws -> (ThreadKey, NSView) {
        let list = controller.root.list, table: NSTableView = list.tableView
        guard let key = controller.model.threads.first?.key, let frame = list.rowFrame(key),
              case let index = table.row(at: table.convert(NSPoint(x: frame.midX, y: frame.midY), from: list)),
              index >= 0, let view = table.view(atColumn: 0, row: index, makeIfNecessary: true) else {
            throw Failure(description: "smoke FAIL: the first thread is not on screen")
        }
        return (key, view)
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
