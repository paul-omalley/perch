import CoreGraphics
import Foundation
import Testing
@testable import RemapperCore

/// The menu bar panel's model (Task 16). The inventory below is the oracle: every item the old `NSMenu` had (read from `AppDelegate.menuNeedsUpdate` and
/// what it called, at b602344), the fixture that shows it, the row it became and what that row must say. The same table is in docs/material.md.
@Suite("Menu bar panel model")
struct MenuPanelModelTests {
    enum Fixture: CaseIterable { case full, alternate, empty, noOutputs, hiddenOutput
        var state: MenuPanelState {
            switch self {
            case .full: return .fixtureFull
            case .alternate: return .fixtureAlternate
            case .empty: return .fixtureEmpty
            // Task 17 (review M1): the two Output Device lines no other fixture shows. Inputs listed and no output at all, then outputs listed with the
            // default output hidden.
            case .noOutputs:
                var s = MenuPanelState.fixtureAlternate
                s.audio = AudioMenuModel(outputs: [], inputs: MenuPanelState.fixtureFull.audio.inputs, hiddenDefaultOutput: nil, hiddenDefaultInput: nil)
                return s
            case .hiddenOutput:
                var s = MenuPanelState.fixtureAlternate
                s.audio = AudioMenuModel(outputs: MenuPanelState.fixtureFull.audio.outputs, inputs: [], hiddenDefaultOutput: "AirPods Max", hiddenDefaultInput: nil)
                return s
            }
        }
    }

    struct OldItem {
        let old: String
        let row: String
        let shows: Fixture
        /// What the row says now (the same words, with a shortcut moved to `hint`).
        let title: String
        let kind: String
        var hint: String? = nil
    }

    /// The old menu, item by item. A dynamic title is written as the fixture fills it in.
    static let inventory: [OldItem] = [
        OldItem(old: "Perch", row: "header", shows: .full, title: "Perch", kind: "info"),
        OldItem(old: "No devices connected", row: "devices.none", shows: .empty, title: "No devices connected", kind: "info"),
        OldItem(old: "ELECOM IST PRO", row: "devices.device.ist-pro", shows: .full, title: "ELECOM IST PRO", kind: "info"),
        OldItem(old: "MX Master 3S  80% (charging)", row: "devices.logitech.mx-master-3s", shows: .full, title: "MX Master 3S  80% (charging)", kind: "info"),
        OldItem(old: "Warning: Logi Options+ is running", row: "devices.optionsPlus", shows: .full, title: "Warning: Logi Options+ is running", kind: "info"),
        OldItem(old: "ELECOM Mouse Assistant is running: quit it", row: "devices.quitMouseAssistant", shows: .full, title: "ELECOM Mouse Assistant is running: quit it", kind: "action"),
        OldItem(old: "New mouse found: Rodent 3 Pro. Set up…", row: "devices.pending.1234-abcd", shows: .full, title: "New mouse found: Rodent 3 Pro. Set up…", kind: "action"),
        OldItem(old: "Enabled", row: "enabled", shows: .full, title: "Enabled", kind: "toggle"),
        OldItem(old: "Stop all macros", row: "macros.stopAll", shows: .full, title: "Stop all macros", kind: "action"),
        OldItem(old: "Workspaces", row: "workspaces", shows: .full, title: "Workspaces", kind: "page"),
        OldItem(old: "No workspaces yet", row: "workspaces.none", shows: .empty, title: "No workspaces yet", kind: "info"),
        OldItem(old: "Create one in Settings…", row: "workspaces.create", shows: .empty, title: "Create one in Settings…", kind: "action"),
        OldItem(old: "Morning", row: "workspaces.run.w1", shows: .full, title: "Morning", kind: "action"),
        OldItem(old: "Edit workspaces…", row: "workspaces.edit", shows: .full, title: "Edit workspaces…", kind: "action"),
        OldItem(old: "Always On Top: 2 windows", row: "pin", shows: .full, title: "Always On Top: 2 windows", kind: "toggle"),
        OldItem(old: "Pin the front window on top", row: "pin", shows: .alternate, title: "Pin the front window on top", kind: "toggle"),
        OldItem(old: "Unpin all 2 windows", row: "pin.unpinAll", shows: .full, title: "Unpin all 2 windows", kind: "action"),
        OldItem(old: "Zoom and Draw", row: "zoom", shows: .full, title: "Zoom and Draw", kind: "page"),
        OldItem(old: "Zoom the screen    ⌃⌥Z", row: "zoom.zoom", shows: .full, title: "Zoom the screen", kind: "toggle", hint: "⌃⌥Z"),
        OldItem(old: "Draw on the screen    ⌃⌥D", row: "zoom.draw", shows: .full, title: "Draw on the screen", kind: "toggle", hint: "⌃⌥D"),
        OldItem(old: "Start a break (10 minutes)    ⌃⌥B", row: "zoom.break", shows: .full, title: "Start a break (10 minutes)", kind: "toggle", hint: "⌃⌥B"),
        OldItem(old: "End the break timer    ⌃⌥B", row: "zoom.break", shows: .alternate, title: "End the break timer", kind: "toggle", hint: "⌃⌥B"),
        OldItem(old: "Start a break for", row: "zoom.breakFor", shows: .full, title: "Start a break for", kind: "page"),
        OldItem(old: "5 minutes", row: "zoom.breakFor.5", shows: .full, title: "5 minutes", kind: "action"),
        OldItem(old: "10 minutes", row: "zoom.breakFor.10", shows: .full, title: "10 minutes", kind: "action"),
        OldItem(old: "15 minutes", row: "zoom.breakFor.15", shows: .full, title: "15 minutes", kind: "action"),
        OldItem(old: "20 minutes", row: "zoom.breakFor.20", shows: .full, title: "20 minutes", kind: "action"),
        OldItem(old: "30 minutes", row: "zoom.breakFor.30", shows: .full, title: "30 minutes", kind: "action"),
        OldItem(old: "Cursor ring", row: "ring", shows: .full, title: "Cursor ring", kind: "toggle"),
        OldItem(old: "Keystrokes", row: "keystrokes", shows: .full, title: "Keystrokes", kind: "toggle"),
        OldItem(old: "Keep Awake: on", row: "keepAwake", shows: .full, title: "Keep Awake: on", kind: "page"),
        OldItem(old: "Keep Awake", row: "keepAwake", shows: .alternate, title: "Keep Awake", kind: "page"),
        OldItem(old: "15 minutes", row: "keepAwake.for.15", shows: .full, title: "15 minutes", kind: "action"),
        OldItem(old: "30 minutes", row: "keepAwake.for.30", shows: .full, title: "30 minutes", kind: "action"),
        OldItem(old: "1 hour", row: "keepAwake.for.60", shows: .full, title: "1 hour", kind: "action"),
        OldItem(old: "2 hours", row: "keepAwake.for.120", shows: .full, title: "2 hours", kind: "action"),
        OldItem(old: "4 hours", row: "keepAwake.for.240", shows: .full, title: "4 hours", kind: "action"),
        OldItem(old: "8 hours", row: "keepAwake.for.480", shows: .full, title: "8 hours", kind: "action"),
        OldItem(old: "12 hours", row: "keepAwake.for.720", shows: .full, title: "12 hours", kind: "action"),
        OldItem(old: "Until a time…", row: "keepAwake.until", shows: .full, title: "Until a time…", kind: "action"),
        OldItem(old: "While an app is open", row: "keepAwake.whileOpen", shows: .full, title: "While an app is open", kind: "page"),
        OldItem(old: "Keynote", row: "keepAwake.whileOpen.101", shows: .full, title: "Keynote", kind: "action"),
        OldItem(old: "Let the display sleep", row: "keepAwake.displaySleep", shows: .full, title: "Let the display sleep", kind: "toggle"),
        OldItem(old: "On for 1:05:09", row: "keepAwake.status", shows: .full, title: "On for 1:05:09", kind: "info"),
        OldItem(old: "Turn off", row: "keepAwake.toggle", shows: .full, title: "Turn off", kind: "action"),
        OldItem(old: "Until turned off", row: "keepAwake.toggle", shows: .alternate, title: "Until turned off", kind: "action"),
        OldItem(old: "Output Device", row: "audio.output", shows: .full, title: "Output Device", kind: "page"),
        OldItem(old: "MacBook Pro Speakers", row: "audio.output.device.spk", shows: .full, title: "MacBook Pro Speakers", kind: "choice"),
        OldItem(old: "Mute MacBook Pro Speakers", row: "audio.output.mute.spk", shows: .full, title: "Mute MacBook Pro Speakers", kind: "toggle"),
        OldItem(old: "Now: AirPods Max (hidden)", row: "audio.output.hiddenDefault", shows: .hiddenOutput, title: "Now: AirPods Max (hidden)", kind: "info"),
        OldItem(old: "No devices", row: "audio.output.none", shows: .noOutputs, title: "No devices", kind: "info"),
        OldItem(old: "Input Device", row: "audio.input", shows: .full, title: "Input Device", kind: "page"),
        OldItem(old: "Now: AirPods Pro (hidden)", row: "audio.input.hiddenDefault", shows: .full, title: "Now: AirPods Pro (hidden)", kind: "info"),
        OldItem(old: "Studio Display Microphone", row: "audio.input.device.mic", shows: .full, title: "Studio Display Microphone", kind: "choice"),
        OldItem(old: "Mute Studio Display Microphone", row: "audio.input.mute.mic", shows: .full, title: "Mute Studio Display Microphone", kind: "toggle"),
        OldItem(old: "No devices", row: "audio.input.none", shows: .alternate, title: "No devices", kind: "info"),
        OldItem(old: "Hide Desktop", row: "hideDesktop", shows: .full, title: "Hide Desktop", kind: "toggle"),
        OldItem(old: "Focus Dim", row: "focusDim", shows: .full, title: "Focus Dim", kind: "toggle"),
        OldItem(old: "Mirror", row: "mirror", shows: .full, title: "Mirror", kind: "toggle"),
        OldItem(old: "Settings…", row: "settings", shows: .full, title: "Settings…", kind: "action", hint: "⌘,"),
        OldItem(old: "Accessibility permission needed", row: "permissions.accessibility", shows: .full, title: "Accessibility permission needed", kind: "info"),
        OldItem(old: "Input Monitoring permission needed", row: "permissions.inputMonitoring", shows: .full, title: "Input Monitoring permission needed", kind: "info"),
        OldItem(old: "Permissions…", row: "permissions.open", shows: .full, title: "Permissions…", kind: "action"),
        OldItem(old: "Advanced", row: "advanced", shows: .full, title: "Advanced", kind: "page"),
        OldItem(old: "Accessibility: not granted", row: "advanced.accessibility", shows: .full, title: "Accessibility: not granted", kind: "info"),
        OldItem(old: "Input Monitoring: denied", row: "advanced.inputMonitoring", shows: .full, title: "Input Monitoring: denied", kind: "info"),
        OldItem(old: "Screen Recording: granted", row: "advanced.screenRecording", shows: .full, title: "Screen Recording: granted", kind: "info"),
        OldItem(old: "Event tap: not running", row: "advanced.tap", shows: .full, title: "Event tap: not running", kind: "info"),
        OldItem(old: "ELECOM HID: open, 2 interface(s)", row: "advanced.hid", shows: .full, title: "ELECOM HID: open, 2 interface(s)", kind: "info"),
        OldItem(old: "ELECOM HID: not open", row: "advanced.hid", shows: .empty, title: "ELECOM HID: not open", kind: "info"),
        OldItem(old: "   IST PRO, wired", row: "advanced.hid.0", shows: .full, title: "IST PRO, wired", kind: "info"),
        OldItem(old: "Warning: Logi Options+ agent is running", row: "advanced.conflict.0", shows: .full, title: "Warning: Logi Options+ agent is running", kind: "info"),
        OldItem(old: "Quit ELECOM Mouse Assistant (it also takes the buttons)", row: "advanced.quitMouseAssistant", shows: .full,
                title: "Quit ELECOM Mouse Assistant (it also takes the buttons)", kind: "action"),
        OldItem(old: "Try slow pointer (50%)", row: "advanced.slowPointer", shows: .full, title: "Try slow pointer (50%)", kind: "toggle"),
        OldItem(old: "Preview effect (3 s)", row: "advanced.preview", shows: .full, title: "Preview effect (3 s)", kind: "page"),
        OldItem(old: "Vignette", row: "advanced.preview.vignette", shows: .full, title: "Vignette", kind: "action"),
        OldItem(old: "Magnifier", row: "advanced.preview.magnifier", shows: .full, title: "Magnifier", kind: "action"),
        OldItem(old: "Ring", row: "advanced.preview.ring", shows: .full, title: "Ring", kind: "action"),
        OldItem(old: "Probe mode (log raw reports, no remapping)", row: "advanced.probe", shows: .full, title: "Probe mode (log raw reports, no remapping)", kind: "toggle"),
        OldItem(old: "Open config file", row: "advanced.openConfig", shows: .full, title: "Open config file", kind: "action"),
        OldItem(old: "Reload config", row: "advanced.reloadConfig", shows: .full, title: "Reload config", kind: "action"),
        OldItem(old: "Open log folder", row: "advanced.openLogs", shows: .full, title: "Open log folder", kind: "action"),
        OldItem(old: "Quit Perch", row: "quit", shows: .full, title: "Quit Perch", kind: "action"),
    ]

    /// Rows the panel has that the old menu did not, by id pattern.
    static let panelOnly: [String] = ["keepAwake.whileOpen.none",
                                      // The teleprompter (2026-12-08) came after the old menu.
                                      "teleprompter", "teleprompter.script", "teleprompter.show", "teleprompter.play", "teleprompter.mode",
                                      // Scenes (2026-12-22) came after the old menu.
                                      "scenes", "scenes.none", "scenes.create", "scenes.edit", "scenes.exit",
                                      // Talk Timer (2026-12-22) came after the old menu.
                                      "talkTimer", "talkTimer.status", "talkTimer.pause", "talkTimer.resume", "talkTimer.add1", "talkTimer.add5", "talkTimer.sub1", "talkTimer.stop", "talkTimer.start", "talkTimer.settings",
                                      // Live draw (2.20.0) came after the old menu.
                                      "zoom.live", "zoom.through",
                                      // Cover boxes and the curtain (2.22.0).
                                      "zoom.cover", "zoom.coverEdit", "zoom.curtain",
                                      // Desk KVM (2026-12-23) came after the old menu.
                                      "deskKvm", "deskKvm.none", "deskKvm.settings", "deskKvm.brightness.100", "deskKvm.brightness.75", "deskKvm.brightness.50", "deskKvm.brightness.25"]
        + ["5", "10", "15", "20", "30", "45", "60"].map { "talkTimer.preset." + $0 }

    /// Row ids of a dynamic family: one member of each family is in the inventory, the rest are the same item for another device, app or workspace.
    static func family(_ id: String) -> String {
        let families = ["devices.device.", "devices.logitech.", "devices.pending.", "scenes.toggle.", "workspaces.run.", "keepAwake.whileOpen.", "audio.output.device.", "audio.output.mute.",
                        "audio.input.device.", "audio.input.mute.", "advanced.hid.", "advanced.conflict."]
        if MenuPanelModelTests.panelOnly.contains(id) || id.hasPrefix("scenes.toggle.") || id.hasPrefix("talkTimer.preset.") || id.hasPrefix("deskKvm.preset.") { return id }
        return families.first { id.hasPrefix($0) && !id.dropFirst($0.count).contains(".") } ?? id
    }

    // MARK: The inventory

    @Test func everyOldMenuItemHasAPanelRow() {
        #expect(Self.inventory.count >= 70)
        for item in Self.inventory {
            let model = MenuPanelModel.make(item.shows.state)
            guard let row = model.row(id: item.row) else {
                Issue.record("\"\(item.old)\" (\(item.shows)): no row \(item.row)")
                continue
            }
            #expect(row.title == item.title, "\"\(item.old)\": the row says \"\(row.title)\"")
            #expect(row.kind.name == item.kind, "\"\(item.old)\": the row is a \(row.kind.name), wanted \(item.kind)")
            #expect(row.shortcutHint == item.hint, "\"\(item.old)\": the shortcut hint is \(row.shortcutHint ?? "none"), wanted \(item.hint ?? "none")")
        }
    }

    @Test func everyPanelRowIsInTheInventory() {
        let known = Set(Self.inventory.map { Self.family($0.row) })
        for fixture in Fixture.allCases {
            for id in MenuPanelModel.make(fixture.state).allRowIDs {
                #expect(known.contains(Self.family(id)) || Self.panelOnly.contains(id), "\(id) (\(fixture)) is not in the inventory")
            }
        }
    }

    @Test func conditionalItemsShowOnlyWhenTheirConditionHolds() {
        let full = MenuPanelModel.make(.fixtureFull), alt = MenuPanelModel.make(.fixtureAlternate), empty = MenuPanelModel.make(.fixtureEmpty)
        #expect(full.row(id: "devices.none") == nil && empty.row(id: "devices.none") != nil)
        #expect(full.row(id: "workspaces.none") == nil && full.row(id: "workspaces.create") == nil && empty.row(id: "workspaces.edit") == nil)
        #expect(empty.row(id: "macros.stopAll") == nil, "Stop all macros only when there is a macro")
        #expect(alt.row(id: "pin.unpinAll") == nil, "Unpin all only when more than one window is pinned")
        #expect(alt.row(id: "zoom.breakFor") == nil, "no break lengths while a break runs")
        #expect(alt.row(id: "keepAwake.status") == nil, "no status line while Keep Awake is off")
        #expect(alt.row(id: "permissions.open") == nil && alt.section(id: "attention") == nil, "no permissions rows when nothing needs attention")
        #expect(empty.row(id: "audio.output") == nil && empty.row(id: "audio.input") == nil, "no audio pages when Audio lists nothing")
        #expect(empty.row(id: "keepAwake.whileOpen.none") != nil, "an empty app list says so")
        #expect(empty.row(id: "devices.optionsPlus") == nil && empty.row(id: "devices.quitMouseAssistant") == nil && empty.row(id: "advanced.quitMouseAssistant") == nil)
        // Permissions… shows when the tap is not running even with both permissions granted.
        var tapOff = MenuPanelState.fixtureAlternate
        tapOff.tapRunning = false
        let m = MenuPanelModel.make(tapOff)
        #expect(m.row(id: "permissions.open") != nil && m.row(id: "permissions.accessibility") == nil)
    }

    // MARK: State, enabled and actions

    @Test func toggleRowsReflectState() {
        let flags: [(String, WritableKeyPath<MenuPanelState, Bool>)] = [
            ("enabled", \.enabled), ("pin", \.pinOn), ("zoom.zoom", \.zoomShowing), ("zoom.draw", \.drawShowing), ("zoom.break", \.breakRunning),
            ("ring", \.ringOn), ("keystrokes", \.keystrokesOn), ("keepAwake.displaySleep", \.keepAwakeDisplaySleep), ("hideDesktop", \.hideDesktop),
            ("focusDim", \.focusDim), ("mirror", \.mirror), ("advanced.slowPointer", \.slowPointerOn), ("advanced.probe", \.probing),
        ]
        for (id, path) in flags {
            for on in [false, true] {
                var s = MenuPanelState.fixtureFull
                s[keyPath: path] = on
                #expect(MenuPanelModel.make(s).row(id: id)?.kind == .toggle(on), "\(id) with the state \(on)")
            }
        }
        // Mute rows and the chosen device follow the audio model.
        var s = MenuPanelState.fixtureFull
        #expect(MenuPanelModel.make(s).row(id: "audio.output.device.spk")?.kind == .choice(true))
        #expect(MenuPanelModel.make(s).row(id: "audio.output.device.studio")?.kind == .choice(false))
        s.audio.outputs[0].isDefault = false; s.audio.outputs[1].isDefault = true; s.audio.outputs[0].isMuted = true
        let m = MenuPanelModel.make(s)
        #expect(m.row(id: "audio.output.device.spk")?.kind == .choice(false) && m.row(id: "audio.output.device.studio")?.kind == .choice(true))
        #expect(m.row(id: "audio.output.mute.spk")?.kind == .toggle(true))
        // The parent says which output is in use, and Keep Awake's says it is on and how.
        #expect(m.row(id: "audio.output")?.detail == "Studio Display Speakers")
        #expect(MenuPanelModel.make(.fixtureFull).row(id: "keepAwake")?.detail == "On for 1:05:09")
        #expect(MenuPanelModel.make(.fixtureAlternate).row(id: "keepAwake")?.detail == nil)
    }

    @Test func disabledRowsDoNotFire() {
        var s = MenuPanelState.fixtureFull
        s.workspaceRunning = true
        s.macrosRunning = false
        let m = MenuPanelModel.make(s)
        for id in ["workspaces.run.w1", "workspaces.run.w2", "macros.stopAll"] {
            #expect(m.row(id: id)?.isEnabled == false, "\(id) is disabled")
            #expect(m.activate(id) == nil, "\(id) does not fire")
        }
        // Info rows never fire; pages open instead of firing.
        for id in ["header", "devices.device.ist-pro", "keepAwake.status", "advanced.tap", "permissions.accessibility"] { #expect(m.activate(id) == nil, "\(id) is information") }
        #expect(m.activate("keepAwake") == nil && m.row(id: "keepAwake")?.kind.isPage == true)
        // Enabled rows fire their own action, exactly that one.
        let running = MenuPanelModel.make(.fixtureFull)
        #expect(running.activate("workspaces.run.w2") == .runWorkspace("w2"))
        #expect(running.activate("macros.stopAll") == .stopAllMacros)
        #expect(running.activate("audio.output.device.studio") == .chooseAudio(uid: "studio", scope: .output))
        #expect(running.activate("audio.output.mute.spk") == .setAudioMuted(uid: "spk", scope: .output, muted: true))
        #expect(running.activate("keepAwake.whileOpen.102") == .keepAwakeWhileOpen(pid: 102))
        #expect(running.activate("zoom.breakFor.20") == .startBreak(minutes: 20))
        #expect(running.activate("advanced.preview.magnifier") == .previewEffect(.magnifier))
        #expect(running.activate("nothing.here") == nil)
    }

    @Test func actionsThatOpenSomethingCloseThePanelAndTogglesKeepItOpen() {
        let stays: [MenuPanelAction] = [.toggleEnabled, .toggleRing, .toggleKeystrokes, .toggleHideDesktop, .toggleFocusDim, .toggleMirror, .toggleKeepAwakeDisplaySleep,
                                        .chooseAudio(uid: "a", scope: .output), .setAudioMuted(uid: "a", scope: .input, muted: true), .toggleSlowPointer, .toggleProbe, .stopAllMacros]
        let closes: [MenuPanelAction] = [.openSettings, .openPermissions, .setUpNewMouse, .runWorkspace("w"), .openWorkspaces, .toggleZoom, .toggleDraw, .toggleBreak,
                                         .startBreak(minutes: 5), .keepAwakeUntil, .keepAwakeFor(minutes: 15), .keepAwakeWhileOpen(pid: 1), .toggleKeepAwake, .togglePin,
                                         .unpinAll, .quitMouseAssistant, .previewEffect(.vignette), .openConfig, .reloadConfig, .openLogs, .quit]
        for a in stays { #expect(!a.closesPanel, "\(a) keeps the panel open") }
        for a in closes { #expect(a.closesPanel, "\(a) closes the panel") }
        // Zoom, Draw and the break start a moment after the panel closes, as they did after the menu closed.
        #expect(MenuPanelAction.toggleZoom.startsAfterClosing && MenuPanelAction.startBreak(minutes: 5).startsAfterClosing && !MenuPanelAction.togglePin.startsAfterClosing)
    }

    // MARK: Pages

    @Test func submenusAreDrillInPagesWithABackRow() {
        let m = MenuPanelModel.make(.fixtureFull)
        var nav = MenuPanelNavigation()
        let top = nav.sections(in: m)
        #expect(top.first?.rows.first?.kind.name != "back", "the top level has no Back row")
        let opened = nav.open("keepAwake", in: m)
        #expect(opened)
        let page = nav.sections(in: m)
        let back = page.first?.rows.first
        #expect(back?.kind == .back && back?.id == "back" && back?.title == "Keep Awake: on", "a page starts with a Back row titled for the page")
        #expect(page.flatMap(\.rows).contains { $0.id == "keepAwake.for.15" })
        #expect(nav.focusOnOpen(in: m) == "back", "opening a page puts focus on its Back row")
        // A page inside a page.
        let nested = nav.open("keepAwake.whileOpen", in: m)
        #expect(nested)
        #expect(nav.sections(in: m).first?.rows.first?.title == "While an app is open" && nav.path == ["keepAwake", "keepAwake.whileOpen"])
        // Back goes up one level and focus goes back to the row that opened the page.
        let first = nav.back()
        #expect(first == "keepAwake.whileOpen" && nav.path == ["keepAwake"])
        let second = nav.back()
        #expect(second == "keepAwake" && nav.path.isEmpty)
        let third = nav.back()
        #expect(third == nil, "nothing to go back to at the top")
        // Only a page row on the page shown opens; an action or a row of another page does not.
        let action = nav.open("ring", in: m), elsewhere = nav.open("keepAwake.whileOpen", in: m)
        #expect(!action && !elsewhere && nav.path.isEmpty)
    }

    @Test func escapeGoesBackOneLevelThenCloses() {
        let m = MenuPanelModel.make(.fixtureFull)
        var nav = MenuPanelNavigation()
        _ = nav.open("advanced", in: m)
        _ = nav.open("advanced.preview", in: m)
        let one = nav.escape(), two = nav.escape(), three = nav.escape()
        #expect(one == .back(focus: "advanced.preview"))
        #expect(two == .back(focus: "advanced"))
        #expect(three == .close)
        #expect(nav.path.isEmpty)
    }

    @Test func aPageThatGoesAwayWhileOpenFallsBackToItsParent() {
        var s = MenuPanelState.fixtureFull
        var nav = MenuPanelNavigation()
        _ = nav.open("zoom", in: MenuPanelModel.make(s))
        _ = nav.open("zoom.breakFor", in: MenuPanelModel.make(s))
        // A break starts while the lengths are open: that page is gone, so the panel shows Zoom and Draw.
        s.breakRunning = true
        let changed = nav.reconcile(with: MenuPanelModel.make(s))
        #expect(nav.path == ["zoom"] && changed == "zoom.break", "falls back to Zoom and Draw with focus on a row there (\(changed ?? "none"))")
        // A state change that keeps the page keeps it, and nothing moves.
        s.ringOn.toggle()
        let same = nav.reconcile(with: MenuPanelModel.make(s))
        #expect(same == nil && nav.path == ["zoom"])
    }

    @Test func rowOrderIsStable() {
        let expected = ["header", "devices.device.ist-pro", "devices.logitech.mx-master-3s", "devices.optionsPlus", "devices.quitMouseAssistant", "devices.pending.1234-abcd",
                        "enabled", "macros.stopAll", "scenes", "workspaces", "pin", "pin.unpinAll", "zoom", "teleprompter",
                        "ring", "keystrokes", "keepAwake", "audio.output", "audio.input", "hideDesktop", "focusDim", "mirror", "talkTimer", "deskKvm",
                        "permissions.accessibility", "permissions.inputMonitoring", "permissions.open", "advanced", "settings", "quit"]
        #expect(MenuPanelModel.make(.fixtureFull).topRowIDs == expected)
        // Changing what rows say or whether they are on never reorders them.
        var s = MenuPanelState.fixtureFull
        s.ringOn.toggle(); s.keepAwakeOn.toggle(); s.pinOn.toggle(); s.enabled.toggle(); s.mirror.toggle()
        #expect(MenuPanelModel.make(s).topRowIDs == expected)
        #expect(MenuPanelModel.make(.fixtureFull).sections.map(\.id) == ["header", "devices", "controls", "presenting", "attention", "more", "app"])
        // Inside a page too.
        #expect(MenuPanelModel.make(.fixtureFull).row(id: "keepAwake")?.pageRows.map(\.id) ==
                ["keepAwake.for.15", "keepAwake.for.30", "keepAwake.for.60", "keepAwake.for.120", "keepAwake.for.240", "keepAwake.for.480", "keepAwake.for.720",
                 "keepAwake.until", "keepAwake.whileOpen", "keepAwake.displaySleep", "keepAwake.status", "keepAwake.toggle"])
        #expect(MenuPanelModel.make(.fixtureFull) == MenuPanelModel.make(.fixtureFull), "the same state makes the same model")
    }

    @Test func helpTextKeepsTheOldTooltips() {
        let m = MenuPanelModel.make(.fixtureFull)
        #expect(m.row(id: "pin")?.help == PinText.explanation)
        #expect(m.row(id: "keepAwake.displaySleep")?.help == "On: the screen can dim, sleep or show the screen saver while the Mac stays awake. Off: the screen stays awake too.")
        #expect(m.row(id: "audio.output.mute.studio")?.help == "This device has no mute switch, so Perch turns its volume down to 0.")
        #expect(m.row(id: "audio.output.mute.spk")?.help == nil)
        #expect(m.row(id: "keepAwake.whileOpen.101")?.appIcon == 101, "an app row asks for that app's own icon")
        #expect(m.section(id: "presenting")?.rows.first { $0.id == "audio.output" }.map { _ in true } == true)
        // Choice rows sit in a section named for the choice, so VoiceOver hears a named group.
        #expect(m.row(id: "audio.output")?.pageSections.first { $0.rows.contains { $0.id == "audio.output.device.spk" } }?.title == "Output device")
        #expect(m.row(id: "audio.input")?.pageSections.first { $0.rows.contains { $0.id == "audio.input.device.mic" } }?.title == "Input device")
    }

    // MARK: Teleprompter

    private func teleprompter(showing: Bool, running: Bool, mode: TeleprompterMode, script: String?) -> MenuPanelModel {
        var s = MenuPanelState.fixtureFull
        s.teleprompterShowing = showing; s.teleprompterRunning = running; s.teleprompterMode = mode; s.teleprompterScript = script
        s.teleprompterShowShortcut = "⌃⌥T"; s.teleprompterPlayShortcut = nil
        return MenuPanelModel.make(s)
    }

    @Test func theTeleprompterIsAPageAfterZoomAndDraw() {
        let m = teleprompter(showing: true, running: true, mode: .pace, script: "Quarterly review")
        let controls = m.section(id: "controls")?.rows.map(\.id) ?? []
        #expect(controls.last == "teleprompter" && controls.dropLast().last == "zoom", "\(controls)")
        let row = m.row(id: "teleprompter")
        #expect(row?.title == "Teleprompter" && row?.kind.isPage == true && row?.systemImage == "text.alignleft")
        #expect(row?.pageRows.map(\.id) == ["teleprompter.script", "teleprompter.show", "teleprompter.play", "teleprompter.mode"])
    }

    @Test func theTeleprompterPageSaysTheScriptTheModeAndWhetherItRuns() {
        let on = teleprompter(showing: true, running: true, mode: .pace, script: "Quarterly review")
        #expect(on.row(id: "teleprompter.script")?.title == "Quarterly review" && on.row(id: "teleprompter.script")?.kind == .info)
        #expect(on.row(id: "teleprompter.show")?.kind == .toggle(true) && on.row(id: "teleprompter.show")?.title == "Show the teleprompter")
        #expect(on.row(id: "teleprompter.show")?.shortcutHint == "⌃⌥T" && on.row(id: "teleprompter.play")?.shortcutHint == nil)
        #expect(on.row(id: "teleprompter.play")?.kind == .toggle(true) && on.row(id: "teleprompter.play")?.title == "Pause the script")
        #expect(on.row(id: "teleprompter.mode")?.title == "Mode: Pace" && on.row(id: "teleprompter.mode")?.kind == .info)
        #expect(on.row(id: "teleprompter")?.detail == "Running in Pace")

        let paused = teleprompter(showing: true, running: false, mode: .voice, script: "Quarterly review")
        #expect(paused.row(id: "teleprompter.play")?.kind == .toggle(false) && paused.row(id: "teleprompter.play")?.title == "Play the script")
        #expect(paused.row(id: "teleprompter.mode")?.title == "Mode: Voice" && paused.row(id: "teleprompter")?.detail == "Paused in Voice")

        let hidden = teleprompter(showing: false, running: false, mode: .manual, script: nil)
        #expect(hidden.row(id: "teleprompter.script")?.title == "No script open")
        #expect(hidden.row(id: "teleprompter.show")?.kind == .toggle(false) && hidden.row(id: "teleprompter.mode")?.title == "Mode: Manual")
        #expect(hidden.row(id: "teleprompter")?.detail == nil, "nothing to say while the window is hidden")
        #expect(hidden.row(id: "teleprompter.play")?.isEnabled == false && hidden.activate("teleprompter.play") == nil, "no script, nothing to play")
    }

    @Test func theTeleprompterRowsFireTheirActionsAndKeepThePanelOpen() {
        let m = teleprompter(showing: true, running: false, mode: .pace, script: "Quarterly review")
        #expect(m.activate("teleprompter.show") == .toggleTeleprompter)
        #expect(m.activate("teleprompter.play") == .toggleTeleprompterPlay)
        #expect(m.activate("teleprompter.script") == nil && m.activate("teleprompter.mode") == nil)
        #expect(!MenuPanelAction.toggleTeleprompter.closesPanel && !MenuPanelAction.toggleTeleprompterPlay.closesPanel)
        #expect(!MenuPanelAction.toggleTeleprompter.startsAfterClosing)
    }

    @Test func theModeHasAShortName() {
        #expect(TeleprompterMode.manual.title == "Manual" && TeleprompterMode.pace.title == "Pace" && TeleprompterMode.voice.title == "Voice")
    }

    // MARK: Scenes

    @Test func scenesPageShowsEmptyStateAndCreateAction() {
        var s = MenuPanelState.fixtureEmpty
        s.scenes = []
        let m = MenuPanelModel.make(s)
        let row = m.row(id: "scenes")
        #expect(row?.title == "Scenes" && row?.detail == nil && row?.kind.isPage == true)
        #expect(row?.pageRows.map(\.id) == ["scenes.none", "scenes.create"])
        #expect(m.activate("scenes.create") == .openScenes)
    }

    @Test func scenesPageShowsActiveExitAndToggles() {
        var s = MenuPanelState.fixtureFull
        s.scenes = [.init(id: "s1", name: "Live Demo"), .init(id: "s2", name: "Focus")]
        s.activeSceneID = "s1"
        s.activeSceneName = "Live Demo"
        let m = MenuPanelModel.make(s)
        #expect(m.row(id: "scenes")?.detail == "Live Demo")
        #expect(m.row(id: "scenes.exit")?.title == "Exit Live Demo & restore")
        #expect(m.row(id: "scenes.toggle.s1")?.kind == .toggle(true))
        #expect(m.row(id: "scenes.toggle.s2")?.kind == .toggle(false))
        #expect(m.activate("scenes.exit") == .exitScene)
        #expect(m.activate("scenes.toggle.s2") == .toggleScene("s2"))
        #expect(m.activate("scenes.edit") == .openScenes)
        #expect(!MenuPanelAction.toggleScene("s1").closesPanel && !MenuPanelAction.exitScene.closesPanel && MenuPanelAction.openScenes.closesPanel)
    }

    // MARK: Keyboard focus

    @Test func arrowsMoveThroughRowsThatCanBeUsedAndWrap() {
        var s = MenuPanelState.fixtureFull
        s.workspaceRunning = true
        s.macrosRunning = false
        let sections = MenuPanelModel.make(s).sections
        let ids = MenuPanelFocus.stops(in: sections)
        #expect(!ids.contains("header") && !ids.contains("devices.device.ist-pro") && !ids.contains("macros.stopAll"), "information and disabled rows are passed over")
        #expect(ids.first == "devices.quitMouseAssistant" && ids.last == "quit")
        #expect(MenuPanelFocus.move(from: "enabled", .next, in: sections) == "scenes", "Stop all macros is disabled, so Down goes past it")
        #expect(MenuPanelFocus.move(from: "scenes", .previous, in: sections) == "enabled")
        #expect(MenuPanelFocus.move(from: "quit", .next, in: sections) == ids.first, "Down from the last row wraps to the first")
        #expect(MenuPanelFocus.move(from: ids.first, .previous, in: sections) == "quit")
        #expect(MenuPanelFocus.move(from: "ring", .first, in: sections) == ids.first && MenuPanelFocus.move(from: "ring", .last, in: sections) == "quit")
        #expect(MenuPanelFocus.move(from: nil, .next, in: sections) == ids.first)
    }

    @Test func focusSurvivesARowThatGoesAway() {
        let before = MenuPanelFocus.stops(in: MenuPanelModel.make(.fixtureFull).sections)
        var s = MenuPanelState.fixtureFull
        s.pinCount = 1         // "Unpin all" goes
        let after = MenuPanelFocus.stops(in: MenuPanelModel.make(s).sections)
        #expect(MenuPanelFocus.survivor("pin.unpinAll", before: before, after: after) == "pin", "focus moves to the row before the one that went")
        #expect(MenuPanelFocus.survivor("ring", before: before, after: after) == "ring", "a row that stays keeps focus")
        #expect(MenuPanelFocus.survivor(nil, before: before, after: after) == nil)
        let firstGone = MenuPanelFocus.survivor(before[0], before: before, after: Array(after.dropFirst()))
        #expect(firstGone == after[1], "the first row going leaves focus on the new first row (\(firstGone ?? "none"))")
    }

    // MARK: Where the panel goes

    private func geometry(_ frame: CGRect, visible: CGRect, safeTop: CGFloat = 0) -> MenuPanelPlacement.Screen {
        MenuPanelPlacement.Screen(frame: frame, visibleFrame: visible, safeAreaTop: safeTop)
    }

    @Test func thePanelOpensUnderItsStatusItem() {
        let main = geometry(CGRect(x: 0, y: 0, width: 1512, height: 982), visible: CGRect(x: 0, y: 0, width: 1512, height: 945))
        let item = CGRect(x: 1000, y: 945, width: 28, height: 37)
        let f = MenuPanelPlacement.frame(size: CGSize(width: 320, height: 600), anchor: item, screen: main)
        #expect(f.minX == 1000 && f.maxY == 945 - MenuPanelPlacement.gap && f.width == 320 && f.height == 600, "\(f)")
    }

    @Test func nearTheRightEdgeThePanelStaysOnScreen() {
        let main = geometry(CGRect(x: 0, y: 0, width: 1512, height: 982), visible: CGRect(x: 0, y: 0, width: 1512, height: 945))
        let item = CGRect(x: 1480, y: 945, width: 28, height: 37)
        let f = MenuPanelPlacement.frame(size: CGSize(width: 320, height: 400), anchor: item, screen: main)
        #expect(f.maxX == 1512 - MenuPanelPlacement.margin && f.width == 320, "\(f)")
    }

    @Test func aSecondDisplayKeepsThePanelOnIt() {
        // Second displays left of, right of, above and below the main one; macOS gives the left and lower ones negative origins.
        let cases: [(String, CGRect, CGFloat)] = [
            ("left", CGRect(x: -1920, y: 0, width: 1920, height: 1080), 25),
            ("right", CGRect(x: 1512, y: -98, width: 2560, height: 1440), 25),
            ("above", CGRect(x: -200, y: 982, width: 1920, height: 1080), 25),
            ("below", CGRect(x: 300, y: -1080, width: 1920, height: 1080), 25),
        ]
        for (name, frame, bar) in cases {
            let visible = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height - bar)
            let screen = geometry(frame, visible: visible)
            let item = CGRect(x: frame.minX + 900, y: visible.maxY, width: 28, height: bar)
            let f = MenuPanelPlacement.frame(size: CGSize(width: 320, height: 700), anchor: item, screen: screen)
            #expect(visible.contains(f), "\(name): \(f) inside \(visible)")
            #expect(f.minX == item.minX && f.maxY == item.minY - MenuPanelPlacement.gap, "\(name): under its item (\(f))")
            // And the one display that holds the item is chosen among several.
            let others = [geometry(CGRect(x: 0, y: 0, width: 1512, height: 982), visible: CGRect(x: 0, y: 0, width: 1512, height: 945)), screen]
            #expect(MenuPanelPlacement.screen(for: item, among: others) == screen, "\(name): the item's own display is chosen")
        }
    }

    @Test func aShortDisplayShortensThePanel() {
        let small = geometry(CGRect(x: 0, y: 0, width: 1024, height: 640), visible: CGRect(x: 0, y: 0, width: 1024, height: 615))
        let item = CGRect(x: 600, y: 615, width: 28, height: 25)
        let f = MenuPanelPlacement.frame(size: CGSize(width: 320, height: 1100), anchor: item, screen: small)
        #expect(f.minY == small.visibleFrame.minY + MenuPanelPlacement.margin && f.maxY == 615 - MenuPanelPlacement.gap, "taller than the screen: it is cut to fit and scrolls (\(f))")
        // A display narrower than the panel: it is narrowed to the display, inside its margins.
        let narrow = geometry(CGRect(x: 0, y: 0, width: 300, height: 600), visible: CGRect(x: 0, y: 0, width: 300, height: 575))
        let g = MenuPanelPlacement.frame(size: CGSize(width: 320, height: 300), anchor: CGRect(x: 100, y: 575, width: 28, height: 25), screen: narrow)
        #expect(g.minX == MenuPanelPlacement.margin && g.maxX == 300 - MenuPanelPlacement.margin, "\(g)")
    }

    @Test func theNotchAndAHiddenMenuBarAreKeptClearOf() {
        // A notched display: the safe area's top is the menu bar's height, the panel goes under it.
        let notched = geometry(CGRect(x: 0, y: 0, width: 1512, height: 982), visible: CGRect(x: 0, y: 0, width: 1512, height: 982), safeTop: 38)
        let item = CGRect(x: 1100, y: 950, width: 28, height: 32)
        let f = MenuPanelPlacement.frame(size: CGSize(width: 320, height: 300), anchor: item, screen: notched)
        #expect(f.maxY <= 982 - 38 - MenuPanelPlacement.gap, "below the notch's safe area (\(f))")
        // A full-screen app's display: the visible frame reaches the top, the item is in the menu bar shown over it.
        let full = geometry(CGRect(x: 0, y: 0, width: 1920, height: 1080), visible: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        let shown = CGRect(x: 1500, y: 1056, width: 28, height: 24)
        let g = MenuPanelPlacement.frame(size: CGSize(width: 320, height: 300), anchor: shown, screen: full)
        #expect(g.maxY == 1056 - MenuPanelPlacement.gap, "under the menu bar it opened from (\(g))")
    }

    // MARK: Contrast

    @Test func everyPairingThePanelDrawsIsReadable() {
        var issues: [String] = []
        for seed in ColourSeed.allCases {
            for variant in MaterialVariant.allCases {
                for dark in [false, true] {
                    for contrast in [MaterialContrast.standard, .medium, .high] {
                        let s = MaterialScheme.make(seed: seed.seedColour(systemAccent: nil), dark: dark, contrast: contrast, variant: variant)
                        let look = "\(seed) \(variant) \(dark ? "dark" : "light") \(contrast)"
                        for pair in MenuPanelContrastPairs.text {
                            if Contrast.ratio(s[pair.text], on: s[pair.container]) < 4.5 { issues.append("\(pair.text) on \(pair.container), \(look)") }
                            if let layer = pair.layer, contrast != .medium {
                                let washed = MaterialStateLayer.layered(s[layer], over: s[pair.container], opacity: MaterialStateLayer.pressed)
                                if Contrast.ratio(s[pair.text], on: washed) < 4.5 { issues.append("\(pair.text) on \(pair.container) pressed, \(look)") }
                            }
                        }
                        for (fg, bg) in MenuPanelContrastPairs.marks where Contrast.ratio(s[fg], on: s[bg]) < 3 { issues.append("mark \(fg) on \(bg), \(look)") }
                    }
                }
            }
        }
        #expect(issues.isEmpty, "\(issues.count) issues: \(issues.prefix(12))")
    }

    @Test func thePairsCoverEveryRowStyleThePanelDraws() {
        let text = MenuPanelContrastPairs.text.map { "\($0.text) on \($0.container)" }
        let marks = MenuPanelContrastPairs.marks.map { "\($0.0) on \($0.1)" }
        for style in MenuPanelMetrics.RowStyle.allCases {
            let c = MenuPanelMetrics.colours(style)
            for role in [c.label, c.supporting, c.hint] { #expect(text.contains("\(role) on \(c.container)"), "\(style): \(role) on \(c.container)") }
            #expect(marks.contains("\(c.icon) on \(c.container)"), "\(style): its icon on \(c.container)")
            #expect(marks.contains("\(c.ring) on \(c.container)"), "\(style): its focus ring on \(c.container)")
        }
        // The selected row's words are its container's own on colour (a past review caught a selected card using the wrong one under Increase Contrast).
        let selected = MenuPanelMetrics.colours(.selected)
        #expect(selected.container == .tertiaryContainer && selected.label == .onTertiaryContainer && selected.hint == .onTertiaryContainer && selected.icon == .onTertiaryContainer)
        #expect(MenuPanelMetrics.colours(.header).container == .secondaryContainer && MenuPanelMetrics.colours(.header).label == .onSecondaryContainer)
        // The focus ring and the switch's marks on the panel.
        #expect(MenuPanelMetrics.colours(.plain).ring == PerchRoles.focusRing && MenuPanelMetrics.colours(.selected).ring == .onTertiaryContainer)
        #expect(marks.contains("\(PerchRoles.focusRing) on \(MenuPanelMetrics.container)") && marks.contains("\(MaterialRole.primary) on \(MenuPanelMetrics.container)"))
        #expect(MenuPanelMetrics.rowHeight >= 40 && MenuPanelMetrics.width >= 300)
        // The roles themselves are 12 points or more (not raised to it by the minimum).
        for role in [MenuPanelMetrics.labelRole, MenuPanelMetrics.hintRole, MenuPanelMetrics.supportingRole, MenuPanelMetrics.sectionTitleRole] {
            #expect(MaterialTextStyle.style(role, minimumSize: 0).size >= 12, "\(role)")
        }
    }

    // MARK: Talk Timer

    @Test func talkTimerSubpageShowsPresetsWhenIdleAndControlsWhenActive() {
        var idle = MenuPanelState.fixtureFull
        idle.talkTimer = .idle
        idle.talkTimerMinutes = 25
        let idleModel = MenuPanelModel.make(idle)
        let idleRow = idleModel.sections.flatMap(\.rows).first { $0.id == "talkTimer" }
        #expect(idleRow != nil)
        #expect(idleRow?.detail == nil)
        if case .page(let sections)? = idleRow?.kind {
            let ids = sections.flatMap(\.rows).map(\.id)
            #expect(ids.contains("talkTimer.start"))
            #expect(ids.contains("talkTimer.preset.30"))
            #expect(ids.contains("talkTimer.settings"))
        } else {
            Issue.record("Expected talkTimer row to be a page")
        }

        var running = MenuPanelState.fixtureFull
        running.talkTimer = TalkTimerStatus(phase: .running, remainingSeconds: 900, overtimeSeconds: 0, totalSeconds: 1800, progress: 0.5, urgency: .halfway, clockText: "15:00", displayText: "15:00 left")
        let runningModel = MenuPanelModel.make(running)
        let runningRow = runningModel.sections.flatMap(\.rows).first { $0.id == "talkTimer" }
        #expect(runningRow?.detail == "15:00 left")
        if case .page(let sections)? = runningRow?.kind {
            let ids = sections.flatMap(\.rows).map(\.id)
            #expect(ids.contains("talkTimer.status"))
            #expect(ids.contains("talkTimer.pause"))
            #expect(ids.contains("talkTimer.add1"))
            #expect(ids.contains("talkTimer.stop"))
            #expect(!ids.contains("talkTimer.resume"))
        } else {
            Issue.record("Expected talkTimer row to be a page")
        }
    }

    // MARK: Desk KVM

    @Test func deskKvmSubpageShowsPresetsAndQuickBrightness() {
        var s = MenuPanelState.fixtureFull
        s.deskKvmPresets = [.init(id: "mac", name: "Switch to Mac")]
        s.deskKvmMonitorCount = 2
        let model = MenuPanelModel.make(s)
        let row = model.sections.flatMap(\.rows).first { $0.id == "deskKvm" }
        #expect(row?.detail == "2 monitors")
        if case .page(let sections)? = row?.kind {
            let ids = sections.flatMap(\.rows).map(\.id)
            #expect(ids.contains("deskKvm.preset.mac"))
            #expect(ids.contains("deskKvm.brightness.75"))
            #expect(ids.contains("deskKvm.settings"))
            #expect(!ids.contains("deskKvm.none"))
        } else {
            Issue.record("Expected deskKvm row to be a page")
        }

        var empty = MenuPanelState.fixtureFull
        empty.deskKvmPresets = []
        let emptyRow = MenuPanelModel.make(empty).sections.flatMap(\.rows).first { $0.id == "deskKvm" }
        #expect(emptyRow?.detail == nil)
        if case .page(let sections)? = emptyRow?.kind {
            #expect(sections.flatMap(\.rows).map(\.id).contains("deskKvm.none"))
        } else {
            Issue.record("Expected deskKvm row to be a page")
        }
    }
}
