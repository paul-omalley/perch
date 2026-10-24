import AppKit
import RemapperCore
import SwiftUI

/// Cursor Wrap, Auto Hide Cursor, the double-tap spotlight and Mouse Jump.
struct PointerToolsPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation

    private func binding<T>(_ keyPath: WritableKeyPath<PointerToolsSettings, T>) -> Binding<T> {
        Binding(get: { store.config.pointerTools[keyPath: keyPath] }, set: { store.config.pointerTools[keyPath: keyPath] = $0 })
    }

    var body: some View {
        let s = store.config.pointerTools
        Form {
            Section {
                PresentingHeader(title: "Pointer tools", detail: "Small helpers for the pointer: wrap it around the screen edges, hide it while you type, shine a spotlight on it, and jump it between displays. All are off until you turn them on.", nav: nav)
            }

            Section("Cursor Wrap") {
                Toggle("Wrap the pointer around the edges of the screens", isOn: binding(\.wrapEnabled))
                if s.wrapEnabled {
                    Toggle("Left and right", isOn: binding(\.wrapHorizontal))
                    Toggle("Top and bottom", isOn: binding(\.wrapVertical))
                    Toggle("Also with a single display", isOn: binding(\.wrapOnSingleDisplay))
                    Toggle("Also while a button is held (dragging)", isOn: binding(\.wrapWhileDragging))
                }
                Text("Push the pointer against the outer edge of all your displays and it comes out on the opposite side, level with where it left. Handy with a trackball and several screens. It never wraps between two displays that sit side by side.")
                    .perchFont(.caption).foregroundStyle(.secondary)
            }

            Section("Auto Hide Cursor") {
                Toggle("Hide the pointer when it is not moving", isOn: binding(\.hideEnabled))
                if s.hideEnabled {
                    SliderRow(title: "Hide after", value: binding(\.hideAfterSeconds), range: 1...30, step: 0.5, format: "%.1f s")
                    Toggle("Hide it as soon as I type", isOn: binding(\.hideWhileTyping))
                }
                Text("Moving the pointer or pressing a button brings it back. The pointer always comes back if Perch quits.")
                    .perchFont(.caption).foregroundStyle(.secondary)
            }

            Section("Spotlight") {
                Toggle("Tap a key twice to spotlight the pointer", isOn: binding(\.spotlightEnabled))
                if s.spotlightEnabled {
                    Picker("Key", selection: binding(\.spotlightKey)) {
                        ForEach(SpotlightKey.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    SliderRow(title: "Circle size", value: binding(\.spotlightRadius), range: 60...400, step: 10, format: "%.0f pt")
                    SliderRow(title: "How dark", value: Binding(get: { s.spotlightDim * 100 }, set: { store.config.pointerTools.spotlightDim = $0 / 100 }), range: 10...95, step: 5, format: "%.0f%%")
                    SliderRow(title: "Fade away after", value: binding(\.spotlightFadeSeconds), range: 0...20, step: 1, format: s.spotlightFadeSeconds == 0 ? "Click or Esc" : "%.0f s", unit: "s")
                }
                HStack {
                    Text("The screen dims except a circle around the pointer, which follows it until you click, press Esc or tap again.")
                        .perchFont(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Try it") { PointerToolsService.shared.showSpotlight() }
                }
            }

            Section("Mouse Jump") {
                Toggle("Jump the pointer from a map of your displays", isOn: binding(\.jumpEnabled))
                if s.jumpEnabled {
                    LabeledContent("Shortcut") { ShortcutRecorder(keyCode: binding(\.jumpKeyCode), modifiers: binding(\.jumpModifiers)) }
                    SliderRow(title: "Map size", value: Binding(get: { s.jumpMapWidth * 100 }, set: { store.config.pointerTools.jumpMapWidth = $0 / 100 }), range: 30...90, step: 5, format: "%.0f%%")
                    Toggle("Show a picture of each display", isOn: binding(\.jumpPreviews))
                    if s.jumpPreviews, !Permissions.screenRecording {
                        Text("Pictures need Screen Recording permission. Until then the map shows each display's name.").perchFont(.caption).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Text("A small map of your displays opens. Click where you want the pointer, or press the number of a display. Esc closes it.")
                        .perchFont(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Show the map") { PointerToolsService.shared.showJump() }
                }
            }
        }
        .formStyle(.grouped)
    }
}
