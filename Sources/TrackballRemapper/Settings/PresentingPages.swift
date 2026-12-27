import AVFoundation
import AppKit
import RemapperCore
import SwiftUI

// Keep Awake, Hide Desktop and Focus Dim, and Mirror in Material 3 Expressive (Task 14). Calm: a scrolling column of segmented lists (a switch, a value, a
// menu at the end of an item), the words under a section as its footer, and colour only for a permission or a message that needs a look. Every setting, search
// anchor and confirmation is the page's old one; what the buttons start goes through `PresentingPictures.perform`, which only writes a line down in the
// pictures and the accessibility check.

// MARK: - Keep Awake

struct KeepAwakePage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var service = KeepAwakeService.shared
    @State private var scheduleText = ""
    @State private var scheduleError: String?
    @State private var message: String?
    @State private var menuApps: [NSRunningApplication] = []

    private func binding<T>(_ keyPath: WritableKeyPath<KeepAwakeSettings, T>) -> Binding<T> {
        Binding(get: { store.config.keepAwake[keyPath: keyPath] }, set: { store.config.keepAwake[keyPath: keyPath] = $0 })
    }

    private var isOn: Bool { PresentingPictures.keepAwake?.isOn ?? service.isOn }

    var body: some View {
        let s = store.config.keepAwake
        MaterialSettingsPage {
            MaterialSettingsSection(nil) {
                masterSwitch
                if let message { MaterialNoteItem(text: message) }
                MaterialListItem(headline: "Start it", supporting: "For a set time, until a clock time, or while an app is open.", trailing: {
                    MaterialActionMenuButton(look: .tonal(title: "Choose…", systemImage: nil), label: "Choose how to start Keep Awake", entries: startEntries, choose: startChosen)
                })
            }

            MaterialSettingsSection("Schedules",
                                    footer: "Type days and a start and end time (24 hour): \"Monday to Friday from 09:00 to 17:00\", \"weekends 10:00 to 12:00\", or \"every day except Saturday and Sunday from 09:00 to 17:00\". Turning Keep Awake off by hand pauses that day's window until it ends. A manual start always wins over a schedule.") {
                if s.schedules.isEmpty {
                    MaterialNoteItem(text: "No schedules. Add one to have Keep Awake turn itself on and off, for example on weekdays from 09:00 to 17:00.")
                }
                ForEach(Array(s.schedules.enumerated()), id: \.offset) { index, schedule in
                    MaterialListItem(headline: schedule.summary, trailing: {
                        HStack(spacing: 4) {
                            MaterialSwitch(isOn: Binding(get: { store.config.keepAwake.schedules.indices.contains(index) ? store.config.keepAwake.schedules[index].enabled : false },
                                                         set: { if store.config.keepAwake.schedules.indices.contains(index) { store.config.keepAwake.schedules[index].enabled = $0 } }),
                                           label: schedule.summary)
                            MaterialIconButton(systemImage: "trash", label: "Delete the schedule \(schedule.summary)") {
                                store.undoable("Deleted the schedule") { ConfigEdits.deleteKeepAwakeSchedule(at: index, in: &$0) }
                            }
                        }
                    })
                }
                MaterialListBlock {
                    HStack(alignment: .top, spacing: 12) {
                        MaterialTextField(text: $scheduleText, label: "Add a schedule", error: scheduleError, placeholder: "Weekdays from 09:00 to 17:00")
                            .onSubmit(addSchedule)
                        MaterialButton(title: "Add", style: .tonal, size: .small, action: addSchedule)
                            .disabled(scheduleText.trimmingCharacters(in: .whitespaces).isEmpty)
                            .padding(.top, 8)
                    }
                }
                .searchAnchor("awake.schedules")
            }

            MaterialSettingsSection("When it is turned on", footer: "It can also be turned on from the menu bar panel's Keep Awake page, and from any button (Tools > Turn Keep Awake on or off).") {
                MaterialPickItem(title: "Keep it on for",
                                 options: [(0, "Until turned off")] + KeepAwakeSettings.durationChoices.map { ($0, KeepAwakeSettings.title(minutes: $0)) },
                                 selection: Binding(get: { s.defaultMinutes ?? 0 }, set: { store.config.keepAwake.defaultMinutes = $0 == 0 ? nil : $0 }),
                                 anchor: "awake.duration")
                MaterialSwitchItem("Turn it on when Perch starts", isOn: binding(\.startOnLaunch))
                MaterialShortcutItem(title: "Shortcut to turn it on and off", keyCode: binding(\.toggleKeyCode), modifiers: binding(\.toggleModifiers))
            }

            MaterialSettingsSection("What it holds awake", footer: "A MacBook still sleeps when its lid is closed: Keep Awake cannot stop that. It ends when Perch quits.") {
                MaterialSwitchItem("Let the screen saver and display sleep start",
                                   supporting: s.allowScreenSaver ? "The Mac itself stays awake, but the screen can dim, sleep or show the screen saver." : "The screen stays awake too, so the screen saver never starts.",
                                   isOn: binding(\.allowScreenSaver), anchor: "awake.screensaver")
                MaterialSwitchItem("Turn it off when the battery gets low", isOn: binding(\.stopOnLowBattery), anchor: "awake.battery")
                if s.stopOnLowBattery {
                    MaterialSliderItem(title: "Low battery is", value: Binding(get: { Double(s.lowBatteryPercent) }, set: { store.config.keepAwake.lowBatteryPercent = Int($0) }),
                                       range: 5...50, step: 5, format: "%.0f%%", help: "Only when the Mac is not on the charger. A Mac with no battery ignores this.")
                }
            }
        }
        .pageHeader("Keep Awake", detail: "Stop the Mac sleeping for a set time, until a clock time, or while an app is open.", nav: nav)
    }

    /// The switch: always the same item, so keyboard focus stays on it when it turns on or off under it (a click, or a timed run ending). While Keep Awake is
    /// on, its words say how long it has left, counting down every second; off, it says nothing.
    private var masterSwitch: some View {
        let toggle = Binding(get: { isOn }, set: { on in
            if on { PresentingPictures.perform("awake.on") { service.turnOn() } } else { PresentingPictures.perform("awake.off") { service.turnOff() } }
        })
        return TimelineView(.periodic(from: .now, by: 1)) { _ in
            MaterialSwitchItem("Keep the Mac awake", supporting: isOn ? "Keeping the Mac awake \(PresentingPictures.keepAwake?.status ?? service.statusText())" : nil, isOn: toggle, anchor: "awake.toggle")
        }
    }

    // MARK: Start it

    private func startEntries() -> [ActionMenuEntry] {
        menuApps = PresentingPictures.openApps == nil ? KeepAwakeService.openApps() : []
        let names = PresentingPictures.openApps ?? menuApps.map { $0.localizedName ?? "App" }
        return KeepAwakeStartMenu.entries(durations: KeepAwakeSettings.durationChoices, apps: names)
    }

    private func startChosen(_ id: String) {
        guard let choice = KeepAwakeStartChoice(id: id) else { return }
        switch choice {
        case .minutes(let m): PresentingPictures.perform("awake.on \(m)") { service.turnOn(minutes: m) }
        case .untilTime: PresentingPictures.perform("awake.until") { message = KeepAwakePrompt.askUntil() }
        case .whileOpen(let i):
            if let names = PresentingPictures.openApps { PresentingPictures.recorded.append("awake.app \(names.indices.contains(i) ? names[i] : "?")") }
            else if menuApps.indices.contains(i) { service.turnOn(whileOpen: menuApps[i]) }
        case .untilOff: PresentingPictures.perform("awake.on forever") { service.turnOn(minutes: nil) }
        }
    }

    private func addSchedule() {
        guard let schedule = KeepAwakeSchedules.parse(scheduleText) else {
            scheduleError = "Perch could not read that. Include a start and end time like 09:00 to 17:00, and optionally days (Monday to Friday, weekdays, weekends)."
            return
        }
        scheduleError = nil
        store.config.keepAwake.schedules.append(schedule)
        scheduleText = ""
    }
}

// MARK: - Hide Desktop and Focus Dim

struct DesktopPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var service = DesktopService.shared

    private func binding<T>(_ keyPath: WritableKeyPath<DesktopSettings, T>) -> Binding<T> {
        Binding(get: { store.config.desktop[keyPath: keyPath] }, set: { store.config.desktop[keyPath: keyPath] = $0 })
    }

    var body: some View {
        let s = store.config.desktop
        let hidden = PresentingPictures.desktop?.hidden ?? service.desktopHidden
        let dimOn = PresentingPictures.desktop?.dim ?? service.dimOn
        MaterialSettingsPage {
            MaterialSettingsSection("Hide Desktop",
                                    footer: "Perch puts the wallpaper over the icons, so Finder is not touched and nothing is moved. It needs Screen Recording permission to copy the wallpaper.") {
                MaterialSwitchItem("Hide the desktop icons",
                                   isOn: Binding(get: { hidden }, set: { on in
                                       if on { PresentingPictures.perform("desktop.hide") { service.hideDesktop() } } else { PresentingPictures.perform("desktop.show") { service.showDesktop() } }
                                   }), anchor: "desktop.hide")
                MaterialShortcutItem(title: "Shortcut", keyCode: binding(\.hideDesktopKeyCode), modifiers: binding(\.hideDesktopModifiers))
                MaterialSwitchItem("Turn Hide Desktop and Focus Dim back on when Perch starts", isOn: binding(\.restoreSwitches), anchor: "desktop.restore")
            }

            MaterialSettingsSection("Focus Dim",
                                    footer: "The menu bar and the Dock are never dimmed. It follows you as you switch windows and apps. With \"ignore\" on, security and password prompts, notifications, launchers and other apps with no Dock icon never take the dimming.") {
                MaterialSwitchItem("Dim everything but the active window",
                                   isOn: Binding(get: { dimOn }, set: { on in
                                       if on { PresentingPictures.perform("dim.on") { service.dimOnNow() } } else { PresentingPictures.perform("dim.off") { service.dimOff() } }
                                   }), anchor: "dim.toggle")
                MaterialPickItem(title: "Keep bright", options: DimMode.allCases.map { ($0, $0.title) }, selection: binding(\.dimMode), anchor: "dim.mode")
                MaterialSliderItem(title: "How dark", value: Binding(get: { s.dimStrength * 100 }, set: { store.config.desktop.dimStrength = $0 / 100 }),
                                   range: 10...95, step: 1, format: "%.0f%%", anchor: "dim.strength", defaultValue: DesktopSettings().dimStrength * 100)
                MaterialColourItem(title: "Dimming colour", colour: Binding(get: { s.dimColor.color }, set: { c in store.config.desktop.dimColor = s.dimColor.withColor(c) }))
                MaterialPickItem(title: "What it does to the rest", options: DimStyle.allCases.map { ($0, $0.title) }, selection: binding(\.dimStyle), anchor: "dim.style")
                if s.dimStyle != .dim {
                    MaterialSliderItem(title: "Blur amount", value: binding(\.dimBlurRadius), range: 1...30, step: 1, format: "%.0f",
                                       help: "Low keeps other windows readable at a glance; high turns them into soft shapes.")
                }
                MaterialSwitchItem("Fade from one window to the next", isOn: binding(\.dimAnimates))
                if s.dimAnimates {
                    MaterialSliderItem(title: "Fade time", value: binding(\.dimFadeSeconds), range: 0.1...1, step: 0.05, format: "%.2f s")
                }
                MaterialSliderItem(title: "Wait before following the focus", value: binding(\.dimSettleSeconds), range: 0...0.6, step: 0.05, format: "%.2f s",
                                   help: "A window has to keep the focus this long before the dimming moves to it. Something that grabs the focus for a split second (a password prompt, a launcher) then changes nothing.")
                MaterialSwitchItem("Ignore system prompts and background helpers", isOn: binding(\.dimIgnoreSystemPrompts))
                MaterialShortcutItem(title: "Shortcut", keyCode: binding(\.dimKeyCode), modifiers: binding(\.dimModifiers))
            }
        }
        .pageHeader("Hide Desktop and Focus Dim", detail: "Hide the desktop icons, and dim everything but the window you are working in.", nav: nav)
    }
}

// MARK: - Mirror

struct MirrorPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var service = MirrorService.shared

    private func binding<T>(_ keyPath: WritableKeyPath<MirrorSettings, T>) -> Binding<T> {
        Binding(get: { store.config.mirror[keyPath: keyPath] }, set: { store.config.mirror[keyPath: keyPath] = $0 })
    }

    private var isOn: Bool { PresentingPictures.mirror?.isOn ?? service.isOn }
    private var message: String? { PresentingPictures.mirror != nil ? PresentingPictures.mirror?.message : service.message }
    private var cameras: [(id: String, name: String)] { PresentingPictures.mirror?.cameras ?? service.cameras }
    private var formats: [CameraFormatChoice.Format] { PresentingPictures.mirror?.formats ?? service.cameraFormats }

    var body: some View {
        let s = store.config.mirror
        MaterialSettingsPage {
            if let message { PageNoticeCard(text: message) }

            MaterialSettingsSection(nil, footer: "Drag the window to move it. It fades while the pointer is over it, so it never gets in the way. The camera is only on while it is showing.") {
                MaterialSwitchItem("Show the Mirror",
                                   isOn: Binding(get: { isOn }, set: { on in
                                       if on { PresentingPictures.perform("mirror.show") { service.show() } } else { PresentingPictures.perform("mirror.hide") { service.hide() } }
                                   }), anchor: "mirror.toggle")
                MaterialShortcutItem(title: "Shortcut", keyCode: binding(\.toggleKeyCode), modifiers: binding(\.toggleModifiers))
            }

            MaterialSettingsSection("Camera", footer: "The portrait blur and Studio Light are macOS's own effects, switched on in Control Center, so Perch opens that for you.") {
                MaterialPickItem(title: "Camera",
                                 options: [("", "The Mac's usual camera")] + cameras.map { ($0.id, $0.name) },
                                 selection: Binding(get: { s.cameraID ?? "" }, set: { store.config.mirror.cameraID = $0.isEmpty ? nil : $0 }), anchor: "mirror.camera")
                MaterialSwitchItem("Flip it like a mirror", isOn: binding(\.flipped), anchor: "mirror.flip")
                MaterialSliderItem(title: "Brightness", value: binding(\.brightness), range: -0.5...0.5, step: 0.05, format: "%+.2f")
                MaterialSliderItem(title: "Contrast", value: binding(\.contrast), range: 0.5...1.5, step: 0.05, format: "%.2f")
                MaterialSliderItem(title: "Colour", value: binding(\.saturation), range: 0...2, step: 0.05, format: "%.2f")
                MaterialButtonItem(headline: "Video effects", supporting: "Background blur and Studio Light") {
                    MaterialButton(title: "Open", style: .tonal, size: .small) {
                        PresentingPictures.perform("mirror.videoEffects") { AVCaptureDevice.showSystemUserInterface(.videoEffects) }
                    }
                    .accessibilityLabel("Open Video effects (background blur, Studio Light)")
                }
            }

            MaterialSettingsSection("Picture quality", footer: "Higher quality and frame rates use more CPU and battery, and a busier USB connection. Auto is light and plenty for checking how you look.") {
                let qualities = CameraFormatChoice.availableQualities(formats)
                let rates = CameraFormatChoice.availableFrameRates(formats, quality: s.quality)
                MaterialPickItem(title: "Quality",
                                 options: qualities.map { ($0, $0.title) } + (qualities.contains(s.quality) ? [] : [(s.quality, "\(s.quality.title) (not on this camera)")]),
                                 selection: binding(\.quality), anchor: "mirror.quality")
                MaterialPickItem(title: "Frame rate",
                                 options: rates.map { ($0, $0 == 0 ? "Auto" : "\($0) fps") } + (rates.contains(s.clamped.frameRate) ? [] : [(s.frameRate, "\(s.clamped.frameRate) fps (not at this quality)")]),
                                 selection: binding(\.frameRate))
                MaterialListItem(headline: qualityLine(s), leading: { MaterialListIcon(systemImage: "video") })
            }

            MaterialSettingsSection("Look") {
                MaterialChoiceItem(title: "Shape", choices: [(RingShape.square, "Square"), (.squircle, "Squircle"), (.rhombus, "Diamond"), (.circle, "Ellipse")],
                                   selection: binding(\.shape), anchor: "mirror.shape")
                MaterialPickItem(title: "Proportions", options: MirrorAspect.allCases.map { ($0, $0.title) }, selection: binding(\.aspect))
                MaterialSliderItem(title: "Size", value: binding(\.size), range: 100...600, step: 10, format: "%.0f pt", defaultValue: MirrorSettings().size)
                MaterialSliderItem(title: "Border", value: binding(\.borderWidth), range: 0...16, step: 0.5, format: "%.1f pt", defaultValue: MirrorSettings().borderWidth)
                if s.borderWidth > 0 {
                    MaterialColourItem(title: "Border colour", colour: Binding(get: { s.borderColor.color }, set: { c in store.config.mirror.borderColor = s.borderColor.withColor(c) }))
                }
                MaterialSwitchItem("Shadow", isOn: binding(\.shadow))
                MaterialSliderItem(title: "Opacity", value: Binding(get: { s.opacity * 100 }, set: { store.config.mirror.opacity = $0 / 100 }), range: 20...100, step: 5, format: "%.0f%%")
                MaterialSwitchItem("Fade while the pointer is over it", isOn: binding(\.fadesOnHover))
                if s.fadesOnHover {
                    MaterialSliderItem(title: "Faded to", value: Binding(get: { s.hoverOpacity * 100 }, set: { store.config.mirror.hoverOpacity = $0 / 100 }), range: 0...80, step: 5, format: "%.0f%%")
                }
            }

            MaterialSettingsSection("Where") {
                MaterialPickItem(title: "Position", options: ScreenPosition.allCases.map { ($0, $0.title) }, selection: binding(\.position), anchor: "mirror.position")
                MaterialPickItem(title: "On", options: [(KeystrokeScreens.main, "The main screen"), (.pointer, "The screen the pointer is on")], selection: binding(\.screens))
            }
        }
        .materialPreviewDock(title: "Preview", caption: "A sample picture, not your camera. It changes as you move the controls.") { MirrorPreview(settings: s, framed: false) }
        .pageHeader("Mirror", detail: "Your camera in a small window over everything. Nothing is recorded or saved.", nav: nav)
        .onAppear {
            guard !PresentingPictures.active else { return }
            service.refreshCameras(); service.refreshFormats(for: s.cameraID)
        }
        .onChange(of: s.cameraID) { _, id in if !PresentingPictures.active { service.refreshFormats(for: id) } }
    }

    /// What is in use, in plain words: the choice for the selected camera, and what the running camera reports.
    private func qualityLine(_ s: MirrorSettings) -> String {
        if formats.isEmpty { return "No camera was found, so Auto is the only choice" }
        let choice = CameraFormatChoice.pick(formats, quality: s.quality, frameRate: s.clamped.frameRate, nativePixelFormat: PresentingPictures.mirror == nil ? service.nativePixelFormat : nil)
        if isOn, let live = PresentingPictures.mirror?.live ?? service.liveDescription { return choice.description + ". The camera reports \(live)" }
        return choice.description
    }
}
