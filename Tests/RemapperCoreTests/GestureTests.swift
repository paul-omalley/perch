import Foundation
import Testing
@testable import RemapperCore

@Suite("Gestures")
struct GestureTests {
    private func spec() -> GestureSpec {
        GestureSpec(threshold: 100, actions: [
            "tap": ActionSpec(.mouseClick, button: 3),
            "up": ActionSpec(.system, systemAction: "missionControl"),
            "right": ActionSpec(.shortcut, keyCode: 124, modifiers: ["control"]),
        ])
    }

    /// Feed movement in small steps, as the mouse reports it.
    private func roll(_ r: inout GestureRecognizer, dx: Double, dy: Double, steps: Int = 20) {
        for _ in 0..<steps { r.move(dx: dx / Double(steps), dy: dy / Double(steps)) }
    }

    @Test("A press with hardly any movement is a tap")
    func tap() {
        var r = GestureRecognizer(threshold: 100)
        roll(&r, dx: 10, dy: -8)
        #expect(r.outcome(for: spec()) == .tap(spec().tapAction))
        #expect(r.direction == nil)
    }

    @Test("Four clear swipes are recognised")
    func fourDirections() {
        for (dx, dy, d) in [(0.0, -150.0, GestureDirection.up), (0, 150, .down), (-150, 0, .left), (150, 0, .right)] {
            var r = GestureRecognizer(threshold: 100)
            roll(&r, dx: dx, dy: dy)
            #expect(r.direction == d)
        }
    }

    @Test("Up is negative y, because the screen's y grows downwards")
    func upIsNegative() {
        #expect(GestureRecognizer.direction(x: 0, y: -200, threshold: 100) == .up)
        #expect(GestureRecognizer.direction(x: 0, y: 200, threshold: 100) == .down)
    }

    @Test("A swipe fires the action for its direction")
    func swipeOutcome() {
        var r = GestureRecognizer(threshold: 100)
        roll(&r, dx: 0, dy: -180)
        #expect(r.outcome(for: spec()) == .swipe(.up, spec().action(for: .up)))
    }

    @Test("A swipe with no action assigned is recognised but does nothing")
    func unassignedSwipe() {
        var r = GestureRecognizer(threshold: 100)
        roll(&r, dx: -180, dy: 0)
        #expect(r.outcome(for: spec()) == .swipe(.left, nil))
        #expect(r.outcome(for: spec()).action == nil)
    }

    @Test("A diagonal is not decisive, so it cancels")
    func diagonalCancels() {
        var r = GestureRecognizer(threshold: 100)
        roll(&r, dx: 160, dy: -160)
        #expect(r.direction == nil)
        #expect(r.outcome(for: spec()) == .cancelled)     // not a tap: the ball moved a lot
    }

    @Test("Swiping out and rolling back cancels instead of firing")
    func outAndBack() {
        var r = GestureRecognizer(threshold: 100)
        roll(&r, dx: 0, dy: -150)
        roll(&r, dx: 0, dy: 150)
        #expect(r.outcome(for: spec()) == .cancelled)
    }

    @Test("move reports when the direction becomes decisive, once")
    func moveReportsTheChange() {
        var r = GestureRecognizer(threshold: 100)
        var changes = 0
        for _ in 0..<40 where r.move(dx: 0, dy: -5) { changes += 1 }
        #expect(changes == 1)
        #expect(r.direction == .up)
    }

    @Test("Rolling back out of a swipe clears the direction")
    func rollingBackClearsIt() {
        var r = GestureRecognizer(threshold: 100)
        roll(&r, dx: 0, dy: -150)
        #expect(r.direction == .up)
        var changed = false
        for _ in 0..<30 where r.move(dx: 0, dy: 5) { changed = true }
        #expect(changed)
        #expect(r.direction == nil)
    }

    @Test("Jitter below the threshold never registers a stroke")
    func jitter() {
        var r = GestureRecognizer(threshold: 100)
        for i in 0..<400 { r.move(dx: i % 2 == 0 ? 3 : -3, dy: i % 4 < 2 ? 2 : -2) }
        #expect(r.direction == nil)
    }

    @Test("A lower threshold needs less movement")
    func threshold() {
        var low = GestureRecognizer(threshold: 40)
        var high = GestureRecognizer(threshold: 200)
        roll(&low, dx: 60, dy: 0)
        roll(&high, dx: 60, dy: 0)
        #expect(low.direction == .right)
        #expect(high.direction == nil)
    }

    @Test("A gesture binding survives a row round trip")
    func rowRoundTrip() {
        var row = ButtonRow(actionID: ActionCatalog.gesture)
        row.gesture.threshold = 140
        row.gesture.freezePointer = false
        row.gesture.actions["up"] = ButtonRow(actionID: "missionControl")
        row.gesture.actions["tap"] = ButtonRow(actionID: "mouseBack")
        let binding = row.makeBinding(trigger: Trigger(.hidBit, 3))
        let back = ButtonRow(binding: binding)
        #expect(back.actionID == ActionCatalog.gesture)
        #expect(back.gesture.threshold == 140)
        #expect(!back.gesture.freezePointer)
        #expect(back.gesture.row("up").actionID == "missionControl")
        #expect(back.gesture.row("tap").actionID == "mouseBack")
        #expect(back.gesture.row("down").actionID == ActionCatalog.none)
    }

    @Test("A gesture binding survives the config file")
    func configRoundTrip() throws {
        var c = AppConfig(bindings: [])
        var row = ButtonRow(actionID: ActionCatalog.gesture)
        row.gesture.actions["right"] = ButtonRow(actionID: "spaceRight")
        c.setRow(row, for: Trigger(.hidBit, 3))
        let decoded = try ConfigStore.decode(ConfigStore.encode(c))
        #expect(decoded == c)
        #expect(decoded.row(for: Trigger(.hidBit, 3)).gesture.row("right").actionID == "spaceRight")
    }

    @Test("An older gesture file with missing fields still loads")
    func tolerantDecode() throws {
        let json = #"{"kind":"gesture","gesture":{"actions":{}}}"#
        let spec = try JSONDecoder().decode(ActionSpec.self, from: Data(json.utf8))
        #expect(spec.gesture?.threshold == 100)
        #expect(spec.gesture?.freezePointer == true)
    }

    @Test("A file saved with the old stroke patterns still loads, ignoring them")
    func oldSequencesAreIgnored() throws {
        let json = #"{"kind":"gesture","gesture":{"actions":{"up":{"kind":"system","systemAction":"missionControl"}},"sequences":[{"directions":["up","right"],"action":{"kind":"none"}}]}}"#
        let spec = try JSONDecoder().decode(ActionSpec.self, from: Data(json.utf8))
        #expect(spec.gesture?.action(for: .up)?.systemAction == "missionControl")
    }

    // MARK: Mouse style

    @Test("A style this build does not know falls back to ball, and the rest of the gesture is kept")
    func unknownStyleFallsBackToBall() throws {
        let json = #"{"threshold":150,"freezePointer":false,"showFeedback":false,"actions":{},"style":"wibble"}"#
        let spec = try JSONDecoder().decode(GestureSpec.self, from: Data(json.utf8))
        #expect(spec.style == .ball)
        #expect(spec.threshold == 150)
        #expect(!spec.freezePointer)
        #expect(try JSONDecoder().decode(GestureStyle.self, from: Data(#""mouse""#.utf8)) == .mouse)
    }

    @Test("A style that is not text at all (a number, null, an object) reads as ball, like an unknown word")
    func aNonTextStyleFallsBackToBall() throws {
        for style in ["3", "true", "null", "[]", #"{"a":1}"#, "1.5"] {
            let json = #"{"threshold":150,"freezePointer":false,"showFeedback":false,"actions":{},"style":\#(style)}"#
            let spec = try JSONDecoder().decode(GestureSpec.self, from: Data(json.utf8))
            #expect(spec.style == .ball, "style \(style)")
            #expect(spec.threshold == 150 && !spec.freezePointer, "style \(style) lost the rest of the gesture")
        }
        #expect(try JSONDecoder().decode(GestureStyle.self, from: Data("7".utf8)) == .ball)
    }

    @Test("A saved gesture with no style decodes as a ball gesture and keeps its settings")
    func oldGestureRowDecodesAsBall() throws {
        let json = #"{"kind":"gesture","gesture":{"threshold":140,"freezePointer":false,"showFeedback":true,"actions":{"up":{"kind":"system","systemAction":"missionControl"}}}}"#
        let spec = try JSONDecoder().decode(ActionSpec.self, from: Data(json.utf8))
        #expect(spec.gesture?.style == .ball)
        #expect(spec.gesture?.threshold == 140)
        #expect(spec.gesture?.freezePointer == false)
        #expect(spec.gesture?.showFeedback == true)
        #expect(spec.gesture?.action(for: .up)?.systemAction == "missionControl")
    }

    @Test("A ball gesture encodes with no style key, so older builds read it unchanged")
    func ballRowEncodesWithoutStyle() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(spec())
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("\"style\""))
        // An explicit ball is the same as the default.
        var explicit = spec()
        explicit.style = .ball
        #expect(try encoder.encode(explicit) == data)
    }

    @Test("A mouse gesture keeps its style through a round trip")
    func mouseRowRoundTrips() throws {
        let mouse = GestureSpec.mouseDefaults(preset: .media)
        let data = try JSONEncoder().encode(mouse)
        #expect(String(decoding: data, as: UTF8.self).contains("\"style\":\"mouse\""))
        let back = try JSONDecoder().decode(GestureSpec.self, from: data)
        #expect(back == mouse)
        #expect(back.style == .mouse)
        // And inside a whole config file.
        let c = AppConfig(bindings: [ButtonBinding(Trigger(.hidBit, 3), ActionSpec(.gesture, gesture: mouse))])
        let decoded = try ConfigStore.decode(ConfigStore.encode(c))
        #expect(decoded.bindings.first?.action.gesture?.style == .mouse)
    }

    @Test("Mouse defaults: 120 counts, pointer held still, no trail, the preset's actions")
    func mouseDefaults() {
        let m = GestureSpec.mouseDefaults()
        #expect(m.style == .mouse)
        #expect(m.threshold == 120)
        #expect(m.freezePointer)
        #expect(!m.showFeedback)
        #expect(m.actions == GesturePreset.windowNavigation.actions)
        #expect(GestureSpec.mouseDefaults(preset: .custom).actions.isEmpty)
    }

    @Test("A trackball behaves like a ball, anything else like a mouse")
    func naturalStyleFollowsTrackball() {
        #expect(GestureStyle.natural(isTrackball: true) == .ball)
        #expect(GestureStyle.natural(isTrackball: false) == .mouse)
    }
}
