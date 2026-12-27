import AppKit
import RemapperCore
import SwiftUI

/// Zoom and Draw: a still picture of the display you can zoom, pan and draw on, and the break timer, in Material 3 Expressive (Task 14). The three ways to
/// try it are at the top (Try zoom is the page's one filled action); the keys that work while it shows are a reference at the foot.
struct ZoomDrawPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @State private var soundPreview: NSSound?

    private func binding<T>(_ keyPath: WritableKeyPath<ZoomToolsSettings, T>) -> Binding<T> {
        Binding(get: { store.config.zoomTools[keyPath: keyPath] }, set: { store.config.zoomTools[keyPath: keyPath] = $0 })
    }

    private func colour(_ keyPath: WritableKeyPath<ZoomToolsSettings, RGBA>) -> Binding<Color> {
        Binding(get: { store.config.zoomTools[keyPath: keyPath].color },
                set: { c in store.config.zoomTools[keyPath: keyPath] = store.config.zoomTools[keyPath: keyPath].withColor(c) })
    }

    /// The names of the sounds macOS ships, for the break timer's choice.
    private static let systemSounds: [String] = {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: "/System/Library/Sounds")) ?? []
        return names.filter { $0.hasSuffix(".aiff") }.map { String($0.dropLast(5)) }.sorted()
    }()

    /// Start a mode a moment after the click, so the button has finished and the pointer is where you left it.
    private func start(_ name: String, _ action: @escaping () -> Void) {
        if PresentingPictures.active { PresentingPictures.recorded.append(name) } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: action) }
    }

    var body: some View {
        let s = store.config.zoomTools
        MaterialSettingsPage {
            if !PresentingPictures.hasScreenRecording {
                PagePermissionCard(text: "Screen Recording permission is off. The still picture is made with Screen Recording, so Zoom and Draw need that permission. Nothing is recorded or saved unless you save a picture yourself. The break timer works without it.",
                               actionTitle: "Open Screen Recording settings") { PresentingPictures.perform("zoom.permission") { Permissions.openSettings(.screenRecording) } }
            }

            MaterialSettingsSection(nil) {
                MaterialActionsBlock {
                    MaterialButton(title: "Try zoom", systemImage: "plus.magnifyingglass", style: .filled, size: .small) { start("zoom.tryZoom") { ZoomToolsService.shared.begin(.zoom) } }
                    MaterialButton(title: "Try draw", systemImage: "pencil.tip", style: .tonal, size: .small) { start("zoom.tryDraw") { ZoomToolsService.shared.begin(.draw) } }
                    MaterialButton(title: "Live draw", systemImage: "pencil.and.outline", style: .tonal, size: .small) { start("zoom.liveDraw") { ZoomToolsService.shared.toggleLive() } }
                    MaterialButton(title: "Start a break", systemImage: "timer", style: .tonal, size: .small) { start("zoom.break") { ZoomToolsService.shared.startBreak() } }
                }
            }

            MaterialSettingsSection("Shortcuts",
                                    footer: "None are set to start with. Press the zoom shortcut again to leave it. The draw shortcut draws on the zoomed picture if it is showing, or on a plain picture of the display. The break shortcut starts the timer, or ends it if it is running.") {
                MaterialShortcutItem(title: "Zoom", keyCode: binding(\.zoomKeyCode), modifiers: binding(\.zoomModifiers), anchor: "zoom.shortcuts")
                MaterialShortcutItem(title: "Draw", keyCode: binding(\.drawKeyCode), modifiers: binding(\.drawModifiers))
                MaterialShortcutItem(title: "Break timer", keyCode: binding(\.breakKeyCode), modifiers: binding(\.breakModifiers))
                MaterialShortcutItem(title: "Cover boxes", keyCode: binding(\.coverKeyCode), modifiers: binding(\.coverModifiers))
                MaterialShortcutItem(title: "Privacy curtain", keyCode: binding(\.curtainKeyCode), modifiers: binding(\.curtainModifiers))
                MaterialShortcutItem(title: "Live draw", keyCode: binding(\.liveKeyCode), modifiers: binding(\.liveModifiers), anchor: "draw.live")
                MaterialShortcutItem(title: "Live draw: click through", keyCode: binding(\.liveThroughKeyCode), modifiers: binding(\.liveThroughModifiers))
            }

            MaterialSettingsSection("Zoom") {
                MaterialSliderItem(title: "Start at", value: binding(\.zoomStartLevel), range: 1.25...8, step: 0.25, format: "%.2fx", anchor: "zoom.start",
                                   defaultValue: ZoomToolsSettings().zoomStartLevel)
                MaterialSwitchItem("Glide between levels", isOn: binding(\.zoomAnimates))
            }

            MaterialSettingsSection("Draw") {
                MaterialListBlock { PenPreview(colour: s.penColor, width: s.penWidth, highlighterOpacity: s.highlighterOpacity).accessibilityHidden(true) }
                MaterialColourItem(title: "Pen colour", colour: colour(\.penColor)).searchAnchor("draw.colour")
                MaterialSliderItem(title: "Pen width", value: binding(\.penWidth), range: 1...40, step: 1, format: "%.0f pt", anchor: "draw.width", defaultValue: ZoomToolsSettings().penWidth)
                MaterialSliderItem(title: "Highlighter strength", value: Binding(get: { s.highlighterOpacity * 100 }, set: { store.config.zoomTools.highlighterOpacity = $0 / 100 }),
                                   range: 10...80, step: 5, format: "%.0f%%")
                MaterialSliderItem(title: "Text size", value: binding(\.textSize), range: 12...200, step: 2, format: "%.0f pt")
            }

            MaterialSettingsSection("Screen share covers", footer: "Solid boxes and a full-screen curtain. Viewers of a whole-display share see them, and so do you. A share of one window or tab does not include them.") {
                MaterialActionsBlock {
                    MaterialButton(title: "Edit cover boxes", systemImage: "rectangle.dashed", style: .tonal, size: .small) { start("zoom.coverEdit") { ZoomToolsService.shared.report(ZoomToolsService.shared.cover.toggleEdit()) } }
                    MaterialButton(title: "Show or hide", systemImage: "eye.slash", style: .tonal, size: .small) { ZoomToolsService.shared.report(ZoomToolsService.shared.cover.toggleCovers()) }
                    MaterialButton(title: "Curtain", systemImage: "rectangle.fill", style: .tonal, size: .small) { start("zoom.curtain") { ZoomToolsService.shared.report(ZoomToolsService.shared.cover.toggleCurtain()) } }
                }
                MaterialListBlock {
                    MaterialTextField(text: binding(\.curtainText), label: "Curtain text")
                }
                .searchAnchor("cover.boxes")
            }

            MaterialSettingsSection("Live draw", footer: "The apps keep running underneath. Space clicks through, L switches laser ink, N numbered steps, E erases, Command Z undoes, Esc ends.") {
                MaterialSwitchItem("Start with laser ink", isOn: binding(\.liveLaser))
                MaterialSliderItem(title: "Laser ink lasts", value: binding(\.laserSeconds), range: LiveInk.laserRange, step: 0.5, format: "%.1f s", defaultValue: ZoomToolsSettings().laserSeconds)
            }

            MaterialSettingsSection("Break timer", footer: "Up and Down (or plus and minus) add or remove a minute while it runs. Esc ends it.") {
                MaterialSliderItem(title: "Length", value: Binding(get: { Double(s.breakMinutes) }, set: { store.config.zoomTools.breakMinutes = Int($0) }),
                                   range: 1...180, step: 1, format: "%.0f min", anchor: "break.length", defaultValue: Double(ZoomToolsSettings().breakMinutes))
                MaterialColourItem(title: "Background", colour: colour(\.breakBackground))
                MaterialSwitchItem("Count up the time since the break ended", isOn: binding(\.breakShowElapsed))
                MaterialSwitchItem("Play a sound when the time is up", isOn: binding(\.breakSound))
                if s.breakSound {
                    MaterialPickItem(title: "Sound", options: [("", "Default (Glass)")] + Self.systemSounds.map { ($0, $0) }, selection: binding(\.breakSoundName),
                                     accessory: AnyView(MaterialIconButton(systemImage: "play.fill", label: "Play the sound") {
                                         PresentingPictures.perform("zoom.playSound") {
                                             soundPreview = NSSound(named: NSSound.Name(s.breakSoundName.isEmpty ? "Glass" : s.breakSoundName))
                                             soundPreview?.play()
                                         }
                                     }))
                }
            }

            MaterialSettingsSection("Keys while it shows") { ZoomKeyList() }
        }
        .pageHeader("Zoom and Draw", detail: "Zoom, pan and draw on a still of your screen, and run a break timer.", nav: nav)
    }
}
