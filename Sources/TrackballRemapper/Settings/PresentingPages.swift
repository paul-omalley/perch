import AVFoundation
import AppKit
import RemapperCore
import SwiftUI

// MARK: - Keep Awake

struct KeepAwakePage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var service = KeepAwakeService.shared
    @State private var scheduleText = ""
    @State private var scheduleError: String?
    @State private var message: String?

    private func binding<T>(_ keyPath: WritableKeyPath<KeepAwakeSettings, T>) -> Binding<T> {
        Binding(get: { store.config.keepAwake[keyPath: keyPath] }, set: { store.config.keepAwake[keyPath: keyPath] = $0 })
    }

    var body: some View {
        let s = store.config.keepAwake
        Form {
            Section {
                Toggle("Keep the Mac awake", isOn: Binding(get: { service.isOn }, set: { $0 ? service.turnOn() : service.turnOff() }))
                    .searchAnchor("awake.toggle")
                if service.isOn { status }
                if let message { Text(message).perchFont(.caption).foregroundStyle(.perchSecondary) }
                HStack {
                    Text("Start it")
                    Spacer()
                    Menu("Choose…") {
                        ForEach(KeepAwakeSettings.durationChoices, id: \.self) { m in Button("For \(KeepAwakeSettings.title(minutes: m))") { service.turnOn(minutes: m) } }
                        Divider()
                        Button("Until a time…") { message = KeepAwakePrompt.askUntil() }
                        Menu("While an app is open") {
                            ForEach(KeepAwakeService.openApps(), id: \.processIdentifier) { app in
                                Button(app.localizedName ?? "App") { service.turnOn(whileOpen: app) }
                            }
                        }
                        Divider()
                        Button("Until I turn it off") { service.turnOn(minutes: nil) }
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                }
            }

            Section("Schedules") {
                if s.schedules.isEmpty {
                    Text("No schedules. Add one to have Keep Awake turn itself on and off, for example on weekdays from 09:00 to 17:00.").perchFont(.caption).foregroundStyle(.perchSecondary)
                }
                ForEach(Array(s.schedules.enumerated()), id: \.offset) { index, schedule in
                    HStack {
                        Toggle(schedule.summary, isOn: Binding(get: { store.config.keepAwake.schedules.indices.contains(index) ? store.config.keepAwake.schedules[index].enabled : false },
                                                                set: { if store.config.keepAwake.schedules.indices.contains(index) { store.config.keepAwake.schedules[index].enabled = $0 } }))
                        Spacer()
                        Button(role: .destructive) { store.undoable("Deleted the schedule") { ConfigEdits.deleteKeepAwakeSchedule(at: index, in: &$0) } } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).accessibilityLabel("Delete this schedule")
                    }
                }
                HStack {
                    TextField("Add a schedule", text: $scheduleText, prompt: Text("Weekdays from 09:00 to 17:00")).onSubmit(addSchedule)
                    Button("Add", action: addSchedule).disabled(scheduleText.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .searchAnchor("awake.schedules")
                if let scheduleError { Text(scheduleError).perchFont(.caption).foregroundStyle(.red) }
                Text("Type days and a start and end time (24 hour): \"Monday to Friday from 09:00 to 17:00\", \"weekends 10:00 to 12:00\", or \"every day except Saturday and Sunday from 09:00 to 17:00\". Turning Keep Awake off by hand pauses that day's window until it ends. A manual start always wins over a schedule.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
            }

            Section("When it is turned on") {
                Picker("Keep it on for", selection: Binding(get: { s.defaultMinutes ?? 0 }, set: { store.config.keepAwake.defaultMinutes = $0 == 0 ? nil : $0 })) {
                    Text("Until turned off").tag(0)
                    ForEach(KeepAwakeSettings.durationChoices, id: \.self) { Text(KeepAwakeSettings.title(minutes: $0)).tag($0) }
                }
                .searchAnchor("awake.duration")
                Toggle("Turn it on when Perch starts", isOn: binding(\.startOnLaunch))
                LabeledContent("Shortcut to turn it on and off") {
                    ShortcutRecorder(keyCode: binding(\.toggleKeyCode), modifiers: binding(\.toggleModifiers))
                }
                Text("It can also be turned on from the menu bar menu, and from any button (Tools > Turn Keep Awake on or off).")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
            }

            Section("What it holds awake") {
                Toggle("Let the screen saver and display sleep start", isOn: binding(\.allowScreenSaver))
                    .searchAnchor("awake.screensaver")
                Text(s.allowScreenSaver ? "The Mac itself stays awake, but the screen can dim, sleep or show the screen saver." : "The screen stays awake too, so the screen saver never starts.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
                Toggle("Turn it off when the battery gets low", isOn: binding(\.stopOnLowBattery))
                    .searchAnchor("awake.battery")
                if s.stopOnLowBattery {
                    SliderRow(title: "Low battery is", value: Binding(get: { Double(s.lowBatteryPercent) }, set: { store.config.keepAwake.lowBatteryPercent = Int($0) }),
                              range: 5...50, step: 5, format: "%.0f%%", help: "Only when the Mac is not on the charger. A Mac with no battery ignores this.")
                }
                Text("A MacBook still sleeps when its lid is closed: Keep Awake cannot stop that. It ends when Perch quits.").perchFont(.caption).foregroundStyle(.perchSecondary)
            }
        }
        .formStyle(.grouped)
        .searchScroll()
        .pageHeader("Keep Awake", detail: "Stop the Mac sleeping for a set time, until a clock time, or while an app is open.", nav: nav)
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

    @ViewBuilder private var status: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            Label("Keeping the Mac awake \(service.statusText())", systemImage: service.endsAt == nil ? "cup.and.saucer.fill" : "timer")
        }
        .perchFont(.callout).foregroundStyle(.perchSecondary)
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
        Form {
            Section {
            }

            Section("Hide Desktop") {
                Toggle("Hide the desktop icons", isOn: Binding(get: { service.desktopHidden }, set: { $0 ? service.hideDesktop() : service.showDesktop() }))
                    .searchAnchor("desktop.hide")
                LabeledContent("Shortcut") { ShortcutRecorder(keyCode: binding(\.hideDesktopKeyCode), modifiers: binding(\.hideDesktopModifiers)) }
                Text("Perch puts the wallpaper over the icons, so Finder is not touched and nothing is moved. It needs Screen Recording permission to copy the wallpaper.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
            }

            Section("Focus Dim") {
                Toggle("Dim everything but the active window", isOn: Binding(get: { service.dimOn }, set: { $0 ? service.dimOnNow() : service.dimOff() }))
                    .searchAnchor("dim.toggle")
                Picker("Keep bright", selection: binding(\.dimMode)) {
                    ForEach(DimMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .searchAnchor("dim.mode")
                SliderRow(title: "How dark", value: Binding(get: { s.dimStrength * 100 }, set: { store.config.desktop.dimStrength = $0 / 100 }),
                          range: 10...95, step: 1, format: "%.0f%%", anchor: "dim.strength", defaultValue: DesktopSettings().dimStrength * 100)
                ColorPicker("Dimming colour", selection: Binding(get: { s.dimColor.color }, set: { c in store.config.desktop.dimColor = s.dimColor.withColor(c) }), supportsOpacity: false)
                Picker("What it does to the rest", selection: binding(\.dimStyle)) {
                    ForEach(DimStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .searchAnchor("dim.style")
                if s.dimStyle != .dim {
                    SliderRow(title: "Blur amount", value: binding(\.dimBlurRadius), range: 1...30, step: 1, format: "%.0f",
                              help: "Low keeps other windows readable at a glance; high turns them into soft shapes.")
                }
                Toggle("Fade from one window to the next", isOn: binding(\.dimAnimates))
                if s.dimAnimates {
                    SliderRow(title: "Fade time", value: binding(\.dimFadeSeconds), range: 0.1...1, step: 0.05, format: "%.2f s")
                }
                SliderRow(title: "Wait before following the focus", value: binding(\.dimSettleSeconds), range: 0...0.6, step: 0.05, format: "%.2f s",
                          help: "A window has to keep the focus this long before the dimming moves to it. Something that grabs the focus for a split second (a password prompt, a launcher) then changes nothing.")
                Toggle("Ignore system prompts and background helpers", isOn: binding(\.dimIgnoreSystemPrompts))
                LabeledContent("Shortcut") { ShortcutRecorder(keyCode: binding(\.dimKeyCode), modifiers: binding(\.dimModifiers)) }
                Text("The menu bar and the Dock are never dimmed. It follows you as you switch windows and apps. With \"ignore\" on, security and password prompts, notifications, launchers and other apps with no Dock icon never take the dimming.").perchFont(.caption).foregroundStyle(.perchSecondary)
            }
        }
        .formStyle(.grouped)
        .searchScroll()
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

    var body: some View {
        let s = store.config.mirror
        Form {
            Section {
                Toggle("Show the Mirror", isOn: Binding(get: { service.isOn }, set: { $0 ? service.show() : service.hide() }))
                    .searchAnchor("mirror.toggle")
                if let message = service.message { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).perchFont(.callout) }
                LabeledContent("Shortcut") { ShortcutRecorder(keyCode: binding(\.toggleKeyCode), modifiers: binding(\.toggleModifiers)) }
                Text("Drag the window to move it. It fades while the pointer is over it, so it never gets in the way. The camera is only on while it is showing.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
            }

            Section("Camera") {
                Picker("Camera", selection: Binding(get: { s.cameraID ?? "" }, set: { store.config.mirror.cameraID = $0.isEmpty ? nil : $0 })) {
                    Text("The Mac's usual camera").tag("")
                    ForEach(service.cameras, id: \.id) { Text($0.name).tag($0.id) }
                }
                .searchAnchor("mirror.camera")
                Toggle("Flip it like a mirror", isOn: binding(\.flipped))
                    .searchAnchor("mirror.flip")
                HStack {
                    SliderRow(title: "Brightness", value: binding(\.brightness), range: -0.5...0.5, step: 0.05, format: "%+.2f")
                }
                SliderRow(title: "Contrast", value: binding(\.contrast), range: 0.5...1.5, step: 0.05, format: "%.2f")
                SliderRow(title: "Colour", value: binding(\.saturation), range: 0...2, step: 0.05, format: "%.2f")
                Button("Video effects (background blur, Studio Light)…") { AVCaptureDevice.showSystemUserInterface(.videoEffects) }
                Text("The portrait blur and Studio Light are macOS's own effects, switched on in Control Center, so Perch opens that for you.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
            }

            Section("Picture quality") {
                let qualities = CameraFormatChoice.availableQualities(service.cameraFormats)
                let rates = CameraFormatChoice.availableFrameRates(service.cameraFormats, quality: s.quality)
                Picker("Quality", selection: binding(\.quality)) {
                    ForEach(qualities, id: \.self) { Text($0.title).tag($0) }
                    if !qualities.contains(s.quality) { Text("\(s.quality.title) (not on this camera)").tag(s.quality) }
                }
                .searchAnchor("mirror.quality")
                Picker("Frame rate", selection: binding(\.frameRate)) {
                    ForEach(rates, id: \.self) { Text($0 == 0 ? "Auto" : "\($0) fps").tag($0) }
                    if !rates.contains(s.clamped.frameRate) { Text("\(s.clamped.frameRate) fps (not at this quality)").tag(s.frameRate) }
                }
                Label(qualityLine(s), systemImage: "video")
                    .perchFont(.callout).foregroundStyle(.perchSecondary)
                Text("Higher quality and frame rates use more CPU and battery, and a busier USB connection. Auto is light and plenty for checking how you look.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
            }

            Section("Look") {
                Picker("Shape", selection: binding(\.shape)) {
                    Text("Square").tag(RingShape.square); Text("Squircle").tag(RingShape.squircle)
                    Text("Diamond").tag(RingShape.rhombus); Text("Ellipse").tag(RingShape.circle)
                }
                .pickerStyle(.segmented)
                .searchAnchor("mirror.shape")
                Picker("Proportions", selection: binding(\.aspect)) { ForEach(MirrorAspect.allCases, id: \.self) { Text($0.title).tag($0) } }
                SliderRow(title: "Size", value: binding(\.size), range: 100...600, step: 10, format: "%.0f pt", defaultValue: MirrorSettings().size)
                SliderRow(title: "Border", value: binding(\.borderWidth), range: 0...16, step: 0.5, format: "%.1f pt", defaultValue: MirrorSettings().borderWidth)
                if s.borderWidth > 0 { ColorPicker("Border colour", selection: Binding(get: { s.borderColor.color }, set: { c in store.config.mirror.borderColor = s.borderColor.withColor(c) }), supportsOpacity: false) }
                Toggle("Shadow", isOn: binding(\.shadow))
                SliderRow(title: "Opacity", value: Binding(get: { s.opacity * 100 }, set: { store.config.mirror.opacity = $0 / 100 }), range: 20...100, step: 5, format: "%.0f%%")
                Toggle("Fade while the pointer is over it", isOn: binding(\.fadesOnHover))
                if s.fadesOnHover {
                    SliderRow(title: "Faded to", value: Binding(get: { s.hoverOpacity * 100 }, set: { store.config.mirror.hoverOpacity = $0 / 100 }), range: 0...80, step: 5, format: "%.0f%%")
                }
            }

            Section("Where") {
                Picker("Position", selection: binding(\.position)) { ForEach(ScreenPosition.allCases, id: \.self) { Text($0.title).tag($0) } }
                    .searchAnchor("mirror.position")
                Picker("On", selection: binding(\.screens)) {
                    Text("The main screen").tag(KeystrokeScreens.main); Text("The screen the pointer is on").tag(KeystrokeScreens.pointer)
                }
            }
        }
        .formStyle(.grouped)
        .searchScroll()
        .previewDock { MirrorPreview(settings: s).frame(maxWidth: 560) }
        .pageHeader("Mirror", detail: "Your camera in a small window over everything. Nothing is recorded or saved.", nav: nav)
        .onAppear { service.refreshCameras(); service.refreshFormats(for: s.cameraID) }
        .onChange(of: s.cameraID) { _, id in service.refreshFormats(for: id) }
    }

    /// What is in use, in plain words: the choice for the selected camera, and what the running camera reports.
    private func qualityLine(_ s: MirrorSettings) -> String {
        if service.cameraFormats.isEmpty { return "No camera was found, so Auto is the only choice" }
        let choice = CameraFormatChoice.pick(service.cameraFormats, quality: s.quality, frameRate: s.clamped.frameRate, nativePixelFormat: service.nativePixelFormat)
        if service.isOn, let live = service.liveDescription { return choice.description + ". The camera reports \(live)" }
        return choice.description
    }
}
