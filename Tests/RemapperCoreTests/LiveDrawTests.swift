import CoreGraphics
import Foundation
import Testing
@testable import RemapperCore

struct LiveDrawTests {
    private func line(_ ink: inout LiveInk, at now: Double) {
        ink.board.beginStroke(at: CGPoint(x: 0, y: 0), kind: .line)
        ink.board.extendStroke(to: CGPoint(x: 10, y: 10), kind: .line)
        ink.endStroke(at: now)
    }

    @Test func modesToggle() {
        #expect(LiveDrawMode.off.toggled == .draw)
        #expect(LiveDrawMode.draw.toggled == .off)
        #expect(LiveDrawMode.clickThrough.toggled == .off)
        #expect(LiveDrawMode.off.toggledThrough == .draw)
        #expect(LiveDrawMode.draw.toggledThrough == .clickThrough)
        #expect(LiveDrawMode.clickThrough.toggledThrough == .draw)
    }

    @Test func laserInkFadesAndGoesWhileOtherInkStays() {
        var ink = LiveInk()
        line(&ink, at: 0)
        ink.laser = true; ink.laserSeconds = 2
        line(&ink, at: 10)
        #expect(LiveInk.opacity(ink.items[1], at: 11) == 1)
        #expect(abs(LiveInk.opacity(ink.items[1], at: 12 - LiveInk.fadeSeconds / 2) - 0.5) < 0.000001)
        #expect(!ink.expire(at: 11.9))
        #expect(ink.expire(at: 12))
        #expect(ink.items.count == 1 && !ink.hasLaserInk)
        #expect(ink.undo())                 // the solid stroke, not the faded one
        #expect(ink.items.isEmpty)
        #expect(!ink.undo())
    }

    @Test func undoingAnEraseNeverBringsBackFadedInk() {
        var ink = LiveInk()
        ink.laser = true; ink.laserSeconds = 2
        line(&ink, at: 0)
        ink.eraseAll()
        #expect(!ink.expire(at: 5))         // nothing on screen went
        #expect(!ink.undo())
        #expect(ink.items.isEmpty)
    }

    @Test func laserSecondsAreHeldToTheirLimits() {
        for (asked, used) in [(0.1, 1.5), (99.0, 4.0)] {
            var ink = LiveInk()
            ink.laser = true; ink.laserSeconds = asked
            line(&ink, at: 0)
            #expect(ink.items[0].diesAt == used)
        }
    }

    @Test func stampsCountUpAndUndoAndEraseGiveNumbersBack() {
        var ink = LiveInk()
        ink.laser = true
        #expect(ink.stamp(at: .zero).number == 1)
        #expect(ink.stamp(at: .zero).number == 2)
        #expect(!ink.hasLaserInk)
        ink.undo()
        #expect(ink.nextStamp == 2)
        #expect(ink.eraseAll())
        #expect(ink.nextStamp == 1)
        ink.undo()
        #expect(ink.nextStamp == 2)
    }

    @Test func theLiveSettingsReadBackAndAreClamped() throws {
        let s = try JSONDecoder().decode(ZoomToolsSettings.self, from: Data(#"{"liveKeyCode":37,"liveModifiers":["control"],"liveLaser":true,"laserSeconds":9}"#.utf8))
        #expect(s.liveKeyCode == 37 && s.liveModifiers == ["control"] && s.liveLaser && s.liveThroughKeyCode == nil)
        #expect(s.clamped.laserSeconds == 4)
        let again = try JSONDecoder().decode(ZoomToolsSettings.self, from: JSONEncoder().encode(s))
        #expect(again == s)
    }
}
