import Testing
@testable import MailUI

struct MotionTests {
    private func run(_ state: inout SpringState, frames: Int, dt: Double = 1.0 / 120) {
        for _ in 0..<frames { state.step(dt) }
    }

    @Test(arguments: [1.0, 0.8])
    func frameRateDoesNotChangeThePath(ratio: Double) {
        let curve = SpringCurve(response: 0.3, dampingRatio: ratio)
        var slow = SpringState(curve, value: 0, target: 300)
        var fast = slow
        run(&slow, frames: 6, dt: 1.0 / 60)
        run(&fast, frames: 12)
        #expect(abs(slow.value - fast.value) < 1e-9 && abs(slow.velocity - fast.velocity) < 1e-6)
    }

    @Test func retargetingKeepsPositionAndVelocity() {
        var state = SpringState(Motion.snappy, value: 0, target: 100)
        run(&state, frames: 10)
        let value = state.value, velocity = state.velocity
        #expect(velocity > 0)
        state.target = 0
        #expect(state.value == value && state.velocity == velocity)
        state.step(1.0 / 1000)
        #expect(state.value > value)
    }

    @Test func criticalSpringDoesNotOvershootAndReleasedOneOnlyALittle() {
        for (curve, limit) in [(Motion.snappy, 100.0), (Motion.released, 103.0)] {
            var state = SpringState(curve, value: 0, target: 100)
            var highest = 0.0
            for _ in 0..<240 {
                state.step(1.0 / 120)
                highest = max(highest, state.value)
            }
            #expect(highest <= limit)
        }
    }

    @Test(arguments: [(300.0, SpringState.points), (1.0, SpringState.unit)])
    func settlesExactlyOnTheTarget(distance: Double, epsilon: Double) {
        var state = SpringState(Motion.released, value: 0, target: distance, epsilon: epsilon)
        var frames = 0
        while !state.settled && frames < 240 {
            state.step(1.0 / 120)
            frames += 1
        }
        #expect(state.value == distance && state.velocity == 0)
        // Under a second, and not at once.
        #expect(frames > 10 && frames < 120)
    }

    @Test func noTimeAndALongStallAreBothSafe() {
        var state = SpringState(Motion.panel, value: 10, target: 50, velocity: 4000)
        let before = state
        state.step(0)
        state.step(-1)
        #expect(state == before)
        state.step(60)
        #expect(state.value == 50 && state.velocity == 0)
    }

    @Test func aHeldKeyNeverAnimates() {
        for moment in Motion.Moment.allCases {
            #expect(Motion.style(moment, source: .keyRepeat) == .instant)
        }
    }

    @Test func reduceMotionNeverMovesAnything() {
        for moment in Motion.Moment.allCases {
            for source in [Motion.Source.pointer, .keyboard] {
                if case .spring = Motion.style(moment, source: source, reduceMotion: true) {
                    Issue.record("\(moment) moves")
                }
            }
        }
    }

    @Test func thePaletteOpensAtOnceFromTheKeyboard() {
        #expect(Motion.style(.overlay, source: .keyboard) == .instant)
        #expect(Motion.style(.overlay, source: .pointer) == .fade(0.1))
        #expect(Motion.style(.composer, source: .keyboard) == .fade(0.1))
        #expect(Motion.style(.rowLeave, source: .keyboard) == .spring(Motion.snappy))
    }

    @Test func velocityIsZeroAfterAPause() {
        var tracker = VelocityTracker()
        for index in 0...10 {
            let time = Double(index) * 0.008
            tracker.add(time: time, x: time * 1000, y: -time * 500)
        }
        let moving = tracker.velocity(at: 0.085)
        #expect(abs(moving.x - 1000) < 1 && abs(moving.y + 500) < 1)
        let rested = tracker.velocity(at: 0.3)
        #expect(rested.x == 0 && rested.y == 0)
    }

    @Test func tiltIsBounded() {
        #expect(Motion.tilt(velocity: 0) == 0)
        #expect(Motion.tilt(velocity: 100_000) == -Motion.tilt(velocity: -100_000))
        #expect(Motion.tilt(velocity: 100_000) <= 0.07)
    }
}
