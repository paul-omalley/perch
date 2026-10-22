import Foundation
import Testing
@testable import RemapperCore

struct WindowLayoutTests {
    @Test func geometricLayoutsStayWithinOffsetDisplay() {
        let area = CGRect(x: -3440, y: 25, width: 3440, height: 1375)
        let current = CGRect(x: -3200, y: 125, width: 1000, height: 700)
        for layout in WindowLayout.allCases {
            guard let rect = layout.target(in: area, current: current) else { continue }
            #expect(rect.width > 0 && rect.height > 0)
            #expect(rect.minX >= area.minX - 0.001 && rect.maxX <= area.maxX + 0.001)
            #expect(rect.minY >= area.minY - 0.001 && rect.maxY <= area.maxY + 0.001)
        }
    }
    @Test func almostMaximiseIsCentredWithTwoPointFivePercentMargins() {
        let area = CGRect(x: 100, y: -900, width: 3000, height: 1200)
        let result = WindowLayout.almostMaximise.target(in: area, current: .zero)!
        #expect(result == CGRect(x: 175, y: -870, width: 2850, height: 1140))
        #expect(WindowLayout.maximise.target(in: area, current: .zero) == area)
    }
    @Test func thirdsAndQuartersHaveExpectedSizes() {
        let area = CGRect(x: 0, y: 0, width: 3000, height: 1200)
        #expect(WindowLayout.firstThird.target(in: area, current: .zero) == CGRect(x: 0, y: 0, width: 1000, height: 1200))
        #expect(WindowLayout.lastTwoThirds.target(in: area, current: .zero) == CGRect(x: 1000, y: 0, width: 2000, height: 1200))
        #expect(WindowLayout.centreTwoThirds.target(in: area, current: .zero) == CGRect(x: 500, y: 0, width: 2000, height: 1200))
        #expect(WindowLayout.bottomRight.target(in: area, current: .zero) == CGRect(x: 1500, y: 600, width: 1500, height: 600))
    }
    @Test func heightOnlyAndNudgesPreserveSizeWherePossible() {
        let area = CGRect(x: 0, y: 25, width: 3000, height: 1200)
        let current = CGRect(x: 500, y: 125, width: 800, height: 600)
        #expect(WindowLayout.maximiseHeight.target(in: area, current: current) == CGRect(x: 500, y: 25, width: 800, height: 1200))
        #expect(WindowLayout.moveRight.target(in: area, current: current) == current.offsetBy(dx: 150, dy: 0))
        #expect(WindowLayout.makeLarger.target(in: area, current: current)?.midX == current.midX)
    }
    @Test func expandedActionsHaveRunnableSpecifications() {
        for id in ["firstThird", "centreThird", "lastThird", "firstTwoThirds", "centreTwoThirds", "lastTwoThirds", "almostMaximise", "maximiseHeight", "restoreWindow", "makeSmaller", "makeLarger", "previousDisplay", "topLeft", "bottomRight"] {
            #expect(ActionCatalog.entry(id)?.spec != nil)
        }
    }
}
