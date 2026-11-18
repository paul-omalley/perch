import Foundation
import Testing
@testable import RemapperCore

// The numbers and rules behind the Material buttons: sizes, shapes at rest, pressed and selected, the disabled opacities, the roles each
// style draws with (and that every one is readable), icon buttons, the FAB, button group selection and roving focus, and what VoiceOver
// is told. The values are checked against the official sources named in MaterialButton.swift.

@Suite("Material buttons") struct MaterialButtonTests {
    // MARK: Sizes

    @Test func heightsAndIconsAreTheOfficialOnes() {
        let sizes = MaterialButtonSize.allCases
        #expect(sizes.map(MaterialButtonMetrics.height(for:)) == [32, 40, 56, 96, 136])
        #expect(sizes.map(MaterialButtonMetrics.iconSize(for:)) == [20, 20, 24, 32, 40])
        #expect(sizes.map(MaterialButtonMetrics.horizontalPadding(for:)) == [12, 16, 24, 48, 64])
        #expect(sizes.map(MaterialButtonMetrics.iconLabelSpace(for:)) == [8, 8, 8, 12, 16])
        #expect(sizes.map(MaterialButtonMetrics.outlineWidth(for:)) == [1, 1, 1, 2, 3])
    }

    @Test func theBigActiveButtonsAreMuchBigger() {
        // Large and extra large are what Paul asked for: they must be clearly bigger than a normal button, with bigger type.
        let medium = MaterialButtonMetrics.height(for: .medium)
        #expect(MaterialButtonMetrics.height(for: .large) >= 96 && MaterialButtonMetrics.height(for: .large) > medium)
        #expect(MaterialButtonMetrics.height(for: .extraLarge) >= 136)
        let sizeOf = { (s: MaterialButtonSize) in MaterialTextStyle.style(MaterialButtonMetrics.textRole(for: s)).size }
        #expect(sizeOf(.extraSmall) == 14 && sizeOf(.small) == 14 && sizeOf(.medium) == 16 && sizeOf(.large) == 24 && sizeOf(.extraLarge) == 32)
    }

    @Test func sizesGrowAndTheLabelNeverTouchesTheEdges() {
        let sizes = MaterialButtonSize.allCases
        for (a, b) in zip(sizes, sizes.dropFirst()) {
            #expect(MaterialButtonMetrics.height(for: a) < MaterialButtonMetrics.height(for: b))
            #expect(MaterialButtonMetrics.horizontalPadding(for: a) < MaterialButtonMetrics.horizontalPadding(for: b))
        }
        for s in sizes {
            let line = MaterialTextStyle.style(MaterialButtonMetrics.textRole(for: s)).lineHeight
            #expect(MaterialButtonMetrics.height(for: s) >= max(line, MaterialButtonMetrics.iconSize(for: s)), "\(s) holds its own label and icon")
        }
    }

    @Test func noButtonTextIsBelowTwelvePoints() {
        for s in MaterialButtonSize.allCases { #expect(MaterialTextStyle.style(MaterialButtonMetrics.textRole(for: s)).size >= 12) }
    }

    // MARK: Disabled

    @Test func disabledOpacitiesAreTheCurrentOfficialOnes() {
        #expect(MaterialButtonMetrics.containerAlpha(disabled: false) == 1)
        #expect(MaterialButtonMetrics.containerAlpha(disabled: true) == 0.10)
        #expect(MaterialButtonMetrics.contentAlpha(disabled: false) == 1)
        #expect(MaterialButtonMetrics.contentAlpha(disabled: true) == 0.38)
    }

    // MARK: Shape

    @Test func restingCornersByShapeAndSize() {
        for s in MaterialButtonSize.allCases { #expect(MaterialButtonMetrics.restingCorner(shape: .round, size: s) == .full) }
        let square = MaterialButtonSize.allCases.map { MaterialButtonMetrics.restingCorner(shape: .square, size: $0) }
        #expect(square == [.medium, .medium, .large, .extraLarge, .extraLarge])
    }

    @Test func pressedCornerIsOneTokenPerSizeForRoundAndSquare() {
        let pressed = MaterialButtonSize.allCases.map { MaterialButtonMetrics.pressedCorner(size: $0) }
        #expect(pressed == [.small, .small, .medium, .large, .large])
        for s in MaterialButtonSize.allCases {
            for shape in MaterialButtonShape.allCases {
                #expect(MaterialButtonMetrics.corner(shape: shape, size: s, pressed: true) == MaterialButtonMetrics.pressedCorner(size: s))
            }
        }
    }

    @Test func aPressedSquareButtonGoesSquarerAndARoundOneLeavesThePill() {
        for s in MaterialButtonSize.allCases {
            let height = MaterialButtonMetrics.height(for: s)
            let pressed = MaterialButtonMetrics.pressedCorner(size: s).radius(forHeight: height)
            let square = MaterialButtonMetrics.restingCorner(shape: .square, size: s).radius(forHeight: height)
            let pill = MaterialButtonMetrics.restingCorner(shape: .round, size: s).radius(forHeight: height)
            #expect(pressed < square, "\(s): pressed is squarer than the square shape")
            #expect(pressed < pill, "\(s): pressed is squarer than the pill")
        }
    }

    @Test func aSelectedToggleSwapsItsShape() {
        for s in MaterialButtonSize.allCases {
            #expect(MaterialButtonMetrics.selectedCorner(shape: .round, size: s) == MaterialButtonMetrics.restingCorner(shape: .square, size: s))
            #expect(MaterialButtonMetrics.selectedCorner(shape: .square, size: s) == .full)
            #expect(MaterialButtonMetrics.corner(shape: .round, size: s, selected: true) != MaterialButtonMetrics.corner(shape: .round, size: s))
        }
    }

    @Test func reduceMotionSkipsTheMorphButKeepsTheSelectedShape() {
        for s in MaterialButtonSize.allCases {
            for shape in MaterialButtonShape.allCases {
                #expect(MaterialButtonMetrics.corner(shape: shape, size: s, pressed: true, reduceMotion: true) == MaterialButtonMetrics.restingCorner(shape: shape, size: s))
                #expect(MaterialButtonMetrics.corner(shape: shape, size: s, selected: true, pressed: true, reduceMotion: true)
                        == MaterialButtonMetrics.selectedCorner(shape: shape, size: s), "a selected state is not motion, so it stays")
            }
        }
    }

    @Test func pressedBeatsSelectedBeatsResting() {
        let c = MaterialButtonMetrics.corner(shape: .round, size: .large, selected: true, pressed: true)
        #expect(c == .large)
        #expect(MaterialButtonMetrics.corner(shape: .round, size: .large, selected: true) == .extraLarge)
        #expect(MaterialButtonMetrics.corner(shape: .round, size: .large) == .full)
    }

    // MARK: Colours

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

    private static let states: [(name: String, selected: Bool?)] = [("plain", nil), ("selected", true), ("unselected", false)]

    @Test func theRolesEachStyleDrawsWithAreTheOfficialOnes() {
        func r(_ style: MaterialButtonStyle, _ selected: Bool? = nil, _ destructive: Bool = false) -> MaterialButtonColours {
            MaterialButtonRoles.colours(style: style, selected: selected, destructive: destructive)
        }
        #expect(r(.filled) == MaterialButtonColours(container: .primary, content: .onPrimary, outline: nil))
        #expect(r(.tonal) == MaterialButtonColours(container: .secondaryContainer, content: .onSecondaryContainer, outline: nil))
        #expect(r(.elevated) == MaterialButtonColours(container: .surfaceContainerLow, content: .primary, outline: nil))
        #expect(r(.outlined) == MaterialButtonColours(container: nil, content: .onSurfaceVariant, outline: .outlineVariant))
        #expect(r(.text) == MaterialButtonColours(container: nil, content: .primary, outline: nil))
        // toggle states
        #expect(r(.filled, false) == MaterialButtonColours(container: .surfaceContainer, content: .onSurfaceVariant, outline: nil))
        #expect(r(.filled, true) == r(.filled))
        #expect(r(.tonal, true) == MaterialButtonColours(container: .secondary, content: .onSecondary, outline: nil))
        #expect(r(.elevated, true) == MaterialButtonColours(container: .primary, content: .onPrimary, outline: nil))
        #expect(r(.outlined, true) == MaterialButtonColours(container: .inverseSurface, content: .inverseOnSurface, outline: nil))
        // destructive uses the error family
        #expect(r(.filled, nil, true) == MaterialButtonColours(container: .error, content: .onError, outline: nil))
        #expect(r(.tonal, nil, true) == MaterialButtonColours(container: .errorContainer, content: .onErrorContainer, outline: nil))
        // Material has no destructive button tokens, so these labels are Perch's own call: on-error-container (darker in light, lighter in
        // dark than error), which still reads as red and has headroom on every surface even with a state layer over it.
        #expect(r(.text, nil, true).content == .onErrorContainer)
        #expect(r(.outlined, nil, true).content == .onErrorContainer)
        #expect(r(.elevated, nil, true).content == .onErrorContainer)
        #expect(r(.filled, false, true).content == .onErrorContainer)
        // With Increase Contrast the error container roles flip (about 1.5 : 1 on a surface), so the label is `error` there.
        for style in [MaterialButtonStyle.text, .outlined, .elevated] {
            #expect(MaterialButtonRoles.colours(style: style, destructive: true, increasedContrast: true).content == .error)
        }
        #expect(MaterialButtonRoles.colours(style: .filled, selected: false, destructive: true, increasedContrast: true).content == .error)
        #expect(MaterialButtonRoles.colours(style: .tonal, destructive: true, increasedContrast: true).content == .onErrorContainer, "a container's own pair never changes")
    }

    @Test func everyButtonLabelIsReadableInEveryState() {
        // Label and icon on the container (or, with no container, on every surface the button can sit on), plain, hovered (8 percent
        // layer of the content colour), focused and pressed (10), in every scheme, for every style, toggle state and destructive flag.
        for (name, s) in Self.schemes {
            for style in MaterialButtonStyle.allCases {
                for destructive in [false, true] {
                    for state in Self.states where !(style == .text && state.selected != nil) {
                        let roles = MaterialButtonRoles.colours(style: style, selected: state.selected, destructive: destructive, increasedContrast: name.hasSuffix("high"))
                        let backgrounds = roles.container.map { [$0] } ?? PerchRoles.textSurfaces
                        for background in backgrounds {
                            for layer in [0, MaterialStateLayer.hover, MaterialStateLayer.focus, MaterialStateLayer.pressed] {
                                let container = layer == 0 ? s[background] : MaterialStateLayer.layered(s[roles.content], over: s[background], opacity: layer)
                                let ratio = Contrast.ratio(s[roles.content], on: container)
                                #expect(ratio >= Contrast.minimumText,
                                        "\(style) \(state.name)\(destructive ? " destructive" : "") \(roles.content) on \(background) layer \(layer), \(name): \(ratio)")
                            }
                        }
                    }
                }
            }
        }
    }

    @Test func theFocusRingAndTheEdgeOfAnOutlinedButtonAreSeen() {
        // The focus ring (secondary, outside the button) is on the surface behind the button; it must be at least 3 : 1 there. The
        // outlined button's own edge is the quiet outline-variant, which the official tokens use and which is below 3 : 1 on its own, so
        // at Increase Contrast the view draws the stronger `outline` instead: that one must hold 3 : 1.
        for (name, s) in Self.schemes {
            for surface in PerchRoles.textSurfaces {
                #expect(Contrast.ratio(s[.secondary], on: s[surface]) >= 3, "focus ring on \(surface), \(name)")
                if name.hasSuffix("high") { #expect(Contrast.ratio(s[.outline], on: s[surface]) >= 3, "outline on \(surface), \(name)") }
            }
        }
    }

    @Test func elevationFollowsTheLevels() {
        #expect(MaterialButtonRoles.elevation(style: .elevated, hovered: false, disabled: false) == 1)
        #expect(MaterialButtonRoles.elevation(style: .elevated, hovered: true, disabled: false) == 3)
        #expect(MaterialButtonRoles.elevation(style: .filled, hovered: false, disabled: false) == 0)
        #expect(MaterialButtonRoles.elevation(style: .filled, hovered: true, disabled: false) == 1)
        #expect(MaterialButtonRoles.elevation(style: .tonal, hovered: true, disabled: false) == 1)
        for style in MaterialButtonStyle.allCases {
            #expect(MaterialButtonRoles.elevation(style: style, hovered: true, disabled: true) == 0, "\(style) is flat while disabled")
        }
        #expect(MaterialButtonRoles.elevation(style: .outlined, hovered: true, disabled: false) == 0)
        #expect(MaterialButtonRoles.elevation(style: .text, hovered: true, disabled: false) == 0)
    }

    // MARK: Icon buttons

    @Test func iconButtonSizesAreTheOfficialOnes() {
        let sizes = MaterialButtonSize.allCases
        #expect(sizes.map(MaterialIconButtonMetrics.height(for:)) == [32, 40, 56, 96, 136])
        #expect(sizes.map(MaterialIconButtonMetrics.iconSize(for:)) == [20, 24, 24, 32, 40])
        #expect(sizes.map { MaterialIconButtonMetrics.width(for: $0) } == [32, 40, 56, 96, 136], "the default width is a square")
        #expect(sizes.map { MaterialIconButtonMetrics.width(for: $0, width: .narrow) } == [28, 32, 48, 64, 104])
        #expect(sizes.map { MaterialIconButtonMetrics.width(for: $0, width: .wide) } == [40, 52, 72, 128, 184])
        for s in sizes {
            #expect(MaterialIconButtonMetrics.width(for: s, width: .narrow) < MaterialIconButtonMetrics.width(for: s))
            #expect(MaterialIconButtonMetrics.width(for: s) < MaterialIconButtonMetrics.width(for: s, width: .wide))
        }
    }

    @Test func everyIconButtonHasAtLeastAFortyPointHitTarget() {
        #expect(MaterialButtonMetrics.minimumHitTarget == 40)
        for s in MaterialButtonSize.allCases {
            for w in MaterialIconButtonMetrics.Width.allCases {
                #expect(MaterialIconButtonMetrics.hitWidth(for: s, width: w) >= 40, "\(s) \(w)")
                #expect(MaterialIconButtonMetrics.hitWidth(for: s, width: w) >= MaterialIconButtonMetrics.width(for: s, width: w))
            }
            #expect(MaterialIconButtonMetrics.hitHeight(for: s) >= 40)
        }
        // The extra small one is drawn at 32 and hit at 40.
        #expect(MaterialIconButtonMetrics.height(for: .extraSmall) == 32 && MaterialIconButtonMetrics.hitHeight(for: .extraSmall) == 40)
    }

    @Test func iconButtonRolesAreTheOfficialOnesAndReadable() {
        #expect(MaterialIconButtonMetrics.colours(style: .standard) == MaterialButtonColours(container: nil, content: .onSurfaceVariant, outline: nil))
        #expect(MaterialIconButtonMetrics.colours(style: .filled) == MaterialButtonColours(container: .primary, content: .onPrimary, outline: nil))
        #expect(MaterialIconButtonMetrics.colours(style: .tonal) == MaterialButtonColours(container: .secondaryContainer, content: .onSecondaryContainer, outline: nil))
        #expect(MaterialIconButtonMetrics.colours(style: .outlined) == MaterialButtonColours(container: nil, content: .onSurfaceVariant, outline: .outlineVariant))
        for (name, s) in Self.schemes {
            for style in MaterialIconButtonStyle.allCases {
                let roles = MaterialIconButtonMetrics.colours(style: style)
                for background in roles.container.map({ [$0] }) ?? PerchRoles.textSurfaces {
                    for layer in [0, MaterialStateLayer.hover, MaterialStateLayer.pressed] {
                        let container = layer == 0 ? s[background] : MaterialStateLayer.layered(s[roles.content], over: s[background], opacity: layer)
                        // An icon is non-text, so 3 : 1 is the floor; the official roles are all far above that.
                        #expect(Contrast.ratio(s[roles.content], on: container) >= 3, "\(style) icon on \(background) layer \(layer), \(name)")
                    }
                }
            }
        }
    }

    // MARK: Floating action buttons

    @Test func fabSizesAreTheOfficialOnes() {
        let sizes = MaterialFABMetrics.Size.allCases
        #expect(sizes.map(MaterialFABMetrics.side(for:)) == [40, 56, 80, 96])
        #expect(sizes.map(MaterialFABMetrics.iconSize(for:)) == [24, 24, 28, 36])
        #expect(sizes.map(MaterialFABMetrics.corner(for:)) == [.medium, .large, .largeIncreased, .extraLarge])
        #expect(sizes.map(MaterialFABMetrics.extendedSideSpace(for:)) == [16, 16, 26, 28])
        #expect(sizes.map(MaterialFABMetrics.extendedIconLabelSpace(for:)) == [8, 8, 12, 16])
        #expect(sizes.map(MaterialFABMetrics.extendedTextRole(for:)) == [.titleMedium, .titleMedium, .titleLarge, .headlineSmall])
        #expect(sizes.map(MaterialFABMetrics.extendedHeight(for:)) == [56, 56, 80, 96])
        #expect(MaterialFABMetrics.elevation(hovered: false) == 6 && MaterialFABMetrics.elevation(hovered: true) == 8)
        #expect(MaterialFABMetrics.colours == MaterialButtonColours(container: .primaryContainer, content: .onPrimaryContainer, outline: nil))
    }

    @Test func theFABIsReadableAndStandsApartFromTheSurface() {
        for (name, s) in Self.schemes {
            for layer in [0, MaterialStateLayer.hover, MaterialStateLayer.pressed] {
                let container = layer == 0 ? s[.primaryContainer] : MaterialStateLayer.layered(s[.onPrimaryContainer], over: s[.primaryContainer], opacity: layer)
                #expect(Contrast.ratio(s[.onPrimaryContainer], on: container) >= 4.5, "FAB label layer \(layer), \(name)")
            }
        }
    }

    // MARK: Group selection

    private let allOn = [true, true, true, true]

    @Test func singleSelectChoosesOneAndKeepsIt() {
        var sel: Set<Int> = []
        sel = MaterialButtonGroupLogic.activate(index: 1, selection: sel, mode: .single, enabled: allOn)
        #expect(sel == [1])
        sel = MaterialButtonGroupLogic.activate(index: 3, selection: sel, mode: .single, enabled: allOn)
        #expect(sel == [3])
        sel = MaterialButtonGroupLogic.activate(index: 3, selection: sel, mode: .single, enabled: allOn)
        #expect(sel == [3], "choosing the chosen one again keeps it")
        #expect(MaterialButtonGroupLogic.activate(index: 3, selection: [3], mode: .single, enabled: allOn, allowsEmpty: true) == [])
    }

    @Test func multiSelectTogglesEachMember() {
        var sel: Set<Int> = []
        for i in [0, 2, 3] { sel = MaterialButtonGroupLogic.activate(index: i, selection: sel, mode: .multiple, enabled: allOn) }
        #expect(sel == [0, 2, 3])
        sel = MaterialButtonGroupLogic.activate(index: 2, selection: sel, mode: .multiple, enabled: allOn)
        #expect(sel == [0, 3])
    }

    @Test func aGroupWithNoSelectionNeverSelects() {
        #expect(MaterialButtonGroupLogic.activate(index: 0, selection: [], mode: .none, enabled: allOn) == [])
    }

    @Test func disabledMembersAreSkipped() {
        let enabled = [true, false, true, true]
        for mode in [MaterialButtonGroupMode.single, .multiple] {
            #expect(MaterialButtonGroupLogic.activate(index: 1, selection: [0], mode: mode, enabled: enabled) == [0])
        }
        #expect(MaterialButtonGroupLogic.activate(index: 9, selection: [0], mode: .multiple, enabled: enabled) == [0], "out of range changes nothing")
        #expect(MaterialButtonGroupLogic.activate(index: -1, selection: [0], mode: .multiple, enabled: enabled) == [0])
    }

    @Test func aBadStoredSelectionIsTidied() {
        #expect(MaterialButtonGroupLogic.normalised([7, 2, 1], mode: .single, count: 4) == [1])
        #expect(MaterialButtonGroupLogic.normalised([7], mode: .single, count: 4) == [])
        #expect(MaterialButtonGroupLogic.normalised([7, 2, -1, 1], mode: .multiple, count: 4) == [1, 2])
        #expect(MaterialButtonGroupLogic.normalised([1, 2], mode: .none, count: 4) == [])
    }

    // MARK: Roving focus

    @Test func arrowsMoveFocusAndWrap() {
        let on = [true, true, true, true]
        #expect(MaterialButtonGroupLogic.focus(from: 0, step: .next, enabled: on) == 1)
        #expect(MaterialButtonGroupLogic.focus(from: 3, step: .next, enabled: on) == 0, "right from the last wraps to the first")
        #expect(MaterialButtonGroupLogic.focus(from: 0, step: .previous, enabled: on) == 3, "left from the first wraps to the last")
        #expect(MaterialButtonGroupLogic.focus(from: 2, step: .previous, enabled: on) == 1)
        #expect(MaterialButtonGroupLogic.focus(from: 2, step: .first, enabled: on) == 0)
        #expect(MaterialButtonGroupLogic.focus(from: 1, step: .last, enabled: on) == 3)
    }

    @Test func focusSkipsDisabledMembersIncludingAcrossTheWrap() {
        let enabled = [false, true, false, true, false]
        #expect(MaterialButtonGroupLogic.focus(from: 1, step: .next, enabled: enabled) == 3)
        #expect(MaterialButtonGroupLogic.focus(from: 3, step: .next, enabled: enabled) == 1, "wraps over the disabled last and first")
        #expect(MaterialButtonGroupLogic.focus(from: 1, step: .previous, enabled: enabled) == 3)
        #expect(MaterialButtonGroupLogic.focus(from: 0, step: .next, enabled: enabled) == 1, "from a disabled one it still moves on")
        #expect(MaterialButtonGroupLogic.focus(from: 0, step: .first, enabled: enabled) == 1)
        #expect(MaterialButtonGroupLogic.focus(from: 0, step: .last, enabled: enabled) == 3)
    }

    @Test func focusHasNowhereToGoWhenNothingIsEnabledAndStaysWhenOnlyOneIs() {
        #expect(MaterialButtonGroupLogic.focus(from: 0, step: .next, enabled: [false, false]) == nil)
        #expect(MaterialButtonGroupLogic.focus(from: nil, step: .next, enabled: []) == nil)
        #expect(MaterialButtonGroupLogic.focus(from: 1, step: .next, enabled: [false, true, false]) == 1)
        #expect(MaterialButtonGroupLogic.focus(from: 1, step: .previous, enabled: [false, true, false]) == 1)
    }

    @Test func focusFromNothingLandsOnTheFirstOrLastEnabled() {
        let enabled = [false, true, true, false]
        #expect(MaterialButtonGroupLogic.focus(from: nil, step: .next, enabled: enabled) == 1)
        #expect(MaterialButtonGroupLogic.focus(from: nil, step: .previous, enabled: enabled) == 2)
        #expect(MaterialButtonGroupLogic.focus(from: 17, step: .next, enabled: enabled) == 1, "a stale index counts as nothing")
    }

    @Test func theTabStopIsTheLastFocusedThenTheSelectedThenTheFirstEnabled() {
        let enabled = [false, true, true, true]
        #expect(MaterialButtonGroupLogic.tabStop(lastFocused: 3, selection: [2], enabled: enabled) == 3)
        #expect(MaterialButtonGroupLogic.tabStop(lastFocused: nil, selection: [2], enabled: enabled) == 2)
        #expect(MaterialButtonGroupLogic.tabStop(lastFocused: 0, selection: [0, 2], enabled: enabled) == 2, "a disabled last-focused one cannot hold the stop")
        #expect(MaterialButtonGroupLogic.tabStop(lastFocused: nil, selection: [], enabled: enabled) == 1)
        #expect(MaterialButtonGroupLogic.tabStop(lastFocused: nil, selection: [], enabled: [false, false]) == nil)
    }

    // MARK: Group spacing and corners

    @Test func groupSpacingIsTheOfficialOne() {
        #expect(MaterialButtonSize.allCases.map(MaterialButtonGroupLogic.standardSpacing(for:)) == [18, 12, 8, 8, 8])
        #expect(MaterialButtonGroupLogic.connectedSpacing == 2)
    }

    @Test func connectedMembersArePillsAtTheEndsAndSquarerBetween() {
        func c(_ i: Int, selected: Bool = false, pressed: Bool = false) -> MaterialButtonGroupLogic.Corners {
            MaterialButtonGroupLogic.connectedCorners(index: i, count: 3, size: .small, selected: selected, pressed: pressed)
        }
        #expect(c(0) == .init(leading: .full, trailing: .small))
        #expect(c(1) == .init(leading: .small, trailing: .small))
        #expect(c(2) == .init(leading: .small, trailing: .full))
        #expect(c(1, selected: true) == .init(leading: .full, trailing: .full), "a selected member is a pill all round")
        #expect(c(1, pressed: true) == .init(leading: .extraSmall, trailing: .extraSmall))
        #expect(c(0, pressed: true) == .init(leading: .full, trailing: .extraSmall), "the outer end of the group stays round")
        #expect(MaterialButtonGroupLogic.connectedCorners(index: 1, count: 3, size: .small, selected: false, pressed: true, reduceMotion: true)
                == .init(leading: .small, trailing: .small))
        #expect(MaterialButtonGroupLogic.connectedCorners(index: 0, count: 1, size: .small, selected: false, pressed: false) == .init(leading: .full, trailing: .full))
    }

    @Test func connectedInnerCornersByAndPressedAreTheOfficialOnes() {
        #expect(MaterialButtonSize.allCases.map(MaterialButtonGroupLogic.innerCorner(for:)) == [.small, .small, .small, .large, .largeIncreased])
        #expect(MaterialButtonSize.allCases.map(MaterialButtonGroupLogic.pressedInnerCorner(for:)) == [.extraSmall, .extraSmall, .extraSmall, .medium, .large])
    }

    // MARK: What VoiceOver is told

    @Test func aButtonIsAButtonWithItsTitleAsItsLabel() {
        let m = MaterialAccessibilityModel.button(label: "Save changes")
        #expect(m.label == "Save changes" && m.traits == [.button] && m.value == nil && m.isEnabled)
        #expect(!MaterialAccessibilityModel.button(label: "Save", enabled: false).isEnabled)
    }

    @Test func aToggleSaysOnOrOffAndIsMarkedSelectedWhenOn() {
        let on = MaterialAccessibilityModel.toggle(label: "Bold", isOn: true)
        let off = MaterialAccessibilityModel.toggle(label: "Bold", isOn: false)
        #expect(on.traits == [.button, .toggle, .selected] && on.value == "on")
        #expect(off.traits == [.button, .toggle] && off.value == "off")
        #expect(on.label == "Bold" && off.label == "Bold")
    }

    @Test func groupMembersKeepTheirOwnLabelAndSelectedState() {
        let single = MaterialAccessibilityModel.groupMember(label: "Week", selected: true, mode: .single)
        #expect(single.label == "Week" && single.traits == [.button, .selected] && single.value == nil)
        #expect(MaterialAccessibilityModel.groupMember(label: "Day", selected: false, mode: .single).traits == [.button])
        let multi = MaterialAccessibilityModel.groupMember(label: "Mon", selected: true, mode: .multiple)
        #expect(multi.traits == [.button, .toggle, .selected] && multi.value == "on")
        #expect(MaterialAccessibilityModel.groupMember(label: "Tue", selected: false, mode: .multiple).value == "off")
        #expect(MaterialAccessibilityModel.groupMember(label: "Go", selected: false, mode: .none).traits == [.button])
        #expect(!MaterialAccessibilityModel.groupMember(label: "X", selected: false, mode: .single, enabled: false).isEnabled)
    }
}

// The views cannot be imported by these tests (the app is an executable), so what makes them keyboard and VoiceOver correct is held to the
// source: every control applies the accessibility model and the keyboard activation, and takes a required label.
@Suite("Material button views") struct MaterialButtonViewSourceTests {
    private func source(_ name: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("Sources/TrackballRemapper/Material/\(name)"), encoding: .utf8)
    }

    @Test func everyControlAppliesTheModelAndTheKeyboardActivation() throws {
        for name in ["MaterialButton.swift", "MaterialIconButton.swift", "MaterialFAB.swift", "MaterialButtonGroup.swift"] {
            let text = try source(name)
            #expect(text.contains(".materialAccessibility("), "\(name) must tell VoiceOver what it is")
            #expect(text.contains("materialKeyboardActivation(") || text.contains(".onKeyPress"), "\(name) must handle Space and Return")
        }
        let base = try source("MaterialButton.swift")
        #expect(base.contains(".accessibilityAddTraits(model.traits.contains(.button) ? .isButton : [])"))
        #expect(base.contains(".accessibilityAddTraits(model.traits.contains(.toggle) ? .isToggle : [])"))
        #expect(base.contains(".accessibilityAddTraits(model.traits.contains(.selected) ? .isSelected : [])"))
        #expect(base.contains(".accessibilityValue(value)"))
        #expect(base.contains(".focusable(isFocusable)"))
        #expect(base.contains("focusable(false)"), "the Button itself is not a second Tab stop beside the control's own (Full Keyboard Access on)")
        #expect(base.contains("press.key == .space || (press.key == .return && activatesOnReturn)"))
        #expect(base.contains(".focusEffectDisabled()"), "the chrome draws the Material focus ring, so the system's is off")
    }

    @Test func theElementKeepsTheButtonsOwnPressAction() throws {
        // `accessibilityElement(children: .ignore)` on a Button lost its press action (accessibilityPerformPress returned false, found with
        // `TrackballRemapper --material-a11y-check`); `.combine` keeps it. The runtime check is the proof; this stops the regression.
        let base = try source("MaterialButton.swift")
        #expect(base.contains("accessibilityElement(children: .combine)"))
        #expect(!base.contains("accessibilityElement(children: .ignore)"))
        let check = try source("MaterialAccessibilityCheck.swift")
        #expect(check.contains("accessibilityPerformPress") && check.contains("Tab stops"))
    }

    @Test func iconOnlyControlsTakeARequiredLabel() throws {
        // `label` has no default value, so a caller cannot leave it out.
        let icon = try source("MaterialIconButton.swift")
        #expect(icon.contains("let label: String") && !icon.contains("label: String ="))
        let fab = try source("MaterialFAB.swift")
        #expect(fab.contains("let label: String") && !fab.contains("label: String ="))
    }

    @Test func theGroupHasARovingTabStopAndArrowKeys() throws {
        let group = try source("MaterialButtonGroup.swift")
        #expect(group.contains(".focusable(index == tabStop)"))
        #expect(group.contains(".leftArrow") && group.contains(".rightArrow") && group.contains(".home") && group.contains(".end"))
        #expect(group.contains(".accessibilityElement(children: .contain)") && group.contains(".accessibilityLabel(label)"))
    }

    @Test func reduceMotionIsHonouredByEveryAnimatedShape() throws {
        for name in ["MaterialButton.swift", "MaterialIconButton.swift"] {
            let text = try source(name)
            #expect(text.contains("accessibilityReduceMotion") && text.contains("reduceMotion ? nil : PerchMotion.morph"), "\(name)")
        }
    }
}
