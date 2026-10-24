import AppKit
import RemapperCore
import SwiftUI

/// Always On Top: pin the front window as a floating live copy.
struct AlwaysOnTopPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var service = AlwaysOnTopService.shared

    private func binding<T>(_ keyPath: WritableKeyPath<WindowToolsSettings, T>) -> Binding<T> {
        Binding(get: { store.config.windowTools[keyPath: keyPath] }, set: { store.config.windowTools[keyPath: keyPath] = $0 })
    }

    var body: some View {
        let s = store.config.windowTools
        Form {
            Section {
                Text(PinText.explanation + " Drag it, resize it, or close it; the real window carries on underneath.").perchFont(.callout).foregroundStyle(.perchSecondary)
                if !Permissions.screenRecording {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Screen Recording permission is off", systemImage: "exclamationmark.triangle").foregroundStyle(.orange).perchFont(.callout)
                        Text("The live copy is made with Screen Recording, so Perch needs that permission to pin a window. Nothing is recorded or saved.").perchFont(.caption).foregroundStyle(.perchSecondary)
                        Button("Open Screen Recording settings") { Permissions.openSettings(.screenRecording) }
                    }
                }
                if let message = service.message { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).perchFont(.callout) }
                LabeledContent("Shortcut") { ShortcutRecorder(keyCode: binding(\.alwaysOnTopKeyCode), modifiers: binding(\.alwaysOnTopModifiers)) }
                    .searchAnchor("pin.shortcut")
                HStack {
                    Text("Pin the front window now, or unpin it if it is pinned already. From here that is the window behind this one.")
                        .perchFont(.caption).foregroundStyle(.perchSecondary)
                    Spacer()
                    Button("Pin the front window") { service.toggleFront() }
                }
            }

            Section("Pinned now") {
                if service.pins.isEmpty {
                    Text("Nothing is pinned. Nothing is pinned when Perch starts, either.").perchFont(.caption).foregroundStyle(.perchSecondary)
                }
                ForEach(service.pins) { pin in
                    HStack {
                        Label(pin.name, systemImage: "pin.fill").lineLimit(1)
                        Spacer()
                        Button("Unpin") { service.unpin(id: pin.id) }
                    }
                }
                if service.pins.count > 1 { Button("Unpin all") { service.unpinAll() } }
                Text("A copy goes away when its window closes, when you unpin it, or when Perch quits. Drag the top strip to move it, the corner to resize it (it keeps the window's shape), the cross to close it, and double-click it to go to the real window.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
            }

            Section("Look") {
                SliderRow(title: "Opacity", value: Binding(get: { s.pinOpacity * 100 }, set: { store.config.windowTools.pinOpacity = $0 / 100 }), range: 30...100, step: 5, format: "%.0f%%", anchor: "pin.opacity", defaultValue: WindowToolsSettings().pinOpacity * 100)
                Toggle("Thin border around the copy", isOn: binding(\.pinBorder))
                if s.pinBorder { ColorPicker("Border colour", selection: Binding(get: { s.pinBorderColor.color }, set: { c in store.config.windowTools.pinBorderColor = s.pinBorderColor.withColor(c) }), supportsOpacity: false) }
                Toggle("Hide the copy while the real window is in front", isOn: binding(\.pinHideWhenFront))
                Text("So you never see two of it. The copy comes back as soon as another window is in front.").perchFont(.caption).foregroundStyle(.perchSecondary)
                Toggle("Click through the copy", isOn: binding(\.pinClickThrough))
                Text("Clicks pass through to whatever is under the copy. While this is on you cannot drag, resize or close the copy; use the shortcut or this page to unpin.").perchFont(.caption).foregroundStyle(.perchSecondary)
            }

            Section("Clicks") {
                Toggle("Send clicks on the copy to the real window", isOn: binding(\.pinSendClicks))
                Text("Off by default. When it is on, a click or scroll on the copy is sent to the real window at the matching point, without bringing that window to the front (the top strip still moves the copy). Some apps ignore a click on a window that is not in front. Keys you type always go to whatever has the focus, not to the real window.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
            }
        }
        .formStyle(.grouped)
        .searchScroll()
        .pageHeader("Always On Top", detail: "Float a live copy of a window above the rest.", nav: nav)
    }
}
