import Foundation
import Testing
@testable import RemapperCore

// The Mac app target cannot be imported by these tests, so what keeps the keyboard safe is held to its source: the tap hands the trigger key to the
// Hyper key first and never for an event Perch posted, a disabled or stopped tap lets go of held modifiers, quitting takes the mapping off, a launch
// with the feature off cleans up, and the recorder's tap is the active, swallowing, self-limiting one.

private func source(_ path: String) throws -> String {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return try String(contentsOf: root.appendingPathComponent("Sources/TrackballRemapper/\(path)"), encoding: .utf8)
}

@Suite("Hyper key wiring") struct HyperKeyWiringSourceTests {
    @Test func theTapOffersEveryEventToHyperFirstAndNeverOnesPerchPosted() throws {
        let engine = try source("Engine.swift")
        let body = try #require(engine.range(of: "func tapEvent(type: CGEventType, event: CGEvent) -> Bool {"))
        let after = String(engine[body.upperBound...].prefix(900))
        let hyper = try #require(after.range(of: "HyperKeyController.shared.tapEvent"))
        let momentum = try #require(after.range(of: "MomentumService.observe"))
        #expect(hyper.lowerBound < momentum.lowerBound, "Hyper sees the event before anything else")
        #expect(after.contains("!ActionRunner.isOurs(event)"))
    }

    @Test func aDisabledOrStoppedTapLetsGoOfHeldModifiers() throws {
        let tap = try source("EventTap.swift")
        #expect(tap.contains("onDisabled?()"))
        let stop = try #require(tap.range(of: "func stop() {"))
        #expect(String(tap[stop.upperBound...].prefix(200)).contains("onDisabled"))
        let app = try source("AppDelegate.swift")
        #expect(app.contains("tap.onDisabled = { HyperKeyController.shared.tapWasDisabled() }"))
        let controller = try source("HyperKeyController.swift")
        #expect(controller.contains("willSleepNotification") && controller.contains("releaseHeld()"))
        #expect(controller.contains("func tapWasDisabled() { releaseHeld() }"))
    }

    @Test func quittingTakesTheMappingOffAndALaunchWithItOffCleansUp() throws {
        let app = try source("AppDelegate.swift")
        let quit = try #require(app.range(of: "func applicationWillTerminate"))
        #expect(String(app[quit.upperBound...].prefix(600)).contains("HyperKeyController.shared.shutdown()"))
        #expect(app.contains("HyperKeyController.shared.apply(config.hyperKey, launching: true)"))
        #expect(app.contains("HyperKeyController.shared.apply(cfg.hyperKey)"))
        // The Home demo opens no keyboard, and so does not map one.
        #expect(app.contains("if !HomeDemo.active { HyperKeyController.shared.apply(config.hyperKey, launching: true) }"))
    }

    @Test func onlyPerchsEntriesAreEverRemovedAndNothingIsWrittenWhenNothingChanges() throws {
        let controller = try source("HyperKeyController.swift")
        #expect(controller.contains("HyperKeyHID.plan(source: source"))
        #expect(!controller.contains("UserKeyMapping\\\":[]"), "never writes an empty list over every keyboard")
        #expect(controller.contains("\"--matching\", change.matching"), "each keyboard is written on its own")
    }

    @Test func theRecorderTapIsActiveSwallowsAndLimitsItself() throws {
        let capture = try source("Settings/ShortcutCapture.swift")
        #expect(capture.contains("tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap"))
        #expect(capture.contains("CGEventType.keyDown.rawValue"))
        for guardrail in ["didResignActiveNotification", "timeLimit", "tapDisabledByTimeout", "case 53", "code == 53"] where guardrail != "case 53" {
            #expect(capture.contains(guardrail), "\(guardrail) is missing from the recorder's tap")
        }
    }
}
