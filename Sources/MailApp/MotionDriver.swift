import AppKit
import MailUI
import QuartzCore

/// The engine of docs/motion.md. The model and the frames are final at once; what moves is an
/// offset that goes to nothing, or a copy drawn above the views. So input never waits.
@MainActor
enum MotionSettings {
    /// Set by the snapshot and benchmark runs, which must not catch a frame in between.
    static var instant = false

    /// Set by the smoke run: it is there to run the springs, whatever the runner is set to.
    static var full = false

    static var reduceMotion: Bool { !full && NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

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
    /// With `key` the next slide replaces this one, so the caller must carry the offset over.
    func motionSlide(from offset: CGVector, velocity: CGVector = .zero, curve: SpringCurve, key: String? = nil) {
        guard !MotionSettings.instant else { return }
        wantsLayer = true
        for (path, from, speed) in [("transform.translation.x", offset.dx, velocity.dx),
                                    ("transform.translation.y", offset.dy, velocity.dy)] where from != 0 {
            let animation = CASpringAnimation(keyPath: path)
            animation.mass = 1
            animation.stiffness = curve.stiffness
            animation.damping = curve.damping
            // Core Animation counts speed in whole distances per second, positive towards the end.
            animation.initialVelocity = -speed / from
            animation.fromValue = from
            animation.toValue = 0
            animation.isAdditive = true
            animation.duration = animation.settlingDuration
            layer?.add(animation, forKey: key.map { $0 + path })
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

    func motionStop(key: String) {
        for path in ["transform.translation.x", "transform.translation.y"] { layer?.removeAnimation(forKey: key + path) }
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

extension NSView {
    /// Scales and leans what the view holds. `lifted` 0 lies flat, 1 casts the full shadow.
    func motionPose(scale: CGFloat, tilt: CGFloat = 0, lifted: CGFloat = 0) {
        wantsLayer = true
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // On the children's transform: AppKit owns `transform` of a view's own layer.
        layer.sublayerTransform = CATransform3D.centred(scale: scale, angle: tilt, in: layer)
        CATransaction.commit()
        guard lifted > 0 || shadow != nil else { return }
        let cast = NSShadow()
        cast.shadowColor = NSColor.black.withAlphaComponent(0.25 * min(max(lifted, 0), 1))
        cast.shadowBlurRadius = 16
        cast.shadowOffset = NSSize(width: 0, height: -6)
        shadow = cast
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
            if let driver {
                driver.tick(link)
            } else {
                link.invalidate()
                SpringDriver.liveLinks -= 1
            }
        }
    }

    /// Links not yet invalidated, and frames stepped, over all drivers: read by the smoke run.
    private(set) static var liveLinks = 0
    private(set) static var ticks = 0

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
            SpringDriver.liveLinks += 1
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
        SpringDriver.ticks += 1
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
        guard runs.isEmpty, link != nil else { return }
        SpringDriver.liveLinks -= 1
        link?.invalidate()
        link = nil
    }
}

// MARK: Copies

/// A picture of a view, moved above the others: a row leaving, one being carried, a closed panel.
final class MotionGhost: NSView {
    /// How many were ever made, so the smoke run can tell that rows did leave as copies.
    private(set) static var made = 0

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// `card` is an opaque plate under the content, for content that paints no background.
    private init(content: NSView, size: NSSize, card: NSRect?, radius: CGFloat) {
        super.init(frame: NSRect(origin: .zero, size: size))
        MotionGhost.made += 1
        wantsLayer = true
        if let card {
            let plate = Canvas.drawing { _ in Draw.box(card, radius: radius, fill: Theme.page) }
            plate.frame = bounds
            addSubview(plate)
        }
        content.frame = bounds
        addSubview(content)
        setAccessibilityElement(false)
    }

    /// Draws `painter` afresh, for a row that may be gone from the table already.
    convenience init(size: NSSize, card: NSRect, radius: CGFloat = 14, painter: @escaping (NSRect) -> Void) {
        self.init(content: Canvas.drawing(painter), size: size, card: card, radius: radius)
    }

    /// A bitmap of `view` as it is now. Take it before the view is hidden or changed.
    convenience init?(of view: NSView) {
        let rect = view.bounds
        guard !rect.isEmpty, let bitmap = view.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        view.cacheDisplay(in: rect, to: bitmap)
        let image = NSImage(size: rect.size)
        image.addRepresentation(bitmap)
        let picture = NSImageView()
        picture.image = image
        picture.imageScaling = .scaleNone
        self.init(content: picture, size: rect.size, card: nil, radius: 0)
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// A copy that accepts no clicks and holds others, such as the clip for rows that leave.
final class MotionLayer: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

extension SpringDriver {
    /// Moves a copy away as it fades, then removes it. It must be in a flipped superview.
    /// `style` `.fade` only fades; `.instant` removes it at once.
    func leave(_ ghost: NSView, by offset: CGVector = .zero, scale: CGFloat = 1, style: Motion.Style) {
        let curve: SpringCurve, moves: Bool
        switch style {
        case .instant:
            ghost.removeFromSuperview()
            return
        case .fade(let duration): (curve, moves) = (SpringCurve(response: duration * 2), false)
        case .spring(let spring): (curve, moves) = (spring, true)
        }
        let origin = ghost.frame.origin, unit = SpringState.unit
        let states = [SpringState(curve, value: 0, target: moves ? offset.dx : 0),
                      SpringState(curve, value: 0, target: moves ? offset.dy : 0),
                      SpringState(curve, value: 1, target: 0, epsilon: unit),
                      SpringState(curve, value: 1, target: moves ? scale : 1, epsilon: unit)]
        start(states, apply: { [weak ghost] values in
            guard let ghost else { return }
            ghost.setFrameOrigin(NSPoint(x: origin.x + values[0], y: origin.y + values[1]))
            ghost.alphaValue = min(max(values[2], 0), 1)
            if values[3] != 1 { ghost.motionPose(scale: values[3]) }
        }, done: { [weak ghost] _ in ghost?.removeFromSuperview() })
    }
}
