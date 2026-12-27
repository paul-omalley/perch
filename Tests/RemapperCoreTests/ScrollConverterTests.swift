import Testing
@testable import RemapperCore

@Suite("ScrollConverter")
struct ScrollConverterTests {
    let free = ScrollSettings(speed: 1, horizontal: true, lockAxis: false)

    @Test("One for one at speed 1")
    func oneForOne() {
        var c = ScrollConverter()
        let r = c.convert(dx: 3, dy: -5, settings: free)
        #expect(r.horizontal == 3 && r.vertical == -5)
    }

    @Test("Speed scales the output")
    func speed() {
        var c = ScrollConverter()
        var s = free; s.speed = 2
        let r = c.convert(dx: 3, dy: 4, settings: s)
        #expect(r.horizontal == 6 && r.vertical == 8)
    }

    @Test("Slow rolling still scrolls, via the carried remainder")
    func noDeadZone() {
        var c = ScrollConverter()
        var s = free; s.speed = 0.5
        var total = 0
        for _ in 0..<20 { total += c.convert(dx: 0, dy: 1, settings: s).vertical }
        #expect(total == 10)
    }

    @Test("Fractional input accumulates")
    func fractional() {
        var c = ScrollConverter()
        var total = 0
        for _ in 0..<100 { total += c.convert(dx: 0, dy: 0.1, settings: free).vertical }
        #expect(total == 10)
    }

    @Test("Axis lock keeps only the dominant axis")
    func lockAxis() {
        var c = ScrollConverter()
        var s = free; s.lockAxis = true
        let a = c.convert(dx: 1, dy: 6, settings: s)
        #expect(a.horizontal == 0 && a.vertical == 6)
        let b = c.convert(dx: 7, dy: 2, settings: s)
        #expect(b.horizontal == 0 && b.vertical == 2)      // the first direction is kept until released
        c.unlock()
        let after = c.convert(dx: 7, dy: 2, settings: s)
        #expect(after.horizontal == 7 && after.vertical == 0)
    }

    @Test("Horizontal can be turned off")
    func noHorizontal() {
        var c = ScrollConverter()
        var s = free; s.horizontal = false
        let r = c.convert(dx: 9, dy: 4, settings: s)
        #expect(r.horizontal == 0 && r.vertical == 4)
    }

    @Test("Inversion flips each axis independently")
    func invert() {
        var c = ScrollConverter()
        var s = free; s.invertVertical = true
        let r = c.convert(dx: 3, dy: 5, settings: s)
        #expect(r.horizontal == 3 && r.vertical == -5)
        var t = free; t.invertHorizontal = true
        var d = ScrollConverter()
        let q = d.convert(dx: 3, dy: 5, settings: t)
        #expect(q.horizontal == -3 && q.vertical == 5)
    }

    @Test("Inverted slow rolling also does not stall")
    func invertedNoStall() {
        var c = ScrollConverter()
        var s = free; s.speed = 0.5; s.invertVertical = true
        var total = 0
        for _ in 0..<20 { total += c.convert(dx: 0, dy: 1, settings: s).vertical }
        #expect(total == -10)
    }

    @Test("Reset drops the remainder")
    func reset() {
        var c = ScrollConverter()
        var s = free; s.speed = 0.6
        _ = c.convert(dx: 0, dy: 1, settings: s)
        c.reset()
        #expect(c.convert(dx: 0, dy: 1, settings: s).vertical == 0)
    }
}
