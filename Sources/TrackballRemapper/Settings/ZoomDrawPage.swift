import AppKit
import RemapperCore
import SwiftUI

/// Zoom and Draw: a still picture of the display you can zoom, pan and draw on, and the break timer.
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
    private func start(_ action: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: action) }

    var body: some View {
        let s = store.config.zoomTools
        Form {
            Section {
                if !Permissions.screenRecording {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Screen Recording permission is off", systemImage: "exclamationmark.triangle").foregroundStyle(.orange).perchFont(.callout)
                        Text("The still picture is made with Screen Recording, so Zoom and Draw need that permission. Nothing is recorded or saved unless you save a picture yourself. The break timer works without it.").perchFont(.caption).foregroundStyle(.perchSecondary)
                        Button("Open Screen Recording settings") { Permissions.openSettings(.screenRecording) }
                    }
                }
                HStack(spacing: 10) {
                    Button("Try zoom") { start { ZoomToolsService.shared.begin(.zoom) } }
                    Button("Try draw") { start { ZoomToolsService.shared.begin(.draw) } }
                    Button("Start a break") { start { ZoomToolsService.shared.startBreak() } }
                    Spacer()
                }
            }

            Section("Shortcuts") {
                LabeledContent("Zoom") { ShortcutRecorder(keyCode: binding(\.zoomKeyCode), modifiers: binding(\.zoomModifiers)) }
                    .searchAnchor("zoom.shortcuts")
                LabeledContent("Draw") { ShortcutRecorder(keyCode: binding(\.drawKeyCode), modifiers: binding(\.drawModifiers)) }
                LabeledContent("Break timer") { ShortcutRecorder(keyCode: binding(\.breakKeyCode), modifiers: binding(\.breakModifiers)) }
                Text("None are set to start with. Press the zoom shortcut again to leave it. The draw shortcut draws on the zoomed picture if it is showing, or on a plain picture of the display. The break shortcut starts the timer, or ends it if it is running.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
            }

            Section("Zoom") {
                SliderRow(title: "Start at", value: binding(\.zoomStartLevel), range: 1.25...8, step: 0.25, format: "%.2fx", anchor: "zoom.start", defaultValue: ZoomToolsSettings().zoomStartLevel)
                Toggle("Glide between levels", isOn: binding(\.zoomAnimates))
            }

            Section("Draw") {
                PenPreview(colour: s.penColor, width: s.penWidth, highlighterOpacity: s.highlighterOpacity).accessibilityHidden(true)
                ColorPicker("Pen colour", selection: colour(\.penColor), supportsOpacity: false)
                    .searchAnchor("draw.colour")
                SliderRow(title: "Pen width", value: binding(\.penWidth), range: 1...40, step: 1, format: "%.0f pt", anchor: "draw.width", defaultValue: ZoomToolsSettings().penWidth)
                SliderRow(title: "Highlighter strength", value: Binding(get: { s.highlighterOpacity * 100 }, set: { store.config.zoomTools.highlighterOpacity = $0 / 100 }), range: 10...80, step: 5, format: "%.0f%%")
                SliderRow(title: "Text size", value: binding(\.textSize), range: 12...200, step: 2, format: "%.0f pt")
            }

            Section("Break timer") {
                SliderRow(title: "Length", value: Binding(get: { Double(s.breakMinutes) }, set: { store.config.zoomTools.breakMinutes = Int($0) }), range: 1...180, step: 1, format: "%.0f min", anchor: "break.length", defaultValue: Double(ZoomToolsSettings().breakMinutes))
                ColorPicker("Background", selection: colour(\.breakBackground), supportsOpacity: false)
                Toggle("Count up the time since the break ended", isOn: binding(\.breakShowElapsed))
                Toggle("Play a sound when the time is up", isOn: binding(\.breakSound))
                if s.breakSound {
                    HStack {
                        Picker("Sound", selection: binding(\.breakSoundName)) {
                            Text("Default (Glass)").tag("")
                            ForEach(Self.systemSounds, id: \.self) { Text($0).tag($0) }
                        }
                        Button("Play") {
                            soundPreview = NSSound(named: NSSound.Name(s.breakSoundName.isEmpty ? "Glass" : s.breakSoundName))
                            soundPreview?.play()
                        }
                    }
                }
                Text("Up and Down (or plus and minus) add or remove a minute while it runs. Esc ends it.").perchFont(.caption).foregroundStyle(.perchSecondary)
            }

            Section("Keys while it shows") {
                keyList([
                    ("Mouse", "Pans the zoomed picture. The point you point at stays under the pointer."),
                    ("Wheel, Up, Down", "Zoom in and out, in steps of 25 percent, from 1x to 8x."),
                    ("Click, then drag", "Draw freehand in the pen colour. Drawing freezes the picture where it is."),
                    ("Shift", "Hold while dragging for a straight line."),
                    ("Command", "Hold while dragging for a rectangle (with Shift, an arrow)."),
                    ("Option", "Hold while dragging for an ellipse."),
                    ("R G B O Y P", "Red, green, blue, orange, yellow, pink. Hold Shift for a translucent highlighter."),
                    ("[ and ]", "Thinner and thicker pen (or Option with the wheel)."),
                    ("T", "Text: click to place it, type, then Return or Esc. The wheel changes its size."),
                    ("W and K", "A whiteboard or a blackboard. Press again to get the picture back."),
                    ("E", "Erase everything you drew."),
                    ("Command Z", "Undo, as many times as you like."),
                    ("Space", "Put the pointer back in the middle of the display."),
                    ("Command C and S", "Copy the picture to the clipboard, or save it as a PNG."),
                    ("Esc or right click", "Leave drawing (back to the zoom if it began there), then leave."),
                ])
            }
        }
        .formStyle(.grouped)
        .searchScroll()
        .pageHeader("Zoom and Draw", detail: "Zoom, pan and draw on a still of your screen, and run a break timer.", nav: nav)
    }

    private func keyList(_ rows: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(rows, id: \.0) { row in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(row.0).font(.system(.callout, design: .monospaced)).frame(width: 150, alignment: .leading)
                    Text(row.1).perchFont(.callout).foregroundStyle(.perchSecondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
