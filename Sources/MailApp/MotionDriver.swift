import AppKit
import MailUI
import QuartzCore

/// The engine of docs/motion.md. The model and the frames are final at once; what moves is an
/// offset that goes to nothing, or a copy drawn above the views. So input never waits.
@MainActor
enum MotionSettings {
    /// Set by the snapshot and benchmark runs, which must not catch a frame in between.
    static var instant = false

    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Read while the event that asks for the change is being handled, not after an await.
    static var source: Motion.Source {
        guard let event = NSApp.currentEvent, event.type == .keyDown else { return .pointer }
        return event.isARepeat ? .keyRepeat : .keyboard
    }

    static func style(_ moment: Motion.Moment) -> Motion.Style {
        instant ? .instant : Motion.style(moment, source: source, reduceMotion: reduceMotion)
    }
}

// MARK: Core Animation, for motion that starts and is then left alone

extension NSView {
    /// The view is already in place; it is shown coming from `offset`, in the superview's
    /// coordinates. Additive, so a second call during the first does not jump.
    func motionSlide(from offset: CGVector, velocity: CGVector = .zero, curve: SpringCurve) {
        guard !MotionSettings.instant else { return }
        wantsLayer = true
        for (key, from, speed) in [("transform.translation.x", offset.dx, velocity.dx),
                                   ("transform.translation.y", offset.dy, velocity.dy)] where from != 0 {
            let animation = CASpringAnimation(keyPath: key)
            animation.mass = 1
            animation.stiffness = curve.stiffness
            animation.damping = curve.damping
            // Core Animation counts speed in whole distances per second, positive towards the end.
            animation.initialVelocity = -speed / from
            animation.fromValue = from
            animation.toValue = 0
            animation.isAdditive = true
            animation.duration = animation.settlingDuration
            layer?.add(animation, forKey: nil)
        }
    }

    /// Grows from `scale` to full size about the middle.
    func motionGrow(from scale: CGFloat, curve: SpringCurve) {
        guard !MotionSettings.instant else { return }
        wantsLayer = true
        guard let layer else { return }
        let animation = CASpringAnimation(keyPath: "transform")
        animation.mass = 1
        animation.stiffness = curve.stiffness
        animation.damping = curve.damping
        animation.fromValue = NSValue(caTransform3D: CATransform3D.centred(scale: scale, angle: 0, in: layer))
        animation.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        animation.duration = animation.settlingDuration
        layer.add(animation, forKey: "grow")
    }

    /// Fades in. A view that fades out is a `MotionGhost`, which takes no clicks.
    func motionFadeIn(_ duration: Double) {
        guard !MotionSettings.instant else { return }
        wantsLayer = true
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 0
        animation.toValue = 1
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer?.add(animation, forKey: "fadeIn")
    }
}

private extension CATransform3D {
    static func centred(scale: CGFloat, angle: CGFloat, in layer: CALayer) -> CATransform3D {
        let x = (0.5 - layer.anchorPoint.x) * layer.bounds.width
        let y = (0.5 - layer.anchorPoint.y) * layer.bounds.height
        var t = CATransform3DMakeTranslation(x, y, 0)
        t = CATransform3DRotate(t, angle, 0, 0, 1)
        t = CATransform3DScale(t, scale, scale, 1)
        return CATransform3DTranslate(t, -x, -y, 0)
    }
}

// MARK: Display link, for what follows the pointer or must report its end

/// Steps springs on the display of `view`. The link exists only while something moves.
@MainActor
final class SpringDriver {
    @MainActor
    final class Run {
        fileprivate(set) var states: [SpringState]
        fileprivate(set) var active = true
        private let apply: ([Double]) -> Void
        private var done: ((Bool) -> Void)?

        fileprivate init(_ states: [SpringState], apply: @escaping ([Double]) -> Void, done: @escaping (Bool) -> Void) {
            self.states = states
            self.apply = apply
            self.done = done
        }

        /// New ends, same position and speed. Nothing happens once `active` is false.
        func retarget(_ targets: [Double]) {
            for (index, target) in zip(states.indices, targets) { states[index].target = target }
        }

        /// A push, as on a pendulum.
        func push(_ index: Int, velocity: Double) { states[index].velocity += velocity }

        fileprivate func step(_ dt: Double) {
            for index in states.indices { states[index].step(dt) }
            apply(states.map(\.value))
        }

        fileprivate func finish(_ completed: Bool) {
            active = false
            if completed { apply(states.map(\.target)) }
            let done = done
            self.done = nil
            done?(completed)
        }
    }

    /// The link keeps its target alive, so it gets this and not the driver.
    private final class Proxy: NSObject {
        weak var driver: SpringDriver?

        @MainActor @objc func tick(_ link: CADisplayLink) {
            if let driver { driver.tick(link) } else { link.invalidate() }
        }
    }

    private weak var view: NSView?
    private var runs: [Run] = []
    private var link: CADisplayLink?
    private var last: CFTimeInterval?

    init(view: NSView) { self.view = view }

    /// `apply` gets the values every frame, `done` once: true on arrival, false when cancelled.
    /// A run that pointer events push stays until it settles; start a new one after that.
    @discardableResult
    func start(_ states: [SpringState], apply: @escaping ([Double]) -> Void,
               done: @escaping (Bool) -> Void = { _ in }) -> Run {
        let run = Run(states, apply: apply, done: done)
        // Without a window there are no frames, and `done` would never come.
        guard !MotionSettings.instant, let view, view.window != nil else {
            run.finish(true)
            return run
        }
        apply(states.map(\.value))
        runs.append(run)
        if link == nil {
            let proxy = Proxy()
            proxy.driver = self
            let link = view.displayLink(target: proxy, selector: #selector(Proxy.tick(_:)))
            // Frames go on while the mouse is held.
            link.add(to: .main, forMode: .common)
            self.link = link
            last = nil
        }
        return run
    }

    func cancel(_ run: Run) {
        guard run.active else { return }
        runs.removeAll { $0 === run }
        run.finish(false)
        stopIfIdle()
    }

    private func tick(_ link: CADisplayLink) {
        let dt = link.targetTimestamp - (last ?? link.timestamp)
        last = link.targetTimestamp
        // A copy: a callback may start or cancel a run.
        for run in runs where run.active {
            run.step(dt)
            if run.active && run.states.allSatisfy(\.settled) {
                runs.removeAll { $0 === run }
                run.finish(true)
            }
        }
        stopIfIdle()
    }

    private func stopIfIdle() {
        guard runs.isEmpty else { return }
        link?.invalidate()
        link = nil
    }
}

// MARK: Copies

/// A picture of a view, moved above the others: a row leaving, or one being carried.
final class MotionGhost: NSView {
    /// Rows paint no background of their own; without one the list would show through the copy.
    private let plate = Canvas()
    private let picture = NSImageView()

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// `rect` is the part of `view` to copy, `card` the opaque plate inside the copy. Call it before
    /// the model changes: the copy is drawn now, and rows read the cursor and marks as they draw.
    init?(of view: NSView, rect: NSRect, card: NSRect, radius: CGFloat = 14) {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        view.cacheDisplay(in: rect, to: bitmap)
        let image = NSImage(size: rect.size)
        image.addRepresentation(bitmap)
        super.init(frame: NSRect(origin: .zero, size: rect.size))
        wantsLayer = true
        picture.image = image
        picture.imageScaling = .scaleNone
        picture.frame = bounds
        plate.frame = bounds
        plate.painter = { _ in Draw.box(card, radius: radius, fill: Theme.page) }
        addSubview(plate)
        addSubview(picture)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// `lifted` 0 lies flat, 1 casts the full shadow.
    func pose(scale: CGFloat, tilt: CGFloat, lifted: CGFloat) {
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // On the children's transform: AppKit owns `transform` of a view's own layer.
        layer.sublayerTransform = CATransform3D.centred(scale: scale, angle: tilt, in: layer)
        CATransaction.commit()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.25 * min(max(lifted, 0), 1))
        shadow.shadowBlurRadius = 16
        shadow.shadowOffset = NSSize(width: 0, height: -6)
        self.shadow = shadow
    }
}
