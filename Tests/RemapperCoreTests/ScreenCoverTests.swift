import CoreGraphics
import Foundation
import Testing
@testable import RemapperCore

struct ScreenCoverTests {
    @Test func boxesStayOnTheDisplayAndBigEnough() {
        #expect(CoverBox(x: 2, y: -1, w: 0.1, h: 0).clamped == CoverBox(x: 0.9, y: 0, w: 0.1, h: CoverBox.minSide))
        #expect(CoverBox(x: .nan, y: 0, w: 5, h: 5).clamped == CoverBox(x: 0, y: 0, w: 1, h: 1))
    }

    @Test func aDragInAnyDirectionMakesTheSameBox() {
        let a = CoverBox.between(CGPoint(x: 0.25, y: 0.25), CGPoint(x: 0.75, y: 0.5))
        #expect(a == CoverBox.between(CGPoint(x: 0.75, y: 0.5), CGPoint(x: 0.25, y: 0.25)))
        #expect(a == CoverBox(x: 0.25, y: 0.25, w: 0.5, h: 0.25))
    }

    @Test func movingAndResizingStopAtTheEdges() {
        let box = CoverBox(x: 0.5, y: 0.5, w: 0.25, h: 0.25)
        #expect(box.moved(dx: 1, dy: -1) == CoverBox(x: 0.75, y: 0, w: 0.25, h: 0.25))
        #expect(box.resized(dx: 1, dy: -1) == CoverBox(x: 0.5, y: 0.5, w: 0.5, h: CoverBox.minSide))
    }

    @Test func layoutsRoundTripAndFollowARearrangedDisplay() {
        var layouts = CoverLayouts()
        layouts.set(CoverLayouts.key(x: 0, y: 0, width: 1920, height: 1080), [CoverBox(x: 0.25, y: 0.25, w: 0.5, h: 0.5)])
        let again = CoverLayouts.parse(layouts.json)
        #expect(again.boxes(for: "1920x1080@0,0").count == 1)
        #expect(again.boxes(for: "1920x1080@-1920,0").count == 1)
        #expect(again.boxes(for: "2560x1440@0,0").isEmpty)
        #expect(again.boxes(for: "1920x1080@1920,0", connected: ["1920x1080@0,0", "1920x1080@1920,0"]).isEmpty)
        #expect(CoverLayouts.parse(Data("nonsense".utf8)).boxes(for: "1x1@0,0").isEmpty)
    }
}
