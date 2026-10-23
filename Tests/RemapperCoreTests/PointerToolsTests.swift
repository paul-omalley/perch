import Testing
import Foundation
import CoreGraphics
@testable import RemapperCore

@Suite struct PointerToolsTests {
    // Two 1000 x 800 displays side by side, and a smaller one above the right one.
    let left = CGRect(x: 0, y: 0, width: 1000, height: 800)
    let right = CGRect(x: 1000, y: 0, width: 1000, height: 800)

    @Test func settingsRoundTripAndTolerateMissingKeys() throws {
        var s = PointerToolsSettings(); s.wrapEnabled = true; s.spotlightKey = .option; s.jumpKeyCode = 38; s.jumpModifiers = ["control", "option"]
        let back = try JSONDecoder().decode(PointerToolsSettings.self, from: JSONEncoder().encode(s))
        #expect(back == s)
        let empty = try JSONDecoder().decode(PointerToolsSettings.self, from: Data("{}".utf8))
        #expect(empty == PointerToolsSettings())
        let odd = try JSONDecoder().decode(PointerToolsSettings.self, from: Data(#"{"spotlightKey":"banana","hideAfterSeconds":"x"}"#.utf8))
        #expect(odd.spotlightKey == .control && odd.hideAfterSeconds == 3)
    }

    @Test func clampsLimits() {
        var s = PointerToolsSettings(); s.hideAfterSeconds = 0; s.spotlightRadius = 9999; s.spotlightDim = 0; s.spotlightFadeSeconds = -4; s.jumpMapWidth = 5
        let c = s.clamped
        #expect(c.hideAfterSeconds == 0.5 && c.spotlightRadius == 400 && c.spotlightDim == 0.1 && c.spotlightFadeSeconds == 0 && c.jumpMapWidth == 0.9)
    }

    @Test func offByDefault() {
        let s = PointerToolsSettings()
        #expect(!s.wrapEnabled && !s.hideEnabled && !s.spotlightEnabled && !s.jumpEnabled)
        #expect(AppConfig.default.pointerTools == s)
    }

    @Test func syncItemRoundTrip() throws {
        var config = AppConfig.default
        config.pointerTools.wrapEnabled = true; config.pointerTools.hideAfterSeconds = 9
        let items = SyncItems.items(config: config, registry: [:], keyboards: [:])
        #expect(items["global/pointerTools"] != nil)
        var other = AppConfig.default
        SyncItems.apply(items, to: &other)
        #expect(other.pointerTools == config.pointerTools)
    }

    // MARK: Cursor Wrap

    @Test func wrapsLeftEdgeToTheFarRight() {
        let t = CursorWrap.target(position: CGPoint(x: 0, y: 300), delta: CGVector(dx: -5, dy: 0), displays: [left, right], horizontal: true, vertical: true)
        #expect(t == CGPoint(x: 1998, y: 300))
    }

    @Test func wrapsRightEdgeToTheFarLeft() {
        let t = CursorWrap.target(position: CGPoint(x: 1999, y: 120), delta: CGVector(dx: 4, dy: 0), displays: [left, right], horizontal: true, vertical: true)
        #expect(t == CGPoint(x: 2, y: 120))
    }

    @Test func doesNotWrapAtTheSeamBetweenDisplays() {
        #expect(CursorWrap.target(position: CGPoint(x: 999, y: 300), delta: CGVector(dx: 5, dy: 0), displays: [left, right], horizontal: true, vertical: true) == nil)
        #expect(CursorWrap.target(position: CGPoint(x: 1000, y: 300), delta: CGVector(dx: -5, dy: 0), displays: [left, right], horizontal: true, vertical: true) == nil)
    }

    @Test func onlyWrapsWhenPushingOutward() {
        #expect(CursorWrap.target(position: CGPoint(x: 0, y: 300), delta: CGVector(dx: 5, dy: 0), displays: [left, right], horizontal: true, vertical: true) == nil)
        #expect(CursorWrap.target(position: CGPoint(x: 0, y: 300), delta: CGVector(dx: 0, dy: 0), displays: [left, right], horizontal: true, vertical: true) == nil)
    }

    @Test func wrapsVerticallyAndRespectsTheAxisSettings() {
        let top = CursorWrap.target(position: CGPoint(x: 400, y: 0), delta: CGVector(dx: 0, dy: -3), displays: [left, right], horizontal: true, vertical: true)
        #expect(top == CGPoint(x: 400, y: 798))
        let bottom = CursorWrap.target(position: CGPoint(x: 1400, y: 799), delta: CGVector(dx: 0, dy: 3), displays: [left, right], horizontal: true, vertical: true)
        #expect(bottom == CGPoint(x: 1400, y: 2))
        #expect(CursorWrap.target(position: CGPoint(x: 400, y: 0), delta: CGVector(dx: 0, dy: -3), displays: [left, right], horizontal: true, vertical: false) == nil)
        #expect(CursorWrap.target(position: CGPoint(x: 0, y: 300), delta: CGVector(dx: -5, dy: 0), displays: [left, right], horizontal: false, vertical: true) == nil)
    }

    @Test func aSingleDisplayDoesNotWrapUnlessAllowed() {
        #expect(CursorWrap.target(position: CGPoint(x: 0, y: 300), delta: CGVector(dx: -5, dy: 0), displays: [left], horizontal: true, vertical: true) == nil)
        let t = CursorWrap.target(position: CGPoint(x: 0, y: 300), delta: CGVector(dx: -5, dy: 0), displays: [left], horizontal: true, vertical: true, singleDisplayOK: true)
        #expect(t == CGPoint(x: 998, y: 300))
    }

    @Test func staggeredDisplaysLandOnTheLevelOneOrTheNearest() {
        // The right display sits lower than the left one, so only part of the height is level.
        let a = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let b = CGRect(x: 1000, y: 500, width: 1000, height: 800)
        // Level with b: lands on b at the same height.
        #expect(CursorWrap.target(position: CGPoint(x: 0, y: 600), delta: CGVector(dx: -5, dy: 0), displays: [a, b], horizontal: true, vertical: false) == CGPoint(x: 1998, y: 600))
        // Above b: nothing is level, so it lands on b's nearest edge.
        let t = CursorWrap.target(position: CGPoint(x: 0, y: 100), delta: CGVector(dx: -5, dy: 0), displays: [a, b], horizontal: true, vertical: false)
        #expect(t == CGPoint(x: 1998, y: 501))
    }

    // MARK: Auto Hide Cursor

    @Test func hidesAfterTheDelayAndShowsOnMovement() {
        var h = AutoHideCursor(after: 3, whileTyping: false, now: 0)
        let v0 = h.tick(at: 2.9)
        #expect(v0 == .none)
        let v1 = h.tick(at: 3.0)
        #expect(v1 == .hide)
        let vAlready = h.tick(at: 4)                         // already hidden
        #expect(vAlready == .none)
        let v2 = h.moved(at: 5)
        #expect(v2 == .show)
        let v3 = h.moved(at: 5.1)
        #expect(v3 == .none)
        let v4 = h.tick(at: 7.9)
        #expect(v4 == .none)
        let v5 = h.tick(at: 8.2)
        #expect(v5 == .hide)
    }

    @Test func typingHidesAtOnceWhenAsked() {
        var on = AutoHideCursor(after: 3, whileTyping: true, now: 0)
        let v6 = on.keyPressed(at: 1)
        #expect(v6 == .hide)
        let v7 = on.keyPressed(at: 1.1)
        #expect(v7 == .none)
        let v8 = on.moved(at: 2)
        #expect(v8 == .show)
        var off = AutoHideCursor(after: 3, whileTyping: false, now: 0)
        let v9 = off.keyPressed(at: 1)
        #expect(v9 == .none)
    }

    @Test func resetBringsThePointerBack() {
        var h = AutoHideCursor(after: 1, whileTyping: false, now: 0)
        _ = h.tick(at: 2)
        let v10 = h.reset(at: 3)
        #expect(v10 == .show)
        let v11 = h.reset(at: 3)
        #expect(v11 == .none)
    }

    // MARK: Double tap

    @Test func twoQuickTapsFire() {
        var d = DoubleTapDetector()
        let r0 = d.pressed(at: 0)
        #expect(!r0); d.released(at: 0.08)
        let r1 = d.pressed(at: 0.25)
        #expect(r1)
    }

    @Test func slowTapsAndLongHoldsDoNotFire() {
        var d = DoubleTapDetector()
        let r2 = d.pressed(at: 0)
        #expect(!r2); d.released(at: 0.08)
        let r3 = d.pressed(at: 0.6)
        #expect(!r3)                         // too slow
        d.released(at: 0.65)
        var held = DoubleTapDetector()
        let r4 = held.pressed(at: 0)
        #expect(!r4); held.released(at: 0.9)      // held, not tapped
        let r5 = held.pressed(at: 1.0)
        #expect(!r5)
    }

    @Test func usingAnotherKeyBetweenCancels() {
        var d = DoubleTapDetector()
        let r6 = d.pressed(at: 0)
        #expect(!r6); d.released(at: 0.05)
        d.interrupted()                                      // Control+C
        let r7 = d.pressed(at: 0.2)
        #expect(!r7)
    }

    @Test func aThirdTapStartsOver() {
        var d = DoubleTapDetector()
        _ = d.pressed(at: 0); d.released(at: 0.05)
        let r8 = d.pressed(at: 0.2)
        #expect(r8); d.released(at: 0.25)
        let r9 = d.pressed(at: 0.4)
        #expect(!r9)
    }

    // MARK: Mouse Jump map

    @Test func mapFitsAndMapsClicksBack() {
        let map = JumpMap.layout(displays: [left, right], width: 432, padding: 16, gap: 0)
        #expect(map.size.width == 432)
        #expect(map.entries.count == 2)
        // 2000 points across 400 points of map: scale 0.2.
        #expect(abs(map.scale - 0.2) < 0.0001)
        let p = map.realPoint(forMapPoint: CGPoint(x: 16 + 100, y: 16 + 40))      // 100 map points in = 500 real
        #expect(p == CGPoint(x: 500, y: 200))
        let q = map.realPoint(forMapPoint: CGPoint(x: 16 + 300, y: 16 + 100))
        #expect(q == CGPoint(x: 1500, y: 500))
    }

    @Test func clicksBetweenDisplaysGoNowhere() {
        let map = JumpMap.layout(displays: [left, right], width: 432, padding: 16, gap: 6)
        #expect(map.realPoint(forMapPoint: CGPoint(x: 16 + 200, y: 40)) == nil)    // the gap at the seam
        #expect(map.realPoint(forMapPoint: CGPoint(x: 2, y: 2)) == nil)
    }

    @Test func pointerMarkerMapsOntoTheDrawnDisplay() {
        let map = JumpMap.layout(displays: [left, right], width: 432, padding: 16, gap: 0)
        let m = map.mapPoint(forReal: CGPoint(x: 1500, y: 400))
        #expect(m == CGPoint(x: 16 + 300, y: 16 + 80))
        #expect(map.mapPoint(forReal: CGPoint(x: 5000, y: 5)) == nil)
    }

    @Test func aDisplayAboveOrBelowKeepsItsPlace() {
        let below = CGRect(x: 0, y: 800, width: 1000, height: 600)
        let map = JumpMap.layout(displays: [left, below], width: 232, padding: 16, gap: 0)
        #expect(map.entries[1].drawn.minY > map.entries[0].drawn.maxY - 0.01)
        #expect(map.size.height > 232 * 0.7)
    }

    @Test func automationKnowsTheNewCommands() {
        for id in ["cursor-wrap.on", "cursor-wrap.toggle", "auto-hide-cursor.off", "spotlight.toggle", "spotlight.show", "mouse-jump.show"] {
            #expect(Automation.info(id)?.safety == .safe, "\(id)")
        }
        #expect(Automation.fromURL(URL(string: "perch://mouse-jump/show")!)?.command == "mouse-jump.show")
    }
}
