import Foundation
import Testing
@testable import RemapperCore

struct CursorEffectsTests {
    @Test func aConfigWithoutARingStillLoadsWithTheDefaults() throws {
        // A file written before the ring existed: today's default config with the new keys taken out.
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(AppConfig.default)) as? [String: Any])
        json.removeValue(forKey: "ring")
        var effects = try #require(json["effects"] as? [String: Any])
        effects.removeValue(forKey: "magnifierShape"); effects.removeValue(forKey: "magnifierScrollZoom")
        json["effects"] = effects
        let c = try JSONDecoder().decode(AppConfig.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(c.ring == RingSettings() && !c.ring.alwaysOn)
        #expect(c.effects.magnifierShape == .circle && !c.effects.magnifierScrollZoom)
    }

    @Test func theRingSurvivesAWriteAndRead() throws {
        var c = AppConfig.default
        c.ring.alwaysOn = true; c.ring.diameter = 80; c.ring.hide = .whenResting
        c.effects.magnifierShape = .roundedSquare
        let back = try JSONDecoder().decode(AppConfig.self, from: JSONEncoder().encode(c))
        #expect(back.ring.alwaysOn && back.ring.diameter == 80 && back.ring.hide == .whenResting)
        #expect(back.effects.magnifierShape == .roundedSquare)
    }

    @Test func theDefaultEffectsDoNotListTheRing() {
        #expect(!EffectSettings().selected.contains(.ring))          // so an older build can still read a fresh config
    }

    @Test func handEditedValuesAreHeldInRange() {
        var r = RingSettings(); r.diameter = 5000; r.thickness = -3; r.fill = 9; r.opacity = 0; r.pressedScale = 5; r.glow = 900; r.magnifierScale = 1000
        let c = r.clamped
        #expect(c.diameter == 400 && c.thickness == 0.5 && c.fill == 0.5 && c.opacity == 0.1 && c.pressedScale == 1 && c.glow == 60 && c.magnifierScale == 8)
    }

    @Test func theRingHidesWhenAskedTo() {
        var r = RingSettings(opacity: 0.9)
        #expect(r.alpha(sinceMove: 0) == 0.9 && r.alpha(sinceMove: 100) == 0.9)               // never hides
        r.hide = .whenResting
        #expect(r.alpha(sinceMove: 0.2) == 0.9 && r.alpha(sinceMove: 1) == 0)
        r.hide = .whenMoving
        #expect(r.alpha(sinceMove: 0.1) == 0 && r.alpha(sinceMove: 0.5) == 0.9)
    }

    @Test func aClickTiltsTheSideThatWasPressed() {
        #expect(RingSettings.tilt(left: true, right: false) < 0)
        #expect(RingSettings.tilt(left: false, right: true) > 0)
        #expect(RingSettings.tilt(left: true, right: true) == 0 && RingSettings.tilt(left: false, right: false) == 0)
    }

    @Test func theRingPulsesToGetAttentionOnlyWhenAsked() {
        #expect(AttentionBehavior.never.interval == nil)
        #expect(AttentionBehavior.often.interval! < AttentionBehavior.sometimes.interval!)
        #expect(RingSettings().magnifierScrollZoom == .withShift)           // so two-finger scrolling still scrolls
    }

    @Test func eachMagnifierKeyHasItsOwnCodeAndMask() {
        #expect(Set(MagnifierKey.allCases.map(\.keyCode)).count == MagnifierKey.allCases.count)
        #expect(Set(MagnifierKey.allCases.map(\.deviceMask)).count == MagnifierKey.allCases.count)
        #expect(MagnifierKey.optionRight.keyCode == 61 && MagnifierKey.optionLeft.keyCode == 58)
    }

    @Test func aRingFileFromTheEarlierBuildStillLoads() throws {
        let old = #"{"alwaysOn":true,"diameter":56,"thickness":3.5,"idleSeconds":4,"idleOpacity":0.2,"pressedScale":0.7}"#
        let r = try JSONDecoder().decode(RingSettings.self, from: Data(old.utf8))
        #expect(r.alwaysOn && r.diameter == 56 && r.pressedScale == 0.7 && r.shape == .circle && r.hide == .never)
    }

    @Test func scrollingChangesTheZoomAndStaysInRange() {
        #expect(Magnification.adjusted(2, steps: 1) > 2 && Magnification.adjusted(2, steps: -1) < 2)
        #expect(Magnification.adjusted(2, steps: 0) == 2)
        #expect(Magnification.adjusted(7.9, steps: 20) == 8)
        #expect(Magnification.adjusted(1.3, steps: -20) == 1.25)
    }

    @Test func aValueGlidesToItsTarget() {
        var v = EasedValue(1, duration: 0.2)
        v.move(to: 3, at: 10)
        #expect(v.value(at: 10) == 1)
        #expect(v.value(at: 10.1) > 1 && v.value(at: 10.1) < 3)
        #expect(v.value(at: 10.2) == 3 && v.value(at: 99) == 3)
        v.move(to: 2, at: 10.1)                                        // retargeted part way: starts from where it was
        #expect(abs(v.value(at: 10.1) - (1 + 2 * (1 - pow(0.5, 3)))) < 0.0001)
    }

    @Test func theRingEffectIsKnownByName() throws {
        #expect(EffectKind(rawValue: "ring") == .ring)
        #expect(EffectKind.allCases.contains(.ring))
    }
}

@Suite("Ring lens bindings and scroll zoom") struct RingLensBindingTests {
    @Test func scrollModeDecidesByShift() {
        #expect(ScrollZoomMode.off.takes(shift: true) == false)
        #expect(ScrollZoomMode.withShift.takes(shift: false) == false)
        #expect(ScrollZoomMode.withShift.takes(shift: true))
        #expect(ScrollZoomMode.whileOpen.takes(shift: false))
    }

    @Test func oldMagnifierFlagBecomesAMode() throws {
        func decode(_ json: String) throws -> EffectSettings { try JSONDecoder().decode(EffectSettings.self, from: Data(json.utf8)) }
        #expect(try decode("{\"magnifierScrollZoom\": true}").magnifierScrollMode == .whileOpen)
        #expect(try decode("{\"magnifierScrollZoom\": false}").magnifierScrollMode == .withShift)
        #expect(try decode("{\"magnifierScrollMode\": \"off\", \"magnifierScrollZoom\": true}").magnifierScrollMode == .off)
    }

    @Test func lensActionsAreOfferedAndHandled() {
        for id in ["ringLens", "ringLensToggle"] {
            #expect(ActionCatalog.entry(id)?.spec?.systemAction == id)
        }
    }

    @Test func noKeyOptionIsInert() {
        #expect(MagnifierKey.none.keyCode == -1)
        #expect(MagnifierKey.none.deviceMask == 0)
    }
}

@Suite("Shared wheel settings") struct SharedWheelTests {
    @Test func aMouseUsesTheSharedChoiceUntilItMakesItsOwn() {
        var c = AppConfig.default
        c.sharedWheel.scrollDirection = .natural
        c.sharedWheel.smoothScroll = SmoothScrollSettings(enabled: true)
        #expect(c.scrollDirection(for: .istPro) == .natural)
        #expect(c.smoothScroll(for: .istPro)?.enabled == true)
        c.setDeviceSettings(DeviceSettings(scrollDirection: .followSystem), for: .istPro)
        #expect(c.scrollDirection(for: .istPro) == .followSystem)
        #expect(c.scrollDirection(for: .huge) == .natural)
    }

    @Test func theTrackpadIsNeverGivenTheSharedWheel() {
        var c = AppConfig.default
        c.sharedWheel.scrollDirection = .traditional
        #expect(c.scrollDirection(for: .trackpad) == nil)
    }

    @Test func sharedWheelSurvivesAWriteAndRead() throws {
        var c = AppConfig.default
        c.sharedWheel.scrollDirection = .natural
        let back = try JSONDecoder().decode(AppConfig.self, from: JSONEncoder().encode(c))
        #expect(back.sharedWheel.scrollDirection == .natural)
        #expect(SyncItems.globalKeys.contains("global/sharedWheel"))
    }
}

@Suite("Effect cycle") struct EffectCycleTests {
    @Test func theRingLeavesTheCycleWhileItIsOnAllTheTime() {
        let e = EffectSettings(selected: [.vignette, .magnifier, .ring])
        #expect(e.cycle(ringAlwaysOn: false) == [.vignette, .magnifier, .ring])
        #expect(e.cycle(ringAlwaysOn: true) == [.vignette, .magnifier])
    }

    @Test func theCycleIsNeverEmpty() {
        #expect(EffectSettings(selected: [.ring]).cycle(ringAlwaysOn: true) == [.vignette])
        #expect(EffectSettings(selected: []).cycle(ringAlwaysOn: false) == [.vignette])
    }
}

@Suite("Lens matches the ring") struct LensShapeTests {
    @Test func everyRingShapeHasItsOwnLens() {
        #expect(LensShape.matching(.circle) == .circle)
        #expect(LensShape.matching(.square) == .roundedSquare)
        #expect(LensShape.matching(.squircle) == .squircle)
        #expect(LensShape.matching(.rhombus) == .rhombus)
        #expect(Set(RingShape.allCases.map(LensShape.matching)).count == RingShape.allCases.count)
    }
}
