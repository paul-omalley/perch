import Foundation
import Testing
@testable import RemapperCore

@Suite("Hyper key machine") struct HyperKeyMachineTests {
    @Test func theTriggerGoingDownHoldsTheModifiersAndNeverReachesApps() {
        var m = HyperKeyMachine(tapAction: .nothing)
        #expect(!m.isHeld)
        #expect(m.handle(.triggerDown) == [.swallow, .modifiersDown])
        #expect(m.isHeld)
    }

    @Test func aRepeatOfTheHeldTriggerDoesNothingMoreAndNeverLeaks() {
        var m = HyperKeyMachine(tapAction: .escape)
        _ = m.handle(.triggerDown)
        #expect(m.handle(.triggerDown) == [.swallow])
        #expect(m.handle(.triggerDown) == [.swallow])
        #expect(m.isHeld)
        // The repeats did not make it a chord: the release is still a tap.
        #expect(m.handle(.triggerUp) == [.swallow, .modifiersUp, .tapEscape])
    }

    @Test func releasingLetsGoOfTheModifiers() {
        var m = HyperKeyMachine(tapAction: .nothing)
        _ = m.handle(.triggerDown)
        #expect(m.handle(.triggerUp) == [.swallow, .modifiersUp])
        #expect(!m.isHeld)
    }

    @Test func tappedAloneItPressesEscapeOnlyWhenThatIsSet() {
        var escape = HyperKeyMachine(tapAction: .escape)
        _ = escape.handle(.triggerDown)
        // The modifiers come up before the Escape, so it is a plain Escape.
        #expect(escape.handle(.triggerUp) == [.swallow, .modifiersUp, .tapEscape])
        var nothing = HyperKeyMachine(tapAction: .nothing)
        _ = nothing.handle(.triggerDown)
        #expect(nothing.handle(.triggerUp) == [.swallow, .modifiersUp])
    }

    @Test func anotherKeyWhileHeldMakesItAChordNotATap() {
        var m = HyperKeyMachine(tapAction: .escape)
        _ = m.handle(.triggerDown)
        #expect(m.handle(.otherKeyDown) == [], "the other key is not swallowed")
        #expect(m.handle(.otherKeyUp) == [])
        #expect(m.handle(.triggerUp) == [.swallow, .modifiersUp], "no Escape after a chord")
        // The next press starts afresh.
        _ = m.handle(.triggerDown)
        #expect(m.handle(.triggerUp) == [.swallow, .modifiersUp, .tapEscape])
    }

    @Test func aKeyBeforeHyperIsNotUseOfHyper() {
        var m = HyperKeyMachine(tapAction: .escape)
        #expect(m.handle(.otherKeyDown) == [])
        _ = m.handle(.triggerDown)
        #expect(m.handle(.triggerUp) == [.swallow, .modifiersUp, .tapEscape])
    }

    @Test func aKeyUpWhileHeldDoesNotCountAsUse() {
        // A key that was already down when Hyper went down comes up: that is not a chord.
        var m = HyperKeyMachine(tapAction: .escape)
        _ = m.handle(.triggerDown)
        _ = m.handle(.otherKeyUp)
        #expect(m.handle(.triggerUp) == [.swallow, .modifiersUp, .tapEscape])
    }

    @Test func resetLetsGoOfAHeldHyperAndForgetsIt() {
        var m = HyperKeyMachine(tapAction: .escape)
        _ = m.handle(.triggerDown)
        #expect(m.handle(.reset) == [.modifiersUp])
        #expect(!m.isHeld)
        // The real release that comes later is just swallowed: no second release of the modifiers, no Escape.
        #expect(m.handle(.triggerUp) == [.swallow])
        #expect(m.handle(.reset) == [])
    }

    @Test func resetWhenIdleDoesNothing() {
        var m = HyperKeyMachine(tapAction: .nothing)
        #expect(m.handle(.reset) == [])
        #expect(!m.isHeld)
    }

    @Test func aReleaseWhenIdleIsOnlySwallowed() {
        var m = HyperKeyMachine(tapAction: .escape)
        #expect(m.handle(.triggerUp) == [.swallow])
        #expect(!m.isHeld)
    }

    @Test func theTapActionCanChangeBetweenPresses() {
        var m = HyperKeyMachine(tapAction: .nothing)
        _ = m.handle(.triggerDown)
        _ = m.handle(.triggerUp)
        m.tapAction = .escape
        _ = m.handle(.triggerDown)
        #expect(m.handle(.triggerUp).contains(.tapEscape))
    }
}
