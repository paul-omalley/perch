import Foundation
import Testing
@testable import RemapperCore

// The numbers and rules behind the Material selection, input, list and progress components: the switch, checkbox, radio, chips,
// slider, stepper, text field, list and the three progress indicators. The values are checked against the official sources named in
// MaterialSelectionControls.swift, MaterialInputControls.swift and MaterialProgressControls.swift.

@Suite("Material inputs") struct MaterialInputTests {
    // MARK: Schemes

    private static var schemes: [(name: String, scheme: MaterialScheme)] {
        var out: [(String, MaterialScheme)] = []
        for seed in ColourSeed.allCases {
            for dark in [false, true] {
                for contrast in [MaterialContrast.standard, .high] {
                    out.append(("\(seed) \(dark ? "dark" : "light") \(contrast)",
                                MaterialScheme.make(seed: seed.seedColour(systemAccent: nil), dark: dark, contrast: contrast)))
                }
            }
        }
        return out
    }

    private static let layers = [0, MaterialStateLayer.hover, MaterialStateLayer.focus, MaterialStateLayer.pressed]

    /// The contrast of `paint` (laid over `background` at its own opacity) on `background` with `layer` of `layerRole` washed over it first.
    private static func ratio(_ foreground: MaterialRole, on background: MaterialRole, layerRole: MaterialRole? = nil, layer: Double = 0,
                              in s: MaterialScheme) -> Double {
        let base = layer == 0 || layerRole == nil ? s[background] : MaterialStateLayer.layered(s[layerRole!], over: s[background], opacity: layer)
        return Contrast.ratio(s[foreground], on: base)
    }

    // MARK: Slider

    @Test func sliderSizesAreTheOfficialOnes() {
        let sizes = MaterialSliderSize.allCases
        #expect(sizes.map(MaterialSliderMetrics.trackHeight(for:)) == [16, 24, 40, 56, 96])
        #expect(sizes.map(MaterialSliderMetrics.handleHeight(for:)) == [44, 44, 44, 68, 108])
        #expect(sizes.map(MaterialSliderMetrics.outerCornerRadius(for:)) == [8, 8, 12, 16, 28])
        #expect(MaterialSliderMetrics.innerCornerRadius == 2)
        #expect(MaterialSliderMetrics.handleWidth(interaction: .rest) == 4 && MaterialSliderMetrics.handleWidth(interaction: .hovered) == 4)
        #expect(MaterialSliderMetrics.handleWidth(interaction: .pressed) == 2 && MaterialSliderMetrics.handleWidth(interaction: .focused) == 2)
        #expect(MaterialSliderMetrics.stopIndicatorSize == 4 && MaterialSliderMetrics.tickSize == 2)
        for s in sizes { #expect(MaterialSliderMetrics.hitHeight(for: s) >= 40, "\(s) has a 40 point hit height") }
    }

    @Test func sliderSnapsToItsStepFromTheLowerBound() {
        let r = 0.0...10.0
        #expect(MaterialSliderLogic.snapped(3.4, in: r, step: 1) == 3)
        #expect(MaterialSliderLogic.snapped(3.6, in: r, step: 1) == 4)
        #expect(MaterialSliderLogic.snapped(0.14, in: r, step: 0.1) == 0.1)
        #expect(MaterialSliderLogic.snapped(0.3, in: r, step: 0.1) == 0.3, "no 0.30000000000000004")
        // Counted from the lower bound, not from zero.
        #expect(MaterialSliderLogic.snapped(1.4, in: 1.0...5.0, step: 2) == 1)
        #expect(MaterialSliderLogic.snapped(2.1, in: 1.0...5.0, step: 2) == 3)
        // Clamped.
        #expect(MaterialSliderLogic.snapped(-5, in: r, step: 1) == 0)
        #expect(MaterialSliderLogic.snapped(50, in: r, step: 1) == 10)
        // No step means no snapping; a bad step means none either.
        #expect(MaterialSliderLogic.snapped(3.37, in: r, step: nil) == 3.37)
        for bad in [0.0, -1, .nan, .infinity] { #expect(MaterialSliderLogic.snapped(3.37, in: r, step: bad) == 3.37) }
        // Not a number is the lower bound.
        #expect(MaterialSliderLogic.snapped(.nan, in: 2.0...8.0, step: 1) == 2)
        #expect(MaterialSliderLogic.snapped(.infinity, in: 2.0...8.0, step: 1) == 2)
    }

    @Test func theUpperBoundIsReachableWhenTheLastStepFallsShort() {
        let r = 0.0...10.0
        #expect([0, 3, 6, 9, 10].map { MaterialSliderLogic.snapped(Double($0), in: r, step: 3) } == [0, 3, 6, 9, 10])
        #expect(MaterialSliderLogic.snapped(9.6, in: r, step: 3) == 10, "nearer the top than the last step")
        #expect(MaterialSliderLogic.snapped(9.4, in: r, step: 3) == 9)
        // A step wider than the range still reaches both ends.
        #expect(MaterialSliderLogic.snapped(8, in: r, step: 25) == 10)
        #expect(MaterialSliderLogic.snapped(2, in: r, step: 25) == 0)
    }

    @Test func sliderFractionsRoundTrip() {
        let r = 20.0...120.0
        #expect(MaterialSliderLogic.fraction(of: 20, in: r) == 0 && MaterialSliderLogic.fraction(of: 120, in: r) == 1)
        #expect(MaterialSliderLogic.fraction(of: 70, in: r) == 0.5)
        #expect(MaterialSliderLogic.fraction(of: 500, in: r) == 1 && MaterialSliderLogic.fraction(of: -5, in: r) == 0)
        #expect(MaterialSliderLogic.fraction(of: 5, in: 5.0...5.0) == 0, "a range with no width is 0")
        #expect(MaterialSliderLogic.value(atFraction: 0.5, in: r, step: 10) == 70)
        #expect(MaterialSliderLogic.value(atFraction: 0.53, in: r, step: 10) == 70)
        #expect(MaterialSliderLogic.value(atFraction: 2, in: r, step: 10) == 120)
        #expect(MaterialSliderLogic.value(atFraction: .nan, in: r, step: 10) == 20)
    }

    @Test func sliderKeyboardMoves() {
        let r = 0.0...100.0
        #expect(MaterialSliderLogic.moved(50, by: .increase, in: r, step: 5) == 55)
        #expect(MaterialSliderLogic.moved(50, by: .decrease, in: r, step: 5) == 45)
        #expect(MaterialSliderLogic.moved(50, by: .largeIncrease, in: r, step: 5) == 100, "ten steps")
        #expect(MaterialSliderLogic.moved(50, by: .largeDecrease, in: r, step: 2) == 30)
        #expect(MaterialSliderLogic.moved(50, by: .minimum, in: r, step: 5) == 0)
        #expect(MaterialSliderLogic.moved(50, by: .maximum, in: r, step: 5) == 100)
        // At an end it stays.
        #expect(MaterialSliderLogic.moved(100, by: .increase, in: r, step: 5) == 100)
        #expect(MaterialSliderLogic.moved(0, by: .decrease, in: r, step: 5) == 0)
        // No step: one percent of the range, ten for a large move.
        #expect(MaterialSliderLogic.moved(50, by: .increase, in: r, step: nil) == 51)
        #expect(MaterialSliderLogic.moved(50, by: .largeDecrease, in: r, step: nil) == 40)
        // Repeated 0.1 steps do not drift.
        var v = 0.0
        for _ in 0..<30 { v = MaterialSliderLogic.moved(v, by: .increase, in: 0.0...5.0, step: 0.1) }
        #expect(v == 3)
    }

    @Test func sliderTicksOnlyWhenThereAreFewSteps() {
        #expect(MaterialSliderLogic.tickIntervals(in: 0.0...10.0, step: 1) == 10)
        #expect(MaterialSliderLogic.tickIntervals(in: 0.0...10.0, step: 3) == 4)
        #expect(MaterialSliderLogic.tickIntervals(in: 0.0...10.0, step: nil) == nil)
        #expect(MaterialSliderLogic.tickIntervals(in: 0.0...1000.0, step: 1) == nil, "more than \(MaterialSliderMetrics.maximumTickMarks) intervals draws none")
    }

    @Test func sliderLayoutKeepsTheHandleInsideAndTheGapsEitherSide() {
        let l0 = MaterialSliderLogic.layout(width: 200, fraction: 0, handleWidth: 4)
        #expect(l0.handleCentre == 2 && l0.activeWidth == 0 && l0.inactiveStart == 10 && l0.inactiveWidth == 190)
        let l1 = MaterialSliderLogic.layout(width: 200, fraction: 1, handleWidth: 4)
        #expect(l1.handleCentre == 198 && l1.activeWidth == 190 && l1.inactiveStart == 200 && l1.inactiveWidth == 0)
        let mid = MaterialSliderLogic.layout(width: 200, fraction: 0.5, handleWidth: 4)
        #expect(mid.handleCentre == 100 && mid.activeWidth == 92 && mid.inactiveStart == 108 && mid.inactiveWidth == 92)
        // The three parts and the two gaps and the handle fill the width.
        #expect(mid.activeWidth + 6 + 4 + 6 + mid.inactiveWidth == 200)
        // A pointer maps back to the fraction it was drawn at.
        for f in [0.0, 0.25, 0.5, 0.9, 1.0] {
            let c = MaterialSliderLogic.layout(width: 300, fraction: f, handleWidth: 4).handleCentre
            #expect(abs(MaterialSliderLogic.fraction(atX: c, width: 300, handleWidth: 4) - f) < 1e-9)
        }
        #expect(MaterialSliderLogic.fraction(atX: -50, width: 300, handleWidth: 4) == 0)
        #expect(MaterialSliderLogic.fraction(atX: 900, width: 300, handleWidth: 4) == 1)
        #expect(MaterialSliderLogic.layout(width: 0, fraction: 0.5, handleWidth: 4).inactiveWidth == 0, "no width, no crash")
    }

    @Test func sliderColoursFollowTheTokens() {
        let on = MaterialSliderMetrics.colours(disabled: false)
        #expect(on.activeTrack == MaterialPaint(.primary) && on.inactiveTrack == MaterialPaint(.secondaryContainer) && on.handle == MaterialPaint(.primary))
        #expect(on.valueLabelContainer == .inverseSurface && on.valueLabelText == .inverseOnSurface)
        let off = MaterialSliderMetrics.colours(disabled: true)
        #expect(off.activeTrack == MaterialPaint(.onSurface, 0.38) && off.inactiveTrack == MaterialPaint(.onSurface, 0.12) && off.handle == MaterialPaint(.onSurface, 0.38))
    }

    @Test func theSliderValueLabelIsReadable() {
        for (name, s) in Self.schemes {
            let c = MaterialSliderMetrics.colours(disabled: false)
            #expect(Contrast.ratio(s[c.valueLabelText], on: s[c.valueLabelContainer]) >= Contrast.minimumText, "value label, \(name)")
            // The handle and the active track are seen against every surface (3 : 1, a control, not text).
            for surface in PerchRoles.textSurfaces {
                #expect(Contrast.ratio(s[.primary], on: s[surface]) >= 3, "slider handle on \(surface), \(name)")
            }
        }
    }

    // MARK: Stepper

    @Test func stepperClampsAndMovesOneStep() {
        let r = 0.0...10.0
        #expect(MaterialStepperLogic.incremented(3, in: r, step: 1) == 4)
        #expect(MaterialStepperLogic.decremented(3, in: r, step: 1) == 2)
        #expect(MaterialStepperLogic.incremented(10, in: r, step: 1) == 10 && !MaterialStepperLogic.canIncrement(10, in: r, step: 1))
        #expect(MaterialStepperLogic.decremented(0, in: r, step: 1) == 0 && !MaterialStepperLogic.canDecrement(0, in: r, step: 1))
        #expect(MaterialStepperLogic.canIncrement(0, in: r, step: 1) && MaterialStepperLogic.canDecrement(10, in: r, step: 1))
        // A value outside the range is brought in first.
        #expect(MaterialStepperLogic.incremented(-4, in: r, step: 1) == 1)
        #expect(MaterialStepperLogic.decremented(40, in: r, step: 1) == 9)
        // A value between steps still moves the way the button says.
        #expect(MaterialStepperLogic.incremented(3.4, in: r, step: 1) == 4)
        #expect(MaterialStepperLogic.decremented(3.6, in: r, step: 1) == 3)
        // Fractional steps stay clean.
        var v = 0.0
        for _ in 0..<7 { v = MaterialStepperLogic.incremented(v, in: 0.0...1.0, step: 0.1) }
        #expect(v == 0.7)
        // The top that the last step does not reach is still reachable.
        #expect(MaterialStepperLogic.incremented(9, in: r, step: 3) == 10)
        #expect(MaterialStepperLogic.decremented(10, in: r, step: 3) == 9)
    }

    // MARK: Text field

    @Test func textFieldStatePrecedenceIsDisabledThenErrorThenFocusThenHover() {
        func v(_ enabled: Bool, _ error: String?, _ focused: Bool, _ hovered: Bool) -> MaterialTextFieldLogic.Visual {
            MaterialTextFieldLogic.visual(isEnabled: enabled, error: error, isFocused: focused, isHovered: hovered)
        }
        #expect(v(true, nil, false, false) == .init(isDisabled: false, isError: false, interaction: .rest))
        #expect(v(true, nil, false, true) == .init(isDisabled: false, isError: false, interaction: .hovered))
        #expect(v(true, nil, true, true) == .init(isDisabled: false, isError: false, interaction: .focused), "focus beats hover")
        #expect(v(true, "Too short", true, true) == .init(isDisabled: false, isError: true, interaction: .focused), "error keeps its focus form")
        #expect(v(true, "Too short", false, true) == .init(isDisabled: false, isError: true, interaction: .hovered))
        #expect(v(false, "Too short", true, true) == .init(isDisabled: true, isError: false, interaction: .rest), "disabled beats everything")
        #expect(v(false, nil, true, true).isDisabled)
    }

    @Test func anEmptyErrorIsNoError() {
        #expect(!MaterialTextFieldLogic.hasError(nil))
        #expect(!MaterialTextFieldLogic.hasError(""))
        #expect(!MaterialTextFieldLogic.hasError("   \n"))
        #expect(MaterialTextFieldLogic.hasError("Required"))
        #expect(MaterialTextFieldLogic.visual(isEnabled: true, error: "  ", isFocused: false, isHovered: false).isError == false)
    }

    @Test func theErrorReplacesTheSupportingText() {
        let l = MaterialTextFieldLogic.supportingLine
        #expect(l("Letters only", nil, true)?.text == "Letters only" && l("Letters only", nil, true)?.isError == false)
        #expect(l("Letters only", "Required", true)?.text == "Required" && l("Letters only", "Required", true)?.isError == true)
        #expect(l(nil, "Required", true)?.text == "Required")
        #expect(l("Letters only", "", true)?.text == "Letters only", "an empty error leaves the supporting text")
        #expect(l(nil, nil, true) == nil && l("", nil, true) == nil)
        // A disabled field shows its supporting text, never the error.
        #expect(l("Letters only", "Required", false)?.text == "Letters only" && l("Letters only", "Required", false)?.isError == false)
        #expect(l(nil, "Required", false) == nil)
        #expect(MaterialTextFieldLogic.accessibilityHint(supporting: "Letters only", error: "Required", isEnabled: true) == "Required")
    }

    @Test func theLabelFloatsWhenFocusedOrFilled() {
        #expect(!MaterialTextFieldLogic.labelFloats(isFocused: false, text: ""))
        #expect(MaterialTextFieldLogic.labelFloats(isFocused: true, text: ""))
        #expect(MaterialTextFieldLogic.labelFloats(isFocused: false, text: "x"))
        #expect(MaterialTextFieldMetrics.height == 56 && MaterialTextFieldMetrics.iconSize == 24)
        #expect(MaterialTextFieldMetrics.floatedLabelScale == 0.75, "12 over 16")
    }

    @Test func textFieldColoursByState() {
        func c(_ style: MaterialTextFieldStyle, enabled: Bool = true, error: String? = nil, focused: Bool = false, hovered: Bool = false, high: Bool = false) -> MaterialTextFieldLogic.Colours {
            MaterialTextFieldLogic.colours(style: style, visual: MaterialTextFieldLogic.visual(isEnabled: enabled, error: error, isFocused: focused, isHovered: hovered), increasedContrast: high)
        }
        // Rest.
        #expect(c(.filled).container == MaterialPaint(.surfaceContainerHighest) && c(.filled).indicator == MaterialPaint(.onSurfaceVariant) && c(.filled).indicatorWidth == 1)
        #expect(c(.outlined).container == nil && c(.outlined).indicator == MaterialPaint(.outline) && c(.outlined).indicatorWidth == 1)
        // Focus: primary, 2 thick under a filled field and 3 round an outlined one.
        #expect(c(.filled, focused: true).indicator == MaterialPaint(.primary) && c(.filled, focused: true).indicatorWidth == 2)
        #expect(c(.outlined, focused: true).indicator == MaterialPaint(.primary) && c(.outlined, focused: true).indicatorWidth == 3)
        #expect(c(.filled, focused: true).label == MaterialPaint(.primary) && c(.filled, focused: true).caret == .primary)
        // Hover: a filled field gets the on-surface wash, an outlined one a stronger outline.
        #expect(c(.filled, hovered: true).hoverLayer == MaterialPaint(.onSurface, 0.08) && c(.outlined, hovered: true).hoverLayer == nil)
        #expect(c(.outlined, hovered: true).indicator == MaterialPaint(.onSurface))
        // Error: the error colour for the line, the error text colour for words, and the field keeps its focus width.
        let e = c(.filled, error: "Required", focused: true)
        #expect(e.indicator == MaterialPaint(.error) && e.indicatorWidth == 2 && e.caret == .error && e.input == MaterialPaint(.onSurface))
        #expect(e.label == MaterialPaint(.onErrorContainer) && e.supporting == MaterialPaint(.onErrorContainer), "Perch's error text role, as the destructive buttons")
        #expect(c(.filled, error: "Required", high: true).label == MaterialPaint(.error), "with Increase Contrast it is `error`")
        // Disabled: 38 percent text, 12 percent outline or 38 percent underline, a 4 percent container; no error shows.
        let d = c(.filled, enabled: false, error: "Required", focused: true)
        #expect(d.label == MaterialPaint(.onSurface, 0.38) && d.input == d.label && d.supporting == d.label)
        #expect(d.container == MaterialPaint(.onSurface, 0.04) && d.indicator == MaterialPaint(.onSurface, 0.38))
        #expect(c(.outlined, enabled: false).indicator == MaterialPaint(.onSurface, 0.12))
    }

    @Test func textFieldTextIsReadableInEveryStateAndScheme() {
        for (name, s) in Self.schemes {
            let high = name.hasSuffix("high")
            for style in MaterialTextFieldStyle.allCases {
                for error in [nil, "Required"] {
                    for (focused, hovered) in [(false, false), (false, true), (true, false)] {
                        let colours = MaterialTextFieldLogic.colours(
                            style: style, visual: MaterialTextFieldLogic.visual(isEnabled: true, error: error, isFocused: focused, isHovered: hovered), increasedContrast: high, scheme: s)
                        let label = "\(style)\(error == nil ? "" : " error")\(focused ? " focus" : "")\(hovered ? " hover" : ""), \(name)"
                        // Inside a filled field the text sits on its container (with the hover wash); an outlined field has no container.
                        if style == .filled {
                            let bg = colours.hoverLayer.map { MaterialStateLayer.layered(s[$0.role], over: s[.surfaceContainerHighest], opacity: $0.opacity) } ?? s[.surfaceContainerHighest]
                            for (part, paint) in [("label", colours.label), ("input", colours.input), ("placeholder", colours.placeholder)] {
                                #expect(Contrast.ratio(s[paint.role], on: bg) >= Contrast.minimumText, "\(part) in filled \(label): \(Contrast.ratio(s[paint.role], on: bg))")
                            }
                            #expect(Contrast.ratio(s[colours.indicator.role], on: bg) >= 3, "underline, \(label)")
                        }
                        // The label of an outlined field floats over the surface the field sits on, and the supporting text sits on it too.
                        for surface in PerchRoles.textSurfaces {
                            let sp = Contrast.ratio(s[colours.supporting.role], on: s[surface])
                            #expect(sp >= Contrast.minimumText, "supporting text on \(surface), \(label): \(sp)")
                            if style == .outlined {
                                for (part, paint) in [("label", colours.label), ("input", colours.input), ("placeholder", colours.placeholder)] {
                                    let r = Contrast.ratio(s[paint.role], on: s[surface])
                                    #expect(r >= Contrast.minimumText, "\(part) on \(surface) in outlined \(label): \(r)")
                                }
                                #expect(Contrast.ratio(s[colours.indicator.role], on: s[surface]) >= 3, "outline on \(surface), \(label)")
                            }
                        }
                    }
                }
            }
        }
    }

    @Test func errorTextIsErrorColouredWhereverErrorIsReadable() {
        // `error` is used in every scheme where it clears 4.5 : 1 on every background error text sits on; the fallback only where it does not.
        var usedError = 0, usedFallback = 0
        for (name, s) in Self.schemes {
            let high = name.hasSuffix("high")
            let role = MaterialTextFieldLogic.errorTextRole(in: s, increasedContrast: high)
            let errorClears = MaterialTextFieldLogic.errorTextBackgrounds.allSatisfy { background, hover in
                let base = hover ? MaterialStateLayer.layered(s[.onSurface], over: s[background], opacity: MaterialStateLayer.hover) : s[background]
                return Contrast.ratio(s[.error], on: base) >= Contrast.minimumText
            }
            #expect((role == .error) == errorClears, "\(name): the role is error exactly when error is readable (\(role))")
            if role == .error { usedError += 1 } else { usedFallback += 1 }
            // Whichever it picked is readable everywhere.
            for (background, hover) in MaterialTextFieldLogic.errorTextBackgrounds {
                let base = hover ? MaterialStateLayer.layered(s[.onSurface], over: s[background], opacity: MaterialStateLayer.hover) : s[background]
                #expect(Contrast.ratio(s[role], on: base) >= Contrast.minimumText, "error text (\(role)) on \(background) hover \(hover), \(name)")
            }
            if !errorClears { #expect(role == MaterialButtonRoles.destructiveLabel(increasedContrast: high), "\(name): the fallback is the destructive label") }
        }
        #expect(usedError > 0, "the error colour is used in most schemes (\(usedError) of \(usedError + usedFallback))")
    }

    @Test func errorTextIsErrorInTheDarkSchemesAndInHighContrast() {
        // The dark standard schemes and every high contrast scheme keep the error colour; only light standard schemes can need the fallback.
        for (name, s) in Self.schemes where name.contains("dark") || name.hasSuffix("high") {
            #expect(MaterialTextFieldLogic.errorTextRole(in: s, increasedContrast: name.hasSuffix("high")) == .error, "\(name)")
        }
        // And what the field draws with is that role, for the label and the message, in both styles.
        for (name, s) in Self.schemes {
            let role = MaterialTextFieldLogic.errorTextRole(in: s, increasedContrast: name.hasSuffix("high"))
            for style in MaterialTextFieldStyle.allCases {
                let c = MaterialTextFieldLogic.colours(style: style, visual: MaterialTextFieldLogic.visual(isEnabled: true, error: "Bad", isFocused: false, isHovered: false),
                                                       increasedContrast: name.hasSuffix("high"), scheme: s)
                #expect(c.label.role == role && c.supporting.role == role, "\(style), \(name)")
                #expect(c.indicator.role == .error)
            }
        }
        // With no scheme to measure the destructive label is used (the earlier behaviour).
        #expect(MaterialTextFieldLogic.errorTextRole(increasedContrast: false) == .onErrorContainer && MaterialTextFieldLogic.errorTextRole(increasedContrast: true) == .error)
    }

    // MARK: Switch

    @Test func switchSizesAreTheOfficialOnes() {
        #expect(MaterialSwitchMetrics.trackWidth == 52 && MaterialSwitchMetrics.trackHeight == 32 && MaterialSwitchMetrics.trackOutlineWidth == 2)
        #expect(MaterialSwitchMetrics.stateLayerSize == 40 && MaterialSwitchMetrics.iconSize == 16)
        #expect(MaterialSwitchMetrics.handleSize(selected: false, hasIcon: false, pressed: false) == 16)
        #expect(MaterialSwitchMetrics.handleSize(selected: true, hasIcon: false, pressed: false) == 24)
        #expect(MaterialSwitchMetrics.handleSize(selected: false, hasIcon: true, pressed: false) == 24, "an icon makes the off handle bigger")
        #expect(MaterialSwitchMetrics.handleSize(selected: false, hasIcon: false, pressed: true) == 28)
        #expect(MaterialSwitchMetrics.handleSize(selected: true, hasIcon: true, pressed: true) == 28)
        #expect(MaterialSwitchMetrics.handleCentreX(selected: false) == 16 && MaterialSwitchMetrics.handleCentreX(selected: true) == 36)
        #expect(MaterialSwitchMetrics.hitHeight >= 40 && MaterialSwitchMetrics.hitWidth >= 40)
        // Whatever its size the handle stays inside the track.
        for selected in [false, true] {
            for pressed in [false, true] {
                let size = MaterialSwitchMetrics.handleSize(selected: selected, hasIcon: false, pressed: pressed)
                let c = MaterialSwitchMetrics.handleCentreX(selected: selected)
                #expect(c - size / 2 >= 0 && c + size / 2 <= MaterialSwitchMetrics.trackWidth)
                #expect(size <= MaterialSwitchMetrics.trackHeight)
            }
        }
    }

    @Test func switchColoursByState() {
        let on = MaterialSwitchMetrics.colours(selected: true, interaction: .rest, disabled: false)
        #expect(on.track == MaterialPaint(.primary) && on.handle == MaterialPaint(.onPrimary) && on.icon == MaterialPaint(.primary) && on.outline == nil)
        #expect(MaterialSwitchMetrics.colours(selected: true, interaction: .hovered, disabled: false).handle == MaterialPaint(.primaryContainer))
        let off = MaterialSwitchMetrics.colours(selected: false, interaction: .rest, disabled: false)
        #expect(off.track == MaterialPaint(.surfaceContainerHighest) && off.handle == MaterialPaint(.outline) && off.outline == MaterialPaint(.outline))
        #expect(MaterialSwitchMetrics.colours(selected: false, interaction: .pressed, disabled: false).handle == MaterialPaint(.onSurfaceVariant))
        let dOn = MaterialSwitchMetrics.colours(selected: true, interaction: .hovered, disabled: true)
        #expect(dOn.track == MaterialPaint(.onSurface, 0.12) && dOn.handle == MaterialPaint(.surface))
        let dOff = MaterialSwitchMetrics.colours(selected: false, interaction: .hovered, disabled: true)
        #expect(dOff.handle == MaterialPaint(.onSurface, 0.38) && dOff.outline == MaterialPaint(.onSurface, 0.12))
    }

    @Test func switchPartsAreSeenAgainstWhatTheySitOn() {
        // Not text, so 3 : 1: the on track against the surface, the off handle and outline against the surface, and the handle on its track.
        for (name, s) in Self.schemes {
            for surface in PerchRoles.textSurfaces {
                #expect(Contrast.ratio(s[.primary], on: s[surface]) >= 3, "on track on \(surface), \(name)")
                #expect(Contrast.ratio(s[.outline], on: s[surface]) >= 3, "off outline on \(surface), \(name)")
            }
            for i in [MaterialInteraction.rest, .hovered, .focused, .pressed] {
                let on = MaterialSwitchMetrics.colours(selected: true, interaction: i, disabled: false, increasedContrast: name.hasSuffix("high"))
                #expect(Contrast.ratio(s[on.handle.role], on: s[on.track.role]) >= 3, "on handle on its track (\(i)), \(name)")
                let off = MaterialSwitchMetrics.colours(selected: false, interaction: i, disabled: false)
                #expect(Contrast.ratio(s[off.handle.role], on: s[off.track.role]) >= 3, "off handle on its track (\(i)), \(name)")
                #expect(Contrast.ratio(s[on.icon.role], on: s[on.handle.role]) >= 3, "icon on the on handle (\(i)), \(name)")
                #expect(Contrast.ratio(s[off.icon.role], on: s[off.handle.role]) >= 3, "icon on the off handle (\(i)), \(name)")
            }
        }
    }

    // MARK: Checkbox

    @Test func checkboxStatesToggle() {
        #expect(MaterialCheckState.off.toggled == .on && MaterialCheckState.on.toggled == .off)
        #expect(MaterialCheckState.mixed.toggled == .on, "a mixed box is completed")
        #expect(MaterialCheckState.mixed.isChecked && MaterialCheckState.on.isChecked && !MaterialCheckState.off.isChecked)
        #expect([MaterialCheckState.off, .on, .mixed].map(\.accessibilityValue) == ["off", "on", "mixed"])
        #expect(MaterialCheckboxMetrics.boxSize == 18 && MaterialCheckboxMetrics.cornerRadius == 2 && MaterialCheckboxMetrics.outlineWidth == 2)
        #expect(MaterialCheckboxMetrics.stateLayerSize == 40 && MaterialCheckboxMetrics.hitSize >= 40)
    }

    @Test func checkboxColoursByState() {
        let on = MaterialCheckboxMetrics.colours(state: .on, interaction: .rest, disabled: false, error: false)
        #expect(on.container == MaterialPaint(.primary) && on.outline == nil && on.icon == MaterialPaint(.onPrimary))
        let off = MaterialCheckboxMetrics.colours(state: .off, interaction: .rest, disabled: false, error: false)
        #expect(off.container == nil && off.outline == MaterialPaint(.onSurfaceVariant))
        #expect(MaterialCheckboxMetrics.colours(state: .off, interaction: .hovered, disabled: false, error: false).outline == MaterialPaint(.onSurface))
        #expect(MaterialCheckboxMetrics.colours(state: .mixed, interaction: .rest, disabled: false, error: false).container == MaterialPaint(.primary))
        let bad = MaterialCheckboxMetrics.colours(state: .off, interaction: .rest, disabled: false, error: true)
        #expect(bad.outline == MaterialPaint(.error))
        let badOn = MaterialCheckboxMetrics.colours(state: .on, interaction: .rest, disabled: false, error: true)
        #expect(badOn.container == MaterialPaint(.error) && badOn.icon == MaterialPaint(.onError))
        let dOn = MaterialCheckboxMetrics.colours(state: .on, interaction: .rest, disabled: true, error: true)
        #expect(dOn.container == MaterialPaint(.onSurface, 0.38) && dOn.icon == MaterialPaint(.surface), "disabled beats error")
        #expect(MaterialCheckboxMetrics.colours(state: .off, interaction: .rest, disabled: true, error: false).outline == MaterialPaint(.onSurface, 0.38))
    }

    @Test func checkboxAndRadioPartsAreSeen() {
        for (name, s) in Self.schemes {
            for surface in PerchRoles.textSurfaces {
                for i in [MaterialInteraction.rest, .hovered, .focused, .pressed] {
                    for error in [false, true] {
                        let box = MaterialCheckboxMetrics.colours(state: .off, interaction: i, disabled: false, error: error)
                        #expect(Contrast.ratio(s[box.outline!.role], on: s[surface]) >= 3, "checkbox outline on \(surface) (\(i), error \(error)), \(name)")
                    }
                    let radio = MaterialRadioMetrics.colours(selected: false, interaction: i, disabled: false)
                    #expect(Contrast.ratio(s[radio.ring.role], on: s[surface]) >= 3, "radio ring on \(surface) (\(i)), \(name)")
                }
                #expect(Contrast.ratio(s[.primary], on: s[surface]) >= 3, "selected radio on \(surface), \(name)")
            }
            for error in [false, true] {
                let box = MaterialCheckboxMetrics.colours(state: .on, interaction: .rest, disabled: false, error: error)
                #expect(Contrast.ratio(s[box.icon.role], on: s[box.container!.role]) >= 4.5, "tick on box (error \(error)), \(name)")
            }
        }
    }

    // MARK: Radio

    @Test func radioSizesAndColours() {
        #expect(MaterialRadioMetrics.iconSize == 20 && MaterialRadioMetrics.stateLayerSize == 40 && MaterialRadioMetrics.hitSize >= 40)
        #expect(MaterialRadioMetrics.ringWidth == 2 && MaterialRadioMetrics.dotSize == 12)
        let on = MaterialRadioMetrics.colours(selected: true, interaction: .rest, disabled: false)
        #expect(on.ring == MaterialPaint(.primary) && on.dot == MaterialPaint(.primary))
        let off = MaterialRadioMetrics.colours(selected: false, interaction: .rest, disabled: false)
        #expect(off.ring == MaterialPaint(.onSurfaceVariant))
        #expect(MaterialRadioMetrics.colours(selected: false, interaction: .hovered, disabled: false).ring == MaterialPaint(.onSurface))
        #expect(MaterialRadioMetrics.colours(selected: true, interaction: .rest, disabled: true).ring == MaterialPaint(.onSurface, 0.38))
    }

    @Test func radioRovingOrderSkipsDisabledAndWraps() {
        let enabled = [true, false, true, true, false]
        #expect(MaterialRadioLogic.order(enabled: enabled) == [0, 2, 3])
        typealias Step = MaterialButtonGroupLogic.Step
        #expect(MaterialRadioLogic.arrow(from: 0, step: .next, enabled: enabled) == 2, "skips the disabled one")
        #expect(MaterialRadioLogic.arrow(from: 3, step: .next, enabled: enabled) == 0, "wraps past the disabled last one")
        #expect(MaterialRadioLogic.arrow(from: 0, step: .previous, enabled: enabled) == 3, "wraps back")
        #expect(MaterialRadioLogic.arrow(from: 2, step: .previous, enabled: enabled) == 0)
        #expect(MaterialRadioLogic.arrow(from: 2, step: .first, enabled: enabled) == 0 && MaterialRadioLogic.arrow(from: 0, step: .last, enabled: enabled) == 3)
        // From nothing selected, next lands on the first enabled and previous on the last.
        #expect(MaterialRadioLogic.arrow(from: nil, step: .next, enabled: enabled) == 0 && MaterialRadioLogic.arrow(from: nil, step: .previous, enabled: enabled) == 3)
        // Nothing enabled, nowhere to go.
        #expect(MaterialRadioLogic.arrow(from: nil, step: .next, enabled: [false, false]) == nil)
        // Walking all the way round visits every enabled member once.
        var at: Int? = 0
        var seen: [Int] = []
        for _ in 0..<3 { at = MaterialRadioLogic.arrow(from: at, step: Step.next, enabled: enabled); seen.append(at!) }
        #expect(seen == [2, 3, 0])
    }

    @Test func radioTabStopIsTheSelectedMemberOtherwiseTheFirst() {
        #expect(MaterialRadioLogic.tabStop(selected: 2, enabled: [true, true, true]) == 2)
        #expect(MaterialRadioLogic.tabStop(selected: nil, enabled: [false, true, true]) == 1)
        #expect(MaterialRadioLogic.tabStop(selected: 0, enabled: [false, true, true]) == 1, "a disabled selected member cannot take it")
        #expect(MaterialRadioLogic.tabStop(selected: 9, enabled: [true, true]) == 0, "an out of range selection is ignored")
        #expect(MaterialRadioLogic.tabStop(selected: nil, enabled: [false, false]) == nil)
    }

    // MARK: Chips

    @Test func chipSizesAreTheOfficialOnes() {
        #expect(MaterialChipMetrics.height == 32 && MaterialChipMetrics.iconSize == 18 && MaterialChipMetrics.outlineWidth == 1)
        #expect(MaterialChipMetrics.corner == .small && MaterialChipMetrics.corner.radius(forHeight: 32) == 8)
        #expect(MaterialChipMetrics.hitHeight == 40)
        #expect(MaterialChipMetrics.labelRole == .labelLarge)
    }

    @Test func onlyFilterAndInputChipsCanBeSelected() {
        #expect(MaterialChipKind.allCases.filter(\.canBeSelected) == [.filter, .input])
        // A selected assist or suggestion chip is drawn as an unselected one.
        #expect(MaterialChipMetrics.colours(kind: .assist, selected: true) == MaterialChipMetrics.colours(kind: .assist, selected: false))
        #expect(MaterialChipMetrics.colours(kind: .suggestion, selected: true) == MaterialChipMetrics.colours(kind: .suggestion, selected: false))
    }

    @Test func chipColoursByKind() {
        let assist = MaterialChipMetrics.colours(kind: .assist, selected: false)
        #expect(assist.container == nil && assist.outline == MaterialPaint(.outlineVariant) && assist.label == MaterialPaint(.onSurface) && assist.leadingIcon == MaterialPaint(.primary))
        let filterOff = MaterialChipMetrics.colours(kind: .filter, selected: false)
        #expect(filterOff.label == MaterialPaint(.onSurfaceVariant) && filterOff.outline == MaterialPaint(.outlineVariant))
        let filterOn = MaterialChipMetrics.colours(kind: .filter, selected: true)
        #expect(filterOn.container == MaterialPaint(.secondaryContainer) && filterOn.label == MaterialPaint(.onSecondaryContainer) && filterOn.outline == nil)
        let inputOn = MaterialChipMetrics.colours(kind: .input, selected: true)
        #expect(inputOn.container == MaterialPaint(.secondaryContainer) && inputOn.leadingIcon == MaterialPaint(.primary) && inputOn.trailingIcon == MaterialPaint(.onSecondaryContainer))
        let suggestion = MaterialChipMetrics.colours(kind: .suggestion, selected: false)
        #expect(suggestion.label == MaterialPaint(.onSurfaceVariant) && suggestion.leadingIcon == MaterialPaint(.primary))
        // Elevated: the low container, no outline, one level up.
        let elevated = MaterialChipMetrics.colours(kind: .assist, selected: false, elevated: true)
        #expect(elevated.container == MaterialPaint(.surfaceContainerLow) && elevated.outline == nil)
        #expect(MaterialChipMetrics.elevation(elevated: true, selected: false, disabled: false) == 1)
        #expect(MaterialChipMetrics.elevation(elevated: true, selected: false, disabled: true) == 0 && MaterialChipMetrics.elevation(elevated: false, selected: false, disabled: false) == 0)
        // Disabled: 38 percent label, 12 percent outline, selected container 12 percent.
        let dis = MaterialChipMetrics.colours(kind: .filter, selected: false, disabled: true)
        #expect(dis.label == MaterialPaint(.onSurface, 0.38) && dis.outline == MaterialPaint(.onSurface, 0.12))
        #expect(MaterialChipMetrics.colours(kind: .filter, selected: true, disabled: true).container == MaterialPaint(.onSurface, 0.12))
        // Increase Contrast draws the stronger outline.
        #expect(MaterialChipMetrics.colours(kind: .assist, selected: false, increasedContrast: true).outline == MaterialPaint(.outline))
    }

    @Test func everyChipLabelIsReadableInEveryState() {
        for (name, s) in Self.schemes {
            for kind in MaterialChipKind.allCases {
                for selected in [false, true] where selected == false || kind.canBeSelected {
                    for elevated in [false, true] {
                        let c = MaterialChipMetrics.colours(kind: kind, selected: selected, elevated: elevated, increasedContrast: name.hasSuffix("high"))
                        let backgrounds = c.container.map { [$0.role] } ?? PerchRoles.textSurfaces
                        for bg in backgrounds {
                            for layer in Self.layers {
                                let ratio = Self.ratio(c.label.role, on: bg, layerRole: c.layer, layer: layer, in: s)
                                #expect(ratio >= Contrast.minimumText, "\(kind) \(selected ? "selected" : "") \(elevated ? "elevated" : "") label on \(bg) layer \(layer), \(name): \(ratio)")
                                // Icons are not text, so 3 : 1.
                                #expect(Self.ratio(c.leadingIcon.role, on: bg, layerRole: c.layer, layer: layer, in: s) >= 3, "\(kind) leading icon on \(bg), \(name)")
                                #expect(Self.ratio(c.trailingIcon.role, on: bg, layerRole: c.layer, layer: layer, in: s) >= 3, "\(kind) trailing icon on \(bg), \(name)")
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: List

    @Test func listSizesAreTheOfficialOnes() {
        #expect([1, 2, 3].map(MaterialListMetrics.minimumHeight(lines:)) == [56, 72, 88])
        #expect(MaterialListMetrics.minimumHeight(lines: 0) == 56 && MaterialListMetrics.minimumHeight(lines: 9) == 88)
        #expect(MaterialListMetrics.leadingSpace == 16 && MaterialListMetrics.trailingSpace == 16 && MaterialListMetrics.betweenSpace == 12)
        #expect(MaterialListMetrics.verticalSpace == 10 && MaterialListMetrics.iconSize == 24 && MaterialListMetrics.segmentedGap == 2)
        // A one line item is 56 tall, which is at least the 40 hit target, and two lines of text fit in 72.
        #expect(MaterialListMetrics.minimumHeight(lines: 1) >= MaterialButtonMetrics.minimumHitTarget)
        let twoLines = MaterialTextStyle.style(MaterialListMetrics.headlineRole).lineHeight + MaterialTextStyle.style(MaterialListMetrics.supportingRole).lineHeight
        #expect(twoLines + 2 * MaterialListMetrics.verticalSpace <= MaterialListMetrics.minimumHeight(lines: 2))
    }

    @Test func segmentedListCornersAreLargeAtTheEndsAndSmallBetween() {
        typealias C = MaterialListMetrics.Corners
        #expect(MaterialListMetrics.corners(index: 0, count: 3, selected: false) == C(top: .large, bottom: .extraSmall))
        #expect(MaterialListMetrics.corners(index: 1, count: 3, selected: false) == C(top: .extraSmall, bottom: .extraSmall))
        #expect(MaterialListMetrics.corners(index: 2, count: 3, selected: false) == C(top: .extraSmall, bottom: .large))
        #expect(MaterialListMetrics.corners(index: 0, count: 1, selected: false) == C(top: .large, bottom: .large), "a lone item is large all round")
        #expect(MaterialListMetrics.corners(index: 1, count: 3, selected: true) == C(top: .large, bottom: .large), "a selected item is large all round")
    }

    @Test func listTiersAreSurfaceContainers() {
        #expect(MaterialListTier.allCases.map(\.role) == [.surfaceContainerLow, .surfaceContainer, .surfaceContainerHigh])
        let plain = MaterialListMetrics.colours(tier: .standard, selected: false, disabled: false)
        #expect(plain.container == MaterialPaint(.surfaceContainer) && plain.headline == MaterialPaint(.onSurface) && plain.supporting == MaterialPaint(.onSurfaceVariant))
        let selected = MaterialListMetrics.colours(tier: .standard, selected: true, disabled: false)
        #expect(selected.container == MaterialPaint(.secondaryContainer) && selected.headline == MaterialPaint(.onSecondaryContainer))
        let off = MaterialListMetrics.colours(tier: .high, selected: false, disabled: true)
        #expect(off.headline == MaterialPaint(.onSurface, 0.38) && off.container == MaterialPaint(.surfaceContainerHigh) && off.disabledLayerOpacity == 0.10)
    }

    @Test func everyListTextIsReadableOnEveryTierInEveryState() {
        for (name, s) in Self.schemes {
            for tier in MaterialListTier.allCases {
                for selected in [false, true] {
                    let c = MaterialListMetrics.colours(tier: tier, selected: selected, disabled: false)
                    for layer in Self.layers {
                        for (part, paint) in [("headline", c.headline), ("supporting", c.supporting), ("trailing text", c.trailingText)] {
                            let ratio = Self.ratio(paint.role, on: c.container.role, layerRole: c.layer, layer: layer, in: s)
                            #expect(ratio >= Contrast.minimumText, "\(part) on \(tier)\(selected ? " selected" : "") layer \(layer), \(name): \(ratio)")
                        }
                        #expect(Self.ratio(c.leadingIcon.role, on: c.container.role, layerRole: c.layer, layer: layer, in: s) >= 3, "list icon on \(tier), \(name)")
                    }
                }
            }
            // The section title sits on the page, in on-surface-variant.
            for surface in PerchRoles.textSurfaces {
                #expect(Contrast.ratio(s[.onSurfaceVariant], on: s[surface]) >= Contrast.minimumText, "section title on \(surface), \(name)")
            }
        }
    }

    // MARK: Progress

    @Test func progressSizesAreTheOfficialOnes() {
        #expect(MaterialProgressThickness.allCases.map(MaterialProgressMetrics.linearThickness) == [4, 8])
        #expect(MaterialProgressMetrics.linearGap == 4 && MaterialProgressMetrics.linearStopSize == 4)
        #expect(MaterialProgressMetrics.linearWaveAmplitude == 3 && MaterialProgressMetrics.linearWavelength == 40 && MaterialProgressMetrics.linearIndeterminateWavelength == 20)
        #expect(MaterialProgressMetrics.linearHeight(wavy: false, thickness: .thin) == 4 && MaterialProgressMetrics.linearHeight(wavy: false, thickness: .thick) == 8)
        #expect(MaterialProgressMetrics.linearHeight(wavy: true, thickness: .thin) == 10 && MaterialProgressMetrics.linearHeight(wavy: true, thickness: .thick) == 14)
        #expect(MaterialProgressMetrics.circularSize(wavy: false, thickness: .thin) == 40 && MaterialProgressMetrics.circularSize(wavy: false, thickness: .thick) == 52)
        #expect(MaterialProgressMetrics.circularSize(wavy: true, thickness: .thin) == 48)
        #expect(MaterialProgressMetrics.circularThickness(.thin) == 4 && MaterialProgressMetrics.circularThickness(.thick) == 8)
        #expect(MaterialProgressMetrics.circularWaveAmplitude == 1.6 && MaterialProgressMetrics.circularWavelength == 15 && MaterialProgressMetrics.circularGap == 4)
        #expect(MaterialProgressMetrics.loadingContainerSize == 48 && MaterialProgressMetrics.loadingActiveSize == 38)
        // The wave fits in the height it is given: the amplitude each side of the stroke's centre line, plus half the stroke.
        let m = MaterialProgressMetrics.self
        #expect(2 * m.linearWaveAmplitude + m.linearThickness(.thin) == m.linearHeight(wavy: true, thickness: .thin))
        #expect(2 * m.linearWaveAmplitude + m.linearThickness(.thick) <= m.linearHeight(wavy: true, thickness: .thick))
    }

    @Test func reduceMotionIndeterminateIndicatorsPulseAndNothingElseMoves() {
        typealias M = MaterialProgressMetrics
        // Reduce Motion on: an indicator with no value is driven (pulsing), so its opacity really changes over time; a wave is still; a determinate one is still.
        #expect(M.clockMode(indeterminate: true, wavy: false, reduceMotion: true) == .pulsing)
        #expect(M.clockMode(indeterminate: true, wavy: true, reduceMotion: true) == .pulsing)
        #expect(M.clockMode(indeterminate: false, wavy: true, reduceMotion: true) == .still)
        #expect(M.clockMode(indeterminate: false, wavy: false, reduceMotion: true) == .still)
        // Reduce Motion off: the official motion.
        #expect(M.clockMode(indeterminate: true, wavy: false, reduceMotion: false) == .animating)
        #expect(M.clockMode(indeterminate: false, wavy: true, reduceMotion: false) == .animating)
        #expect(M.clockMode(indeterminate: false, wavy: false, reduceMotion: false) == .still)
        // The pulse is a fade: 1 down to the minimum and back, every period, never outside that range, and it is not constant.
        #expect(M.pulseOpacity(atMilliseconds: 0) == 1)
        #expect(abs(M.pulseOpacity(atMilliseconds: M.pulsePeriodMilliseconds / 2) - M.pulseMinimumOpacity) < 1e-9)
        #expect(abs(M.pulseOpacity(atMilliseconds: M.pulsePeriodMilliseconds) - 1) < 1e-9)
        let samples = stride(from: 0.0, to: 3 * M.pulsePeriodMilliseconds, by: 1000 * M.pulseIntervalSeconds).map(M.pulseOpacity(atMilliseconds:))
        #expect(samples.allSatisfy { $0 >= M.pulseMinimumOpacity - 1e-9 && $0 <= 1 + 1e-9 })
        #expect(Set(samples.map { ($0 * 1000).rounded() }).count > 10, "it takes many different values across a period")
        #expect(M.pulseOpacity(atMilliseconds: .nan) == 1)
        #expect(M.pulseIntervalSeconds > 0 && M.pulseIntervalSeconds <= 1.0 / 10, "redrawn often enough to look smooth")
    }

    @Test func progressColoursAndSpokenValue() {
        #expect(MaterialProgressMetrics.colours == .init(active: .primary, track: .secondaryContainer, stop: .primary))
        #expect(MaterialProgressMetrics.loadingColours(contained: false) == .init(container: nil, indicator: .primary))
        #expect(MaterialProgressMetrics.loadingColours(contained: true) == .init(container: .primaryContainer, indicator: .onPrimaryContainer))
        #expect(MaterialProgressMetrics.accessibilityValue(fraction: 0.425) == "43 percent" || MaterialProgressMetrics.accessibilityValue(fraction: 0.425) == "42 percent")
        #expect(MaterialProgressMetrics.accessibilityValue(fraction: 0) == "0 percent" && MaterialProgressMetrics.accessibilityValue(fraction: 1) == "100 percent")
        #expect(MaterialProgressMetrics.accessibilityValue(fraction: 7) == "100 percent" && MaterialProgressMetrics.accessibilityValue(fraction: -1) == "0 percent")
        #expect(MaterialProgressMetrics.accessibilityValue(fraction: nil) == "in progress" && MaterialProgressMetrics.accessibilityValue(fraction: .nan) == "in progress")
    }

    @Test func progressIsSeenAgainstTheSurface() {
        for (name, s) in Self.schemes {
            for surface in PerchRoles.textSurfaces { #expect(Contrast.ratio(s[.primary], on: s[surface]) >= 3, "progress on \(surface), \(name)") }
            let l = MaterialProgressMetrics.loadingColours(contained: true)
            #expect(Contrast.ratio(s[l.indicator], on: s[l.container!]) >= 3, "contained loading indicator, \(name)")
        }
    }

    @Test func determinateLinearProgressLeavesAGapBeforeTheTrack() {
        let half = MaterialLinearProgressLogic.determinate(width: 200, fraction: 0.5)
        #expect(half.activeWidth == 100 && half.trackStart == 104 && half.trackWidth == 96 && half.showsStop)
        let none = MaterialLinearProgressLogic.determinate(width: 200, fraction: 0)
        #expect(none.activeWidth == 0 && none.trackStart == 0 && none.trackWidth == 200 && none.showsStop, "no active bar and no gap at 0")
        let full = MaterialLinearProgressLogic.determinate(width: 200, fraction: 1)
        #expect(full.activeWidth == 200 && full.trackWidth == 0 && !full.showsStop, "no track and no stop at 100 percent")
        #expect(MaterialLinearProgressLogic.determinate(width: 200, fraction: 7).activeWidth == 200)
        #expect(MaterialLinearProgressLogic.determinate(width: 200, fraction: -3).activeWidth == 0)
        #expect(MaterialLinearProgressLogic.determinate(width: 200, fraction: .nan).activeWidth == 0)
        // Just under full, the track is squeezed but never negative.
        let nearly = MaterialLinearProgressLogic.determinate(width: 200, fraction: 0.99)
        #expect(nearly.trackStart <= 200 && nearly.trackWidth >= 0)
        #expect(MaterialLinearProgressLogic.determinate(width: -5, fraction: 0.5).trackWidth == 0)
    }

    @Test func indeterminateLinearProgressRunsTheOfficialTimeline() {
        typealias L = MaterialLinearProgressLogic
        #expect(L.indeterminateCycleMilliseconds == 1750)
        let start = L.indeterminateLines(atMilliseconds: 0)
        #expect(start.count == 2 && start[0].head == 0 && start[0].tail == 0 && start[1].head == 0 && start[1].tail == 0)
        // The first line's head is done after 1000 ms and its tail after 1250.
        let t1000 = L.indeterminateLines(atMilliseconds: 1000)
        #expect(t1000[0].head == 1 && t1000[0].tail < 1)
        let t1250 = L.indeterminateLines(atMilliseconds: 1250)
        #expect(t1250[0].tail == 1)
        // The second line starts at 650 (head) and 900 (tail) and ends at 1500 and 1750.
        #expect(L.indeterminateLines(atMilliseconds: 600)[1].head == 0 && L.indeterminateLines(atMilliseconds: 700)[1].head > 0)
        #expect(L.indeterminateLines(atMilliseconds: 880)[1].tail == 0 && L.indeterminateLines(atMilliseconds: 950)[1].tail > 0)
        #expect(L.indeterminateLines(atMilliseconds: 1500)[1].head == 1)
        // It repeats, and the head is never behind the tail.
        #expect(L.indeterminateLines(atMilliseconds: 1750) == L.indeterminateLines(atMilliseconds: 0))
        #expect(L.indeterminateLines(atMilliseconds: 1750 * 3 + 700) == L.indeterminateLines(atMilliseconds: 700))
        for ms in stride(from: 0.0, to: 1750, by: 25) {
            for line in L.indeterminateLines(atMilliseconds: ms) { #expect(line.head >= line.tail, "head leads at \(ms)") }
        }
        // Negative and nonsense times are safe.
        #expect(L.indeterminateLines(atMilliseconds: -100).count == 2 && L.indeterminateLines(atMilliseconds: .nan).count == 2)
        // A bar's span.
        let span = L.span(of: .init(tail: 0.25, head: 0.75), width: 200)
        #expect(span.start == 50 && span.length == 100)
    }

    @Test func theTrackShowsBetweenTheMovingBarsWithAGapEitherSide() {
        typealias L = MaterialLinearProgressLogic
        // One bar in the middle: a track piece each side, a gap away from the bar.
        let one = L.trackSegments(width: 200, bars: [(start: 80, length: 40)], gap: 4)
        #expect(one == [0...76, 124...200])
        // Two bars: three pieces.
        let two = L.trackSegments(width: 200, bars: [(start: 20, length: 20), (start: 120, length: 20)], gap: 4)
        #expect(two == [0...16, 44...116, 144...200])
        // Overlapping bars (close enough that their gaps meet) leave no piece between them.
        let near = L.trackSegments(width: 200, bars: [(start: 20, length: 20), (start: 44, length: 20)], gap: 4)
        #expect(near == [0...16, 68...200])
        // A bar at the start or the end leaves just the other side; a bar the whole width leaves none; none leaves all of it.
        #expect(L.trackSegments(width: 200, bars: [(start: 0, length: 50)], gap: 4) == [54...200])
        #expect(L.trackSegments(width: 200, bars: [(start: 150, length: 50)], gap: 4) == [0...146])
        #expect(L.trackSegments(width: 200, bars: [(start: 0, length: 200)], gap: 4).isEmpty)
        #expect(L.trackSegments(width: 200, bars: [], gap: 4) == [0...200])
        #expect(L.trackSegments(width: 200, bars: [(start: 50, length: 0)], gap: 4) == [0...200], "a bar with no length is not there")
        #expect(L.trackSegments(width: 0, bars: [(start: 0, length: 10)]).isEmpty)
    }

    @Test func theCurvesAreTheOfficialOnes() {
        for f in [MaterialCurves.emphasisedAccelerate, MaterialCurves.standard] {
            #expect(abs(f(0)) < 1e-9 && abs(f(1) - 1) < 1e-9)
            var last = -1.0
            for i in 0...20 { let v = f(Double(i) / 20); #expect(v >= last - 1e-9, "monotonic"); last = v }
        }
        // Emphasised accelerate starts slow (under the line); standard starts fast (over it).
        #expect(MaterialCurves.emphasisedAccelerate(0.5) < 0.5)
        #expect(MaterialCurves.standard(0.2) > 0.2)
        // A linear bezier is the identity.
        #expect(abs(MaterialCurves.cubicBezier(0, 0, 1, 1, at: 0.37) - 0.37) < 1e-6)
    }

    @Test func theSpringSettlesAndOvershootsWhenUnderdamped() {
        // The loading indicator's spring: stiffness 200, damping 0.6.
        let s = { (t: Double) in MaterialCurves.springStep(stiffness: 200, dampingRatio: 0.6, at: t) }
        #expect(s(0) == 0 && s(-1) == 0)
        #expect((0..<100).map { Double($0) / 100 }.contains { s($0) > 1 }, "it overshoots")
        #expect(abs(s(2) - 1) < 1e-3, "and settles at 1")
        // It is close to done inside the 650 ms between morphs.
        #expect(abs(s(0.65) - 1) < 0.1)
        // Critically damped never overshoots.
        let c = { (t: Double) in MaterialCurves.springStep(stiffness: 200, dampingRatio: 1, at: t) }
        #expect((0..<200).map { Double($0) / 100 }.allSatisfy { c($0) <= 1 })
        // The same maths gives the numbers the app's springs use: more stiffness settles sooner.
        #expect(abs(MaterialCurves.springStep(stiffness: 800, dampingRatio: 0.6, at: 0.3) - 1) < abs(MaterialCurves.springStep(stiffness: 200, dampingRatio: 0.6, at: 0.3) - 1))
    }

    @Test func theWaveHasTheRightShapeAndAmplitude() {
        #expect(MaterialWave.offset(at: 0, amplitude: 3, wavelength: 40, phase: 0) == 0)
        #expect(abs(MaterialWave.offset(at: 10, amplitude: 3, wavelength: 40, phase: 0) - 3) < 1e-9, "a crest a quarter wavelength in")
        #expect(abs(MaterialWave.offset(at: 30, amplitude: 3, wavelength: 40, phase: 0) + 3) < 1e-9, "a trough three quarters in")
        #expect(abs(MaterialWave.offset(at: 40, amplitude: 3, wavelength: 40, phase: 0)) < 1e-9, "one full wavelength is back at zero")
        #expect(MaterialWave.offset(at: 10, amplitude: 3, wavelength: 0, phase: 0) == 0, "no wavelength, no crash")
        // A wave never leaves the amplitude.
        for x in stride(from: 0.0, to: 200, by: 0.7) { #expect(abs(MaterialWave.offset(at: CGFloat(x), amplitude: 3, wavelength: 40, phase: 1.1)) <= 3 + 1e-9) }
        // No wave below 10 or from 95 percent, whole between.
        #expect([0.0, 0.05, 0.1, 0.95, 1.0].allSatisfy { MaterialWave.amplitudeShare(progress: $0) == 0 })
        #expect([0.11, 0.5, 0.94].allSatisfy { MaterialWave.amplitudeShare(progress: $0) == 1 })
        // One wavelength a second: the phase moves a whole turn in a second, and the crests travel toward the end.
        #expect(abs(MaterialWave.phase(atSeconds: 1) - MaterialWave.phase(atSeconds: 0) + 2 * Double.pi) < 1e-9)
        #expect(MaterialWave.wavesAround(radius: 22, wavelength: 15) == 9, "a 48 point wavy ring has a whole number of waves, about 9")
        #expect(MaterialWave.wavesAround(radius: 0.1, wavelength: 15) == 3 && MaterialWave.wavesAround(radius: 10, wavelength: 0) == 3)
    }

    @Test func circularDeterminateArcsLeaveGapsBetweenTheRoundedEnds() {
        typealias C = MaterialCircularProgressLogic
        let radius: CGFloat = 18, thickness: CGFloat = 4
        let length = 2 * Double.pi * 18
        let half = C.arcs(fraction: 0.5, radius: radius, thickness: thickness)
        let a = half.active!, t = half.track!
        // The active arc is inset by a cap at the start and by a cap at its end: its outer span runs 0 to half the circle.
        #expect(abs(a.lowerBound * length - 2) < 1e-9 && abs(a.upperBound * length - (0.5 * length - 2)) < 1e-9)
        // The clear space between the two rounded ends is the gap (each end sticks out a cap).
        #expect(abs((t.lowerBound - a.upperBound) * length - (4 + 2 * 2)) < 1e-9)
        #expect(abs((1 - t.upperBound + a.lowerBound) * length - (4 + 2 * 2)) < 1e-9, "and the same at the top")
        // None at the ends.
        #expect(C.arcs(fraction: 0, radius: radius, thickness: thickness).active == nil && C.arcs(fraction: 0, radius: radius, thickness: thickness).track != nil)
        #expect(C.arcs(fraction: 1, radius: radius, thickness: thickness).track == nil && C.arcs(fraction: 1, radius: radius, thickness: thickness).active != nil)
        // A sliver is a dot at the middle of its span.
        let sliver = C.arcs(fraction: 0.01, radius: radius, thickness: thickness).active!
        #expect(sliver.lowerBound == sliver.upperBound)
        // Bad input draws nothing and does not crash.
        #expect(C.arcs(fraction: .nan, radius: radius, thickness: thickness).active == nil)
        #expect(C.arcs(fraction: 0.5, radius: 0, thickness: thickness) == .init(active: nil, track: nil))
        // Everything stays inside the circle.
        for f in stride(from: 0.0, through: 1.0, by: 0.05) {
            let arcs = C.arcs(fraction: f, radius: radius, thickness: thickness)
            for r in [arcs.active, arcs.track].compactMap({ $0 }) { #expect(r.lowerBound >= 0 && r.upperBound <= 1 && r.lowerBound <= r.upperBound, "arc at \(f)") }
        }
    }

    @Test func circularIndeterminateRunsTheOfficialTimeline() {
        typealias C = MaterialCircularProgressLogic
        #expect(abs(C.indeterminate(atMilliseconds: 0).fraction - 0.10) < 1e-9, "starts at 10 percent")
        #expect(abs(C.indeterminate(atMilliseconds: 3000).fraction - 0.87) < 1e-9, "peaks at 87 percent half way")
        #expect(abs(C.indeterminate(atMilliseconds: 6000).fraction - 0.10) < 1e-9 || abs(C.indeterminate(atMilliseconds: 6000).fraction - 0.10) < 1e-6, "back to 10")
        #expect(C.indeterminate(atMilliseconds: 0).rotationDegrees == 0)
        // The extra quarter turn is taken early and then held: at 300 ms it has done 90 degrees, so rotation at 300 is above the global part alone.
        let at300 = C.indeterminate(atMilliseconds: 300).rotationDegrees
        #expect(abs(at300 - (1080 * 300 / 6000 + 90)) < 1e-6)
        let at1000 = C.indeterminate(atMilliseconds: 1000).rotationDegrees
        #expect(abs(at1000 - (1080 * 1000 / 6000 + 90)) < 1e-6, "held at 90 between the turns")
        let at1800 = C.indeterminate(atMilliseconds: 1800).rotationDegrees
        #expect(abs(at1800 - (1080 * 1800 / 6000 + 180).truncatingRemainder(dividingBy: 360)) < 1e-6, "the whole is reduced to under 360")
        for ms in stride(from: 0.0, to: 12000, by: 137) {
            let s = C.indeterminate(atMilliseconds: ms)
            #expect(s.fraction >= 0.10 - 1e-9 && s.fraction <= 0.87 + 1e-9 && s.rotationDegrees >= 0 && s.rotationDegrees < 360)
        }
        #expect(C.indeterminate(atMilliseconds: -50).fraction.isFinite && C.indeterminate(atMilliseconds: .nan).fraction.isFinite)
    }

    @Test func theLoadingIndicatorCyclesTheSevenShapes() {
        typealias M = MaterialLoadingMotion
        #expect(MaterialLoadingShape.allCases == [.softBurst, .cookie9, .pentagon, .pill, .sunny, .cookie4, .oval])
        #expect(M.morphIntervalMilliseconds == 650 && M.globalRotationMilliseconds == 4666 && M.springStiffness == 200 && M.springDampingRatio == 0.6)
        let f0 = M.frame(atMilliseconds: 0)
        #expect(f0.from == .softBurst && f0.to == .cookie9 && f0.progress == 0)
        // Each 650 ms the pair moves on one, and after the seventh it wraps to the first.
        #expect(M.frame(atMilliseconds: 650 + 1).from == .cookie9)
        #expect(M.frame(atMilliseconds: 650 * 6 + 1).from == .oval && M.frame(atMilliseconds: 650 * 6 + 1).to == .softBurst)
        #expect(M.frame(atMilliseconds: 650 * 7 + 1).from == .softBurst)
        // The morph has nearly landed by the end of its interval.
        #expect(abs(M.frame(atMilliseconds: 649).progress - 1) < 0.1)
        // Bad times are safe.
        #expect(M.frame(atMilliseconds: -5).from == .softBurst && M.frame(atMilliseconds: .nan).from == .softBurst)
    }

    @Test func everyLoadingShapeFitsItsCircle() {
        for shape in MaterialLoadingShape.allCases {
            let radii = (0..<360).map { shape.radius(at: Double($0) * Double.pi / 180) }
            #expect(radii.allSatisfy { $0 > 0.3 && $0 <= 1 + 1e-9 }, "\(shape) stays within 0.3 to 1 of the circle")
            #expect(abs(radii.max()! - 1) < 0.01, "\(shape) reaches the edge of its circle")
            // It closes up: the profile at 0 and at a whole turn agree, and it has no jumps.
            #expect(abs(shape.radius(at: 0) - shape.radius(at: 2 * Double.pi)) < 1e-9)
            for (a, b) in zip(radii, radii.dropFirst()) { #expect(abs(a - b) < 0.12, "\(shape) has no jump") }
        }
        // A frame's blend is between its two shapes.
        let frame = MaterialLoadingMotion.Frame(from: .softBurst, to: .pill, progress: 0.5, rotationDegrees: 0)
        let mid = MaterialLoadingMotion.radius(frame, at: 0.4)
        let a = MaterialLoadingShape.softBurst.radius(at: 0.4), b = MaterialLoadingShape.pill.radius(at: 0.4)
        #expect(abs(mid - (a + b) / 2) < 1e-9)
    }
}
