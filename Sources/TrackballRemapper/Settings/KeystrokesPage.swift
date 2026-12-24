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
        MaterialSettingsPage {
            MaterialSettingsSection(nil, footer: "It can also be turned on and off from the Perch menu bar panel, and from any button (Tools > Turn Keystrokes on or off). It needs Input Monitoring, which Perch already has. Nothing you type is saved, and nothing is shown or heard while a password field has the keyboard.") {
                MaterialSwitchItem("Keystrokes",
                                   isOn: Binding(get: { store.config.keystrokes.enabled },
                                                 set: { store.config.keystrokes = $0 ? store.config.keystrokes.switchedOn : { var k = store.config.keystrokes; k.enabled = false; return k }() }),
                                   anchor: "keys.enabled")
                MaterialShortcutItem(title: "Shortcut to turn it on and off", keyCode: binding(\.toggleKeyCode), modifiers: binding(\.toggleModifiers))
            }

            MaterialSettingsSection("Cheat sheet", footer: "Hold the shortcut to see what your mouse buttons and Actions Ring do in the app in front, and your keyboard's layers. Perch asks for it to be left out of screen shares; check that in your meeting app before relying on it. A button can do the same: Pointer & Effects > Cheat sheet.") {
                MaterialShortcutItem(title: "Shortcut to hold for the cheat sheet",
                                     keyCode: Binding(get: { store.config.cheatSheet.keyCode }, set: { store.config.cheatSheet.keyCode = $0 }),
                                     modifiers: Binding(get: { store.config.cheatSheet.modifiers }, set: { store.config.cheatSheet.modifiers = $0 }))
            }

            MaterialSettingsSection("Key caps") {
                MaterialSwitchItem("Show the keys on screen", isOn: binding(\.showKeys), anchor: "keys.show")
                if s.showKeys {
                    MaterialPickItem(title: "Show", options: [(KeystrokeDisplayMode.all, "All keystrokes"), (.shortcuts, "Only shortcuts (⌘ ⌃ ⌥ with a key)")], selection: binding(\.displayMode))
                    MaterialPickItem(title: "On", options: [(KeystrokeScreens.pointer, "The screen the pointer is on"), (.main, "The main screen"), (.all, "Every screen")],
                                     selection: binding(\.screens))
                    MaterialPickItem(title: "Position", options: ScreenPosition.allCases.map { ($0, $0.title) }, selection: binding(\.position))
                }
            }

            if s.showKeys {
                MaterialSettingsSection("Look") {
                    MaterialChoiceItem(title: "Style", choices: [(KeyCapStyle.retro, "Retro"), (.flat, "Flat"), (.glass, "Glass")], selection: binding(\.style))
                    MaterialPickItem(title: "Size", options: KeyCapSize.allCases.map { ($0, $0.title) }, selection: binding(\.size))
                    MaterialPickItem(title: "Transition", options: KeyTransition.allCases.map { ($0, $0.title) }, selection: binding(\.transition))
                    MaterialSliderItem(title: "Stay on screen for", value: binding(\.duration), range: 0.3...5, step: 0.1, format: "%.1f s", defaultValue: KeystrokeSettings().duration)
                    MaterialSliderItem(title: "Space between keys", value: binding(\.spacing), range: 0...30, step: 1, format: "%.0f pt")
                    MaterialSliderItem(title: "Opacity", value: percent(\.opacity), range: 30...100, step: 1, format: "%.0f%%", defaultValue: KeystrokeSettings().opacity * 100)
                }

                MaterialSettingsSection("Colours") {
                    colourItem("Key colour", \.keyColor)
                    MaterialSwitchItem("Modifier keys use the system accent colour", isOn: binding(\.modifierUsesAccent))
                    if !s.modifierUsesAccent { MaterialColourItem(title: "Modifier colour", colour: colour(\.modifierColor)) }
                    MaterialSwitchItem("Escape uses the system accent colour", isOn: binding(\.escapeUsesAccent))
                    if !s.escapeUsesAccent { MaterialColourItem(title: "Escape colour", colour: colour(\.escapeColor)) }
                    if s.style == .retro { colourItem("Tray colour", \.borderColor) }
                }
            }

            MaterialSettingsSection("Sound", footer: s.soundEnabled ? "Each key always sounds the same, and the big keys (space, return, delete, tab) use the deeper recordings. Sounds only play while Keystrokes is on." : nil) {
                MaterialSwitchItem("Play keyboard sounds", isOn: binding(\.soundEnabled), anchor: "keys.sound")
                if s.soundEnabled {
                    MaterialPickItem(title: "Keyboard", options: (PresentingPictures.soundPacks ?? KeySoundPlayer.shared.packNames).map { ($0, $0) }, selection: binding(\.soundPack))
                    MaterialSliderItem(title: "Volume", value: percent(\.soundVolume), range: 0...100, step: 1, format: "%.0f%%", defaultValue: KeystrokeSettings().soundVolume * 100)
                    MaterialSliderItem(title: "Stereo spread", value: percent(\.soundSpread), range: 0...100, step: 5, format: "%.0f%%",
                                       help: "How far a key's sound moves toward its side of the keyboard.")
                    MaterialSwitchItem("Play the sound of a key coming back up", isOn: binding(\.keyUpSounds))
                    MaterialSwitchItem("Typewriter bell on Return", supporting: "Return and Enter ring a typewriter bell instead of the usual key sound.", isOn: binding(\.returnBell))
                    // The ways to hear it, together on a line of their own.
                    MaterialActionsBlock {
                        MaterialButton(title: "Try the keys", systemImage: "play.fill", style: .tonal, size: .small) { PresentingPictures.perform("keys.try") { tryTheSound() } }
                        MaterialButton(title: "Ring the bell", systemImage: "bell", style: .tonal, size: .small) { PresentingPictures.perform("keys.bell") { ringTheBell() } }
                            .disabled(!(PresentingPictures.active || KeySoundPlayer.shared.hasBell))
                    }
                }
            }
        }
        .materialPreviewDock(title: "Preview", caption: "Key caps in the look you have chosen") {
            KeystrokePreview(settings: s).frame(height: 120)
        }
        .pageHeader("Keystrokes", detail: "Show the keys you press as key caps on screen, and hear a mechanical keyboard as you type.", nav: nav)
        .onAppear { if !PresentingPictures.active { KeySoundPlayer.shared.use(pack: s.soundPack) } }
    }

    /// A colour with a menu of named colours beside its well, for anything else.
    private func colourItem(_ title: String, _ keyPath: WritableKeyPath<KeystrokeSettings, RGBA>) -> some View {
        MaterialListItem(headline: title, trailing: {
            HStack(spacing: 8) {
                MaterialPresetMenuButton(title: "Presets", label: "\(title) presets",
                                         choices: KeystrokeSettings.colorPresets.map { (name: $0.name, checked: $0.value == store.config.keystrokes[keyPath: keyPath]) }) { index in
                    store.config.keystrokes[keyPath: keyPath] = KeystrokeSettings.colorPresets[index].value
                }
                ColorPicker(title, selection: colour(keyPath), supportsOpacity: false).labelsHidden()
            }
        })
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
