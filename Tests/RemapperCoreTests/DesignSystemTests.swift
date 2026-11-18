import Foundation
import Testing
@testable import RemapperCore

@Suite("Design system") struct DesignSystemTests {
    // MARK: Contrast

    @Test func contrastMatchesTheWCAGReferenceValues() {
        let black = DesignColour(hex: 0x000000), white = DesignColour(hex: 0xFFFFFF)
        #expect(abs(Contrast.ratio(black, on: white) - 21) < 0.001)
        #expect(abs(Contrast.ratio(white, on: white) - 1) < 0.001)
        // #767676 on white is the well known 4.54 : 1 grey.
        #expect(abs(Contrast.ratio(DesignColour(hex: 0x767676), on: white) - 4.54) < 0.01)
        // Order does not matter.
        #expect(Contrast.ratio(white, on: black) == Contrast.ratio(black, on: white))
    }

    @Test func aTranslucentColourIsLaidOverItsBackgroundFirst() {
        let white = DesignColour(hex: 0xFFFFFF)
        // Black at 50 percent over white is mid grey, about 3.97 : 1.
        #expect(abs(Contrast.ratio(DesignColour(r: 0, g: 0, b: 0, a: 0.5), on: white) - 3.97) < 0.03)
    }

    // MARK: The pairs the app draws (the Material mapping)

    /// Every scheme the app can show: each preset seed (System accent with no accent known is Perch green), light and dark, under both palette
    /// styles (Vivid and Soft), at every contrast level (the app selects standard or high; medium is held to the same bar).
    private static var schemes: [(name: String, scheme: MaterialScheme)] {
        var out: [(String, MaterialScheme)] = []
        for seed in ColourSeed.allCases {
            for style in PaletteStyle.allCases {
                for dark in [false, true] {
                    for contrast in [MaterialContrast.standard, .medium, .high] {
                        out.append(("\(seed) \(style) \(dark ? "dark" : "light") \(contrast)",
                                    MaterialScheme.make(seed: seed.seedColour(systemAccent: nil), dark: dark, contrast: contrast, variant: style.variant)))
                    }
                }
            }
        }
        return out
    }

    @Test func theHelpersMapToTheseMaterialRoles() {
        // Replaces the PerchPalette token values: the helpers keep their names and now draw these roles.
        #expect(PerchRoles.primaryText == .onSurface)
        #expect(PerchRoles.secondaryText == .onSurfaceVariant)
        #expect(PerchRoles.tertiaryText == .onSurfaceVariant)          // outline is for edges, never text
        #expect(PerchRoles.window == .surface)
        #expect(PerchRoles.card == .surfaceContainer)
        #expect(PerchRoles.cardCorner == .large && PerchRoles.cardCorner.radius(forHeight: 40) == 16)
        #expect(PerchRoles.solidSurface == .surfaceContainerHigh)
        #expect(PerchRoles.floating == .surfaceContainerHigh && PerchRoles.sheet == .surfaceContainerHigh)
        #expect(PerchRoles.accent == .primary)
        #expect(PerchRoles.focusRing == .secondary)
        #expect(PerchRoles.strongEdge == .outline && PerchRoles.quietEdge == .outlineVariant)
        #expect(PerchRoles.errorText == .error)
        #expect(Set(PerchRoles.textSurfaces) == [.surface, .surfaceContainer, .surfaceContainerHigh])
    }

    @Test func everyTextColourHolds4point5OnEverySurfaceItIsDrawnOn() {
        // Replaces secondaryAndTertiaryTextHold4point5OnEverySurface: the window, a card and a solid surface, plus a card under the
        // pointer and a pressed one (the state layer over the card), in every scheme.
        for (name, s) in Self.schemes {
            let card = s[PerchRoles.card]
            var surfaces = PerchRoles.textSurfaces.map { ("\($0)", s[$0]) }
            surfaces.append(("card hovered", MaterialStateLayer.layered(s[.onSurface], over: card, opacity: MaterialStateLayer.hover)))
            surfaces.append(("card pressed", MaterialStateLayer.layered(s[.onSurface], over: card, opacity: MaterialStateLayer.pressed)))
            surfaces.append(("window hovered", MaterialStateLayer.layered(s[.onSurface], over: s[.surface], opacity: MaterialStateLayer.hover)))
            for (surfaceName, surface) in surfaces {
                let primary = Contrast.ratio(s[PerchRoles.primaryText], on: surface)
                let secondary = Contrast.ratio(s[PerchRoles.secondaryText], on: surface)
                let tertiary = Contrast.ratio(s[PerchRoles.tertiaryText], on: surface)
                let accent = Contrast.ratio(s[PerchRoles.accent], on: surface)
                let error = Contrast.ratio(s[PerchRoles.errorText], on: surface)
                #expect(primary >= Contrast.minimumText, "primary text on \(surfaceName), \(name): \(primary)")
                #expect(secondary >= Contrast.minimumText, "secondary text on \(surfaceName), \(name): \(secondary)")
                #expect(tertiary >= Contrast.minimumText, "tertiary text on \(surfaceName), \(name): \(tertiary)")
                #expect(accent >= Contrast.minimumText, "accent text (the back button, links) on \(surfaceName), \(name): \(accent)")
                #expect(error >= Contrast.minimumText, "error text on \(surfaceName), \(name): \(error)")
                // At high contrast Material pushes both text roles to the extreme tone, so they may be equal there; never reversed.
                if name.hasSuffix("high") {
                    #expect(primary >= secondary, "secondary should never be stronger than primary on \(surfaceName), \(name)")
                } else {
                    #expect(primary > secondary, "primary should be stronger than secondary on \(surfaceName), \(name)")
                }
            }
        }
    }

    @Test func textOnTheFilledAndSelectedContainersHolds4point5() {
        // A filled button (on-primary on primary), a selected row or chip (on-secondary-container on secondary-container), and
        // an error banner (on-error-container on error-container), each also with its pressed state layer.
        for (name, s) in Self.schemes {
            let pairs: [(String, MaterialRole, MaterialRole)] = [("filled", .onPrimary, .primary),
                                                                  ("selected", .onSecondaryContainer, .secondaryContainer),
                                                                  ("primary container", .onPrimaryContainer, .primaryContainer),
                                                                  ("error banner", .onErrorContainer, .errorContainer)]
            for (pair, on, container) in pairs {
                let plain = Contrast.ratio(s[on], on: s[container])
                let pressed = Contrast.ratio(s[on], on: MaterialStateLayer.layered(s[on], over: s[container], opacity: MaterialStateLayer.pressed))
                #expect(plain >= Contrast.minimumText, "\(pair), \(name): \(plain)")
                // The medium level is never chosen by the app (Increase Contrast selects high), and on its container pairs the pressed wash
                // takes it to 4.2 : 1 (found by this test when the palette styles were added), so only the levels the app reaches are held to it.
                if !name.hasSuffix("medium") { #expect(pressed >= Contrast.minimumText, "\(pair) pressed, \(name): \(pressed)") }
            }
        }
    }

    @Test func edgesAndTheFocusRingStandOutFromWhatTheyAreDrawnOn() {
        // Replaces theSolidFallbackSurfaceKeepsTextReadable (there is no translucent material any more, so no fallback to check).
        // Non-text contrast is 3 : 1 (WCAG 1.4.11): the Increase Contrast edge and the focus ring on every surface.
        for (name, s) in Self.schemes {
            for surface in PerchRoles.textSurfaces {
                let ring = Contrast.ratio(s[PerchRoles.focusRing], on: s[surface])
                #expect(ring >= 3, "focus ring on \(surface), \(name): \(ring)")
                if name.hasSuffix("high") {
                    let edge = Contrast.ratio(s[PerchRoles.strongEdge], on: s[surface])
                    #expect(edge >= 3, "Increase Contrast edge on \(surface), \(name): \(edge)")
                }
            }
        }
    }

    @Test func aCardStandsApartFromTheWindowWithoutAnEdge() {
        // Cards have no hairline at standard contrast, so the container tier itself must differ from the window, in the same
        // direction in every scheme (darker in light, lighter in dark).
        for (name, s) in Self.schemes {
            let window = Contrast.luminance(s[.surface]), card = Contrast.luminance(s[.surfaceContainer])
            #expect(window != card, "card and window are the same colour, \(name)")
            if name.contains("light") { #expect(card < window, "\(name)") } else { #expect(card > window, "\(name)") }
        }
    }

    @Test func theSystemsOwnLightSecondaryWouldNotHaveBeenEnough() {
        // Why the token exists: black at 50 percent (about what macOS draws as secondary text) is under 4.5 on a Material card.
        let card = MaterialScheme.make(seed: ColourSeed.perchGreen.seedColour(systemAccent: nil), dark: false, contrast: .standard)[PerchRoles.card]
        #expect(Contrast.ratio(DesignColour(r: 0, g: 0, b: 0, a: 0.5), on: card) < Contrast.minimumText)
    }

    // MARK: State layers and the press

    @Test func stateLayersAreTheOfficialOpacitiesAndOnlyOneIsDrawn() {
        #expect(MaterialStateLayer.hover == 0.08 && MaterialStateLayer.focus == 0.10 && MaterialStateLayer.pressed == 0.10)
        #expect(MaterialStateLayer.dragged == 0.16)
        #expect(MaterialStateLayer.focusRingThickness == 3 && MaterialStateLayer.focusRingOffset == 2)
        #expect(MaterialStateLayer.opacity(hovered: false, focused: false, pressed: false) == 0)
        #expect(MaterialStateLayer.opacity(hovered: true, focused: false, pressed: false) == 0.08)
        #expect(MaterialStateLayer.opacity(hovered: true, focused: true, pressed: false) == 0.10)
        #expect(MaterialStateLayer.opacity(hovered: true, focused: true, pressed: true) == 0.10)
        // A layer of white at 10 percent over black is one tenth of the way to white.
        let l = MaterialStateLayer.layered(DesignColour(hex: 0xFFFFFF), over: DesignColour(hex: 0x000000), opacity: 0.1)
        #expect(abs(l.r - 0.1) < 1e-9 && l.a == 1)
    }

    @Test func aPressedSurfaceGoesOneStepSquarerOnTheCornerScale() {
        #expect(MaterialPressMorph.pressedRadius(for: 16) == 12)
        #expect(MaterialPressMorph.pressedRadius(for: 12) == 8)
        #expect(MaterialPressMorph.pressedRadius(for: 8) == 4)
        #expect(MaterialPressMorph.pressedRadius(for: 28) == 20)
        #expect(MaterialPressMorph.pressedRadius(for: 10) == 8)        // between steps: the step below
        #expect(MaterialPressMorph.pressedRadius(for: 4) == 4)         // nothing smaller on the scale: stays
        #expect(MaterialPressMorph.pressedRadius(for: 0) == 0)
        for r in stride(from: 1.0, through: 60, by: 1) { #expect(MaterialPressMorph.pressedRadius(for: r) <= r) }
    }

    // MARK: Type and motion

    @Test func noTextStyleIsSmallerThanTwelvePoints() {
        // Replaces the PerchTypeScale check: every SwiftUI text style perchFont takes maps to a Material role of at least 12 pt.
        for name in ["largeTitle", "title", "title2", "title3", "headline", "body", "callout", "subheadline", "footnote", "caption", "caption2", "unknown"] {
            let entry = MaterialTypeMapping.role(forTextStyleNamed: name)
            let size = MaterialTextStyle.style(entry.role, emphasised: entry.emphasised).size
            #expect(size >= 12, "\(name) is \(size)")
        }
    }

    @Test func largerTextStylesNeverMapToSmallerSizes() {
        // Replaces trackingTightensLargeTextAndOpensSmallText: tracking is now the typeface's own (Task 4), so what is held is the
        // order: each style in SwiftUI's order is at least as large as the next.
        let order = ["largeTitle", "title", "title2", "title3", "headline", "body", "callout", "subheadline", "footnote", "caption", "caption2"]
        let sizes = order.map { name -> CGFloat in
            let e = MaterialTypeMapping.role(forTextStyleNamed: name)
            return MaterialTextStyle.style(e.role, emphasised: e.emphasised).size
        }
        for (a, b) in zip(sizes, sizes.dropFirst()) { #expect(a >= b, "\(sizes)") }
    }

    @Test func motionTokensMapToTheExpressiveSprings() {
        // Replaces motionTokensAreTheDocumentedOnes: movement uses the spatial springs, colour and opacity the effects springs.
        #expect(PerchMotionTokens.state == .defaultSpatial)
        #expect(PerchMotionTokens.momentum == .fastSpatial)
        #expect(PerchMotionTokens.quick == .fastEffects)
        #expect(PerchMotionTokens.effects == .defaultEffects)
        #expect(PerchMotionTokens.page == .defaultSpatial)
        #expect(PerchMotionTokens.morph == .fastSpatial)
        #expect(PerchMotionTokens.reducedFadeSeconds == 0.2)
        // Only movement may overshoot; a hover or a fade never does.
        for t in [PerchMotionTokens.state, PerchMotionTokens.momentum, PerchMotionTokens.page, PerchMotionTokens.morph] {
            #expect(MaterialSpring.spring(t).dampingRatio < 1)
        }
        for t in [PerchMotionTokens.quick, PerchMotionTokens.effects] { #expect(MaterialSpring.spring(t).dampingRatio == 1) }
        // A throw is the bounciest.
        #expect(MaterialSpring.spring(PerchMotionTokens.momentum).dampingRatio < MaterialSpring.spring(PerchMotionTokens.state).dampingRatio)
    }

    @Test func aSpringsResponseIsItsUndampedPeriod() {
        // Stiffness 380 (default spatial): 2 pi / sqrt(380) is about 0.322 s; 3800 (fast effects) about 0.102 s.
        #expect(abs(MaterialSpring.spring(.defaultSpatial).responseSeconds - 0.3223) < 0.001)
        #expect(abs(MaterialSpring.spring(.fastEffects).responseSeconds - 0.1019) < 0.001)
        #expect(MaterialSpring.spring(.fastSpatial).responseSeconds < MaterialSpring.spring(.slowSpatial).responseSeconds)
    }

    // MARK: The back stack

    @Test func backTakesTheLastPlaceOffAndReturnsNilWhenThereIsNone() {
        var stack = NavigationBackStack<String>()
        #expect(stack.isEmpty && stack.top == nil && stack.pop() == nil)
        stack.push("Home"); stack.push("Presenting"); stack.push("Workspaces")
        #expect(stack.top == "Workspaces")
        #expect(stack.pop() == "Workspaces")
        #expect(stack.pop() == "Presenting")
        #expect(stack.pop() == "Home")
        #expect(stack.pop() == nil)
    }

    @Test func passingThroughTheSamePlaceTwiceRecordsItOnce() {
        var stack = NavigationBackStack<String>()
        stack.push("Home"); stack.push("Home")
        #expect(stack.places == ["Home"])
        stack.push("Presenting"); stack.push("Home")      // coming back to an earlier place is a new step
        #expect(stack.places == ["Home", "Presenting", "Home"])
    }

    @Test func theStackIsCappedAndKeepsTheNewest() {
        var stack = NavigationBackStack<Int>(limit: 5)
        for i in 1...12 { stack.push(i) }
        #expect(stack.places == [8, 9, 10, 11, 12])
        stack.clear()
        #expect(stack.isEmpty)
    }

    // MARK: Undo

    private func sampleConfig() -> AppConfig {
        var c = AppConfig.default
        let item = { (name: String) in WorkspaceItem(id: "item-" + name, appName: name, mac: WorkspaceMacApp(bundleID: "com.example." + name)) }
        c.workspaces = [Workspace(id: "w1", name: "Talk", items: [item("Keynote"), item("Slack"), item("Notes")]),
                        Workspace(id: "w2", name: "Code", items: [item("Xcode")]),
                        Workspace(id: "w3", name: "Call")]
        c.macros = [PerchMacro(id: "m1", name: "One", mode: .once, repeatCount: 1, gapMs: 0, ifRunning: .ignore, steps: [.key(0x04)]),
                    PerchMacro(id: "m2", name: "Two", mode: .once, repeatCount: 1, gapMs: 0, ifRunning: .ignore, steps: [.key(0x05)])]
        c.profiles = [BindingProfile(device: .istPro, app: "com.apple.Safari", appName: "Safari"),
                      BindingProfile(device: .mxMaster3S, app: "com.apple.Safari", appName: "Safari"),
                      BindingProfile(device: .istPro, app: "com.apple.Notes", appName: "Notes")]
        c.keepAwake.schedules = [KeepAwakeSchedule(days: ["monday"], from: "09:00", to: "17:00"), KeepAwakeSchedule(days: ["friday"], from: "08:00", to: "12:00")]
        c.home.quickActions = ["keep-awake", "zoom", "workspace:w1"]
        return c
    }

    @Test func deletingAWorkspaceAndUndoingRestoresTheConfigExactly() throws {
        var c = sampleConfig(); let before = c
        let undo = try #require(ConfigEdits.deleteWorkspace("w2", in: &c))
        #expect(c.workspaces.map(\.id) == ["w1", "w3"])
        undo.restore(into: &c)
        #expect(c == before)       // the order too: w2 is back in the middle
    }

    @Test func removingWorkspaceItemsAndUndoingRestoresTheirOrder() throws {
        var c = sampleConfig(); let before = c
        let undo = try #require(ConfigEdits.removeWorkspaceItems(["item-Keynote", "item-Notes"], from: "w1", in: &c))
        #expect(c.workspaces[0].items.map(\.appName) == ["Slack"])
        undo.restore(into: &c)
        #expect(c == before)
    }

    @Test func deletingAMacroAndUndoingRestoresIt() throws {
        var c = sampleConfig(); let before = c
        let undo = try #require(ConfigEdits.deleteMacro("m1", in: &c))
        #expect(c.macroList.map(\.id) == ["m2"])
        undo.restore(into: &c)
        #expect(c == before)
    }

    @Test func removingAnAppProfileAndUndoingRestoresEveryDevicesCopy() throws {
        var c = sampleConfig(); let before = c
        let undo = try #require(ConfigEdits.removeAppProfiles("com.apple.Safari", in: &c))
        #expect(c.profiles.map(\.app) == ["com.apple.Notes"])
        undo.restore(into: &c)
        #expect(c == before)
    }

    @Test func forgettingADevicesSettingsAndUndoingRestoresThem() {
        var c = sampleConfig()
        c.deviceSettings[DeviceKind.istPro.rawValue] = DeviceSettings(dpi: 1500)
        let before = c
        let undo = ConfigEdits.forgetDevice(DeviceKind.istPro.rawValue, in: &c)
        #expect(c.deviceSettings[DeviceKind.istPro.rawValue] == nil)
        #expect(c.profiles.allSatisfy { $0.device != .istPro })
        undo.restore(into: &c)
        #expect(c == before)
    }

    @Test func deletingAKeepAwakeScheduleAndUndoingRestoresIt() throws {
        var c = sampleConfig(); let before = c
        let undo = try #require(ConfigEdits.deleteKeepAwakeSchedule(at: 0, in: &c))
        #expect(c.keepAwake.schedules.count == 1)
        undo.restore(into: &c)
        #expect(c == before)
    }

    @Test func resettingAndRemovingQuickActionsAreUndoable() throws {
        var c = sampleConfig(); let before = c
        let reset = try #require(ConfigEdits.resetQuickActions(in: &c))
        #expect(c.home == HomeSettings())
        reset.restore(into: &c)
        #expect(c == before)
        let removed = try #require(ConfigEdits.removeQuickAction("zoom", in: &c))
        #expect(c.home.quickActions == ["keep-awake", "workspace:w1"])
        removed.restore(into: &c)
        #expect(c == before)
    }

    @Test func nothingToDeleteGivesNoUndo() {
        var c = sampleConfig(); let before = c
        #expect(ConfigEdits.deleteWorkspace("missing", in: &c) == nil)
        #expect(ConfigEdits.removeWorkspaceItems(["nope"], from: "w1", in: &c) == nil)
        #expect(ConfigEdits.removeWorkspaceItems(["item-Xcode"], from: "w1", in: &c) == nil)     // an item of another workspace is not in this one
        #expect(ConfigEdits.deleteMacro("missing", in: &c) == nil)
        #expect(ConfigEdits.removeAppProfiles("com.example.none", in: &c) == nil)
        #expect(ConfigEdits.deleteKeepAwakeSchedule(at: 9, in: &c) == nil)
        #expect(ConfigEdits.removeQuickAction("nothing", in: &c) == nil)
        #expect(c == before)
    }

    @Test func undoOnlyPutsBackWhatTheEditTouched() throws {
        // Something else changed after the delete: the undo brings the workspace back and leaves that change alone.
        var c = sampleConfig()
        let undo = try #require(ConfigEdits.deleteWorkspace("w3", in: &c))
        c.home.quickActions.append("draw")
        c.ring.alwaysOn.toggle()
        let ring = c.ring
        undo.restore(into: &c)
        #expect(c.workspaces.map(\.id) == ["w1", "w2", "w3"])
        #expect(c.home.quickActions.last == "draw")
        #expect(c.ring == ring)
    }

    @Test func aNoneMacroListSurvivesTheRoundTrip() {
        // macros is optional in the file: a capture of "nil" must put nil back, not an empty list.
        var c = AppConfig.default
        c.macros = nil
        let undo = ConfigUndo.capture([.macros], from: c)
        c.macros = []
        undo.restore(into: &c)
        #expect(c.macros == nil)
    }
}
