import Foundation
import Testing
@testable import RemapperCore

struct WindowThirdsTests {
    @Test func layoutsFillUsableDisplayWithoutGapOrOverlap() {
        for area in [CGRect(x: 0, y: 25, width: 3440, height: 1375), CGRect(x: -2560, y: -120, width: 2559, height: 1400)] {
            let first = WindowThirds.firstTwoThirds(in: area)
            let last = WindowThirds.lastThird(in: area)
            #expect(first.minX == area.minX)
            #expect(first.maxX == last.minX)
            #expect(abs(last.maxX - area.maxX) < 0.0001)
            #expect(first.minY == area.minY && last.minY == area.minY)
            #expect(first.height == area.height && last.height == area.height)
            #expect(abs(first.width - 2 * last.width) < 0.0001)
        }
    }
    @Test func actionsAreAvailableToAutomation() {
        #expect(ActionCatalog.entry("firstTwoThirds")?.spec != nil)
        #expect(ActionCatalog.entry("lastThird")?.spec != nil)
    }
}
