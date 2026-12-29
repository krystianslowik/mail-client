import AppKit
import MailCore
import MailUI

/// Carrying a row, or all the marked ones, onto a row of the sidebar. A copy inside the window,
/// not a system drag: that one draws its own picture and its own way back.
@MainActor
final class ThreadDrag {
    private let model: MailModel
    private unowned let root: RootView
    private lazy var driver = SpringDriver(view: root)
    /// A copy still on its way home or to its folder.
    private var flight: SpringDriver.Run?

    private struct Pose {
        var scale: CGFloat = 1
        var lifted: CGFloat = 0
        var tilt: CGFloat = 0
    }

    @MainActor
    private final class Carried {
        let stack = MotionLayer()
        let ghost: MotionGhost
        var pose = Pose()
        var run: SpringDriver.Run?

        init(ghost: MotionGhost) { self.ghost = ghost }

        func show() { stack.motionPose(scale: pose.scale, tilt: pose.tilt, lifted: pose.lifted) }
    }

    init(model: MailModel, root: RootView) {
        self.model = model
        self.root = root
    }

    /// Follows the mouse until the button is let go. False, at once, when the row cannot be carried.
    func run(_ key: ThreadKey, row: NSView, from start: NSPoint) -> Bool {
        let keys = model.carried(from: key)
        // Only with the sidebar beside the list: there must be somewhere to let go.
        guard !keys.isEmpty, let window = root.window, !root.sidebar.isHidden, !model.drawerOpen,
              model.settings == nil, model.editor == nil,
              let ghost = root.list.picture(of: key, size: row.bounds.size) else { return false }
        if let flight { driver.cancel(flight) }
        flight = nil
        let grab = row.convert(start, from: nil)
        let carried = assemble(ghost, count: keys.count, size: row.bounds.size)
        var tracker = VelocityTracker()
        var target: Drop?
        var targetView: NSView?
        var cancelled = false

        func move(to event: NSEvent) {
            let point = root.convert(event.locationInWindow, from: nil)
            carried.stack.setFrameOrigin(NSPoint(x: point.x - grab.x, y: point.y - grab.y))
            tracker.add(time: event.timestamp, x: point.x, y: point.y)
            let found = root.sidebar.dropRow(at: event.locationInWindow)
            // Read here: the event itself cannot go into the closure.
            let copy = event.modifierFlags.contains(.option)
            target = found.flatMap { model.drop(on: $0.row, of: keys, copy: copy) }
            targetView = target == nil ? nil : found?.view
            root.sidebar.dropTarget = target == nil ? nil : found?.row.target
            lean(carried, towards: tracker.velocity(at: event.timestamp).x)
        }

        root.addSubview(carried.stack, positioned: .above, relativeTo: root.sidebar)
        carried.stack.setFrameOrigin(root.convert(NSPoint.zero, from: row))
        root.list.setCarried(Set(keys))
        lift(carried)

        while true {
            guard let event = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .keyDown],
                                               until: Date(timeIntervalSinceNow: 0.2), inMode: .eventTracking,
                                               dequeue: true) else {
                // The release can get lost when another app takes over.
                if NSEvent.pressedMouseButtons & 1 != 0 { continue }
                if !cancelled { goHome(carried, key: key, velocity: (0, 0)) }
                break
            }
            // After Esc the button is still down; its release must not count as a click.
            if cancelled {
                if event.type == .leftMouseUp { break }
                continue
            }
            switch event.type {
            case .leftMouseDragged:
                move(to: event)
            case .leftMouseUp:
                move(to: event)
                let velocity = tracker.velocity(at: event.timestamp)
                if let target, let targetView {
                    let end = root.convert(NSPoint(x: targetView.bounds.midX, y: targetView.bounds.midY), from: targetView)
                    root.sidebar.dropTarget = nil
                    root.list.setCarried([])
                    root.list.quietly { model.drop(keys, on: target) }
                    goInto(carried, at: end, velocity: velocity)
                } else {
                    goHome(carried, key: key, velocity: velocity)
                }
                return true
            case .keyDown:
                // Other keys are swallowed: they would act under the carried row.
                if event.keyCode == 53 {
                    cancelled = true
                    goHome(carried, key: key, velocity: (0, 0))
                }
            default:
                break
            }
        }
        return true
    }

    private func assemble(_ ghost: MotionGhost, count: Int, size: NSSize) -> Carried {
        let carried = Carried(ghost: ghost)
        carried.stack.frame.size = size
        let card = NSRect(x: 10, y: 0, width: size.width - 20, height: 80)
        // Up to two more edges under the top card say that it is a pile.
        for depth in stride(from: min(count, 3) - 1, to: 0, by: -1) {
            let plate = Canvas.drawing { _ in
                let rect = card.offsetBy(dx: CGFloat(depth) * 5, dy: CGFloat(depth) * 5)
                Draw.box(rect, radius: 14, fill: Theme.line)
                Draw.box(rect.insetBy(dx: 1, dy: 1), radius: 13, fill: Theme.page)
            }
            plate.frame = NSRect(x: 0, y: 0, width: size.width + 10, height: size.height + 10)
            carried.stack.addSubview(plate)
        }
        carried.stack.addSubview(ghost)
        if count > 1 {
            let text = String(count)
            let badge = Canvas.drawing { bounds in
                Draw.box(bounds, radius: 11, fill: Theme.main)
                Draw.text(text, in: bounds, font: Theme.font(12, .semibold), color: Theme.onMain, align: .center)
            }
            let width = max(22, Draw.width(text, Theme.font(12, .semibold)) + 12)
            badge.frame = NSRect(x: size.width - 10 - width + 6, y: -8, width: width, height: 22)
            carried.stack.addSubview(badge)
        }
        return carried
    }

    private func lift(_ carried: Carried) {
        guard case .spring(let curve) = MotionSettings.style(.lift) else { return }
        settle(carried, curve: curve)
    }

    /// Springs the copy towards its lifted pose, upright.
    private func settle(_ carried: Carried, curve: SpringCurve) {
        let pose = carried.pose, unit = SpringState.unit
        carried.run = driver.start([SpringState(curve, value: pose.scale, target: 1.03, epsilon: unit),
                                    SpringState(curve, value: pose.lifted, target: 1, epsilon: unit),
                                    SpringState(curve, value: pose.tilt, target: 0, epsilon: unit)],
                                   apply: { [weak carried] values in
            guard let carried else { return }
            carried.pose = Pose(scale: values[0], lifted: values[1], tilt: min(max(values[2], -0.07), 0.07))
            carried.show()
        })
    }

    /// The copy trails a little behind the way it is carried and swings back.
    private func lean(_ carried: Carried, towards velocity: Double) {
        guard case .spring(let curve) = MotionSettings.style(.lift) else { return }
        if carried.run?.active != true { settle(carried, curve: curve) }
        carried.run?.push(2, velocity: (Motion.tilt(velocity: velocity) - Double(carried.pose.tilt)) * 12)
    }

    private func goInto(_ carried: Carried, at point: NSPoint, velocity: (x: Double, y: Double)) {
        let size = carried.stack.frame.size
        fly(carried, to: NSPoint(x: point.x - size.width / 2, y: point.y - size.height / 2),
            velocity: velocity, scale: 0.15, alpha: 0, style: MotionSettings.style(.dropIn))
    }

    private func goHome(_ carried: Carried, key: ThreadKey, velocity: (x: Double, y: Double)) {
        root.sidebar.dropTarget = nil
        let home = root.list.rowFrame(key).map { root.convert($0, from: root.list).origin }
        fly(carried, to: home ?? carried.stack.frame.origin, velocity: velocity, scale: 1,
            alpha: home == nil ? 0 : 1, style: MotionSettings.style(.springHome)) { [weak root] in
            root?.list.setCarried([])
        }
    }

    private func fly(_ carried: Carried, to end: NSPoint, velocity: (x: Double, y: Double), scale: Double, alpha: Double,
                     style: Motion.Style, done: @escaping () -> Void = {}) {
        if let run = carried.run { driver.cancel(run) }
        guard case .spring(let curve) = style else {
            done()
            driver.leave(carried.stack, style: style)
            return
        }
        let stack = carried.stack, pose = carried.pose, unit = SpringState.unit
        func limited(_ speed: Double) -> Double { min(max(speed, -3000), 3000) }
        flight = driver.start([SpringState(curve, value: stack.frame.minX, target: end.x, velocity: limited(velocity.x)),
                               SpringState(curve, value: stack.frame.minY, target: end.y, velocity: limited(velocity.y)),
                               SpringState(curve, value: pose.scale, target: scale, epsilon: unit),
                               SpringState(curve, value: pose.lifted, target: 0, epsilon: unit),
                               SpringState(curve, value: pose.tilt, target: 0, epsilon: unit),
                               SpringState(curve, value: 1, target: alpha, epsilon: unit)],
                              apply: { values in
            stack.setFrameOrigin(NSPoint(x: values[0], y: values[1]))
            carried.pose = Pose(scale: values[2], lifted: values[3], tilt: values[4])
            carried.show()
            stack.alphaValue = min(max(values[5], 0), 1)
        }, done: { _ in
            stack.removeFromSuperview()
            done()
        })
    }
}
