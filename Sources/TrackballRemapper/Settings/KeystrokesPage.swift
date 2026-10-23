import AppKit
import RemapperCore
import SwiftUI

/// Keystrokes: key caps on screen and keyboard sounds. One setting for the whole Mac.
struct KeystrokesPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation

    private var s: KeystrokeSettings { store.config.keystrokes }

    private func binding<T>(_ keyPath: WritableKeyPath<KeystrokeSettings, T>) -> Binding<T> {
        Binding(get: { store.config.keystrokes[keyPath: keyPath] }, set: { store.config.keystrokes[keyPath: keyPath] = $0 })
    }

    private func colour(_ keyPath: WritableKeyPath<KeystrokeSettings, RGBA>) -> Binding<Color> {
        Binding(get: { store.config.keystrokes[keyPath: keyPath].color }, set: { c in store.config.keystrokes[keyPath: keyPath] = store.config.keystrokes[keyPath: keyPath].withColor(c) })
    }

    private func percent(_ keyPath: WritableKeyPath<KeystrokeSettings, Double>) -> Binding<Double> {
        Binding(get: { store.config.keystrokes[keyPath: keyPath] * 100 }, set: { store.config.keystrokes[keyPath: keyPath] = $0 / 100 })
    }

    var body: some View {
        Form {
            Section {
                KeystrokePreview(settings: s).frame(height: 190).clipShape(RoundedRectangle(cornerRadius: 10)).accessibilityHidden(true)
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Keystrokes").perchFont(.title, .bold)
                        Text("Show the keys you press as key caps on screen, and hear a mechanical keyboard as you type.")
                            .perchFont(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { nav.goHome() } label: { Label(nav.homeTitle, systemImage: nav.homeSymbol) }
                }
                Toggle("Keystrokes", isOn: Binding(get: { store.config.keystrokes.enabled },
                                                   set: { store.config.keystrokes = $0 ? store.config.keystrokes.switchedOn : { var k = store.config.keystrokes; k.enabled = false; return k }() }))
                LabeledContent("Shortcut to turn it on and off") {
                    ShortcutRecorder(keyCode: binding(\.toggleKeyCode), modifiers: binding(\.toggleModifiers))
                }
                Text("It can also be turned on and off from the Perch menu bar menu, and from any button (Tools > Turn Keystrokes on or off). It needs Input Monitoring, which Perch already has. Nothing you type is saved, and nothing is shown or heard while a password field has the keyboard.")
                    .perchFont(.caption).foregroundStyle(.secondary)
            } header: {
                Text("Preview")
            }

            Section("Key caps") {
                Toggle("Show the keys on screen", isOn: binding(\.showKeys))
                if s.showKeys {
                    Picker("Show", selection: binding(\.displayMode)) {
                        Text("All keystrokes").tag(KeystrokeDisplayMode.all)
                        Text("Only shortcuts (⌘ ⌃ ⌥ with a key)").tag(KeystrokeDisplayMode.shortcuts)
                    }
                    Picker("On", selection: binding(\.screens)) {
                        Text("The screen the pointer is on").tag(KeystrokeScreens.pointer)
                        Text("The main screen").tag(KeystrokeScreens.main)
                        Text("Every screen").tag(KeystrokeScreens.all)
                    }
                    Picker("Position", selection: binding(\.position)) {
                        ForEach(ScreenPosition.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
            }

            if s.showKeys {
                Section("Look") {
                    Picker("Style", selection: binding(\.style)) {
                        Text("Retro").tag(KeyCapStyle.retro); Text("Flat").tag(KeyCapStyle.flat); Text("Glass").tag(KeyCapStyle.glass)
                    }
                    .pickerStyle(.segmented)
                    Picker("Size", selection: binding(\.size)) { ForEach(KeyCapSize.allCases, id: \.self) { Text($0.title).tag($0) } }
                    Picker("Transition", selection: binding(\.transition)) { ForEach(KeyTransition.allCases, id: \.self) { Text($0.title).tag($0) } }
                    SliderRow(title: "Stay on screen for", value: binding(\.duration), range: 0.3...5, step: 0.1, format: "%.1f s")
                    SliderRow(title: "Space between keys", value: binding(\.spacing), range: 0...30, step: 1, format: "%.0f pt")
                    SliderRow(title: "Opacity", value: percent(\.opacity), range: 30...100, step: 1, format: "%.0f%%")
                }

                Section("Colours") {
                    colourRow("Key colour", \.keyColor)
                    Toggle("Modifier keys use the system accent colour", isOn: binding(\.modifierUsesAccent))
                    if !s.modifierUsesAccent { ColorPicker("Modifier colour", selection: colour(\.modifierColor), supportsOpacity: false) }
                    Toggle("Escape uses the system accent colour", isOn: binding(\.escapeUsesAccent))
                    if !s.escapeUsesAccent { ColorPicker("Escape colour", selection: colour(\.escapeColor), supportsOpacity: false) }
                    if s.style == .retro { colourRow("Tray colour", \.borderColor) }
                }
            }

            Section {
                Toggle("Play keyboard sounds", isOn: binding(\.soundEnabled))
                if s.soundEnabled {
                    Picker("Keyboard", selection: binding(\.soundPack)) {
                        ForEach(KeySoundPlayer.shared.packNames, id: \.self) { Text($0).tag($0) }
                    }
                    SliderRow(title: "Volume", value: percent(\.soundVolume), range: 0...100, step: 1, format: "%.0f%%")
                    SliderRow(title: "Stereo spread", value: percent(\.soundSpread), range: 0...100, step: 5, format: "%.0f%%",
                              help: "How far a key's sound moves toward its side of the keyboard.")
                    Toggle("Play the sound of a key coming back up", isOn: binding(\.keyUpSounds))
                    Toggle("Typewriter bell on Return", isOn: binding(\.returnBell))
                    Text("Return and Enter ring a typewriter bell instead of the usual key sound.").perchFont(.caption).foregroundStyle(.secondary)
                    // The ways to hear it, together on a line of their own so the sliders and switches above line up.
                    HStack(spacing: 10) {
                        Spacer()
                        Button("Try the keys") { tryTheSound() }
                        Button("Ring the bell") { ringTheBell() }.disabled(!KeySoundPlayer.shared.hasBell)
                    }
                }
            } header: {
                Text("Sound")
            } footer: {
                if s.soundEnabled {
                    Text("Each key always sounds the same, and the big keys (space, return, delete, tab) use the deeper recordings. Sounds only play while Keystrokes is on.")
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { KeySoundPlayer.shared.use(pack: s.soundPack) }
    }

    /// A colour menu of named colours, with a colour well for anything else.
    private func colourRow(_ title: String, _ keyPath: WritableKeyPath<KeystrokeSettings, RGBA>) -> some View {
        HStack {
            ColorPicker(title, selection: colour(keyPath), supportsOpacity: false)
            Menu("Presets") {
                ForEach(KeystrokeSettings.colorPresets, id: \.name) { p in
                    Button(p.name) { store.config.keystrokes[keyPath: keyPath] = p.value }
                }
            }
            .menuStyle(.borderlessButton).fixedSize()
        }
    }

    /// The bell, so it can be heard without turning anything on.
    private func ringTheBell() {
        let player = KeySoundPlayer.shared
        player.setRunning(true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { player.playBell(down: true, volume: s.soundVolume) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { if !(store.config.keystrokes.enabled && store.config.keystrokes.soundEnabled) { player.setRunning(false) } }
    }

    /// A few keys, so a pack can be heard without turning anything on.
    private func tryTheSound() {
        let player = KeySoundPlayer.shared
        player.use(pack: s.soundPack)
        player.setRunning(true)
        let codes = [4, 14, 17, 40, 49, 36]                      // h e t k space return
        for (i, code) in codes.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12 * Double(i) + 0.15) {
                player.play(keyCode: code, down: true, volume: s.soundVolume, spread: s.soundSpread)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) {
                    if s.keyUpSounds { player.play(keyCode: code, down: false, volume: s.soundVolume, spread: s.soundSpread) }
                }
            }
        }
        // Leave the engine running only if Keystrokes sounds are on.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { if !(store.config.keystrokes.enabled && store.config.keystrokes.soundEnabled) { player.setRunning(false) } }
    }
}

/// A dark canvas that shows sample keys in the chosen look, so the settings can be judged as they are changed.
struct KeystrokePreview: NSViewRepresentable {
    let settings: KeystrokeSettings

    func makeNSView(context: Context) -> KeystrokePreviewView { KeystrokePreviewView(settings: settings) }
    func updateNSView(_ view: KeystrokePreviewView, context: Context) { view.apply(settings) }
}

final class KeystrokePreviewView: NSView {
    private let caps = KeyCapsView(frame: .zero)
    private var settings: KeystrokeSettings
    private var timer: Timer?
    private var step = 0
    private var generation = 0

    private static let samples: [[KeyCap]] = [
        [KeyCaps.modifierCap(55)!, KeyCaps.cap(keyCode: 40, characters: "k")],
        [KeyCaps.cap(keyCode: 51, characters: nil)],
        [KeyCaps.modifierCap(59)!, KeyCaps.cap(keyCode: 32, characters: "u")],
        [KeyCaps.modifierCap(56)!, KeyCaps.modifierCap(58)!, KeyCaps.cap(keyCode: 21, characters: "4")],
        [KeyCaps.cap(keyCode: 53, characters: nil)],
        [KeyCaps.cap(keyCode: 49, characters: " ")],
    ]

    init(settings: KeystrokeSettings) {
        self.settings = settings
        super.init(frame: .zero)
        wantsLayer = true
        layer = CALayer()
        layer?.backgroundColor = CGColor(gray: 0.13, alpha: 1)
        caps.autoresizingMask = [.width, .height]
        addSubview(caps)
        timer = Timer.scheduledTimer(withTimeInterval: 1.7, repeats: true) { [weak self] _ in self?.next() }
        DispatchQueue.main.async { [weak self] in self?.next() }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    deinit { timer?.invalidate() }

    func apply(_ s: KeystrokeSettings) {
        settings = s
        caps.clear()
        show()
    }

    override func layout() {
        super.layout()
        caps.frame = bounds
        show()
    }

    private func next() {
        step += 1
        show()
    }

    private func show() {
        guard bounds.width > 10 else { return }
        var s = settings
        s.position = .center
        s.opacity = max(s.opacity, 0.3)
        caps.configure(settings: s, accent: .controlAccentColor, scale: window?.backingScaleFactor ?? 2, safeArea: bounds.insetBy(dx: 10, dy: 8))
        generation += 1
        caps.show(KeystrokeDisplay(caps: Self.samples[step % Self.samples.count], generation: generation))
    }
}
