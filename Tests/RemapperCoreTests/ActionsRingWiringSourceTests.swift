import Foundation
import Testing
@testable import RemapperCore

// The Mac app target cannot be imported by these tests, so the Actions Ring wiring in the engine and the app delegate is held to
// its source, the way HIDPPSourceTests holds the Logitech files. They check the ordering and reachability rules that a refactor
// could quietly break: the ring closes on a reset, the event tap never swallows an event because of the ring, the window goes
// before the action runs, the last pointer position is read before the ring is released, and a slot's private text stays hidden.

private func appSource(_ path: String) throws -> String {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return try String(contentsOf: root.appendingPathComponent("Sources/TrackballRemapper/\(path)"), encoding: .utf8)
}

/// The text from the first `signature` to the next line that starts a sibling declaration at the same indent (a `func`, `var`, `// MARK`,
/// or the closing brace of the type). Good enough to look inside one function.
private func body(of signature: String, in source: String) throws -> Substring {
    let start = try #require(source.range(of: signature), "\(signature) is not in the source any more")
    let rest = source[start.upperBound...]
    let end = rest.range(of: #"\n    (?:private |fileprivate |@discardableResult |static |final |override )*(?:func|var|let|// MARK)"#, options: .regularExpression)
    return end.map { rest[rest.startIndex..<$0.lowerBound] } ?? rest
}

private func before(_ first: String, _ second: String, in text: Substring, _ message: String) {
    guard let a = text.range(of: first), let b = text.range(of: second) else {
        Issue.record("\(message): could not find \(first) and \(second)")
        return
    }
    #expect(a.lowerBound < b.lowerBound, "\(message)")
}

@Suite struct ActionsRingWiringSourceTests {
    @Test func aResetClosesTheRing() throws {
        let engine = try appSource("Engine.swift")
        #expect(try body(of: "func cancelEverything(", in: engine).contains("closeRing("), "cancelEverything no longer closes an open ring")
    }

    @Test func theEventTapNeverSwallowsAnEventBecauseOfTheRing() throws {
        let engine = try appSource("Engine.swift")
        let ringLines = engine.split(separator: "\n").filter { $0.contains("ringHold.isOpen") && $0.contains("Engine.isMove(type)") }
        #expect(ringLines.count == 1, "the tap's ring line has changed shape; found \(ringLines.count)")
        for line in ringLines {
            #expect(!line.contains("return"), "the tap's ring line returns, which could swallow an unrelated event: \(line)")
            #expect(line.contains("ringMoved(to:"))
        }
        // The line is inside tapEvent, before the early returns that follow it, so every pointer move is seen.
        let tap = try body(of: "func tapEvent(", in: engine)
        before("ringMoved(to:", "return false", in: tap, "the ring must watch moves before any early return in the tap")
    }

    @Test func releasingTheRingClosesTheWindowBeforeTheActionRuns() throws {
        let engine = try appSource("Engine.swift")
        let end = try body(of: "private func endRing(", in: engine)
        before("onRingChanged?(nil)", "fire(", in: end, "the ring window must go before the slot's action runs")
    }

    @Test func theLastPointerPositionIsReadBeforeTheRingIsReleased() throws {
        let engine = try appSource("Engine.swift")
        let end = try body(of: "private func endRing(", in: engine)
        before("ringMoved(to: NSEvent.mouseLocation)", "ringHold.release(", in: end, "the slot is chosen from where the pointer is at release")
    }

    @Test func switchingProbeModeResetsTheEngine() throws {
        let app = try appSource("AppDelegate.swift")
        #expect(try body(of: "private func setProbing(", in: app).contains("engine.cancelEverything()"),
                "probe mode no longer cancels a held ring and everything else")
    }

    @Test func theRingWindowWordsGoThroughThePrivacyFilter() throws {
        let app = try appSource("AppDelegate.swift")
        let line = try #require(app.range(of: "ringOverlay.words = "), "AppDelegate no longer sets the ring window's words")
        let setter = app[line.upperBound...].prefix(400)
        #expect(setter.contains("ActionsRingSlotWords.words(for:"), "the ring window's words skip ActionsRingSlotWords, so typed text, a command or a path could be drawn")
        // The overlay's own default goes through it too.
        let overlay = try appSource("Overlay/ActionsRingOverlay.swift")
        let dflt = try #require(overlay.range(of: "var words:"))
        #expect(overlay[dflt.upperBound...].prefix(200).contains("ActionsRingSlotWords.words(for:"))
    }

    @Test func deletingAMacroCountsEveryPlaceItIsUsed() throws {
        // The counts the settings page and the automation API show come from AppConfig.bindingCount(forMacro:), which looks inside ring
        // slots; the host must not count bindings on its own.
        let host = try appSource("Automation/V2/Modules/MacrosHostModule.swift")
        #expect(host.components(separatedBy: "bindingCount(forMacro:").count - 1 >= 2, "MacrosHostModule no longer asks AppConfig.bindingCount(forMacro:) for both counts")
        #expect(!host.contains(".bindings.filter") && !host.contains("profiles.flatMap"), "MacrosHostModule counts bindings itself, so it would miss ring slots")
        let page = try appSource("Settings/MacrosPage.swift")
        #expect(page.contains("bindingCount(forMacro:"))
    }
}
