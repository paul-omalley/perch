import Testing
import Foundation
@testable import RemapperCore

@Suite struct TeleprompterReloadTrackerTests {
    @Test func aTicketIsAcceptedWhileNothingElseWasOpened() {
        var tracker = ReloadTracker()
        let ticket = tracker.begin(scriptID: "a")
        #expect(tracker.accepts(ticket, openScriptID: "a"))
    }

    @Test func openingAnotherScriptMakesTheOldTicketStale() {
        var tracker = ReloadTracker()
        let first = tracker.begin(scriptID: "a")
        let second = tracker.begin(scriptID: "b")
        #expect(!tracker.accepts(first, openScriptID: "b"))
        #expect(tracker.accepts(second, openScriptID: "b"))
    }

    @Test func reopeningTheSameScriptAlsoMakesTheOldTicketStale() {
        var tracker = ReloadTracker()
        let first = tracker.begin(scriptID: "a")
        let second = tracker.begin(scriptID: "a")
        #expect(!tracker.accepts(first, openScriptID: "a"))
        #expect(tracker.accepts(second, openScriptID: "a"))
    }

    @Test func invalidatingMakesEveryTicketStale() {
        var tracker = ReloadTracker()
        let ticket = tracker.begin(scriptID: "a")
        tracker.invalidate()
        #expect(!tracker.accepts(ticket, openScriptID: "a"))
    }

    @Test func aTicketIsRefusedWhenTheOpenScriptIsNotItsScript() {
        var tracker = ReloadTracker()
        let ticket = tracker.begin(scriptID: "a")
        #expect(!tracker.accepts(ticket, openScriptID: "b"))
        #expect(!tracker.accepts(ticket, openScriptID: nil))
    }

    @Test func aTicketFromAnotherTrackerIsNotMistakenForOurs() {
        var one = ReloadTracker()
        var other = ReloadTracker()
        let ours = one.begin(scriptID: "a")
        _ = other.begin(scriptID: "a")
        _ = other.begin(scriptID: "a")
        #expect(one.accepts(ours, openScriptID: "a"))
    }
}
