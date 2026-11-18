import Foundation
import Testing
@testable import RemapperCore

// The snackbar queue with a fake clock: one at a time, first in first out, a message with the same id takes the place of the one before,
// each times out, an action dismisses it and is handed back (so Undo survives), and the clock can be paused.

private final class Counter: @unchecked Sendable { var n = 0 }

@Suite("Snackbar queue") struct SnackbarQueueTests {
    private func item(_ id: String, _ message: String? = nil, duration: SnackbarDuration = .short, action: SnackbarAction? = nil) -> SnackbarItem {
        SnackbarItem(id: id, message: message ?? id, action: action, duration: duration)
    }

    // MARK: Order

    @Test func theFirstMessageShowsAtOnceAndTheRestWaitInOrder() {
        var q = SnackbarQueue()
        #expect(q.isEmpty && q.current == nil && q.nextWake == nil)
        q.enqueue(item("a"), now: 0)
        q.enqueue(item("b"), now: 0)
        q.enqueue(item("c"), now: 0)
        #expect(q.current?.item.id == "a")
        #expect(q.waiting.map(\.id) == ["b", "c"])
    }

    @Test func messagesShowFirstInFirstOutAsEachTimesOut() {
        var q = SnackbarQueue()
        for id in ["a", "b", "c"] { q.enqueue(item(id), now: 0) }
        var shown: [String] = [q.current!.item.id]
        var now = 0.0
        while let wake = q.nextWake {
            now = wake
            let out = q.advance(to: now)
            #expect(out.count == 1 && out[0].reason == .timeout)
            if let c = q.current { shown.append(c.item.id) }
        }
        #expect(shown == ["a", "b", "c"])
        #expect(q.isEmpty)
        #expect(now == 12, "three short snackbars, 4 seconds each, run back to back")
    }

    // MARK: Same id

    @Test func aMessageWithTheIdOfTheOneShowingReplacesItAndRestartsTheClock() {
        var q = SnackbarQueue()
        q.enqueue(item("sync", "Syncing"), now: 0)
        let first = q.current!.serial
        let out = q.enqueue(item("sync", "Synced"), now: 3)
        #expect(out == [SnackbarOutcome(id: "sync", reason: .replaced)])
        #expect(q.current?.item.message == "Synced" && q.current?.serial != first)
        #expect(q.current?.deadline == 7, "four seconds from the replacement, not from the first")
        #expect(q.waiting.isEmpty)
    }

    @Test func aMessageWithTheIdOfAWaitingOneTakesItsPlaceInLine() {
        var q = SnackbarQueue()
        q.enqueue(item("a"), now: 0)
        q.enqueue(item("b", "first b"), now: 0)
        q.enqueue(item("c"), now: 0)
        q.enqueue(item("b", "second b"), now: 0)
        #expect(q.waiting.map(\.id) == ["b", "c"])
        #expect(q.waiting.first?.message == "second b")
    }

    @Test func presentingInterruptsTheOneShowingButKeepsTheLine() {
        var q = SnackbarQueue()
        q.enqueue(item("a"), now: 0)
        q.enqueue(item("b"), now: 0)
        let out = q.present(item("now"), now: 1)
        #expect(out == [SnackbarOutcome(id: "a", reason: .replaced)])
        #expect(q.current?.item.id == "now" && q.waiting.map(\.id) == ["b"])
        // Presenting an id that is waiting drops the waiting one.
        q.present(item("b", "urgent b"), now: 2)
        #expect(q.current?.item.id == "b" && q.waiting.isEmpty)
    }

    // MARK: Duration

    @Test func durationsAreTheOfficialOnes() {
        #expect(SnackbarDuration.short.timeout(assistiveTechnology: false) == 4)
        #expect(SnackbarDuration.long.timeout(assistiveTechnology: false) == 10)
        #expect(SnackbarDuration.indefinite.timeout(assistiveTechnology: false) == nil)
        #expect(SnackbarDuration.seconds(2.5).timeout(assistiveTechnology: false) == 2.5)
        #expect(SnackbarDuration.seconds(.nan).timeout(assistiveTechnology: false) == 10, "not a number is the long duration")
        #expect(SnackbarDuration.seconds(-3).timeout(assistiveTechnology: false) == 0)
    }

    @Test func aScreenReaderDoublesTheTimeAndNeverGoesUnderTenSeconds() {
        #expect(SnackbarDuration.short.timeout(assistiveTechnology: true) == 10)
        #expect(SnackbarDuration.long.timeout(assistiveTechnology: true) == 20)
        #expect(SnackbarDuration.seconds(2.5).timeout(assistiveTechnology: true) == 10)
        #expect(SnackbarDuration.seconds(10).timeout(assistiveTechnology: true) == 20)
        #expect(SnackbarDuration.indefinite.timeout(assistiveTechnology: true) == nil)
    }

    @Test func aSnackbarWithAnActionStaysUntilDealtWithByDefault() {
        #expect(SnackbarDuration.standard(hasAction: true) == .indefinite && SnackbarDuration.standard(hasAction: false) == .short)
        let withAction = SnackbarItem(id: "x", message: "Deleted", action: .undo {})
        #expect(withAction.duration == .indefinite)
        #expect(SnackbarItem(id: "y", message: "Saved").duration == .short)
        // An explicit duration is kept.
        #expect(SnackbarItem(id: "z", message: "Deleted", action: .undo {}, duration: .seconds(10)).duration == .seconds(10))
    }

    @Test func aSnackbarLeavesAtItsDeadlineAndNotBefore() {
        var q = SnackbarQueue()
        q.enqueue(item("a", duration: .seconds(2.5)), now: 10)
        #expect(q.nextWake == 12.5)
        #expect(q.advance(to: 12.4).isEmpty && q.current != nil)
        #expect(q.advance(to: 12.5) == [SnackbarOutcome(id: "a", reason: .timeout)] && q.current == nil)
    }

    @Test func anIndefiniteSnackbarNeverTimesOut() {
        var q = SnackbarQueue()
        q.enqueue(item("a", duration: .indefinite), now: 0)
        #expect(q.nextWake == nil)
        #expect(q.advance(to: 1_000_000).isEmpty && q.current?.item.id == "a")
    }

    @Test func aWaitingMessageStartsItsTimeWhenItShowsNotWhenItWasQueued() {
        var q = SnackbarQueue()
        q.enqueue(item("a"), now: 0)
        q.enqueue(item("b"), now: 1)
        // Nobody called advance until long after: b still gets its full time from when it shows.
        q.advance(to: 100)
        #expect(q.current?.item.id == "b" && q.current?.deadline == 104)
    }

    @Test func aScreenReaderQueueUsesTheLongerTimes() {
        var q = SnackbarQueue(assistiveTechnology: true)
        q.enqueue(item("a"), now: 0)
        #expect(q.nextWake == 10)
    }

    // MARK: Action

    @Test func theActionDismissesTheSnackbarAndIsHandedBack() {
        let ran = Counter()
        var q = SnackbarQueue()
        q.enqueue(item("deleted", "Deleted Coding", action: .undo { ran.n += 1 }), now: 0)
        q.enqueue(item("next"), now: 0)
        let result = q.performAction(now: 2)
        #expect(result.outcomes == [SnackbarOutcome(id: "deleted", reason: .action)])
        #expect(q.current?.item.id == "next", "the next one shows")
        #expect(ran.n == 0, "the queue hands the action back; the caller runs it")
        result.action?.handler()
        #expect(ran.n == 1)
    }

    @Test func theUndoHookIsPreservedWhateverTheQueueDoes() {
        let ran = Counter()
        var q = SnackbarQueue()
        q.enqueue(item("a"), now: 0)
        q.enqueue(item("undo", action: .undo { ran.n += 1 }), now: 0)
        q.enqueue(item("c"), now: 0)
        // It waits behind "a", is promoted when "a" times out, and is still an Undo with its closure.
        q.advance(to: 4)
        #expect(q.current?.item.id == "undo")
        let action = q.current?.item.action
        #expect(action?.isUndo == true && action?.title == "Undo")
        let used = q.performAction(now: 5).action
        used?.handler()
        #expect(ran.n == 1 && used?.isUndo == true)
        #expect(q.current?.item.id == "c")
    }

    @Test func usingTheActionOfASnackbarWithoutOneChangesNothing() {
        var q = SnackbarQueue()
        q.enqueue(item("a"), now: 0)
        let result = q.performAction(now: 1)
        #expect(result.action == nil && result.outcomes.isEmpty && q.current?.item.id == "a")
        var empty = SnackbarQueue()
        #expect(empty.performAction(now: 0).action == nil)
    }

    @Test func anActionAfterTheTimeIsUpDoesNotUndoSomethingThatHasLeft() {
        let ran = Counter()
        var q = SnackbarQueue()
        q.enqueue(item("u", duration: .seconds(5), action: .undo { ran.n += 1 }), now: 0)
        let result = q.performAction(now: 6)
        #expect(result.action == nil, "the snackbar had already timed out")
        #expect(result.outcomes == [SnackbarOutcome(id: "u", reason: .timeout)])
        #expect(ran.n == 0)
    }

    // MARK: Dismiss, remove, pause

    @Test func dismissingTheCurrentOneShowsTheNext() {
        var q = SnackbarQueue()
        q.enqueue(item("a"), now: 0)
        q.enqueue(item("b"), now: 0)
        #expect(q.dismissCurrent(now: 1) == [SnackbarOutcome(id: "a", reason: .dismissed)])
        #expect(q.current?.item.id == "b" && q.current?.deadline == 5)
        q.dismissCurrent(now: 2)
        #expect(q.isEmpty)
        #expect(q.dismissCurrent(now: 3).isEmpty)
    }

    @Test func removingAMessageTakesItOutWhereverItIs() {
        var q = SnackbarQueue()
        for id in ["a", "b", "c"] { q.enqueue(item(id), now: 0) }
        q.remove(id: "b", now: 0)
        #expect(q.waiting.map(\.id) == ["c"])
        #expect(q.remove(id: "a", now: 1) == [SnackbarOutcome(id: "a", reason: .cleared)])
        #expect(q.current?.item.id == "c")
        #expect(q.removeAll(now: 2) == [SnackbarOutcome(id: "c", reason: .cleared)] && q.isEmpty)
    }

    @Test func pausingStopsTheClockAndResumingGivesBackTheTimeLeft() {
        var q = SnackbarQueue()
        q.enqueue(item("a"), now: 0)
        q.pause(now: 1)
        #expect(q.nextWake == nil)
        #expect(q.advance(to: 500).isEmpty && q.current != nil, "paused for a long time, still here")
        q.resume(now: 11)
        #expect(q.current?.deadline == 14, "three seconds were left at the pause")
        #expect(q.advance(to: 13.9).isEmpty)
        #expect(q.advance(to: 14).count == 1)
    }

    @Test func pausingTwiceOrResumingWithoutAPauseChangesNothing() {
        var q = SnackbarQueue()
        q.enqueue(item("a"), now: 0)
        q.resume(now: 5)
        #expect(q.current?.deadline == 4)
        q.pause(now: 1); q.pause(now: 2)
        q.resume(now: 3)
        #expect(q.current?.deadline == 6, "paused from 1, resumed at 3: two seconds added")
    }

    @Test func aTimeThatGoesBackwardsDoesNotMoveTheDeadlineEarlier() {
        var q = SnackbarQueue()
        q.enqueue(item("a"), now: 0)
        q.pause(now: 5)       // already past its deadline: it times out first
        #expect(q.current == nil)
        q.enqueue(item("b"), now: 10)
        q.pause(now: 11)
        q.resume(now: 9)
        #expect(q.current?.deadline == 14)
    }

    // MARK: Holding the clock (pointer or keyboard focus)

    @Test func theClockIsHeldWhileEitherThePointerOrKeyboardFocusIsOnTheSnackbar() {
        var hold = SnackbarHold()
        #expect(!hold.isHeld)
        hold.setFocusInside(true)
        #expect(hold.isHeld, "keyboard focus on a button holds it")
        hold.setPointerInside(true)
        hold.setFocusInside(false)
        #expect(hold.isHeld, "the pointer still does")
        hold.setPointerInside(false)
        #expect(!hold.isHeld)
        hold.setPointerInside(true); hold.setFocusInside(true); hold.reset()
        #expect(!hold.isHeld)
    }

    @Test func aSnackbarWithKeyboardFocusDoesNotTimeOutAndGetsItsTimeBackWhenFocusLeaves() {
        var q = SnackbarQueue()
        var hold = SnackbarHold()
        func sync(_ now: TimeInterval) { q.setHeld(hold.isHeld, now: now) }
        q.enqueue(item("undo", duration: .seconds(4), action: .undo {}), now: 0)
        hold.setFocusInside(true); sync(3)                 // Tab reaches Undo with one second left
        #expect(q.advance(to: 100).isEmpty && q.current != nil, "a minute and a half later it is still there")
        hold.setPointerInside(true); sync(100)             // the pointer arrives as well: still held, nothing double counted
        hold.setFocusInside(false); sync(101)              // focus leaves, the pointer is still on it
        #expect(q.advance(to: 200).isEmpty && q.current != nil)
        hold.setPointerInside(false); sync(200)
        #expect(q.current?.deadline == 201, "the one second that was left starts again when the last hold lets go")
        #expect(q.advance(to: 200.9).isEmpty)
        #expect(q.advance(to: 201).count == 1 && q.current == nil)
    }

    @Test func theHoldStartsClearWheneverADifferentSnackbarShows() {
        // Focus is on Undo of "a" (held), then each way the one showing can change without its view saying focus left.
        func heldQueue(_ q: inout SnackbarQueue, _ hold: inout SnackbarHold) {
            q.enqueue(item("a", action: .undo {}), now: 0)
            q.enqueue(item("b"), now: 0)
            hold.setFocusInside(true); q.setHeld(hold.isHeld, now: 1)
        }
        func change(_ run: (inout SnackbarQueue) -> Void) -> (SnackbarQueue, SnackbarHold) {
            var q = SnackbarQueue(), hold = SnackbarHold()
            heldQueue(&q, &hold)
            let before = q.current?.serial
            run(&q)
            hold.showingChanged(from: before, to: q.current?.serial)
            return (q, hold)
        }
        // The queued one takes over when the held one is dismissed, acted on, removed, cleared or interrupted by present.
        for (name, run) in [("dismiss", { (q: inout SnackbarQueue) in q.dismissCurrent(now: 2) }),
                            ("action", { (q: inout SnackbarQueue) in _ = q.performAction(now: 2) }),
                            ("remove", { (q: inout SnackbarQueue) in q.remove(id: "a", now: 2) }),
                            ("present", { (q: inout SnackbarQueue) in q.present(item("urgent"), now: 2) }),
                            ("same id", { (q: inout SnackbarQueue) in q.enqueue(item("a", "again"), now: 2) })] as [(String, (inout SnackbarQueue) -> Void)] {
            let (q, hold) = change(run)
            #expect(!hold.isHeld && !hold.focusInside && !hold.pointerInside, "\(name): the new snackbar is not held by the old one's focus")
            #expect(q.current?.pausedAt == nil, "\(name): and its clock is running")
        }
        // The queue emptied: nothing is held either.
        let (_, cleared) = change { $0.removeAll(now: 2) }
        #expect(!cleared.isHeld, "the queue emptied")
        // The same snackbar still showing keeps its hold (a redraw, a hover callback).
        var q = SnackbarQueue(), hold = SnackbarHold()
        heldQueue(&q, &hold)
        let serial = q.current?.serial
        hold.setPointerInside(true); q.setHeld(hold.isHeld, now: 2)
        hold.showingChanged(from: serial, to: q.current?.serial)
        #expect(hold.isHeld && hold.focusInside && hold.pointerInside)
        // Nothing showing before and after: nothing to clear and nothing breaks.
        var idle = SnackbarHold()
        idle.showingChanged(from: nil, to: nil)
        #expect(!idle.isHeld)
    }

    @Test func aSnackbarThatReplacesAHeldOneCanTimeOutAfterAHover() {
        // The reported bug end to end with the queue and hold: focus on Undo of "a", "b" takes over, then a hover on "b" starts and ends.
        var q = SnackbarQueue()
        var hold = SnackbarHold()
        q.enqueue(item("a", action: .undo {}), now: 0)
        q.enqueue(item("b"), now: 0)
        hold.setFocusInside(true); q.setHeld(hold.isHeld, now: 1)
        let before = q.current?.serial
        q.dismissCurrent(now: 2)                                   // Escape on "a": the view goes, no focus-left callback
        hold.showingChanged(from: before, to: q.current?.serial)
        #expect(q.current?.item.id == "b")
        hold.setPointerInside(true); q.setHeld(hold.isHeld, now: 3)
        hold.setPointerInside(false); q.setHeld(hold.isHeld, now: 4)
        #expect(!hold.isHeld, "without the reset focusInside would still be true here")
        #expect(q.current?.pausedAt == nil)
        #expect(q.advance(to: 100).count == 1 && q.current == nil, "b times out")
    }

    // MARK: Words

    @Test func theAnnouncementSaysHowLongAnUndoLasts() {
        let undo = SnackbarItem(id: "u", message: "Deleted Coding", action: .undo {}, duration: .seconds(10))
        #expect(undo.announcement(assistiveTechnology: false) == "Deleted Coding. Undo is available for 10 seconds.")
        #expect(undo.announcement(assistiveTechnology: true) == "Deleted Coding. Undo is available for 20 seconds.")
        #expect(SnackbarItem(id: "s", message: "Backed up").announcement(assistiveTechnology: false) == "Backed up")
        let open = SnackbarItem(id: "o", message: "Offline", action: SnackbarAction(title: "Retry") {})
        #expect(open.announcement(assistiveTechnology: false) == "Offline. Retry is available.")
    }

    // MARK: Official numbers

    @Test func theContainerSizesAreTheOfficialOnes() {
        typealias M = MaterialSnackbarMetrics
        #expect(M.singleLineHeight == 48 && M.twoLineHeight == 68 && M.iconSize == 24 && M.maxWidth == 600)
        #expect(M.corner == .extraSmall && M.elevation == MaterialElevation.points(level: 3))
        #expect(M.container == .inverseSurface && M.message == .inverseOnSurface && M.action == .inversePrimary)
        #expect(M.messageRole == .bodyMedium && M.actionTextRole == .labelLarge)
    }

    @Test func anActionCalledUndoIsAnUndoWhateverWayItWasOffered() {
        #expect(SnackbarAction.isUndoTitle("Undo"))
        #expect(SnackbarAction(title: "Undo", isUndo: true) {}.isUndo && SnackbarAction.undo {}.title == "Undo")
        #expect(!SnackbarAction.isUndoTitle("Show") && !SnackbarAction.isUndoTitle("undo") && !SnackbarAction.isUndoTitle(nil))
    }
}
