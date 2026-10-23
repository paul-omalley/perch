@testable import RemapperCore
import Testing

@Suite("Typing a DPI or CPI")
struct DPISnapTests {
    private let hundreds = Array(stride(from: 100, through: 8000, by: 100))
    private let logitech = [200, 400, 800, 1000, 1600, 3200, 4000]

    @Test func anExactValueIsTaken() {
        let s = DPIList.snap(typed: "1600", in: hundreds)
        #expect(s?.value == 1600 && s?.exact == true)
    }

    @Test func aValueBetweenStepsSnapsToTheNearest() {
        let s = DPIList.snap(typed: "1650", in: logitech)
        #expect(s?.value == 1600 && s?.exact == false)
        #expect(DPIList.snap(typed: "2500", in: logitech)?.value == 3200 || DPIList.snap(typed: "2500", in: logitech)?.value == 1600)
        #expect(DPIList.snap(typed: "1234", in: hundreds)?.value == 1200)
    }

    @Test func outOfRangeGoesToTheEnds() {
        #expect(DPIList.snap(typed: "99999", in: hundreds)?.value == 8000)
        #expect(DPIList.snap(typed: "5", in: hundreds)?.value == 100)
    }

    @Test func unitsAndSeparatorsAreIgnored() {
        #expect(DPIList.snap(typed: "1,600", in: hundreds)?.value == 1600)
        #expect(DPIList.snap(typed: "800 dpi", in: hundreds)?.value == 800)
    }

    @Test func noNumberOrNoListIsNothing() {
        #expect(DPIList.snap(typed: "fast", in: hundreds) == nil)
        #expect(DPIList.snap(typed: "", in: hundreds) == nil)
        #expect(DPIList.snap(typed: "800", in: []) == nil)
    }
}
