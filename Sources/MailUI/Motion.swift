import Foundation

/// The rules of docs/motion.md as code. Views ask what a moment should do and only draw it.
public enum Motion {
    /// Rows and the gap they leave.
    public static let snappy = SpringCurve(response: 0.25)
    /// Large surfaces: drawer, composer.
    public static let panel = SpringCurve(response: 0.35)
    /// Something let go of with speed.
    public static let released = SpringCurve(response: 0.35, dampingRatio: 0.8)
    /// Picking up.
    public static let lift = SpringCurve(response: 0.2, dampingRatio: 0.8)

    public enum Moment: CaseIterable, Sendable {
        case rowLeave, listClose, rowReturn, lift, dropIn, springHome, drawer, overlay, composer, send, toast
    }

    /// What asked for the change.
    public enum Source: Sendable {
        case pointer, keyboard
        /// A key held down.
        case keyRepeat
    }

    public enum Style: Equatable, Sendable {
        case instant
        case fade(Double)
        case spring(SpringCurve)
    }

    public static func style(_ moment: Moment, source: Source, reduceMotion: Bool = false) -> Style {
        if source == .keyRepeat { return .instant }
        // The palette and the pickers are opened to be typed into.
        if moment == .overlay { return source == .keyboard || reduceMotion ? .instant : .fade(0.1) }
        if reduceMotion { return moment == .lift ? .instant : .fade(0.12) }
        if moment == .composer && source == .keyboard { return .fade(0.1) }
        switch moment {
        case .rowLeave, .listClose, .rowReturn, .toast: return .spring(snappy)
        case .drawer, .composer, .send: return .spring(panel)
        case .dropIn, .springHome: return .spring(released)
        case .lift: return .spring(lift)
        case .overlay: return .instant
        }
    }

    /// The lean of a carried row, in radians, from the speed it is carried at in points per second.
    public static func tilt(velocity: Double) -> Double {
        let limit = 0.07
        return min(max(velocity / 1500 * limit, -limit), limit)
    }
}

/// The speed of the pointer at the moment it is let go.
public struct VelocityTracker: Sendable {
    private var samples: [(time: Double, x: Double, y: Double)] = []
    private static let window = 0.1, pause = 0.06

    public init() {}

    public mutating func add(time: Double, x: Double, y: Double) {
        samples.append((time, x, y))
        samples.removeAll { time - $0.time > Self.window }
    }

    /// Points per second; zero when the pointer rested before the release.
    public func velocity(at time: Double) -> (x: Double, y: Double) {
        guard let first = samples.first, let last = samples.last, time - last.time <= Self.pause,
              last.time - first.time > 0.001 else { return (0, 0) }
        let span = last.time - first.time
        return ((last.x - first.x) / span, (last.y - first.y) / span)
    }
}
