import Foundation
import Testing
@testable import RemapperCore

@Suite struct HapticRulesTests {
    @Test func onlyTheFourMomentsExist() {
        #expect(Set(HapticMoment.allCases) == [.snapToStep, .snapToDefault, .commandCompleted, .undo])
    }

    @Test func landingOnAValueIsFirmerThanFinishingACommand() {
        #expect(HapticRules.feel(for: .snapToStep) == .snap)
        #expect(HapticRules.feel(for: .snapToDefault) == .snap)
        #expect(HapticRules.feel(for: .commandCompleted) == .tick)
        #expect(HapticRules.feel(for: .undo) == .tick)
    }

    @Test func offMeansNeverAndOnMeansOncePerBurst() {
        let now = Date()
        #expect(!HapticRules.shouldFire(enabled: false, lastFired: nil, now: now))
        #expect(HapticRules.shouldFire(enabled: true, lastFired: nil, now: now))
        #expect(!HapticRules.shouldFire(enabled: true, lastFired: now.addingTimeInterval(-0.05), now: now))
        #expect(HapticRules.shouldFire(enabled: true, lastFired: now.addingTimeInterval(-0.2), now: now))
    }

    @Test func itIsOnByDefaultUnderAStableKey() {
        #expect(HapticRules.defaultEnabled)
        #expect(HapticRules.defaultsKey == "hapticFeedback")
    }

    @Test func arrivingAtTheDefaultNeedsToHaveBeenElsewhere() {
        #expect(HapticRules.arrivedAtDefault(old: 50, new: 40, default: 40))
        #expect(!HapticRules.arrivedAtDefault(old: 40, new: 40, default: 40))      // nudged but unchanged: nothing
        #expect(!HapticRules.arrivedAtDefault(old: 40, new: 45, default: 40))      // leaving it: nothing
        #expect(!HapticRules.arrivedAtDefault(old: 30, new: 35, default: 40))      // passing nothing: nothing
    }

    @Test func aTypedValueThatHadToMoveIsASnap() {
        #expect(HapticRules.snappedToStep(typed: 1234, landed: 1200))
        #expect(!HapticRules.snappedToStep(typed: 1200, landed: 1200))
    }

    @Test func aCommandCompletesWhenTheSwitchFlips() {
        #expect(HapticRules.completed(wasOn: false, isOn: true))
        #expect(HapticRules.completed(wasOn: true, isOn: false))
        #expect(!HapticRules.completed(wasOn: true, isOn: true))
    }

    /// The settings sliders (native and Material) tap once on arriving within half a step of the default, never while staying there or with no default.
    @Test func settingsSlidersTapOnArrivingAtTheirDefault() {
        #expect(HapticRules.sliderArrivedAtDefault(old: 40, new: 50, default: 50, step: 5))
        #expect(HapticRules.sliderArrivedAtDefault(old: 40, new: 51, default: 50, step: 5))          // within half a step
        #expect(!HapticRules.sliderArrivedAtDefault(old: 50, new: 51, default: 50, step: 5))         // already there
        #expect(!HapticRules.sliderArrivedAtDefault(old: 40, new: 45, default: 50, step: 5))         // a step short
        #expect(!HapticRules.sliderArrivedAtDefault(old: 40, new: 50, default: nil, step: 5))        // no default given
        #expect(HapticRules.sliderArrivedAtDefault(old: 0.2, new: 0.30, default: 0.3, step: 0.05))
    }
}
