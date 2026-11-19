import AppKit
import RemapperCore
import SwiftUI

/// Always On Top: pin the front window as a floating live copy, in Material 3 Expressive (Task 14). The one filled action is "Pin the front window"; the
/// permission it needs is Home's permission card when it is off.
struct AlwaysOnTopPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var service = AlwaysOnTopService.shared

    private func binding<T>(_ keyPath: WritableKeyPath<WindowToolsSettings, T>) -> Binding<T> {
        Binding(get: { store.config.windowTools[keyPath: keyPath] }, set: { store.config.windowTools[keyPath: keyPath] = $0 })
    }

    private var pins: [AlwaysOnTopService.Pin] { PresentingPictures.pins ?? service.pins }
    private var message: String? { PresentingPictures.pins != nil ? PresentingPictures.pinMessage : service.message }

    var body: some View {
        let s = store.config.windowTools
        MaterialSettingsPage {
            if !PresentingPictures.hasScreenRecording {
                PagePermissionCard(text: "Screen Recording permission is off. The live copy is made with Screen Recording, so Perch needs that permission to pin a window. Nothing is recorded or saved.",
                               actionTitle: "Open Screen Recording settings") { PresentingPictures.perform("pin.permission") { Permissions.openSettings(.screenRecording) } }
            }
            if let message { PageNoticeCard(text: message) }

            MaterialSettingsSection(nil, footer: PinText.explanation + " Drag it, resize it, or close it; the real window carries on underneath.") {
                MaterialShortcutItem(title: "Shortcut", keyCode: binding(\.alwaysOnTopKeyCode), modifiers: binding(\.alwaysOnTopModifiers), anchor: "pin.shortcut")
                MaterialButtonItem(headline: "Pin the front window now",
                                   supporting: "Or unpin it if it is pinned already. From here that is the window behind this one.") {
                    MaterialButton(title: "Pin the front window", style: .filled, size: .small) { PresentingPictures.perform("pin.toggle") { service.toggleFront() } }
                }
            }

            MaterialSettingsSection("Pinned now",
                                    footer: "A copy goes away when its window closes, when you unpin it, or when Perch quits. Drag the top strip to move it, the corner to resize it (it keeps the window's shape), the cross to close it, and double-click it to go to the real window.") {
                if pins.isEmpty { MaterialNoteItem(text: "Nothing is pinned. Nothing is pinned when Perch starts, either.") }
                ForEach(pins) { pin in
                    MaterialListItem(headline: pin.name, leading: { MaterialListIcon(systemImage: "pin.fill") }, trailing: {
                        MaterialButton(title: "Unpin", style: .text, size: .small) { PresentingPictures.perform("pin.unpin \(pin.id)") { service.unpin(id: pin.id) } }
                            .accessibilityLabel("Unpin \(pin.name)")
                    })
                }
                if pins.count > 1 {
                    // The row says how many; only its button says "Unpin all" (it was said twice).
                    MaterialButtonItem(headline: "All \(pins.count) pinned windows") {
                        MaterialButton(title: "Unpin all", style: .tonal, size: .small) { PresentingPictures.perform("pin.unpinAll") { service.unpinAll() } }
                    }
                }
            }

            MaterialSettingsSection("Look") {
                MaterialSliderItem(title: "Opacity", value: Binding(get: { s.pinOpacity * 100 }, set: { store.config.windowTools.pinOpacity = $0 / 100 }),
                                   range: 30...100, step: 5, format: "%.0f%%", anchor: "pin.opacity", defaultValue: WindowToolsSettings().pinOpacity * 100)
                MaterialSwitchItem("Thin border around the copy", isOn: binding(\.pinBorder))
                if s.pinBorder {
                    MaterialColourItem(title: "Border colour", colour: Binding(get: { s.pinBorderColor.color }, set: { c in store.config.windowTools.pinBorderColor = s.pinBorderColor.withColor(c) }))
                }
                MaterialSwitchItem("Hide the copy while the real window is in front", supporting: "So you never see two of it. The copy comes back as soon as another window is in front.",
                                   isOn: binding(\.pinHideWhenFront))
                MaterialSwitchItem("Click through the copy",
                                   supporting: "Clicks pass through to whatever is under the copy. While this is on you cannot drag, resize or close the copy; use the shortcut or this page to unpin.",
                                   isOn: binding(\.pinClickThrough))
            }

            MaterialSettingsSection("Clicks") {
                MaterialSwitchItem("Send clicks on the copy to the real window",
                                   supporting: "Off by default. When it is on, a click or scroll on the copy is sent to the real window at the matching point, without bringing that window to the front (the top strip still moves the copy). Some apps ignore a click on a window that is not in front. Keys you type always go to whatever has the focus, not to the real window.",
                                   isOn: binding(\.pinSendClicks))
            }
        }
        .pageHeader("Always On Top", detail: "Float a live copy of a window above the rest.", nav: nav)
    }
}
