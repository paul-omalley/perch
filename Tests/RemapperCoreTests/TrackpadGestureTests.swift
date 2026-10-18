import Foundation
import Testing
@testable import RemapperCore

/// Synthetic frames: fingers that go down, move in a straight line, and lift. No pad needed.
private struct Touch {
    var id: Int
    var from: (x: Double, y: Double)
    var to: (x: Double, y: Double)
    var down: Double
    var up: Double
    var size = 0.5

    init(_ id: Int, _ from: (Double, Double), to: (Double, Double)? = nil, down: Double = 0, up: Double, size: Double = 0.5) {
        self.id = id; self.from = from; self.to = to ?? from; self.down = down; self.up = up; self.size = size
    }
}

private func frames(_ touches: [Touch], step: Double = 0.008) -> [TrackpadFrame] {
    let end = (touches.map(\.up).max() ?? 0) + 0.1
    var out: [TrackpadFrame] = []
    var t = 0.0
    while t <= end {
        var fingers: [TrackpadFinger] = []
        for touch in touches {
            if t >= touch.down - 1e-9, t < touch.up - 1e-9 {
                let p = touch.up > touch.down ? (t - touch.down) / (touch.up - touch.down) : 0
                fingers.append(TrackpadFinger(id: touch.id, x: touch.from.x + (touch.to.x - touch.from.x) * p,
                                              y: touch.from.y + (touch.to.y - touch.from.y) * p,
                                              state: t < touch.down + step ? 3 : 4, size: touch.size))
            } else if t >= touch.up - 1e-9, t < touch.up + step {
                // The driver reports a lift as a "breaking" contact for a frame or two before it goes.
                fingers.append(TrackpadFinger(id: touch.id, x: touch.to.x, y: touch.to.y, state: 5, size: touch.size))
            }
        }
        out.append(TrackpadFrame(time: t, fingers: fingers))
        t += step
    }
    return out
}

private func run(_ touches: [Touch], settings: TrackpadGestureSettings = TrackpadGestureSettings()) -> [TrackpadGesture] {
    var r = TrackpadGestureRecognizer(settings: settings)
    return frames(touches).flatMap { r.process($0) }.map(\.gesture)
}

/// N fingers side by side in the middle of the pad, all moving by (dx, dy) over `duration`.
private func group(_ n: Int, dx: Double = 0, dy: Double = 0, duration: Double = 0.12, down: Double = 0, idBase: Int = 1) -> [Touch] {
    (0..<n).map { i in
        let x = 0.35 + 0.1 * Double(i), y = 0.5
        return Touch(idBase + i, (x, y), to: (x + dx, y + dy), down: down, up: down + duration)
    }
}

@Suite("Trackpad gestures")
struct TrackpadGestureTests {

    // MARK: Taps

    @Test("A quick tap with two fingers is a two-finger tap")
    func twoFingerTap() { #expect(run(group(2, duration: 0.08)) == [.twoFingerTap]) }

    @Test("A quick tap with three fingers is a three-finger tap")
    func threeFingerTap() { #expect(run(group(3, duration: 0.08)) == [.threeFingerTap]) }

    @Test("A quick tap with four fingers is a four-finger tap")
    func fourFingerTap() { #expect(run(group(4, duration: 0.08)) == [.fourFingerTap]) }

    @Test("A quick tap with five fingers is a five-finger tap")
    func fiveFingerTap() { #expect(run(group(5, duration: 0.08)) == [.fiveFingerTap]) }

    @Test("A tap fires when the last finger lifts, not before")
    func tapFiresOnRelease() {
        var r = TrackpadGestureRecognizer()
        var events: [TrackpadGestureEvent] = []
        for f in frames(group(3, duration: 0.1)) {
            events += r.process(f)
            if f.time < 0.1 { #expect(events.isEmpty) }
        }
        #expect(events.count == 1)
        #expect(events[0].time >= 0.1 && events[0].time < 0.12)
    }

    @Test("Fingers can lift a little apart and it is still one tap")
    func staggeredLift() {
        let touches = [Touch(1, (0.4, 0.5), up: 0.08), Touch(2, (0.5, 0.5), up: 0.11), Touch(3, (0.6, 0.5), up: 0.14)]
        #expect(run(touches) == [.threeFingerTap])
    }

    @Test("A touch that lasts too long is not a tap")
    func slowTap() { #expect(run(group(3, duration: 0.6)).isEmpty) }

    @Test("The tap time is a setting")
    func tapTimeSetting() {
        #expect(run(group(3, duration: 0.4), settings: TrackpadGestureSettings(tapTime: 0.5)) == [.threeFingerTap])
        #expect(run(group(3, duration: 0.2), settings: TrackpadGestureSettings(tapTime: 0.1)).isEmpty)
    }

    @Test("Fingers that move too far are not tapping")
    func tapWithMovement() { #expect(run(group(3, dx: 0.05, duration: 0.15)).isEmpty) }

    @Test("Fingers that land well apart in time are not a tap")
    func staggeredLanding() {
        let touches = [Touch(1, (0.4, 0.5), up: 0.2), Touch(2, (0.5, 0.5), down: 0.16, up: 0.2), Touch(3, (0.6, 0.5), down: 0.17, up: 0.2)]
        #expect(run(touches).isEmpty)
    }

    @Test("One finger tapped in the middle of the pad is left to macOS")
    func plainClickTap() { #expect(run([Touch(1, (0.5, 0.5), up: 0.07)]).isEmpty) }

    @Test("A hovering finger is not a touch")
    func hoverIgnored() {
        var r = TrackpadGestureRecognizer()
        let hover = TrackpadFrame(time: 0, fingers: [TrackpadFinger(id: 1, x: 0.5, y: 0.5, state: 2), TrackpadFinger(id: 2, x: 0.6, y: 0.5, state: 2)])
        #expect(r.process(hover).isEmpty)
        #expect(r.fingerCount == 0)
    }

    // MARK: Corner taps

    @Test("A tap in each corner is that corner's tap")
    func cornerTaps() {
        #expect(run([Touch(1, (0.05, 0.05), up: 0.07)]) == [.cornerTapBottomLeft])
        #expect(run([Touch(1, (0.95, 0.05), up: 0.07)]) == [.cornerTapBottomRight])
        #expect(run([Touch(1, (0.05, 0.95), up: 0.07)]) == [.cornerTapTopLeft])
        #expect(run([Touch(1, (0.95, 0.95), up: 0.07)]) == [.cornerTapTopRight])
    }

    @Test("A tap on an edge but not in a corner is not a corner tap")
    func edgeIsNotCorner() {
        #expect(run([Touch(1, (0.05, 0.5), up: 0.07)]).isEmpty)
        #expect(run([Touch(1, (0.5, 0.95), up: 0.07)]).isEmpty)
    }

    @Test("The corner size is a setting")
    func cornerSize() {
        let touch = [Touch(1, (0.3, 0.3), up: 0.07)]
        #expect(run(touch).isEmpty)
        #expect(run(touch, settings: TrackpadGestureSettings(cornerSize: 0.35)) == [.cornerTapBottomLeft])
        #expect(run([Touch(1, (0.1, 0.1), up: 0.07)], settings: TrackpadGestureSettings(cornerSize: 0.05)).isEmpty)
    }

    @Test("A slow drag out of a corner is not a tap")
    func slowDragFromCorner() { #expect(run([Touch(1, (0.05, 0.05), to: (0.3, 0.2), up: 0.6)]).isEmpty) }

    @Test("A short slide in a corner is not a tap")
    func slideInCorner() { #expect(run([Touch(1, (0.05, 0.05), to: (0.12, 0.05), up: 0.1)]).isEmpty) }

    @Test("Resting a finger in a corner for a while is not a tap")
    func restingInCorner() { #expect(run([Touch(1, (0.95, 0.05), up: 0.8)]).isEmpty) }

    @Test("A second finger turns a corner tap into something else")
    func cornerWithSecondFinger() {
        let touches = [Touch(1, (0.05, 0.05), up: 0.08), Touch(2, (0.5, 0.5), up: 0.08)]
        #expect(run(touches) == [.twoFingerTap])
    }

    // MARK: Swipes

    @Test("Three fingers swiped in each direction")
    func threeFingerSwipes() {
        #expect(run(group(3, dy: 0.25)) == [.threeFingerSwipeUp])
        #expect(run(group(3, dy: -0.25)) == [.threeFingerSwipeDown])
        #expect(run(group(3, dx: -0.25)) == [.threeFingerSwipeLeft])
        #expect(run(group(3, dx: 0.25)) == [.threeFingerSwipeRight])
    }

    @Test("Four fingers swiped in each direction")
    func fourFingerSwipes() {
        #expect(run(group(4, dy: 0.25)) == [.fourFingerSwipeUp])
        #expect(run(group(4, dy: -0.25)) == [.fourFingerSwipeDown])
        #expect(run(group(4, dx: -0.25)) == [.fourFingerSwipeLeft])
        #expect(run(group(4, dx: 0.25)) == [.fourFingerSwipeRight])
    }

    @Test("A swipe fires once, while the fingers are still moving, and not again")
    func swipeOnce() {
        var r = TrackpadGestureRecognizer()
        var fireTimes: [Double] = []
        for f in frames(group(3, dx: 0.6, duration: 0.5)) { fireTimes += r.process(f).map(\.time) }
        #expect(fireTimes.count == 1)
        #expect(fireTimes[0] < 0.3)      // well before the fingers lifted
    }

    @Test("Going back the other way in the same touch does not fire a second swipe")
    func swipeAndBack() {
        let out = (1...3).flatMap { i -> [Touch] in
            let x = 0.35 + 0.1 * Double(i - 1)
            // One finger's path in two legs: out to the right, then back again. The ids carry on across the legs.
            return [Touch(i, (x, 0.5), to: (x + 0.3, 0.5), down: 0, up: 0.2), Touch(i, (x + 0.3, 0.5), to: (x, 0.5), down: 0.2, up: 0.5)]
        }
        #expect(run(out) == [.threeFingerSwipeRight])
    }

    @Test("A short swipe does not fire")
    func shortSwipe() { #expect(run(group(3, dx: 0.07)).isEmpty) }

    @Test("The swipe distance is a setting")
    func swipeDistanceSetting() {
        #expect(run(group(3, dx: 0.07), settings: TrackpadGestureSettings(swipeDistance: 0.05)) == [.threeFingerSwipeRight])
        #expect(run(group(3, dx: 0.25), settings: TrackpadGestureSettings(swipeDistance: 0.4)).isEmpty)
    }

    @Test("A diagonal swipe that is not clearly one direction does not fire")
    func diagonal() { #expect(run(group(3, dx: 0.25, dy: 0.22)).isEmpty) }

    @Test("A mostly sideways swipe with a little drift still counts as sideways")
    func slightDrift() { #expect(run(group(3, dx: 0.3, dy: 0.06)) == [.threeFingerSwipeRight]) }

    @Test("Two fingers scrolling fire nothing, however far they go")
    func twoFingerScroll() {
        #expect(run(group(2, dy: 0.6, duration: 0.5)).isEmpty)
        #expect(run(group(2, dx: -0.6, duration: 0.5)).isEmpty)
    }

    @Test("Five fingers moving together are not a three or four finger swipe")
    func fiveFingerSwipe() { #expect(run(group(5, dx: 0.3)).isEmpty) }

    @Test("Fingers closing in on each other (a pinch) are not a swipe")
    func pinch() {
        let touches = [Touch(1, (0.2, 0.5), to: (0.45, 0.5), up: 0.3), Touch(2, (0.8, 0.5), to: (0.55, 0.5), up: 0.3),
                       Touch(3, (0.5, 0.15), to: (0.5, 0.45), up: 0.3)]
        #expect(run(touches).isEmpty)
    }

    @Test("A pinch where only one finger travels is not a swipe")
    func lopsidedPinch() {
        let touches = [Touch(1, (0.3, 0.5), to: (0.85, 0.5), up: 0.3), Touch(2, (0.5, 0.5), up: 0.3), Touch(3, (0.6, 0.5), up: 0.3)]
        #expect(run(touches).isEmpty)
    }

    @Test("Fingers spreading apart are not a swipe")
    func spread() {
        let touches = [Touch(1, (0.45, 0.5), to: (0.2, 0.5), up: 0.3), Touch(2, (0.55, 0.5), to: (0.8, 0.5), up: 0.3),
                       Touch(3, (0.5, 0.45), to: (0.5, 0.15), up: 0.3), Touch(4, (0.5, 0.55), to: (0.5, 0.85), up: 0.3)]
        #expect(run(touches).isEmpty)
    }

    @Test("Fingers landing a moment apart do not count their approach as a swipe")
    func lateFingerAnchors() {
        // The third finger lands 0.2 s after the others have travelled; only movement with all three down counts.
        let touches = [Touch(1, (0.3, 0.5), to: (0.45, 0.5), up: 0.2), Touch(2, (0.4, 0.5), to: (0.55, 0.5), up: 0.2),
                       Touch(3, (0.6, 0.5), to: (0.6, 0.5), down: 0.2, up: 0.3)]
        #expect(run(touches).isEmpty)
    }

    @Test("A swipe is not also a tap")
    func swipeIsNotTap() {
        // A swipe of 0.06 with a loose distance setting would otherwise also be quick enough to be a tap.
        let out = run(group(3, dx: 0.06, duration: 0.1), settings: TrackpadGestureSettings(tapTravel: 0.1, swipeDistance: 0.05))
        #expect(out == [.threeFingerSwipeRight])
    }

    // MARK: Palms

    @Test("A huge contact on its own is ignored")
    func palmAlone() {
        #expect(run([Touch(1, (0.5, 0.2), up: 0.07, size: 8)]).isEmpty)
        #expect(run([Touch(1, (0.05, 0.05), up: 0.07, size: 8)]).isEmpty)
    }

    @Test("A palm beside two fingers does not make it a three-finger tap")
    func palmBesideFingers() {
        let touches = [Touch(1, (0.4, 0.6), up: 0.08), Touch(2, (0.5, 0.6), up: 0.08), Touch(3, (0.5, 0.1), up: 0.08, size: 8)]
        #expect(run(touches) == [.twoFingerTap])
    }

    @Test("The palm size is a setting")
    func palmSetting() {
        let touch = [Touch(1, (0.05, 0.05), up: 0.07, size: 1.5)]
        #expect(run(touch) == [.cornerTapBottomLeft])
        #expect(run(touch, settings: TrackpadGestureSettings(palmSize: 1.0)).isEmpty)
    }

    @Test("The recogniser reports the finger count and the biggest contact")
    func liveReadout() {
        var r = TrackpadGestureRecognizer()
        _ = r.process(TrackpadFrame(time: 0, fingers: [TrackpadFinger(id: 1, x: 0.3, y: 0.5, size: 0.4), TrackpadFinger(id: 2, x: 0.5, y: 0.5, size: 9)]))
        #expect(r.fingerCount == 1)
        #expect(r.largestSize == 9)
        _ = r.process(TrackpadFrame(time: 0.01, fingers: []))
        #expect(r.fingerCount == 0)
    }

    // MARK: Debounce and reset

    @Test("Two taps in quick succession are one gesture")
    func debounce() {
        let touches = group(3, duration: 0.05) + group(3, duration: 0.05, down: 0.1, idBase: 11)
        #expect(run(touches) == [.threeFingerTap])
    }

    @Test("A second tap after the debounce is a second gesture")
    func afterDebounce() {
        let touches = group(3, duration: 0.05) + group(3, duration: 0.05, down: 0.6, idBase: 11)
        #expect(run(touches) == [.threeFingerTap, .threeFingerTap])
    }

    @Test("Different gestures are each their own event once the debounce has passed")
    func differentGestures() {
        let touches = group(2, duration: 0.05) + group(3, dx: 0.25, down: 0.5, idBase: 11)
        #expect(run(touches) == [.twoFingerTap, .threeFingerSwipeRight])
    }

    @Test("The debounce is a setting")
    func debounceSetting() {
        let touches = group(3, duration: 0.05) + group(3, duration: 0.05, down: 0.3, idBase: 11)
        #expect(run(touches, settings: TrackpadGestureSettings(debounce: 0.5)) == [.threeFingerTap])
        #expect(run(touches, settings: TrackpadGestureSettings(debounce: 0.1)) == [.threeFingerTap, .threeFingerTap])
    }

    @Test("Reset forgets a touch in progress")
    func reset() {
        var r = TrackpadGestureRecognizer()
        // A swipe, stopped part-way and reset: when the same fingers appear again they are a fresh touch, not a continuation.
        for f in frames(group(3, dx: 0.5, duration: 0.5)).prefix(10) { _ = r.process(f) }
        #expect(r.fingerCount == 3)
        r.reset()
        #expect(r.fingerCount == 0)
        #expect(frames(group(3, duration: 0.08)).flatMap { r.process($0) }.map(\.gesture) == [.threeFingerTap])
    }

    @Test("A clock that jumps back (the pad restarted) starts clean")
    func clockJumpsBack() {
        var r = TrackpadGestureRecognizer()
        for f in frames(group(3, duration: 0.5)).prefix(20) { _ = r.process(f) }
        let later = frames(group(3, duration: 0.08)).map { TrackpadFrame(time: $0.time - 5, fingers: $0.fingers) }
        #expect(later.flatMap { r.process($0) }.map(\.gesture) == [.threeFingerTap])
    }

    @Test("Frames with no touches change nothing")
    func idle() {
        var r = TrackpadGestureRecognizer()
        for i in 0..<100 { #expect(r.process(TrackpadFrame(time: Double(i) * 0.01, fingers: [])).isEmpty) }
    }

    // MARK: Gestures, settings and the config

    @Test("The numbers in the config file never change")
    func numbering() {
        #expect(TrackpadGesture.twoFingerTap.rawValue == 2 && TrackpadGesture.fiveFingerTap.rawValue == 5)
        #expect(TrackpadGesture.threeFingerSwipeUp.rawValue == 30 && TrackpadGesture.threeFingerSwipeRight.rawValue == 33)
        #expect(TrackpadGesture.fourFingerSwipeUp.rawValue == 40 && TrackpadGesture.fourFingerSwipeRight.rawValue == 43)
        #expect(TrackpadGesture.cornerTapBottomLeft.rawValue == 100 && TrackpadGesture.cornerTapTopRight.rawValue == 103)
        #expect(Set(TrackpadGesture.allCases.map(\.rawValue)).count == TrackpadGesture.allCases.count)
    }

    @Test("Each gesture knows its fingers, direction and corner")
    func gestureFacts() {
        #expect(TrackpadGesture.threeFingerSwipeLeft.fingerCount == 3)
        #expect(TrackpadGesture.fourFingerSwipeUp.fingerCount == 4)
        #expect(TrackpadGesture.threeFingerSwipeLeft.swipeDirection == .left)
        #expect(TrackpadGesture.fourFingerSwipeDown.swipeDirection == .down)
        #expect(TrackpadGesture.fiveFingerTap.fingerCount == 5)
        #expect(TrackpadGesture.cornerTapTopLeft.corner == .topLeft && TrackpadGesture.cornerTapTopLeft.fingerCount == 1)
        #expect(TrackpadGesture.threeFingerTap.swipeDirection == nil && TrackpadGesture.threeFingerTap.corner == nil)
        #expect(TrackpadGesture.allCases.allSatisfy { !$0.title.isEmpty })
        #expect(Set(TrackpadGesture.allCases.map(\.title)).count == TrackpadGesture.allCases.count)
        #expect(TrackpadGesture.swipe(fingers: 5, .up) == nil && TrackpadGesture.tap(fingers: 1) == nil)
    }

    @Test("A gesture round-trips through its config trigger")
    func triggerRoundTrip() {
        for g in TrackpadGesture.allCases { #expect(TrackpadGesture(trigger: g.trigger) == g) }
        #expect(TrackpadGesture(trigger: Trigger(.hidBit, 3)) == nil)
        #expect(TrackpadGesture(trigger: Trigger(.gesture, 77)) == nil)
    }

    @Test("A gesture trigger is written as kind gesture with its number")
    func triggerJSON() throws {
        let json = try JSONEncoder().encode(Trigger(.gesture, 32))
        let object = try #require(JSONSerialization.jsonObject(with: json) as? [String: Any])
        #expect(object["kind"] as? String == "gesture")
        #expect(object["value"] as? Int == 32)
        #expect(try JSONDecoder().decode(Trigger.self, from: json) == Trigger(.gesture, 32))
    }

    @Test("Settings load from a file that has only some of them")
    func settingsDecode() throws {
        let partial = try JSONDecoder().decode(TrackpadGestureSettings.self, from: Data(#"{"tapTime":0.4,"future":1}"#.utf8))
        #expect(partial.tapTime == 0.4)
        #expect(partial.swipeDistance == TrackpadGestureSettings().swipeDistance)
        let empty = try JSONDecoder().decode(TrackpadGestureSettings.self, from: Data("{}".utf8))
        #expect(empty == TrackpadGestureSettings())
        #expect(TrackpadGestureSettings().tapTime == 0.25 && TrackpadGestureSettings().tapTravel == 0.03)
        #expect(TrackpadGestureSettings().swipeDistance == 0.12 && TrackpadGestureSettings().cornerSize == 0.18)
    }

    @Test("Trackpad settings are kept with the device settings, and only when changed")
    func settingsInConfig() throws {
        var c = AppConfig(bindings: [])
        #expect(c.trackpadSettings == TrackpadGestureSettings())
        #expect(c.deviceSettings[DeviceKind.trackpad.rawValue] == nil)
        c.trackpadSettings.swipeDistance = 0.2
        #expect(c.trackpadSettings.swipeDistance == 0.2)
        let back = try ConfigStore.decode(ConfigStore.encode(c))
        #expect(back.trackpadSettings.swipeDistance == 0.2)
        c.trackpadSettings = TrackpadGestureSettings()
        #expect(c.deviceSettings[DeviceKind.trackpad.rawValue] == nil)      // back to defaults: nothing stored
    }

    @Test("Changing trackpad settings never counts as a change to a device's hardware")
    func notHardware() {
        var s = DeviceSettings()
        s.trackpad = TrackpadGestureSettings(tapTime: 0.3)
        #expect(s.hardwareSettings.isEmpty)
        let changed = DeviceSettings.devicesNeedingHardwareUpdate(from: [:], to: [DeviceKind.trackpad.rawValue: s])
        #expect(changed.isEmpty)
    }

    @Test("The trackpad is a device that is not one of the mice")
    func trackpadDevice() {
        #expect(DeviceKind.trackpad.rawValue == "trackpad")
        #expect(DeviceKind.trackpad.title == "Trackpad")
        #expect(DeviceKind.trackpad.isTrackpad && DeviceKind.trackpad.isBuiltIn)
        #expect(!DeviceKind.allCases.contains(.trackpad))
        #expect(!DeviceKind.trackpad.usesStandardButtons && !DeviceKind.trackpad.isLogitech && !DeviceKind.trackpad.isKeyboard)
    }

    // MARK: Bindings, scopes, passthrough

    private func binding(_ g: TrackpadGesture, key: Int) -> ButtonBinding { ButtonBinding(g.trigger, ActionSpec(.shortcut, keyCode: key)) }

    @Test("A gesture binding is found in the Trackpad scope, and in no other device's")
    func bindingScopes() {
        var c = AppConfig(bindings: [])
        c.setRow(ButtonRow(actionID: "missionControl"), for: TrackpadGesture.threeFingerTap.trigger, in: BindingScope(device: .trackpad))
        #expect(c.trackpadBinding(for: .threeFingerTap, app: nil)?.action.systemAction == "missionControl")
        #expect(c.resolved(device: .istPro, app: nil).binding(for: TrackpadGesture.threeFingerTap.trigger) == nil)
        #expect(c.trackpadBinding(for: .fourFingerTap, app: nil) == nil)       // no binding: nothing happens
        #expect(c.boundTrackpadGestures == [.threeFingerTap])
    }

    @Test("An app's trackpad profile beats the trackpad's own")
    func appOverride() {
        var c = AppConfig(bindings: [])
        let tap = TrackpadGesture.threeFingerTap.trigger
        c.setRow(ButtonRow(actionID: "missionControl"), for: tap, in: BindingScope(device: .trackpad))
        c.setRow(ButtonRow(actionID: "copy"), for: tap, in: BindingScope(device: .trackpad, app: "com.apple.Safari"))
        #expect(c.trackpadBinding(for: .threeFingerTap, app: "com.apple.Safari")?.action.keyCode == 8)
        #expect(c.trackpadBinding(for: .threeFingerTap, app: "com.other")?.action.systemAction == "missionControl")
        #expect(c.trackpadBinding(for: .threeFingerTap, app: nil)?.action.systemAction == "missionControl")
    }

    @Test("A passthrough in an app leaves the gesture alone there")
    func passthrough() {
        var c = AppConfig(bindings: [])
        let tap = TrackpadGesture.threeFingerTap.trigger
        c.setRow(ButtonRow(actionID: "missionControl"), for: tap, in: BindingScope(device: .trackpad))
        c.setRow(ButtonRow(actionID: ControlDefaults.actionID(for: tap)), for: tap, in: BindingScope(device: .trackpad, app: "com.figma"))
        #expect(c.trackpadBinding(for: .threeFingerTap, app: "com.figma") == nil)
        #expect(c.trackpadBinding(for: .threeFingerTap, app: "com.other") != nil)
        #expect(c.boundTrackpadGestures == [.threeFingerTap])
    }

    @Test("Nothing is bound until a gesture has an action")
    func nothingBound() {
        var c = AppConfig(bindings: [])
        #expect(c.boundTrackpadGestures.isEmpty)
        c.setOwnBindings([ButtonBinding(TrackpadGesture.fourFingerTap.trigger, ActionSpec(.passthrough))], in: BindingScope(device: .trackpad, app: "com.x"))
        #expect(c.boundTrackpadGestures.isEmpty)
        c.setOwnBindings([binding(.cornerTapTopLeft, key: 12)], in: BindingScope(device: .trackpad))
        #expect(c.boundTrackpadGestures == [.cornerTapTopLeft])
    }

    @Test("A trackpad binding survives a save and load, as kind gesture")
    func configRoundTrip() throws {
        var c = AppConfig(bindings: [])
        c.setOwnBindings([binding(.threeFingerSwipeLeft, key: 123)], in: BindingScope(device: .trackpad))
        let data = try ConfigStore.encode(c)
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text.contains("\"gesture\"") && text.contains("\"trackpad\""))
        #expect(try ConfigStore.decode(data) == c)
    }

    // MARK: macOS's own gestures

    @Test("A bound three-finger swipe overlaps macOS's when macOS has it on")
    func systemOverlap() {
        let bound: Set<TrackpadGesture> = [.threeFingerSwipeLeft]
        #expect(TrackpadSystemGestures.conflicts(bound: bound, settings: ["TrackpadThreeFingerHorizSwipeGesture": 2]).count == 1)
        #expect(TrackpadSystemGestures.conflicts(bound: bound, settings: ["TrackpadThreeFingerHorizSwipeGesture": 0]).isEmpty)
        #expect(TrackpadSystemGestures.conflicts(bound: bound, settings: [:]).isEmpty)
        // A swipe the Mac does not use for that finger count is no overlap.
        #expect(TrackpadSystemGestures.conflicts(bound: [.threeFingerSwipeUp], settings: ["TrackpadThreeFingerHorizSwipeGesture": 2]).isEmpty)
    }

    @Test("Four-finger swipes, taps and drags are checked against their own settings")
    func systemOverlapOthers() {
        #expect(TrackpadSystemGestures.conflicts(bound: [.fourFingerSwipeRight], settings: ["TrackpadFourFingerHorizSwipeGesture": 2]).count == 1)
        #expect(TrackpadSystemGestures.conflicts(bound: [.fourFingerSwipeUp], settings: ["TrackpadFourFingerVertSwipeGesture": 2]).count == 1)
        // macOS set to three fingers still answers to four, so a four-finger swipe overlaps with it too (seen on a real Mac).
        #expect(TrackpadSystemGestures.conflicts(bound: [.fourFingerSwipeUp], settings: ["TrackpadThreeFingerVertSwipeGesture": 2]).count == 1)
        #expect(TrackpadSystemGestures.conflicts(bound: [.fourFingerSwipeLeft], settings: ["TrackpadThreeFingerHorizSwipeGesture": 2]).count == 1)
        #expect(TrackpadSystemGestures.conflicts(bound: [.fourFingerSwipeUp], settings: [:]).isEmpty)
        #expect(TrackpadSystemGestures.conflicts(bound: [.threeFingerTap], settings: ["TrackpadThreeFingerTapGesture": 2]).count == 1)
        #expect(TrackpadSystemGestures.conflicts(bound: [.twoFingerTap], settings: ["TrackpadRightClick": 1]).count == 1)
        #expect(TrackpadSystemGestures.conflicts(bound: [.cornerTapBottomRight], settings: ["TrackpadCornerSecondaryClick": 2]).count == 1)
        #expect(TrackpadSystemGestures.conflicts(bound: [.cornerTapTopRight], settings: ["TrackpadCornerSecondaryClick": 2]).isEmpty)
        #expect(TrackpadSystemGestures.conflicts(bound: [.threeFingerSwipeUp], settings: ["TrackpadThreeFingerDrag": 1]).count == 1)
        #expect(TrackpadSystemGestures.conflicts(bound: [], settings: Dictionary(uniqueKeysWithValues: TrackpadSystemGestures.preferenceKeys.map { ($0, 1) })).isEmpty)
    }
}
