import CoreGraphics
import Testing
@testable import RemapperCore

@Suite struct PresentingMaterialTests {
    // MARK: The Keep Awake start menu

    @Test func theStartMenuListsTheDurationsThenTheOtherWays() {
        let menu = KeepAwakeStartMenu.entries(durations: [15, 60, 480], apps: ["Keynote", "Zoom"])
        let ids = KeepAwakeStartMenu.flattenedIDs(menu)
        #expect(ids == ["minutes:15", "minutes:60", "minutes:480", "untilTime", "whileOpen:0", "whileOpen:1", "untilOff"])
        // The three groups are told apart by dividers, and the apps are inside their own submenu.
        #expect(menu.filter { $0 == .divider }.count == 2)
        #expect(menu.contains { if case .submenu(let title, let inner, _) = $0 { return title == "While an app is open" && inner.count == 2 } else { return false } })
    }

    @Test func theDurationsAreNamedAsTheyWereBefore() {
        let menu = KeepAwakeStartMenu.entries(durations: KeepAwakeSettings.durationChoices, apps: [])
        let titles = menu.compactMap { entry -> String? in if case .item(_, let title, _, _, _) = entry { return title } else { return nil } }
        #expect(titles.first == "For \(KeepAwakeSettings.title(minutes: 15))")
        #expect(titles.contains("Until a time…") && titles.contains("Until I turn it off"))
    }

    @Test func withNoAppsOpenTheAppSubmenuIsOffRatherThanEmpty() {
        let menu = KeepAwakeStartMenu.entries(durations: [15], apps: [])
        let sub = menu.compactMap { entry -> Bool? in if case .submenu(_, _, let enabled) = entry { return enabled } else { return nil } }
        #expect(sub == [false])
    }

    @Test func aChoiceRoundTripsThroughItsID() {
        for choice in [KeepAwakeStartChoice.minutes(30), .untilTime, .whileOpen(2), .untilOff] {
            #expect(KeepAwakeStartChoice(id: choice.id) == choice)
        }
        #expect(KeepAwakeStartChoice(id: "nonsense") == nil)
        #expect(KeepAwakeStartChoice(id: "minutes:x") == nil)
    }

    // MARK: The workspace menus

    @Test func theWorkspaceMenuHasEveryWayToChangeItAndDeleteIsTheOnlyDestructiveOne() {
        let menu = WorkspaceMoreMenu.entries()
        let items = menu.compactMap { entry -> (String, Bool)? in if case .item(let id, _, _, _, let destructive) = entry { return (id, destructive) } else { return nil } }
        #expect(items.map(\.0) == ["add", "addApp", "redesign", "update", "rename", "duplicate", "delete"])
        #expect(items.filter(\.1).map(\.0) == ["delete"])
        #expect(menu.filter { $0 == .divider }.count == 2)
    }

    @Test func theAppMenuChecksWhatIsOn() {
        let none = WorkspaceItemMenu.entries(hasTitleRule: false, minimised: false, showingNumbers: false)
        #expect(WorkspaceItemMenu.flattenedIDs(none) == ["title", "minimised", "numbers"])
        #expect(none.allSatisfy { if case .item(_, _, let checked, _, _) = $0 { return !checked } else { return true } })
        let on = WorkspaceItemMenu.entries(hasTitleRule: true, minimised: true, showingNumbers: true)
        #expect(WorkspaceItemMenu.flattenedIDs(on) == ["title", "anyWindow", "minimised", "numbers"])
        let checked = on.compactMap { entry -> String? in if case .item(let id, _, true, _, _) = entry { return id } else { return nil } }
        #expect(checked == ["minimised", "numbers"])
        // The title entry says what it will do.
        if case .item(_, let title, _, _, _) = none[0] { #expect(title == "Only a window with a title…") }
        if case .item(_, let title, _, _, _) = on[0] { #expect(title == "Change the title it looks for") }
    }

    @Test func thePlaceMenuChecksTheLayoutAndTheDisplay() {
        let displays = [DisplayInfo(name: "Studio", index: 0, frame: .zero, isMain: true), DisplayInfo(name: "", index: 1, frame: .zero)]
        let left = WorkspacePlaceMenu.entries(preset: .leftHalf, hasFrame: true, displays: displays, currentDisplayIndex: 1, currentIsFallback: false, hasDisplayRef: true)
        let checked = left.compactMap { entry -> String? in if case .item(let id, _, true, _, _) = entry { return id } else { return nil } }
        #expect(checked == ["preset:leftHalf", "display:1"])
        // Every preset is there, in the groups' order, and an unnamed display is called by its number.
        let ids = WorkspacePlaceMenu.flattenedIDs(left)
        #expect(ids.filter { $0.hasPrefix("preset:") }.count == WorkspacePreset.allCases.count)
        #expect(ids.contains("none") && ids.contains("display:0") && ids.contains("display:1"))
        let titles = left.compactMap { entry -> String? in if case .item(_, let t, _, _, _) = entry { return t } else { return nil } }
        #expect(titles.contains("On Studio") && titles.contains("On Display 2"))
    }

    @Test func onlyOpeningItChecksThatChoiceAndAFallbackDisplayIsNotChecked() {
        let displays = [DisplayInfo(name: "Studio", index: 0, frame: .zero, isMain: true)]
        let menu = WorkspacePlaceMenu.entries(preset: nil, hasFrame: false, displays: displays, currentDisplayIndex: 0, currentIsFallback: true, hasDisplayRef: true)
        let checked = menu.compactMap { entry -> String? in if case .item(let id, _, true, _, _) = entry { return id } else { return nil } }
        #expect(checked == ["none"])
        // One display and no choice made: the display entries are left out, as before.
        let plain = WorkspacePlaceMenu.entries(preset: .wholeDisplay, hasFrame: true, displays: displays, currentDisplayIndex: 0, currentIsFallback: false, hasDisplayRef: false)
        #expect(!WorkspacePlaceMenu.flattenedIDs(plain).contains { $0.hasPrefix("display:") })
    }

    // MARK: Running, tags and the key reference

    @Test func aWorkspaceRunsOnlyWhenNothingElseIsAndItHasApps() {
        #expect(WorkspaceRunRule.canRun(isRunning: false, itemCount: 2))
        #expect(!WorkspaceRunRule.canRun(isRunning: true, itemCount: 2))
        #expect(!WorkspaceRunRule.canRun(isRunning: false, itemCount: 0))
        #expect(WorkspaceRunRule.title(running: true) == "Running…" && WorkspaceRunRule.title(running: false) == "Run")
    }

    @Test func theEditSheetsTagsAreQuietUnlessSomethingNeedsALook() {
        #expect(WorkspaceEditTag.tag(for: .inWorkspace).tone == .quiet)
        #expect(WorkspaceEditTag.tag(for: .notOpen).tone == .attention)
        #expect(WorkspaceEditTag.tag(for: .newWindow).tone == .good)        // never the lime primary container: it is not an alarm, only a fact
        #expect(WorkspaceEditTag.tag(for: .notOpen).text == "Not open")
        #expect(WorkspaceEditTag.tag(for: .newWindow).text == "New")
        #expect(WorkspaceEditTag.tag(for: .inWorkspace).text == "In this workspace")
    }

    @Test func theZoomKeyListHasEveryKeyOnceAndEachSaysWhatItDoes() {
        let keys = ZoomKeyReference.rows
        #expect(keys.count >= 14)
        #expect(Set(keys.map(\.keys)).count == keys.count)
        #expect(keys.allSatisfy { !$0.keys.isEmpty && $0.what.count > 10 })
        #expect(keys.first?.keys == "Mouse" && keys.last?.keys == "Esc or right click")
    }

    // MARK: Roles

    @Test func aPermissionReadsAsOnHomeAndAMessageIsOnlyALook() {
        #expect(PresentingMaterialMetrics.permissionTone == .permission && PresentingMaterialMetrics.permissionTone.container == .errorContainer)
        #expect(PresentingMaterialMetrics.noticeTone == .conflict && PresentingMaterialMetrics.noticeTone.container == .tertiaryContainer)
        #expect(PresentingMaterialMetrics.previewDock == .surfaceContainerLow)
        #expect(PresentingMaterialMetrics.previewDockCorner.radius(forHeight: 160) > MaterialCorner.large.radius(forHeight: 160))
    }

    /// Every pair the presenting, workspaces and audio pages draw, for every seed, light and dark, Vivid and Soft, standard, medium and high contrast.
    @Test func everyPairingThePresentingPagesDrawIsReadable() {
        for seed in ColourSeed.allCases {
            for variant in MaterialVariant.allCases {
                for dark in [false, true] {
                    for contrast in [MaterialContrast.standard, .medium, .high] {
                        let s = MaterialScheme.make(seed: seed.seedColour(systemAccent: nil), dark: dark, contrast: contrast, variant: variant)
                        let look = "\(seed) \(variant) \(dark ? "dark" : "light") \(contrast)"
                        for pair in PresentingContrastPairs.text {
                            #expect(Contrast.ratio(s[pair.text], on: s[pair.container]) >= 4.5, "\(pair.text) on \(pair.container), \(look)")
                        }
                        for (fg, bg) in PresentingContrastPairs.marks { #expect(Contrast.ratio(s[fg], on: s[bg]) >= 3, "\(fg) on \(bg), \(look)") }
                    }
                }
            }
        }
    }
}
