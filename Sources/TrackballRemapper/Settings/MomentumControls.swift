import AppKit
import RemapperCore
import SwiftUI

// The controls Coast, Inertia scrolling and each mouse's glide share: a preset menu and the three sliders behind it. What they do to
// the stored settings (a named preset writes its own values, moving a slider makes it Custom) is `MomentumTuning.choose` and
// `.move` in RemapperCore, where it is tested; these views only show it.

extension MomentumPreset {
    /// The name in the preset menu.
    var title: String {
        switch self {
        case .off: return "Off"
        case .lightBall: return "Light ball"
        case .heavyBall: return "Heavy ball"
        case .silky: return "Silky"
        case .custom: return "Custom"
        }
    }
}

/// The preset menu: Light ball, Heavy ball, Silky or Custom (the enable switch is the only off switch). Choosing a named preset sets the three sliders to its values.
struct MomentumPresetPicker: View {
    @Binding var tuning: MomentumTuning

    var body: some View {
        HStack {
            Text("Preset")
            Spacer(minLength: 12)
            Picker("Preset", selection: Binding(get: { tuning.displayedPreset }, set: { tuning.choose($0) })) {
                ForEach(MomentumPreset.choices, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
        }
    }
}

/// The preset menu and the three sliders. `sensitivityTitle` is "Flick sensitivity" for the trackpad and "Spin sensitivity" for a
/// wheel, because that is what the hand is doing.
struct MomentumTuningControls: View {
    @Binding var tuning: MomentumTuning
    let sensitivityTitle: String
    /// What the sensitivity slider's help says, when "how gentle a flick" is the wrong picture (a wheel is spun, not flicked).
    var sensitivityHelp = "How gentle a flick still starts a glide. Left needs a hard flick, right starts from a light one."

    private func slider(_ keyPath: WritableKeyPath<MomentumTuning, Double>) -> Binding<Double> {
        Binding(get: { tuning[keyPath: keyPath] }, set: { tuning.move(keyPath, to: $0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MomentumPresetPicker(tuning: $tuning)
            SliderRow(title: "Glide", value: slider(\.glide), range: 0...1, step: 0.05, format: "%.2f",
                      help: "Left is short and snappy; right is long and floaty.",
                      defaultValue: MomentumTuning().glide)
            SliderRow(title: "Stop firmness", value: slider(\.firmness), range: 0...1, step: 0.05, format: "%.2f",
                      help: "How firmly the glide comes to rest. Left is a lazy tail, right is a firm stop.",
                      defaultValue: MomentumTuning().firmness)
            SliderRow(title: sensitivityTitle, value: slider(\.sensitivity), range: 0...1, step: 0.05, format: "%.2f",
                      help: sensitivityHelp,
                      defaultValue: MomentumTuning().sensitivity)
        }
    }
}

/// The apps where momentum stays out of the way: the bundle ids on the list, a remove button for each, and a menu that adds one of
/// the apps running now. The list is `MomentumSettings.disabledApps`, one list for Coast and Inertia scrolling together. What
/// changes it (add, remove, no duplicates) is `MomentumAppList` in RemapperCore, where it is tested.
struct MomentumAppListEditor: View {
    let title: String
    /// A caption under the title, for a list that more than one setting shares.
    var note: String?
    @Binding var apps: [String]
    @State private var running: [RunningAppChoice] = []

    private var choices: [RunningAppChoice] { MomentumAppList.choices(running: running, excluding: apps) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer(minLength: 12)
                Menu("Add app\u{2026}") {
                    ForEach(choices, id: \.bundleID) { app in
                        Button(app.name) { apps = MomentumAppList.adding(app.bundleID, to: apps) }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(choices.isEmpty)
            }
            if let note { Text(note).perchFont(.caption).foregroundStyle(.perchSecondary) }
            if apps.isEmpty {
                Text("None. It runs in every app.").perchFont(.caption).foregroundStyle(.perchSecondary)
            } else {
                ForEach(apps, id: \.self) { id in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 0) {
                            let name = Self.appName(for: id)
                            Text(name ?? id)
                            if name != nil { Text(id).perchFont(.caption).foregroundStyle(.perchTertiary) }
                        }
                        Spacer(minLength: 8)
                        Button { apps = MomentumAppList.removing(id, from: apps) } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.perchSecondary)
                        }
                        .buttonStyle(.borderless)
                        .help("Stop leaving out \(Self.appName(for: id) ?? id)")
                        .accessibilityLabel("Remove \(Self.appName(for: id) ?? id)")
                    }
                }
            }
        }
        .onAppear(perform: refresh)
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in refresh() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in refresh() }
    }

    /// The regular apps (the ones with a Dock icon) running now.
    private func refresh() {
        running = NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier else { return nil }
            return RunningAppChoice(bundleID: id, name: app.localizedName ?? id)
        }
    }

    /// The name of the installed app with this bundle id, if it can be found (the list stores ids, which are not friendly).
    private static func appName(for bundleID: String) -> String? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}
