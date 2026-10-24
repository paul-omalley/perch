import Foundation
import Testing
@testable import RemapperCore

@Suite struct ReorderTests {
    // Five rows 40 tall with 8 between them: tops at 0, 48, 96, 144, 192.
    private let h = [40.0, 40, 40, 40, 40]
    private let gap = 8.0

    @Test func originsAndTotal() {
        #expect(ReorderMath.origins(heights: h, spacing: gap) == [0, 48, 96, 144, 192])
        #expect(ReorderMath.totalHeight(heights: h, spacing: gap) == 232)
        #expect(ReorderMath.totalHeight(heights: [], spacing: gap) == 0)
    }

    @Test func aDragThatHasNotCrossedAMiddleStaysPut() {
        #expect(ReorderMath.targetIndex(from: 2, translation: 0, heights: h, spacing: gap) == 2)
        #expect(ReorderMath.targetIndex(from: 2, translation: 20, heights: h, spacing: gap) == 2)
        #expect(ReorderMath.targetIndex(from: 2, translation: -20, heights: h, spacing: gap) == 2)
    }

    @Test func crossingTheMiddleOfTheNeighbourMovesTheSlot() {
        // Row 2's middle is at 116; the row below has its middle at 164. 48 down puts it exactly there, which is not yet past it.
        #expect(ReorderMath.targetIndex(from: 2, translation: 47, heights: h, spacing: gap) == 2)
        #expect(ReorderMath.targetIndex(from: 2, translation: 49, heights: h, spacing: gap) == 3)
        #expect(ReorderMath.targetIndex(from: 2, translation: -49, heights: h, spacing: gap) == 1)
        #expect(ReorderMath.targetIndex(from: 2, translation: 500, heights: h, spacing: gap) == 4)
        #expect(ReorderMath.targetIndex(from: 2, translation: -500, heights: h, spacing: gap) == 0)
    }

    @Test func rowsOfDifferentHeights() {
        let tall = [30.0, 100, 30]
        // The first row dragged past the middle of the tall one (30 + gap + 50 = 88 from the top, minus its own middle 15).
        #expect(ReorderMath.targetIndex(from: 0, translation: 70, heights: tall, spacing: gap) == 0)
        #expect(ReorderMath.targetIndex(from: 0, translation: 80, heights: tall, spacing: gap) == 1)
        #expect(ReorderMath.targetIndex(from: 0, translation: 200, heights: tall, spacing: gap) == 2)
    }

    @Test func othersMakeRoomForTheDraggedRow() {
        // Row 1 hovering over slot 3: rows 2 and 3 move up by one row and a gap; the rest do not move.
        let room = 48.0
        #expect(ReorderMath.shift(of: 0, from: 1, target: 3, heights: h, spacing: gap) == 0)
        #expect(ReorderMath.shift(of: 1, from: 1, target: 3, heights: h, spacing: gap) == 0)
        #expect(ReorderMath.shift(of: 2, from: 1, target: 3, heights: h, spacing: gap) == -room)
        #expect(ReorderMath.shift(of: 3, from: 1, target: 3, heights: h, spacing: gap) == -room)
        #expect(ReorderMath.shift(of: 4, from: 1, target: 3, heights: h, spacing: gap) == 0)
        // And upward: row 3 over slot 1 pushes rows 1 and 2 down.
        #expect(ReorderMath.shift(of: 1, from: 3, target: 1, heights: h, spacing: gap) == room)
        #expect(ReorderMath.shift(of: 2, from: 3, target: 1, heights: h, spacing: gap) == room)
        #expect(ReorderMath.shift(of: 0, from: 3, target: 1, heights: h, spacing: gap) == 0)
        #expect(ReorderMath.shift(of: 4, from: 3, target: 1, heights: h, spacing: gap) == 0)
    }

    @Test func noGapOpensWhenItHasNotMoved() {
        for i in h.indices { #expect(ReorderMath.shift(of: i, from: 2, target: 2, heights: h, spacing: gap) == 0) }
    }

    @Test func theGapAndTheSettlePlaceAgree() {
        // Whatever the heights, the rows that moved out of the way and the row that settled into the gap together fill the same space.
        let mixed = [30.0, 70, 40, 55, 20]
        for from in mixed.indices {
            for target in mixed.indices {
                let settle = ReorderMath.settleOffset(from: from, target: target, heights: mixed, spacing: gap)
                let moved = (0..<mixed.count).map { ReorderMath.shift(of: $0, from: from, target: target, heights: mixed, spacing: gap) }
                // After the drop the dragged row's top is origin(from) + settle, and equals the top the new order gives that slot.
                let order = ReorderMath.moved(Array(mixed.indices), from: from, to: target)
                let newHeights = order.map { mixed[$0] }
                let newTops = ReorderMath.origins(heights: newHeights, spacing: gap)
                let oldTops = ReorderMath.origins(heights: mixed, spacing: gap)
                #expect(abs(oldTops[from] + settle - newTops[target]) < 1e-9)
                // Every other row's resting top in the new order is where its shift put it.
                for (slot, original) in order.enumerated() where original != from {
                    #expect(abs(oldTops[original] + moved[original] - newTops[slot]) < 1e-9, "row \(original) of \(from)->\(target)")
                }
            }
        }
    }

    @Test func settleOffsetIsTheDistanceToTheSlot() {
        #expect(ReorderMath.settleOffset(from: 1, target: 3, heights: h, spacing: gap) == 96)
        #expect(ReorderMath.settleOffset(from: 3, target: 1, heights: h, spacing: gap) == -96)
        #expect(ReorderMath.settleOffset(from: 2, target: 2, heights: h, spacing: gap) == 0)
        #expect(ReorderMath.settleOffset(from: 9, target: 1, heights: h, spacing: gap) == 0)
    }

    @Test func theDraggedRowCannotLeaveTheList() {
        #expect(ReorderMath.clamped(translation: -999, from: 2, heights: h, spacing: gap) == -96)
        #expect(ReorderMath.clamped(translation: 999, from: 2, heights: h, spacing: gap) == 96)
        #expect(ReorderMath.clamped(translation: 30, from: 2, heights: h, spacing: gap) == 30)
        #expect(ReorderMath.clamped(translation: 5, from: 7, heights: h, spacing: gap) == 0)
    }

    @Test func movedAndStepBehaveLikeAListMove() {
        #expect(ReorderMath.moved(["a", "b", "c", "d"], from: 0, to: 2) == ["b", "c", "a", "d"])
        #expect(ReorderMath.moved(["a", "b", "c", "d"], from: 3, to: 1) == ["a", "d", "b", "c"])
        #expect(ReorderMath.moved(["a", "b"], from: 1, to: 1) == ["a", "b"])
        #expect(ReorderMath.moved(["a", "b"], from: 5, to: 0) == ["a", "b"])
        #expect(ReorderMath.step(index: 0, by: -1, count: 3) == nil)
        #expect(ReorderMath.step(index: 2, by: 1, count: 3) == nil)
        #expect(ReorderMath.step(index: 1, by: 1, count: 3) == 2)
        #expect(ReorderMath.step(index: 1, by: -1, count: 3) == 0)
        #expect(ReorderMath.step(index: 1, by: 0, count: 3) == nil)
    }

    @Test func aDropLeavesTheRowWhereTheHandLeftIt() {
        // The hand let go 70 down; the slot is 96 down. After the list is rearranged the row is drawn 26 above its new place and eases down.
        #expect(ReorderMath.carryOver(translation: 70, settle: 96) == -26)
        #expect(ReorderMath.carryOver(translation: 96, settle: 96) == 0)
    }

    @Test func theAnnouncementSaysWhereItWent() {
        #expect(ReorderMath.announcement(name: "Coding", to: 1, count: 5) == "Moved Coding to position 2 of 5")
    }

    @Test func aWholeDragMatchesTheListMoveTheQuickActionsUse() {
        // Dragging row 1 down past row 3's middle lands in slot 3, the same result as HomeSettings.move for the same drag.
        let t = ReorderMath.targetIndex(from: 1, translation: 2 * 48 + 5, heights: h, spacing: gap)
        #expect(t == 3)
        var home = HomeSettings(quickActions: ["a", "b", "c", "d", "e"])
        home.move(shown: home.quickActions, from: IndexSet(integer: 1), to: t + 1)
        #expect(home.quickActions == ReorderMath.moved(["a", "b", "c", "d", "e"], from: 1, to: t))
    }
}
