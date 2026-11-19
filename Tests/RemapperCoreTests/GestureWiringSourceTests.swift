import Foundation
import Testing
@testable import RemapperCore

// The Mac app target cannot be imported by these tests, so the mouse gesture wiring in the engine is held to its source, the way
// ActionsRingWiringSourceTests holds the ring. They check what a refactor could quietly break: a mouse gesture without the trail
// runs on the continuous stepper, a ball gesture keeps its recogniser, the haptic tick goes through the same gate and play call
// the Actions Ring uses (and nothing new is sent to a mouse), and the stepper's clock starts at the press.

private func engineSource() throws -> String {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return try String(contentsOf: root.appendingPathComponent("Sources/TrackballRemapper/Engine.swift"), encoding: .utf8)
}

/// The gestures section: from its `// MARK: Gestures` to the next `// MARK`.
private func gesturesSection(_ source: String) throws -> String {
    let start = try #require(source.range(of: "// MARK: Gestures"), "the Gestures section is gone")
    let rest = source[start.upperBound...]
    let end = rest.range(of: "// MARK:")
    return String(end.map { rest[rest.startIndex..<$0.lowerBound] } ?? rest)
}

/// One function inside the section, from its signature to the next member at the same indent.
private func function(_ signature: String, in section: String) throws -> String {
    let start = try #require(section.range(of: signature), "\(signature) is not in the gestures section any more")
    let rest = section[start.upperBound...]
    let end = rest.range(of: #"\n    (?:private |fileprivate |static |final )*(?:func|var|let|// MARK)"#, options: .regularExpression)
    return String(end.map { rest[rest.startIndex..<$0.lowerBound] } ?? rest)
}

@Suite struct GestureWiringSourceTests {
    @Test func mouseStyleUsesTheStepper() throws {
        let section = try gesturesSection(engineSource())
        #expect(section.contains("GestureStepper"), "the gestures section no longer builds a GestureStepper")
        #expect(section.contains(".mouse"), "the gestures section no longer branches on the mouse style")
        #expect(try function("private func beginGesture(", in: section).contains("GestureStepper(threshold:"))
    }

    @Test func ballStyleStillUsesTheRecognizer() throws {
        let section = try gesturesSection(engineSource())
        #expect(try function("private func beginGesture(", in: section).contains("GestureRecognizer(threshold:"),
                "a ball gesture (and a mouse one with the trail) must still build its recogniser")
        #expect(try function("private func endGesture(", in: section).contains("recognizer.outcome(for:"))
    }

    @Test func tickIsGatedByTheHapticsRule() throws {
        let engine = try engineSource()
        let section = try gesturesSection(engine)
        // The gate is the one the ring's session is built with, and the play call is the ring's, so the Devices page switch and
        // the mouse's own report both apply and nothing new is sent to a mouse.
        #expect(section.contains("deviceHasHaptics?("), "the swipe tick no longer asks the haptics gate")
        #expect(section.contains("onRingTick?("), "the swipe tick no longer uses the ring's play call")
        #expect(!section.contains("onHaptic"), "the gesture section plays haptics through a path of its own")
        #expect(!section.contains("playHaptic("), "the gesture section plays haptics through a path of its own")
        let tick = try function("private func gestureTick(", in: section)
        let gate = try #require(tick.range(of: "deviceHasHaptics?("))
        let play = try #require(tick.range(of: "onRingTick?("))
        #expect(gate.lowerBound < play.lowerBound, "the tick must ask the gate before it plays")
        #expect(tick.contains("ActionsRingHaptics.hoverWaveform"), "the tick is no longer the ring's hover pattern")
    }

    @Test func motionStartsFromThePressTime() throws {
        let section = try gesturesSection(engineSource())
        #expect(try function("private func beginGesture(", in: section).contains("begin(at:"),
                "the stepper's settle window must start at the press")
    }

    @Test func aMouseGestureWithTheTrailStillSettles() throws {
        let section = try gesturesSection(engineSource())
        #expect(try function("private func gestureMoved(", in: section).contains("GestureStepper.defaultSettle"),
                "the recogniser path of a mouse gesture must drop the click's shift too")
    }

    @Test func aResetDropsTheStepper() throws {
        let engine = try engineSource()
        let start = try #require(engine.range(of: "func cancelEverything("))
        let rest = engine[start.upperBound...]
        let body = rest.range(of: "\n    // MARK").map { rest[rest.startIndex..<$0.lowerBound] } ?? rest
        #expect(body.contains("gestureStepper = nil"), "a reset leaves a stepper behind")
    }

    @Test func theStepperAndTheTickRunWhereTheMovementIsRead() throws {
        let moved = try function("private func gestureMoved(", in: gesturesSection(engineSource()))
        let step = try #require(moved.range(of: "stepper.move("), "gestureMoved no longer feeds the stepper")
        let tick = try #require(moved.range(of: "gestureTick()"), "gestureMoved no longer ticks when a swipe fires")
        #expect(step.lowerBound < tick.lowerBound, "the tick must follow the stepper's swipe, not come before it")
        // The tick sits with the fire, inside the branch that only runs when the stepper returned a direction.
        let guardDirection = try #require(moved.range(of: "guard let d = direction"), "a tick must only follow a swipe")
        #expect(step.lowerBound < guardDirection.lowerBound && guardDirection.lowerBound < tick.lowerBound)
    }

    @Test func aTapFiresOnlyWhenNothingFiredAndItWasATap() throws {
        let end = try function("private func endGesture(", in: gesturesSection(engineSource()))
        let fired = try #require(end.range(of: "stepper.hasFired"), "endGesture no longer checks whether a swipe already ran")
        let tap = try #require(end.range(of: "stepper.isTap(at:"), "endGesture no longer tests for a tap")
        let tapAction = try #require(end.range(of: "tapAction"), "endGesture no longer reads the tap action")
        let fire = try #require(end.range(of: "fire(action)", range: tap.upperBound..<end.endIndex), "endGesture no longer fires the tap action")
        #expect(fired.lowerBound < tap.lowerBound, "hasFired must be checked before the tap test, so a swipe never also taps")
        #expect(tap.lowerBound < tapAction.lowerBound && tapAction.lowerBound < fire.lowerBound, "the tap action is read and fired only inside the isTap branch")
    }
}
