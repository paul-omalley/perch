import CoreGraphics
import Testing
@testable import RemapperCore

@Suite("SlowPointer")
struct SlowPointerTests {
    let screen = [CGRect(x: 0, y: 0, width: 3000, height: 2000)]

    /// Feed `count` moves of `step` px along x, the way the HID system reports a
    /// slow trackball: each event's location advances by a fraction of a pixel.
    private func run(_ s: inout SlowPointer, from x0: CGFloat, step: CGFloat, count: Int, factor: Double)
        -> CGPoint {
        var loc = CGPoint(x: x0, y: 500)
        var last = loc
        for _ in 0..<count {
            loc.x += step
            last = s.apply(eventLocation: loc, factor: factor, bounds: screen).target
        }
        return last
    }

    @Test("Scales fractional motion exactly, with no dead zone")
    func fractionalMotion() {
        var s = SlowPointer()
        s.begin(at: CGPoint(x: 1000, y: 500))
        // 1000 events of 0.1 px each = 100 px of real movement; at 30% that is 30 px.
        let end = run(&s, from: 1000, step: 0.1, count: 1000, factor: 0.3)
        #expect(abs(end.x - 1030) < 0.001)
    }

    @Test("Integer-delta scaling would have lost nearly all of that movement")
    func integerDeltasAreLossy() {
        // What the old approach saw: 0.1 px moves round to a delta of 0 every time.
        let seen = (0..<1000).map { _ in Int((0.1 as Double).rounded()) }.reduce(0, +)
        #expect(seen == 0)
    }

    @Test("Moving left moves left, right moves right")
    func direction() {
        var s = SlowPointer()
        s.begin(at: CGPoint(x: 1500, y: 500))
        let left = run(&s, from: 1500, step: -2, count: 50, factor: 0.5)
        #expect(left.x < 1500)
        var t = SlowPointer()
        t.begin(at: CGPoint(x: 1500, y: 500))
        let right = run(&t, from: 1500, step: 2, count: 50, factor: 0.5)
        #expect(right.x > 1500)
    }

    @Test("Factor 1 follows the original exactly")
    func fullSpeed() {
        var s = SlowPointer()
        s.begin(at: CGPoint(x: 1000, y: 500))
        let end = run(&s, from: 1000, step: 3, count: 10, factor: 1)
        #expect(abs(end.x - 1030) < 0.001)
    }

    @Test("Resyncing to our own posted move prevents a bogus jump")
    func resyncAfterOwnMove() {
        var s = SlowPointer()
        s.begin(at: CGPoint(x: 1000, y: 500))
        // The system's own position is at 1000.4 after the first event, but then it
        // resets to our posted position (a few px behind the unscaled track).
        let first = s.apply(eventLocation: CGPoint(x: 1004, y: 500), factor: 0.25, bounds: screen).target
        #expect(abs(first.x - 1001) < 0.001)
        s.ownMoveSeen(at: first)    // system position resets to where we posted
        // The next original event is reported relative to that reset position.
        let second = s.apply(eventLocation: CGPoint(x: first.x + 4, y: 500), factor: 0.25, bounds: screen).target
        #expect(abs(second.x - (first.x + 1)) < 0.001)   // 4 px * 25% = 1 px, no extra jump
    }

    @Test("Without the resync the next delta would include the jump")
    func missingResyncJumps() {
        var s = SlowPointer()
        s.begin(at: CGPoint(x: 1000, y: 500))
        let first = s.apply(eventLocation: CGPoint(x: 1004, y: 500), factor: 0.25, bounds: screen).target
        // No ownMoveSeen: reference is still 1004, but the system reset to ~1001.
        let second = s.apply(eventLocation: CGPoint(x: first.x + 4, y: 500), factor: 0.25, bounds: screen).target
        #expect(abs(second.x - (first.x + 1)) > 0.5)     // visibly wrong: this is the bug the resync avoids
    }

    @Test("Another device's movement resyncs the virtual cursor")
    func passthroughResync() {
        var s = SlowPointer()
        s.begin(at: CGPoint(x: 1000, y: 500))
        s.passthrough(at: CGPoint(x: 2000, y: 900))
        let next = s.apply(eventLocation: CGPoint(x: 2010, y: 900), factor: 0.5, bounds: screen).target
        #expect(abs(next.x - 2005) < 0.001)
    }

    @Test("Stays on screen")
    func clamps() {
        var s = SlowPointer()
        s.begin(at: CGPoint(x: 5, y: 500))
        let end = run(&s, from: 5, step: -10, count: 100, factor: 0.5)
        #expect(end.x >= 0)
    }

    @Test("The whole-pixel delta fields follow the rounded positions")
    func deltaFields() {
        var s = SlowPointer()
        s.begin(at: CGPoint(x: 100, y: 100))
        var total = 0
        var loc = CGPoint(x: 100, y: 100)
        for _ in 0..<100 {
            loc.x += 1
            total += s.apply(eventLocation: loc, factor: 0.5, bounds: screen).delta.dx
        }
        #expect(total == 50)    // 100 px at 50%
    }

    @Test("end() clears the state")
    func endClears() {
        var s = SlowPointer()
        s.begin(at: CGPoint(x: 1, y: 1))
        s.end()
        #expect(!s.isActive)
    }
}
