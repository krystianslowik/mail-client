import Foundation

/// A spring of mass 1, given by how fast it answers and how much it overshoots.
/// `dampingRatio` 1 is critical: it arrives without passing the target.
public struct SpringCurve: Equatable, Sendable {
    public var response: Double
    public var dampingRatio: Double

    public init(response: Double, dampingRatio: Double = 1) {
        self.response = max(response, 0.01)
        self.dampingRatio = min(max(dampingRatio, 0.05), 1)
    }

    public var frequency: Double { 2 * .pi / response }
    public var stiffness: Double { frequency * frequency }
    public var damping: Double { 2 * dampingRatio * frequency }
}

/// One moving number. Solved exactly, so the frame rate and a stall do not change the path.
/// A new `target` keeps the value and the velocity.
public struct SpringState: Equatable, Sendable {
    public var curve: SpringCurve
    public var value: Double
    public var velocity: Double
    public var target: Double
    /// How close is close enough, in the unit of the value: half a point, or 0.001 for a scale or an opacity.
    public var epsilon: Double

    public static let points = 0.5, unit = 0.001

    public init(_ curve: SpringCurve, value: Double, target: Double, velocity: Double = 0, epsilon: Double = points) {
        self.curve = curve
        self.value = value
        self.target = target
        self.velocity = velocity
        self.epsilon = epsilon
    }

    public var settled: Bool {
        abs(value - target) < epsilon && abs(velocity) < epsilon * curve.frequency
    }

    public mutating func step(_ dt: Double) {
        guard dt > 0 else { return }
        let w = curve.frequency, z = curve.dampingRatio
        let x = value - target, v = velocity
        if z > 0.9999 {
            let b = v + w * x, decay = exp(-w * dt)
            value = target + (x + b * dt) * decay
            velocity = (b - w * (x + b * dt)) * decay
        } else {
            let wd = w * (1 - z * z).squareRoot(), decay = exp(-z * w * dt)
            let b = (v + z * w * x) / wd
            let c = cos(wd * dt), s = sin(wd * dt)
            value = target + decay * (x * c + b * s)
            velocity = decay * ((b * wd - z * w * x) * c - (x * wd + z * w * b) * s)
        }
        if settled {
            value = target
            velocity = 0
        }
    }
}
