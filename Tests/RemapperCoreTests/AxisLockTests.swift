import Testing
@testable import RemapperCore

struct AxisLockTests {
    @Test func theFirstDirectionHoldsUntilReleased() {
        var s = ScrollSettings()
        s.speed = 1; s.lockAxis = true; s.horizontal = true
        var c = ScrollConverter()
        #expect(c.convert(dx: 1, dy: 10, settings: s) == (0, 10))
        #expect(c.convert(dx: 20, dy: 0, settings: s) == (0, 0))
        c.unlock()
        #expect(c.convert(dx: 20, dy: 1, settings: s) == (20, 0))
    }
}
