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

    @Test(arguments: PerchPalette.Mode.allCases)
    func secondaryAndTertiaryTextHold4point5OnEverySurface(mode: PerchPalette.Mode) {
        for surface in PerchPalette.surfaces(mode) {
            let secondary = Contrast.ratio(PerchPalette.secondary(mode), on: surface.colour)
            let tertiary = Contrast.ratio(PerchPalette.tertiary(mode), on: surface.colour)
            let primary = Contrast.ratio(PerchPalette.primary(mode), on: surface.colour)
            #expect(secondary >= Contrast.minimumText, "secondary on \(surface.name) in \(mode) is \(secondary)")
            #expect(tertiary >= Contrast.minimumText, "tertiary on \(surface.name) in \(mode) is \(tertiary)")
            #expect(primary > secondary, "primary should be stronger than secondary on \(surface.name) in \(mode)")
            #expect(secondary >= tertiary, "secondary should not be weaker than tertiary on \(surface.name) in \(mode)")
        }
    }

    @Test(arguments: PerchPalette.Mode.allCases)
    func theSolidFallbackSurfaceKeepsTextReadable(mode: PerchPalette.Mode) {
        let solid = PerchPalette.solidSurface(mode)
        #expect(Contrast.ratio(PerchPalette.secondary(mode), on: solid) >= Contrast.minimumText)
        #expect(Contrast.ratio(PerchPalette.tertiary(mode), on: solid) >= Contrast.minimumText)
    }

    @Test func theSystemsOwnLightSecondaryWouldNotHaveBeenEnough() {
        // Why the token exists: black at 50 percent (about what macOS draws as secondary text) is under 4.5 on a card.
        let card = PerchPalette.surfaces(.light)[1].colour
        #expect(Contrast.ratio(DesignColour(r: 0, g: 0, b: 0, a: 0.5), on: card) < Contrast.minimumText)
    }

    // MARK: Type and motion

    @Test func noTextStyleIsSmallerThanTwelvePoints() {
        for style in PerchTypeScale.all { #expect(style.size >= PerchTypeScale.minimumSize, "\(style.name) is \(style.size)") }
    }

    @Test func trackingTightensLargeTextAndOpensSmallText() {
        #expect(PerchTypeScale.largeTitle.trackingEm == -0.02 && PerchTypeScale.title.trackingEm == -0.02)
        #expect(PerchTypeScale.headline.trackingEm == -0.01)
        #expect(PerchTypeScale.body.trackingEm == 0)
        #expect(PerchTypeScale.caption.trackingEm == 0.01 && PerchTypeScale.footnote.trackingEm == 0.01)
        #expect(abs(PerchTypeScale.title.tracking - (-0.44)) < 0.0001)
        // Bigger text is never opened up more than smaller text.
        let sorted = PerchTypeScale.all.sorted { $0.size > $1.size }
        for pair in zip(sorted, sorted.dropFirst()) { #expect(pair.0.trackingEm <= pair.1.trackingEm) }
    }

    @Test func motionTokensAreTheDocumentedOnes() {
        #expect(PerchMotionTokens.state == MotionSpec(curve: .spring, seconds: 0.30, damping: 1.0))
        #expect(PerchMotionTokens.momentum == MotionSpec(curve: .spring, seconds: 0.30, damping: 0.8))
        #expect(PerchMotionTokens.quick == MotionSpec(curve: .easeOut, seconds: 0.12))
        #expect(PerchMotionTokens.page == MotionSpec(curve: .spring, seconds: 0.35, damping: 1.0))
        #expect(PerchMotionTokens.reducedFadeSeconds == 0.2)
        // Only a drag release may overshoot.
        #expect(PerchMotionTokens.state.damping == 1 && PerchMotionTokens.page.damping == 1 && PerchMotionTokens.momentum.damping < 1)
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
