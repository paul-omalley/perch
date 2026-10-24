import AppKit
import RemapperCore
import SwiftUI

/// Cursor Wrap, Auto Hide Cursor, Find my pointer (the double-tap spotlight; its ids and config keys still say spotlight) and Mouse Jump.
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
            }

            Section("Cursor Wrap") {
                Toggle("Wrap the pointer around the edges of the screens", isOn: binding(\.wrapEnabled))
                    .searchAnchor("wrap.toggle")
                if s.wrapEnabled {
                    Toggle("Left and right", isOn: binding(\.wrapHorizontal))
                    Toggle("Top and bottom", isOn: binding(\.wrapVertical))
                    Toggle("Also with a single display", isOn: binding(\.wrapOnSingleDisplay))
                    Toggle("Also while a button is held (dragging)", isOn: binding(\.wrapWhileDragging))
                }
                Text("Push the pointer against the outer edge of all your displays and it comes out on the opposite side, level with where it left. Handy with a trackball and several screens. It never wraps between two displays that sit side by side.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
            }

            Section("Auto Hide Cursor") {
                Toggle("Hide the pointer when it is not moving", isOn: binding(\.hideEnabled))
                    .searchAnchor("autohide.toggle")
                if s.hideEnabled {
                    SliderRow(title: "Hide after", value: binding(\.hideAfterSeconds), range: 1...30, step: 0.5, format: "%.1f s", anchor: "autohide.delay", defaultValue: PointerToolsSettings().hideAfterSeconds)
                    Toggle("Hide it as soon as I type", isOn: binding(\.hideWhileTyping))
                }
                Text("Moving the pointer or pressing a button brings it back. The pointer always comes back if Perch quits.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
            }

            Section("Find my pointer") {
                Toggle("Tap a key twice to find the pointer", isOn: binding(\.spotlightEnabled))
                    .searchAnchor("find.toggle")
                if s.spotlightEnabled {
                    FindMyPointerPreview(radius: s.spotlightRadius, dim: s.spotlightDim).accessibilityHidden(true)
                    Picker("Key", selection: binding(\.spotlightKey)) {
                        ForEach(SpotlightKey.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    SliderRow(title: "Circle size", value: binding(\.spotlightRadius), range: 60...400, step: 10, format: "%.0f pt", anchor: "find.size", defaultValue: PointerToolsSettings().spotlightRadius)
                    SliderRow(title: "How dark", value: Binding(get: { s.spotlightDim * 100 }, set: { store.config.pointerTools.spotlightDim = $0 / 100 }), range: 10...95, step: 5, format: "%.0f%%", anchor: "find.dark", defaultValue: PointerToolsSettings().spotlightDim * 100)
                    SliderRow(title: "Fade away after", value: binding(\.spotlightFadeSeconds), range: 0...20, step: 1, format: s.spotlightFadeSeconds == 0 ? "Click or Esc" : "%.0f s", unit: "s")
                }
                HStack {
                    Text("The screen dims except a circle around the pointer, which follows it until you click, press Esc or tap again.")
                        .perchFont(.caption).foregroundStyle(.perchSecondary)
                    Spacer()
                    Button("Try it") { PointerToolsService.shared.showSpotlight() }
                }
            }

            Section("Mouse Jump") {
                Toggle("Jump the pointer from a map of your displays", isOn: binding(\.jumpEnabled))
                    .searchAnchor("jump.toggle")
                if s.jumpEnabled {
                    LabeledContent("Shortcut") { ShortcutRecorder(keyCode: binding(\.jumpKeyCode), modifiers: binding(\.jumpModifiers)) }
                    SliderRow(title: "Map size", value: Binding(get: { s.jumpMapWidth * 100 }, set: { store.config.pointerTools.jumpMapWidth = $0 / 100 }), range: 30...90, step: 5, format: "%.0f%%")
                    Toggle("Show a picture of each display", isOn: binding(\.jumpPreviews))
                    if s.jumpPreviews, !Permissions.screenRecording {
                        Text("Pictures need Screen Recording permission. Until then the map shows each display's name.").perchFont(.caption).foregroundStyle(.perchSecondary)
                    }
                }
                HStack {
                    Text("A small map of your displays opens. Click where you want the pointer, or press the number of a display. Esc closes it.")
                        .perchFont(.caption).foregroundStyle(.perchSecondary)
                    Spacer()
                    Button("Show the map") { PointerToolsService.shared.showJump() }
                }
            }
        }
        .formStyle(.grouped)
        .searchScroll()
        .pageHeader("Pointer tools", detail: "Wrap, hide, find and jump the pointer. All are off until you turn them on.", nav: nav)
    }
}
