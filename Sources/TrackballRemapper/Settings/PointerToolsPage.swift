import AppKit
import RemapperCore
import SwiftUI

/// Cursor Wrap, Auto Hide Cursor, Find my pointer (the double-tap spotlight; its ids and config keys still say spotlight) and Mouse Jump, in Material 3
/// Expressive (Task 14): four segmented lists, each opening up as its switch goes on, and a tonal button for the two that can be tried.
struct PointerToolsPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation

    private func binding<T>(_ keyPath: WritableKeyPath<PointerToolsSettings, T>) -> Binding<T> {
        Binding(get: { store.config.pointerTools[keyPath: keyPath] }, set: { store.config.pointerTools[keyPath: keyPath] = $0 })
    }

    var body: some View {
        let s = store.config.pointerTools
        MaterialSettingsPage {
            MaterialSettingsSection("Cursor Wrap",
                                    footer: "Push the pointer against the outer edge of all your displays and it comes out on the opposite side, level with where it left. Handy with a trackball and several screens. It never wraps between two displays that sit side by side.") {
                MaterialSwitchItem("Wrap the pointer around the edges of the screens", isOn: binding(\.wrapEnabled), anchor: "wrap.toggle")
                if s.wrapEnabled {
                    MaterialSwitchItem("Left and right", isOn: binding(\.wrapHorizontal))
                    MaterialSwitchItem("Top and bottom", isOn: binding(\.wrapVertical))
                    MaterialSwitchItem("Also with a single display", isOn: binding(\.wrapOnSingleDisplay))
                    MaterialSwitchItem("Also while a button is held (dragging)", isOn: binding(\.wrapWhileDragging))
                }
            }

            MaterialSettingsSection("Auto Hide Cursor", footer: "Moving the pointer or pressing a button brings it back. The pointer always comes back if Perch quits.") {
                MaterialSwitchItem("Hide the pointer when it is not moving", isOn: binding(\.hideEnabled), anchor: "autohide.toggle")
                if s.hideEnabled {
                    MaterialSliderItem(title: "Hide after", value: binding(\.hideAfterSeconds), range: 1...30, step: 0.5, format: "%.1f s", anchor: "autohide.delay",
                                       defaultValue: PointerToolsSettings().hideAfterSeconds)
                    MaterialSwitchItem("Hide it as soon as I type", isOn: binding(\.hideWhileTyping))
                }
            }

            MaterialSettingsSection("Find my pointer") {
                MaterialSwitchItem("Tap a key twice to find the pointer", isOn: binding(\.spotlightEnabled), anchor: "find.toggle")
                if s.spotlightEnabled {
                    MaterialListBlock { FindMyPointerPreview(radius: s.spotlightRadius, dim: s.spotlightDim).accessibilityHidden(true) }
                    MaterialPickItem(title: "Key", options: SpotlightKey.allCases.map { ($0, $0.title) }, selection: binding(\.spotlightKey))
                    MaterialSliderItem(title: "Circle size", value: binding(\.spotlightRadius), range: 60...400, step: 10, format: "%.0f pt", anchor: "find.size",
                                       defaultValue: PointerToolsSettings().spotlightRadius)
                    MaterialSliderItem(title: "How dark", value: Binding(get: { s.spotlightDim * 100 }, set: { store.config.pointerTools.spotlightDim = $0 / 100 }),
                                       range: 10...95, step: 5, format: "%.0f%%", anchor: "find.dark", defaultValue: PointerToolsSettings().spotlightDim * 100)
                    MaterialSliderItem(title: "Fade away after", value: binding(\.spotlightFadeSeconds), range: 0...20, step: 1,
                                       format: s.spotlightFadeSeconds == 0 ? "Click or Esc" : "%.0f s", unit: "s")
                }
                MaterialButtonItem(headline: "Try it", supporting: "The screen dims except a circle around the pointer, which follows it until you click, press Esc or tap again.") {
                    MaterialButton(title: "Try it", style: .tonal, size: .small) { PresentingPictures.perform("find.try") { PointerToolsService.shared.showSpotlight() } }
                }
            }

            MaterialSettingsSection("Mouse Jump") {
                MaterialSwitchItem("Jump the pointer from a map of your displays", isOn: binding(\.jumpEnabled), anchor: "jump.toggle")
                if s.jumpEnabled {
                    MaterialShortcutItem(title: "Shortcut", keyCode: binding(\.jumpKeyCode), modifiers: binding(\.jumpModifiers))
                    MaterialSliderItem(title: "Map size", value: Binding(get: { s.jumpMapWidth * 100 }, set: { store.config.pointerTools.jumpMapWidth = $0 / 100 }),
                                       range: 30...90, step: 5, format: "%.0f%%")
                    MaterialSwitchItem("Show a picture of each display", isOn: binding(\.jumpPreviews))
                    if s.jumpPreviews, !PresentingPictures.hasScreenRecording {
                        MaterialNoteItem(text: "Pictures need Screen Recording permission. Until then the map shows each display's name.")
                    }
                }
                MaterialButtonItem(headline: "Show the map", supporting: "A small map of your displays opens. Click where you want the pointer, or press the number of a display. Esc closes it.") {
                    MaterialButton(title: "Show the map", style: .tonal, size: .small) { PresentingPictures.perform("jump.show") { PointerToolsService.shared.showJump() } }
                }
            }
        }
        .pageHeader("Pointer tools", detail: "Wrap, hide, find and jump the pointer. All are off until you turn them on.", nav: nav)
    }
}
