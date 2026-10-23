import Testing
import Foundation
import CoreGraphics
@testable import RemapperCore

@Suite struct ZoomToolsTests {
    private let screen = CGSize(width: 1600, height: 1000)

    /// `#expect` cannot call a mutating method on a variable directly.
    private func run<T>(_ body: () -> T) -> T { body() }

    // MARK: Settings

    @Test func defaultsAreOffWithNoHotKeys() {
        let d = ZoomToolsSettings()
        #expect(d.zoomKeyCode == nil && d.drawKeyCode == nil && d.breakKeyCode == nil)
        #expect(d.zoomStartLevel == 2 && d.zoomAnimates && d.penWidth == 4 && d.highlighterOpacity == 0.35 && d.textSize == 36)
        #expect(d.breakMinutes == 10 && d.breakShowElapsed && d.breakSound && d.breakSoundName.isEmpty)
        #expect(d.penColor == ZoomToolsSettings.defaultPenColor && d.breakBackground == RGBA(0, 0, 0, 1))
        #expect(AppConfig.default.zoomTools == d)
    }

    @Test func settingsRoundTrip() throws {
        var s = ZoomToolsSettings(); s.zoomKeyCode = 6; s.zoomModifiers = ["control"]; s.drawKeyCode = 2; s.drawModifiers = ["control", "option"]
        s.breakKeyCode = 11; s.breakModifiers = ["control", "shift"]; s.zoomStartLevel = 3.5; s.zoomAnimates = false
        s.penColor = RGBA(0.1, 0.5, 0.9, 1); s.penWidth = 12; s.highlighterOpacity = 0.5; s.textSize = 60
        s.breakMinutes = 25; s.breakBackground = RGBA(0.1, 0.1, 0.3, 1); s.breakShowElapsed = false; s.breakSound = false; s.breakSoundName = "Glass"
        #expect(try JSONDecoder().decode(ZoomToolsSettings.self, from: JSONEncoder().encode(s)) == s)
    }

    @Test func settingsAreTolerantOfMissingAndOddKeys() throws {
        #expect(try JSONDecoder().decode(ZoomToolsSettings.self, from: Data("{}".utf8)) == ZoomToolsSettings())
        let odd = try JSONDecoder().decode(ZoomToolsSettings.self, from: Data(#"{"zoomKeyCode":"x","penWidth":"wide","zoomAnimates":"yes","breakMinutes":"ten","drawKeyCode":2,"zoomModifiers":["control"],"somethingNew":1,"penColor":5}"#.utf8))
        #expect(odd.zoomKeyCode == nil && odd.penWidth == 4 && odd.zoomAnimates && odd.breakMinutes == 10)
        #expect(odd.drawKeyCode == 2 && odd.zoomModifiers == ["control"] && odd.penColor == ZoomToolsSettings.defaultPenColor)
        // A whole number written as a decimal (what another platform's encoder may do) still reads.
        let decimals = try JSONDecoder().decode(ZoomToolsSettings.self, from: Data(#"{"breakMinutes":15.0,"zoomKeyCode":6.0}"#.utf8))
        #expect(decimals.breakMinutes == 15 && decimals.zoomKeyCode == 6)
    }

    @Test func settingsAreClamped() {
        var s = ZoomToolsSettings(); s.zoomStartLevel = 0; s.penWidth = 900; s.highlighterOpacity = 0; s.textSize = 3; s.breakMinutes = 0
        s.zoomModifiers = ["Shift", "banana", "control", "control"]; s.penColor = RGBA(4, -1, 0.5, 0.2); s.breakBackground = RGBA(.nan, 0, 0, 1)
        s.breakSoundName = "  Glass  "
        let c = s.clamped
        #expect(c.zoomStartLevel == 1.25 && c.penWidth == 40 && c.highlighterOpacity == 0.1 && c.textSize == 12 && c.breakMinutes == 1)
        #expect(c.zoomModifiers == ["control", "shift"] && c.penColor == RGBA(1, 0, 0.5, 1) && c.breakBackground == ZoomToolsSettings.defaultBreakBackground)
        #expect(c.breakSoundName == "Glass")
        s.zoomStartLevel = 99; s.penWidth = 0; s.highlighterOpacity = 5; s.textSize = 999; s.breakMinutes = 1000
        let d = s.clamped
        #expect(d.zoomStartLevel == 8 && d.penWidth == 1 && d.highlighterOpacity == 0.8 && d.textSize == 200 && d.breakMinutes == 180)
        s.zoomStartLevel = .nan; s.penWidth = .infinity
        #expect(s.clamped.zoomStartLevel == 2 && s.clamped.penWidth == 4)
    }

    @Test func syncItemRoundTrip() {
        var config = AppConfig.default
        config.zoomTools.zoomKeyCode = 6; config.zoomTools.penWidth = 9; config.zoomTools.breakMinutes = 20
        let items = SyncItems.items(config: config, registry: [:], keyboards: [:])
        #expect(items["global/zoomTools"] != nil && SyncItems.globalKeys.contains("global/zoomTools"))
        var other = AppConfig.default
        SyncItems.apply(items, to: &other)
        #expect(other.zoomTools == config.zoomTools)
        #expect(SyncItems.title("global/zoomTools", deviceName: { $0 }) == "Zoom and Draw")
    }

    @Test func configFileWithoutTheKeyStillLoads() throws {
        let data = try ConfigStore.encode(AppConfig.default)
        var object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        object.removeValue(forKey: "zoomTools")
        #expect(try ConfigStore.decode(JSONSerialization.data(withJSONObject: object)).zoomTools == ZoomToolsSettings())
        object["zoomTools"] = "nonsense"
        #expect(try ConfigStore.decode(JSONSerialization.data(withJSONObject: object)).zoomTools == ZoomToolsSettings())
    }

    // MARK: Zoom maths

    @Test func theLevelStepsInQuartersBetweenOneAndEight() {
        #expect(ZoomMath.stepped(2, by: 1) == 2.25)
        #expect(ZoomMath.stepped(2, by: -1) == 1.75)
        #expect(ZoomMath.stepped(2, by: 4) == 3)
        #expect(ZoomMath.stepped(1, by: -3) == 1)
        #expect(ZoomMath.stepped(8, by: 5) == 8)
        #expect(ZoomMath.stepped(7.9, by: 0) == 8)                 // snapped to the grid
        #expect(ZoomMath.stepped(.nan, by: 2) == 1.5)
        #expect(ZoomMath.clampLevel(0.2) == 1 && ZoomMath.clampLevel(80) == 8)
    }

    @Test func thePointUnderThePointerStaysUnderIt() {
        for level in [1.25, 2, 3.5, 8] {
            for pointer in [CGPoint(x: 0, y: 0), CGPoint(x: 800, y: 500), CGPoint(x: 1600, y: 1000), CGPoint(x: 123, y: 877)] {
                let origin = ZoomMath.origin(pointer: pointer, level: level, size: screen)
                let under = ZoomMath.picturePoint(forView: pointer, origin: origin, level: level)
                #expect(abs(under.x - pointer.x) < 1e-9 && abs(under.y - pointer.y) < 1e-9, "level \(level) pointer \(pointer)")
            }
        }
    }

    @Test func zoomingWithTheWheelKeepsThatPointToo() {
        let pointer = CGPoint(x: 400, y: 300)
        var level = 2.0
        var origin = ZoomMath.origin(pointer: pointer, level: level, size: screen)
        let anchor = ZoomMath.picturePoint(forView: pointer, origin: origin, level: level)
        level = ZoomMath.stepped(level, by: 3)
        origin = ZoomMath.origin(keeping: anchor, at: pointer, level: level, size: screen)
        let now = ZoomMath.picturePoint(forView: pointer, origin: origin, level: level)
        #expect(abs(now.x - anchor.x) < 1e-9 && abs(now.y - anchor.y) < 1e-9)
    }

    @Test func thePictureAlwaysCoversTheDisplay() {
        for level in [1.0, 1.25, 2, 5, 8] {
            for pointer in [CGPoint(x: -300, y: -300), CGPoint(x: 0, y: 0), CGPoint(x: 800, y: 500), CGPoint(x: 1600, y: 1000), CGPoint(x: 5000, y: 5000)] {
                let origin = ZoomMath.origin(pointer: pointer, level: level, size: screen)
                let frame = ZoomMath.pictureFrame(origin: origin, level: level, size: screen)
                #expect(frame.minX <= 0 && frame.minY <= 0 && frame.maxX >= screen.width - 1e-9 && frame.maxY >= screen.height - 1e-9, "level \(level) pointer \(pointer)")
            }
        }
        // An anchor near an edge cannot pull the picture off the display either.
        let o = ZoomMath.origin(keeping: CGPoint(x: 10, y: 10), at: CGPoint(x: 700, y: 700), level: 2, size: screen)
        #expect(o == CGPoint(x: 0, y: 0))
        let far = ZoomMath.origin(keeping: CGPoint(x: 1590, y: 990), at: CGPoint(x: 20, y: 20), level: 2, size: screen)
        #expect(far == CGPoint(x: -1600, y: -1000))
    }

    @Test func atOneTimesThePictureDoesNotMove() {
        #expect(ZoomMath.origin(pointer: CGPoint(x: 900, y: 40), level: 1, size: screen) == .zero)
        #expect(ZoomMath.visibleRect(origin: .zero, level: 1, size: screen) == CGRect(origin: .zero, size: screen))
    }

    @Test func theVisiblePartShrinksWithTheLevel() {
        let origin = ZoomMath.origin(pointer: CGPoint(x: 800, y: 500), level: 2, size: screen)
        let visible = ZoomMath.visibleRect(origin: origin, level: 2, size: screen)
        #expect(visible == CGRect(x: 400, y: 250, width: 800, height: 500))
        let back = ZoomMath.viewPoint(forPicture: CGPoint(x: 400, y: 250), origin: origin, level: 2)
        #expect(back == .zero)
    }

    @Test func wheelNotchesGatherTrackpadMovement() {
        var rest = 0.0
        #expect(ZoomMath.notches(delta: 1, precise: false, remainder: &rest) == 1)
        #expect(ZoomMath.notches(delta: -3, precise: false, remainder: &rest) == -3)
        #expect(ZoomMath.notches(delta: 0.2, precise: false, remainder: &rest) == 1)        // a tiny wheel click still counts
        #expect(ZoomMath.notches(delta: 0, precise: false, remainder: &rest) == 0)
        rest = 0
        #expect(ZoomMath.notches(delta: 3, precise: true, remainder: &rest) == 0)
        #expect(ZoomMath.notches(delta: 6, precise: true, remainder: &rest) == 1)
        #expect(abs(rest - 1) < 1e-9)
        #expect(ZoomMath.notches(delta: -20, precise: true, remainder: &rest) == -2)
    }

    // MARK: Drawing

    @Test func modifiersChooseTheShape() {
        #expect(DrawModifiers().kind == .freehand)
        #expect(DrawModifiers(shift: true).kind == .line)
        #expect(DrawModifiers(rectangleKey: true).kind == .rectangle)
        #expect(DrawModifiers(ellipseKey: true).kind == .ellipse)
        #expect(DrawModifiers(shift: true, rectangleKey: true).kind == .arrow)
        #expect(DrawModifiers(shift: true, ellipseKey: true).kind == .ellipse)
    }

    @Test func aFreehandDragKeepsEveryPoint() {
        var b = DrawingBoard()
        b.beginStroke(at: CGPoint(x: 10, y: 10), kind: .freehand)
        for i in 1...5 { b.extendStroke(to: CGPoint(x: 10 + i * 10, y: 10 + i * 5), kind: .freehand) }
        b.extendStroke(to: CGPoint(x: 60.2, y: 35.1), kind: .freehand)                       // too close to the last point to matter
        #expect(b.inProgress?.points.count == 6)
        #expect(run { b.endStroke() })
        guard case .stroke(let s)? = b.items.first else { Issue.record("no stroke"); return }
        #expect(s.kind == .freehand && s.points.count == 6 && s.colour == ZoomToolsSettings.defaultPenColor && s.width == 4 && !s.isHighlighter)
        #expect(b.inProgress == nil)
    }

    @Test func aClickMakesADotButAShapeNeedsALength() {
        var b = DrawingBoard()
        b.beginStroke(at: CGPoint(x: 5, y: 5), kind: .freehand)
        #expect(run { b.endStroke() } && b.items.count == 1)
        b.beginStroke(at: CGPoint(x: 5, y: 5), kind: .rectangle)
        b.extendStroke(to: CGPoint(x: 5.3, y: 5.2), kind: .rectangle)
        #expect(!run { b.endStroke() } && b.items.count == 1)
    }

    @Test func shapesAreMadeFromTheTwoDragPoints() {
        var b = DrawingBoard()
        let a = CGPoint(x: 100, y: 200), c = CGPoint(x: 40, y: 80)
        for kind in [DrawShapeKind.line, .rectangle, .ellipse, .arrow] {
            b.beginStroke(at: a, kind: kind)
            b.extendStroke(to: CGPoint(x: 70, y: 150), kind: kind)
            b.extendStroke(to: c, kind: kind)
            #expect(b.inProgress?.points == [a, c], "\(kind)")
            #expect(run { b.endStroke() })
        }
        #expect(b.items.count == 4)
        #expect(ShapeGeometry.rect(from: a, to: c) == CGRect(x: 40, y: 80, width: 60, height: 120))
        guard case .stroke(let arrow) = b.items[3] else { Issue.record("no arrow"); return }
        #expect(arrow.kind == .arrow && arrow.start == a && arrow.end == c)
        #expect(arrow.bounds.contains(CGRect(x: 40, y: 80, width: 60, height: 120)))
    }

    @Test func theShapeFollowsTheModifiersAsTheDragGoes() {
        var b = DrawingBoard()
        b.beginStroke(at: CGPoint(x: 0, y: 0), kind: .freehand)
        b.extendStroke(to: CGPoint(x: 10, y: 20), kind: .freehand)
        b.extendStroke(to: CGPoint(x: 30, y: 25), kind: .freehand)
        b.extendStroke(to: CGPoint(x: 50, y: 50), kind: .line)                                // Shift goes down: a straight line
        #expect(b.inProgress?.kind == .line && b.inProgress?.points == [CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 50)])
        b.extendStroke(to: CGPoint(x: 60, y: 55), kind: .freehand)                            // and up again: back to the path
        #expect(b.inProgress?.kind == .freehand && b.inProgress?.points.count == 5)
    }

    @Test func anArrowHeadPointsBackFromTheTip() {
        let head = ShapeGeometry.arrowHead(tail: CGPoint(x: 0, y: 0), tip: CGPoint(x: 100, y: 0), width: 4)
        #expect(head.left.x < 100 && head.right.x < 100)
        #expect(abs(head.left.y + head.right.y) < 1e-9 && head.left.y != head.right.y)
        let none = ShapeGeometry.arrowHead(tail: CGPoint(x: 5, y: 5), tip: CGPoint(x: 5, y: 5), width: 4)
        #expect(none.left == CGPoint(x: 5, y: 5) && none.right == none.left)
        // A short arrow keeps its head inside its own length.
        let short = ShapeGeometry.arrowHead(tail: CGPoint(x: 0, y: 0), tip: CGPoint(x: 10, y: 0), width: 20)
        #expect(ShapeGeometry.distance(short.left, CGPoint(x: 10, y: 0)) <= 10)
    }

    @Test func colourKeysSetThePenAndShiftMakesTheHighlighter() {
        var b = DrawingBoard(highlighterOpacity: 0.4)
        #expect(run { b.pressColourKey("g", shift: false) } && b.strokeColour == RGBA(DrawPalette.green.r, DrawPalette.green.g, DrawPalette.green.b, 1))
        #expect(run { b.pressColourKey("B", shift: false) } && b.strokeColour.b == DrawPalette.blue.b)
        #expect(run { b.pressColourKey("y", shift: true) })
        #expect(b.isHighlighter && b.strokeColour.a == 0.4 && b.strokeColour.r == DrawPalette.yellow.r)
        #expect(b.strokeWidth == 4 * DrawingBoard.highlighterWidthFactor)
        b.beginStroke(at: .zero, kind: .line); b.extendStroke(to: CGPoint(x: 50, y: 0), kind: .line); b.endStroke()
        guard case .stroke(let s)? = b.items.first else { Issue.record("no stroke"); return }
        #expect(s.isHighlighter && s.colour.a == 0.4)
        #expect(run { b.pressColourKey("r", shift: false) } && !b.isHighlighter && b.strokeColour.a == 1)
        #expect(!run { b.pressColourKey("z", shift: false) })
        for key in "rgboyp" { #expect(DrawPalette.colour(forKey: key) != nil) }
    }

    @Test func thePenWidthChangesAndStaysInRange() {
        var b = DrawingBoard(penWidth: 4)
        b.adjustWidth(by: 1); #expect(b.penWidth == 5)
        b.adjustWidth(by: -100); #expect(b.penWidth == 1)
        b.adjustWidth(by: 500); #expect(b.penWidth == 40)
        #expect(DrawingBoard(penWidth: 999).penWidth == 40 && DrawingBoard(penWidth: 0).penWidth == 1)
    }

    @Test func undoGoesBackOneAtATimeWithoutLimit() {
        var b = DrawingBoard()
        for i in 0..<60 {
            b.beginStroke(at: CGPoint(x: i, y: 0), kind: .line); b.extendStroke(to: CGPoint(x: i, y: 40), kind: .line); b.endStroke()
        }
        #expect(b.items.count == 60 && b.canUndo)
        for n in stride(from: 59, through: 0, by: -1) { #expect(run { b.undo() } && b.items.count == n) }
        #expect(!run { b.undo() } && b.isEmpty && !b.canUndo)
    }

    @Test func eraseClearsEverythingAndUndoBringsItBack() {
        var b = DrawingBoard()
        #expect(!run { b.eraseAll() })
        b.beginStroke(at: .zero, kind: .line); b.extendStroke(to: CGPoint(x: 50, y: 0), kind: .line); b.endStroke()
        b.beginText(at: CGPoint(x: 5, y: 5)); b.typeText("Hi"); b.commitText()
        #expect(b.items.count == 2 && run { b.eraseAll() } && b.isEmpty)
        #expect(run { b.undo() } && b.items.count == 2)
    }

    @Test func whiteboardAndBlackboardToggleAndSwap() {
        var b = DrawingBoard()
        #expect(b.backdrop == .picture)
        b.toggleBackdrop(.white); #expect(b.backdrop == .white)
        b.toggleBackdrop(.black); #expect(b.backdrop == .black)
        b.toggleBackdrop(.black); #expect(b.backdrop == .picture)
        b.toggleBackdrop(.white); b.toggleBackdrop(.white); #expect(b.backdrop == .picture)
    }

    @Test func textIsPlacedTypedAndKept() {
        var b = DrawingBoard(textSize: 40)
        b.pressColourKey("o", shift: false)
        b.beginText(at: CGPoint(x: 100, y: 120))
        b.typeText("Hello"); b.typeText(" there\n"); b.typeText("\u{7F}"); b.typeText("\u{F700}")
        #expect(b.pendingText?.text == "Hello there")
        b.deleteBackward(); b.deleteBackward()
        #expect(b.pendingText?.text == "Hello the")
        b.adjustTextSize(by: 10)
        #expect(b.pendingText?.size == 50 && b.textSize == 50)
        #expect(run { b.commitText() } && b.pendingText == nil)
        guard case .text(let note)? = b.items.first else { Issue.record("no text"); return }
        #expect(note.text == "Hello the" && note.origin == CGPoint(x: 100, y: 120) && note.size == 50)
        #expect(note.colour == RGBA(DrawPalette.orange.r, DrawPalette.orange.g, DrawPalette.orange.b, 1))
        #expect(run { b.undo() } && b.isEmpty)
    }

    @Test func emptyTextIsNotKeptAndANewClickKeepsTheOldText() {
        var b = DrawingBoard()
        b.beginText(at: .zero)
        #expect(!run { b.commitText() } && b.isEmpty)
        b.beginText(at: CGPoint(x: 1, y: 1)); b.typeText("one")
        b.beginText(at: CGPoint(x: 50, y: 50)); b.typeText("two")
        #expect(b.items.count == 1 && b.pendingText?.text == "two")
        b.beginStroke(at: .zero, kind: .freehand)                         // starting to draw keeps the typed text too
        #expect(b.items.count == 2 && b.pendingText == nil)
        var sizes = DrawingBoard(textSize: 20)
        sizes.adjustTextSize(by: -100); #expect(sizes.textSize == 12)
        sizes.adjustTextSize(by: 1000); #expect(sizes.textSize == 200)
    }

    @Test func aBoardStartsFromTheSettings() {
        var s = ZoomToolsSettings(); s.penColor = RGBA(0, 1, 0, 1); s.penWidth = 9; s.highlighterOpacity = 0.6; s.textSize = 70
        let b = DrawingBoard(settings: s)
        #expect(b.penColour == RGBA(0, 1, 0, 1) && b.penWidth == 9 && b.highlighterOpacity == 0.6 && b.textSize == 70)
    }

    @Test func resetForgetsEverything() {
        var b = DrawingBoard()
        b.beginStroke(at: .zero, kind: .line); b.extendStroke(to: CGPoint(x: 50, y: 0), kind: .line); b.endStroke()
        b.toggleBackdrop(.white)
        b.reset()
        #expect(b.isEmpty && !b.canUndo && b.backdrop == .picture && b.inProgress == nil)
    }

    // MARK: Break timer

    @Test func theBreakCountsDownAndExpires() {
        var t = BreakTimer()
        #expect(!t.isActive && t.phase == .idle)
        t.start(minutes: 10, at: 1000)
        #expect(t.phase == .running && t.remainingSeconds(at: 1000) == 600)
        #expect(t.display(at: 1000, showElapsed: true) == BreakTimer.Display(headline: "10:00", detail: nil))
        #expect(run { t.tick(at: 1001) } == .none && t.remainingSeconds(at: 1001) == 599)
        #expect(t.remainingSeconds(at: 1001.4) == 599 && t.remainingSeconds(at: 1599.2) == 1)
        #expect(run { t.tick(at: 1599.9) } == .none)
        #expect(run { t.tick(at: 1600) } == .expired && t.phase == .expired)
        #expect(run { t.tick(at: 1601) } == .none)                                         // told once
    }

    @Test func afterTheEndItCountsUp() {
        var t = BreakTimer()
        t.start(minutes: 1, at: 0)
        _ = t.tick(at: 60)
        #expect(t.display(at: 60, showElapsed: true) == BreakTimer.Display(headline: "Break over", detail: "+0:00"))
        #expect(t.display(at: 72.9, showElapsed: true).detail == "+0:12")
        #expect(t.display(at: 60 + 3725, showElapsed: true).detail == "+1:02:05")
        #expect(t.display(at: 100, showElapsed: false) == BreakTimer.Display(headline: "Break over", detail: nil))
        #expect(t.remainingSeconds(at: 100) == 0 && t.elapsedSeconds(at: 100) == 40)
    }

    @Test func aMinuteCanBeAddedOrTakenAway() {
        var t = BreakTimer()
        t.start(minutes: 5, at: 0)
        t.adjust(minutes: 1, at: 10)
        #expect(t.remainingSeconds(at: 10) == 350)
        t.adjust(minutes: -1, at: 10); t.adjust(minutes: -1, at: 10)
        #expect(t.remainingSeconds(at: 10) == 230)
        t.adjust(minutes: -10, at: 10)
        #expect(t.remainingSeconds(at: 10) == 1 && t.phase == .running)                // never below a second
        t.adjust(minutes: 1000, at: 10)
        #expect(t.remainingSeconds(at: 10) == 180 * 60)                                // never above three hours
    }

    @Test func adjustingDoesNothingWhenIdleOrOver() {
        var t = BreakTimer()
        t.adjust(minutes: 1, at: 0)
        #expect(t.phase == .idle)
        t.start(minutes: 1, at: 0); _ = t.tick(at: 61)
        t.adjust(minutes: 5, at: 61)
        #expect(t.phase == .expired)
    }

    @Test func startingAgainEndsItAndTheLengthIsKept() {
        var t = BreakTimer()
        #expect(run { t.startOrStop(minutes: 3, at: 0) } && t.isActive)
        #expect(!run { t.startOrStop(minutes: 3, at: 5) } && t.phase == .idle)
        #expect(run { t.startOrStop(minutes: 3, at: 9) } && t.remainingSeconds(at: 9) == 180)
        _ = t.tick(at: 200)                                                         // over
        #expect(!run { t.startOrStop(minutes: 3, at: 201) } && !t.isActive)                  // ending it, even after the end
        t.start(minutes: 0, at: 0); #expect(t.remainingSeconds(at: 0) == 60)
        t.start(minutes: 9999, at: 0); #expect(t.remainingSeconds(at: 0) == 180 * 60)
        t.stop(); #expect(t.remainingSeconds(at: 1) == 0 && t.display(at: 1, showElapsed: true).headline.isEmpty)
    }

    @Test func timesAreWrittenAsMinutesAndHours() {
        #expect(BreakTimer.format(seconds: 0) == "0:00" && BreakTimer.format(seconds: 59) == "0:59" && BreakTimer.format(seconds: 600) == "10:00")
        #expect(BreakTimer.format(seconds: 3600) == "1:00:00" && BreakTimer.format(seconds: 10800) == "3:00:00" && BreakTimer.format(seconds: -4) == "0:00")
    }

    // MARK: Automation and the button actions

    @Test func automationKnowsTheCommandsAndTheyAreSafe() {
        for id in ["zoom.show", "draw.show", "break.start", "break.stop"] { #expect(Automation.info(id)?.safety == .safe, "\(id)") }
        #expect(Automation.info("break.start")?.args == ["minutes"])
        #expect(Automation.linkMayRun(AutomationInvocation(command: "zoom.show"), allowAny: false))
        #expect(Automation.linkMayRun(AutomationInvocation(command: "break.start", args: ["minutes": .number(5)]), allowAny: false))
        #expect(Automation.fromURL(URL(string: "perch://break/start?minutes=5")!) == AutomationInvocation(command: "break.start", args: ["minutes": .number(5)]))
        #expect(Automation.fromURL(URL(string: "perch://draw/show")!)?.command == "draw.show")
    }

    @Test func theCommandLineFormsReadAsCommands() {
        #expect(Automation.fromArguments(["zoom", "show"]) == AutomationInvocation(command: "zoom.show"))
        #expect(Automation.fromArguments(["draw", "show"]) == AutomationInvocation(command: "draw.show"))
        #expect(Automation.fromArguments(["break", "start", "--minutes", "5"]) == AutomationInvocation(command: "break.start", args: ["minutes": .number(5)]))
        #expect(Automation.fromArguments(["break", "stop"]) == AutomationInvocation(command: "break.stop"))
    }

    @Test func breakMinutesAreChecked() {
        #expect(Automation.problem(with: AutomationInvocation(command: "break.start")) == nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "break.start", args: ["minutes": .number(5)])) == nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "break.start", args: ["minutes": .string("20")])) == nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "break.start", args: ["minutes": .number(0)])) != nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "break.start", args: ["minutes": .number(500)])) != nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "break.start", args: ["minutes": .string("soon")])) != nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "zoom.show")) == nil)
    }

    @Test func buttonActionsAreInTheCatalogue() {
        for id in ["zoomStill", "zoomDraw", "breakTimer"] {
            let entry = ActionCatalog.entry(id)
            #expect(entry != nil && entry?.category == .tools, "\(id)")
            #expect(entry?.spec != nil, "\(id)")
        }
    }
}
