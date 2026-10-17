import AppKit
import RemapperCore
import SwiftUI

extension SettingsStore {
    /// Change the camera's saved settings (positions, privacy, remembered image settings).
    func updateCamera(_ change: (inout CameraConfig) -> Void) {
        var c = config.camera ?? CameraConfig()
        change(&c)
        config.camera = c
    }

    var cameraConfig: CameraConfig { config.camera ?? CameraConfig() }
}

// MARK: - Aim

/// Where the Link points and how far it is zoomed, with saved positions and a privacy position.
struct CameraAimPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject private var camera = CameraService.shared
    @ObservedObject private var capture = CameraCapture.shared
    @State private var naming = false
    @State private var newName = ""

    var body: some View {
        Form {
            CameraStatusSection(camera: camera)
            if camera.connected {
                CameraPreviewSection(camera: camera, capture: capture)

                Section {
                    HStack(alignment: .center, spacing: 22) {
                        AimPad(camera: camera).frame(width: 250, height: 180)
                        VStack(spacing: 6) {
                            Button { camera.nudge(panDegrees: 0, tiltDegrees: 5) } label: { Image(systemName: "chevron.up") }
                            HStack(spacing: 6) {
                                Button { camera.nudge(panDegrees: -5, tiltDegrees: 0) } label: { Image(systemName: "chevron.left") }
                                Button { camera.center() } label: { Image(systemName: "scope") }.help("Back to the centre, no zoom")
                                Button { camera.nudge(panDegrees: 5, tiltDegrees: 0) } label: { Image(systemName: "chevron.right") }
                            }
                            Button { camera.nudge(panDegrees: 0, tiltDegrees: -5) } label: { Image(systemName: "chevron.down") }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        Spacer(minLength: 0)
                    }
                    LabeledContent("Pan", value: String(format: "%.1f°", camera.pose.panDegrees))
                    LabeledContent("Tilt", value: String(format: "%.1f°", camera.pose.tiltDegrees))
                } header: {
                    Text("Aim")
                } footer: {
                    Text("Drag in the box to point the camera, or step it 5° at a time. The centre button also resets the zoom.")
                }

                Section("Zoom and focus") {
                    CameraSlider(control: .zoom, store: store, camera: camera, format: { String(format: "%.1f×", Double($0) / 100) })
                    CameraSlider(control: .roll, store: store, camera: camera, format: { "\($0)" })
                    Toggle("Auto focus", isOn: Binding(
                        get: { (camera.values[.focusAuto] ?? 1) != 0 },
                        set: { camera.setValue(.focusAuto, $0 ? 1 : 0) }))
                    if (camera.values[.focusAuto] ?? 1) == 0 {
                        CameraSlider(control: .focus, store: store, camera: camera, format: { "\($0)" })
                    }
                }

                SavedPositionsSection(store: store, camera: camera, naming: $naming, newName: $newName)
            }
        }
        .formStyle(.grouped)
        .onAppear { camera.viewing = true; camera.refresh() }
        .onDisappear { camera.viewing = false; capture.stop(for: "preview") }
        .alert("Save This Position", isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Save") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty else { return }
                store.updateCamera { $0.presets.append(CameraPreset(name: name, pose: camera.pose)) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saves where the camera is pointing and how far it is zoomed.")
        }
    }
}

/// What the camera sees. It only runs while you are looking, and clicking the picture points the camera there.
private struct CameraPreviewSection: View {
    @ObservedObject var camera: CameraService
    @ObservedObject var capture: CameraCapture
    @State private var showing = false
    @AppStorage("cameraPreviewMirrored") private var mirrored = true

    /// The Link's field of view at no zoom, across and up (about 79.5° corner to corner on a 16:9 picture).
    private let horizontalFOV = 70.0, verticalFOV = 43.0

    var body: some View {
        Section {
            if showing {
                GeometryReader { geo in
                    ZStack {
                        CameraPreviewView(session: capture.session, mirrored: mirrored)
                        if !capture.running {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(Rectangle())
                    .onTapGesture(coordinateSpace: .local) { point in aim(at: point, in: geo.size) }
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .help("Click the picture to point the camera there")
                HStack {
                    Picker("Quality", selection: Binding(get: { capture.quality }, set: { capture.setQuality($0) })) {
                        ForEach(CameraCapture.Quality.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented).frame(maxWidth: 220)
                    Toggle("Mirror", isOn: $mirrored).toggleStyle(.checkbox)
                    Spacer()
                    Text(capture.activeFormat).perchFont(.caption).foregroundStyle(.secondary)
                    Button("Hide") { showing = false; capture.stop(for: "preview") }
                }
            } else {
                Button { showing = true; capture.start(for: "preview") } label: { Label("Show Preview", systemImage: "play.rectangle") }
            }
            if let message = capture.message { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).perchFont(.caption) }
        } header: {
            Text("Preview")
        } footer: {
            Text("Click the picture to point the camera at that spot. Quality here only changes the preview; each app you use the camera in picks its own.")
        }
    }

    /// Points the camera so the clicked spot moves to the middle.
    private func aim(at point: CGPoint, in size: CGSize) {
        let dx = Double(point.x / size.width) - 0.5, dy = Double(point.y / size.height) - 0.5
        let zoom = max(1, camera.pose.zoomFactor)
        let sign = mirrored ? -1.0 : 1.0
        camera.nudge(panDegrees: PreviewAim.panSign * sign * dx * horizontalFOV / zoom,
                     tiltDegrees: PreviewAim.tiltSign * -dy * verticalFOV / zoom)
    }
}

/// Which way the camera turns for a positive pan and tilt, so clicks and the picture agree.
enum PreviewAim {
    static let panSign = 1.0
    static let tiltSign = 1.0
}

/// A box standing for the camera's whole range of movement: drag the dot to aim.
private struct AimPad: View {
    @ObservedObject var camera: CameraService

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let fx = camera.panRange.fraction(camera.pose.pan)
            let fy = 1 - camera.tiltRange.fraction(camera.pose.tilt)
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.quaternary.opacity(0.5))
                // The centre cross.
                Path { p in
                    let cx = w * camera.panRange.fraction(0), cy = h * (1 - camera.tiltRange.fraction(0))
                    p.move(to: CGPoint(x: cx, y: 8)); p.addLine(to: CGPoint(x: cx, y: h - 8))
                    p.move(to: CGPoint(x: 8, y: cy)); p.addLine(to: CGPoint(x: w - 8, y: cy))
                }
                .stroke(.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                Circle().fill(Color.accentColor).frame(width: 18, height: 18)
                    .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
                    .position(x: w * fx, y: h * fy)
            }
            .contentShape(RoundedRectangle(cornerRadius: 14))
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let x = min(max(v.location.x / w, 0), 1), y = min(max(v.location.y / h, 0), 1)
                let pan = camera.panRange.min + Int(Double(camera.panRange.max - camera.panRange.min) * x)
                let tilt = camera.tiltRange.min + Int(Double(camera.tiltRange.max - camera.tiltRange.min) * (1 - y))
                camera.setPanTilt(pan: pan, tilt: tilt)
            })
        }
        .accessibilityLabel("Aim pad")
        .accessibilityValue(String(format: "pan %.0f degrees, tilt %.0f degrees", camera.pose.panDegrees, camera.pose.tiltDegrees))
    }
}

/// Named positions to jump back to, and the privacy position.
private struct SavedPositionsSection: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var camera: CameraService
    @Binding var naming: Bool
    @Binding var newName: String

    private var config: CameraConfig { store.cameraConfig }

    private var privacyIsOn: Bool {
        guard let p = config.privacy else { return false }
        return abs(camera.pose.pan - p.pan) < 3600 && abs(camera.pose.tilt - p.tilt) < 3600
    }

    var body: some View {
        Section {
            ForEach(config.presets) { preset in
                HStack {
                    VStack(alignment: .leading) {
                        Text(preset.name)
                        Text(String(format: "pan %.0f°, tilt %.0f°, zoom %.1f×", preset.pose.panDegrees, preset.pose.tiltDegrees, preset.pose.zoomFactor))
                            .perchFont(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Go") { camera.go(to: preset.pose) }
                    Button { store.updateCamera { $0.presets.removeAll { $0.id == preset.id } } } label: { Image(systemName: "trash") }
                        .help("Delete this position")
                }
            }
            Button { newName = ""; naming = true } label: { Label("Save Current Position…", systemImage: "plus") }
        } header: {
            Text("Saved positions")
        } footer: {
            Text("Each one stores where the camera points and its zoom. You can also bind a mouse button to go to one.")
        }

        Section {
            Button(privacyIsOn ? "Turn Privacy Off" : "Turn Privacy On") { togglePrivacy() }
            Button("Use the Current Aim as the Privacy Position") {
                store.updateCamera { $0.privacy = camera.pose }
            }
        } header: {
            Text("Privacy")
        } footer: {
            Text(config.privacy == nil
                 ? "Until you set one, privacy tilts the camera as far down as it goes. Turning it off goes back to where it was."
                 : "Privacy points the camera at your saved position. Turning it off goes back to where it was.")
        }
    }

    private func togglePrivacy() {
        if privacyIsOn {
            camera.go(to: config.beforePrivacy ?? CameraPose(zoom: camera.ranges[.zoom]?.def ?? 100))
        } else {
            let away = config.privacy ?? CameraPose(pan: camera.pose.pan, tilt: camera.tiltRange.min, zoom: camera.pose.zoom)
            store.updateCamera { $0.beforePrivacy = camera.pose }
            camera.go(to: away)
        }
    }
}

// MARK: - Image

/// The picture itself: brightness and the rest, white balance, anti-flicker.
struct CameraImagePage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject private var camera = CameraService.shared

    var body: some View {
        Form {
            CameraStatusSection(camera: camera)
            if camera.connected {
                Section("Picture") {
                    ForEach([CameraControl.brightness, .contrast, .saturation, .hue, .sharpness], id: \.self) { c in
                        CameraSlider(control: c, store: store, camera: camera, format: { "\($0)" })
                    }
                }

                Section("White balance") {
                    Toggle("Automatic", isOn: Binding(
                        get: { (camera.values[.whiteBalanceAuto] ?? 1) != 0 },
                        set: { value in
                            camera.setValue(.whiteBalanceAuto, value ? 1 : 0)
                            store.updateCamera { $0.image[CameraControl.whiteBalanceAuto.rawValue] = value ? 1 : 0 }
                        }))
                    if (camera.values[.whiteBalanceAuto] ?? 1) == 0 {
                        CameraSlider(control: .whiteBalance, store: store, camera: camera, format: { "\($0) K" })
                    }
                }

                Section {
                    Picker("Exposure", selection: Binding(get: { camera.autoExposure ?? true }, set: { camera.setAutoExposure($0) })) {
                        Text("Auto").tag(true)
                        Text("Manual").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .disabled(camera.autoExposure == nil)
                    if camera.autoExposure == false {
                        ChoiceSliderRow(title: "ISO", choices: LinkVendor.isoStops,
                                        value: Binding(get: { camera.iso ?? 100 }, set: { camera.setISO($0) }), format: "%d")
                        ChoiceSliderRow(title: "Shutter", choices: LinkVendor.shutterStops,
                                        value: Binding(get: { camera.shutter ?? 60 }, set: { camera.setShutter($0) }), format: "1/%d s")
                    }
                } header: {
                    Text("Exposure")
                } footer: {
                    Text(camera.autoExposure == false
                         ? "Going manual starts at ISO 100, so the picture may go dark: raise ISO or slow the shutter. A slower shutter lets in more light but blurs movement."
                         : "The camera picks ISO and shutter. Switch to Manual to set them yourself.")
                }

                Section {
                    Toggle("HDR", isOn: Binding(get: { camera.hdr ?? false }, set: { camera.setHDR($0) }))
                        .disabled(camera.hdr == nil)
                } footer: {
                    Text("The camera blends several exposures for scenes with bright windows and dark rooms. It isn't available at 4K or at 50 or 60 frames a second.")
                }

                Section {
                    Picker("Anti-flicker", selection: Binding(
                        get: { camera.values[.powerLine] ?? 3 },
                        set: { value in
                            camera.setValue(.powerLine, value)
                            store.updateCamera { $0.image[CameraControl.powerLine.rawValue] = value }
                        })) {
                        Text("Auto").tag(3)
                        Text("50 Hz").tag(1)
                        Text("60 Hz").tag(2)
                        Text("Off").tag(0)
                    }
                } footer: {
                    Text("Match your mains frequency (50 Hz in Australia) if the picture flickers under artificial light.")
                }

                Section {
                    Toggle("Put these back when the camera is plugged in", isOn: Binding(
                        get: { store.cameraConfig.rememberImage },
                        set: { value in store.updateCamera { $0.rememberImage = value } }))
                    Button("Reset the Picture to the Camera's Defaults") {
                        camera.resetImage()
                        store.updateCamera { $0.image = [:] }
                    }
                } footer: {
                    Text("Perch only remembers the settings you change here.")
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { camera.viewing = true; camera.refresh() }
        .onDisappear { camera.viewing = false }
    }
}

// MARK: - Tracking

/// Following you, and gesture control. The camera does both itself; Perch switches them on and off.
struct CameraTrackingPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject private var camera = CameraService.shared
    @ObservedObject private var capture = CameraCapture.shared

    var body: some View {
        Form {
            CameraStatusSection(camera: camera)
            if camera.connected {
                Section {
                    HStack {
                        Toggle("Follow me", isOn: Binding(get: { camera.tracking }, set: { camera.setTracking($0) }))
                            .disabled(camera.searching)
                        if camera.searching { ProgressView().controlSize(.small) }
                    }
                } header: {
                    Text("AI tracking")
                } footer: {
                    Text(camera.searching
                         ? "Looking for someone to follow…"
                         : "The camera finds the person in view and turns to keep them in frame. Perch picks the biggest person it can see. Sit in view first, then switch it on. Aim, zoom and saved positions pause while it follows.")
                }

                Section {
                    Toggle("Gesture control", isOn: Binding(get: { camera.gestures ?? false }, set: { camera.setGestures($0) }))
                        .disabled(camera.gestures == nil)
                } footer: {
                    Text("The camera watches for hand gestures: start and stop tracking, zoom, and Whiteboard mode's local zoom. This switches all of them on or off together. Insta360's app can set them one by one.")
                }

                Section {
                    Label("Desk View, Overhead and Whiteboard modes aren't here. The camera only changes mode; Insta360's Mac app then corrects the picture and passes it to other apps through its own virtual camera. Perch doesn't have one yet.", systemImage: "info.circle")
                        .foregroundStyle(.secondary).perchFont(.caption)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { camera.viewing = true; camera.refresh() }
        .onDisappear { camera.viewing = false }
    }
}

// MARK: - Shared

/// A connection banner: not connected, or something the camera refused.
struct CameraStatusSection: View {
    @ObservedObject var camera: CameraService

    var body: some View {
        if !camera.connected {
            Section {
                Label("The Insta360 Link isn't connected. Plug it in and its controls appear here.", systemImage: "web.camera")
                    .foregroundStyle(.secondary)
                if let problem = camera.problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            }
        } else if let problem = camera.problem {
            Section { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
        }
    }
}

/// A slider for one camera control, within the range the camera reports. What you set is remembered.
private struct CameraSlider: View {
    let control: CameraControl
    @ObservedObject var store: SettingsStore
    @ObservedObject var camera: CameraService
    let format: (Int) -> String

    var body: some View {
        if let range = camera.ranges[control] {
            let value = camera.values[control] ?? range.def
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(control.title)
                    Spacer()
                    Text(format(value)).monospacedDigit().foregroundStyle(.secondary)
                    if value != range.def {
                        Button { set(range.def) } label: { Image(systemName: "arrow.counterclockwise") }
                            .buttonStyle(.plain).foregroundStyle(.secondary).help("Back to the default")
                    }
                }
                Slider(value: Binding(get: { Double(value) }, set: { set(Int($0.rounded())) }),
                       in: Double(range.min)...Double(range.max))
            }
        }
    }

    private func set(_ value: Int) {
        camera.setValue(control, value)
        // Aim-related controls are not "image settings"; only the picture is remembered.
        if ![CameraControl.zoom, .roll, .focus].contains(control) {
            store.updateCamera { $0.image[control.rawValue] = value }
        }
    }
}

/// The camera's picture on a card or in the sidebar (a camera symbol if the photo is missing).
struct CameraGlyph: View {
    var body: some View {
        if let image = VendorArt.image(named: "Insta360-Link") {
            Image(nsImage: image).resizable().scaledToFit()
                .shadow(color: .black.opacity(0.18), radius: 10, y: 6)
        } else {
            Image(systemName: "web.camera.fill").font(.system(size: 64)).foregroundStyle(.secondary)
        }
    }
}
