import Foundation

public struct RGBA: Codable, Equatable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double
    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }
}

/// What the real pointer does while an effect is active. Mirrors Logi's two
/// behaviour modes.
public enum PointerMode: String, Codable, Sendable, CaseIterable {
    /// Logi's default ("HighlightFirst"). The real pointer is frozen from the
    /// moment the button goes down, and the effect moves independently, driven
    /// by raw counts (1 count = 1 point).
    case highlightFirst
    /// Logi's "CursorFirst". The real pointer keeps moving normally and the
    /// effect follows it.
    case cursorFirst
}

public enum EffectKind: String, Codable, Sendable, CaseIterable {
    case vignette   // dim the screen, leave a spotlight hole
    case magnifier  // circular 2x lens over a frozen snapshot
    /// A big ring that finds the pointer. A build before this one cannot read a config that lists it, so it is only added when chosen.
    case ring
}

/// The shape of the magnifier's lens.
public enum LensShape: String, Codable, Sendable, CaseIterable {
    case circle, roundedSquare
    /// The smooth shape between a square and a circle, and a diamond: the same shapes the cursor ring has. A build before these cannot read a file that
    /// chose one for the standard magnifier, so they are only written when chosen there (the ring's own lens never writes its shape).
    case squircle, rhombus
}

public struct EffectSettings: Codable, Equatable, Sendable {
    /// Effects the double-press cycles through, in order.
    public var selected: [EffectKind]
    public var pointerMode: PointerMode
    /// Warp the pointer to the centre of the screen when an effect starts.
    public var centerOnStart: Bool
    /// Keep the effect on screen after the button is released. Dismissed by a
    /// click, a pointer move, or Return/Space/Esc/Delete/arrow keys.
    public var freeze: Bool
    /// Confine the effect to the screen it started on.
    public var boxing: Bool
    /// Vignette only: dim just the pointer's screen instead of all screens.
    public var onlyCurrentScreen: Bool
    /// Multiplier on raw counts when the effect is driven by raw motion
    /// (highlightFirst). Logi uses 1.0. ELECOM CPI differs, so this is tunable.
    public var motionScale: Double
    /// Lens diameter as a percentage of screen height. Logi default: 40.
    public var magnifierDiameterPercent: Double
    /// Magnifier rim colour (inner band). A black band always sits outside it.
    public var magnifierColor: RGBA
    /// Magnification factor. Logi is fixed at 2.0.
    public var magnification: Double
    /// Spotlight hole diameter as a percentage of screen height. Logi default: 40.
    public var vignetteDiameterPercent: Double
    /// Dim colour. Its alpha is the dim strength (Logi's is about 0.8 black).
    public var vignetteColor: RGBA
    /// Fade in/out time in seconds. Logi: 0.5.
    public var fadeDuration: Double
    /// Magnifier: stream the screen so the lens updates as the page changes underneath it.
    /// Logi's lens is a single frozen snapshot. Off gives that behaviour.
    public var magnifierLive: Bool
    /// Live magnifier frame rate. Higher is smoother and costs more power.
    public var liveFrameRate: Double
    /// Live magnifier: show the mouse pointer inside the lens.
    public var lensShowsCursor: Bool
    /// The lens is a circle or a rounded square.
    public var magnifierShape: LensShape
    /// While the lens is showing, the scroll wheel changes the magnification instead of scrolling the page.
    public var magnifierScrollZoom: Bool
    /// When the scroll wheel (or a two-finger scroll) changes the zoom. Supersedes `magnifierScrollZoom`, which is still written so older builds read the file.
    public var magnifierScrollMode: ScrollZoomMode
    /// Show the lens's picture as sharp pixels instead of smoothed.
    public var magnifierCrisp: Bool

    public init(
        selected: [EffectKind] = [.vignette, .magnifier],
        pointerMode: PointerMode = .highlightFirst,
        centerOnStart: Bool = false,
        freeze: Bool = false,
        boxing: Bool = false,
        onlyCurrentScreen: Bool = false,
        motionScale: Double = 1.0,
        magnifierDiameterPercent: Double = 40,
        magnifierColor: RGBA = RGBA(1, 1, 1),
        magnification: Double = 2.0,
        vignetteDiameterPercent: Double = 40,
        vignetteColor: RGBA = RGBA(0, 0, 0, 0.8),
        fadeDuration: Double = 0.5,
        magnifierLive: Bool = true,
        liveFrameRate: Double = 30,
        lensShowsCursor: Bool = false,
        magnifierShape: LensShape = .circle,
        magnifierScrollZoom: Bool = false,
        magnifierScrollMode: ScrollZoomMode = .withShift,
        magnifierCrisp: Bool = false
    ) {
        self.selected = selected
        self.pointerMode = pointerMode
        self.centerOnStart = centerOnStart
        self.freeze = freeze
        self.boxing = boxing
        self.onlyCurrentScreen = onlyCurrentScreen
        self.motionScale = motionScale
        self.magnifierDiameterPercent = magnifierDiameterPercent
        self.magnifierColor = magnifierColor
        self.magnification = magnification
        self.vignetteDiameterPercent = vignetteDiameterPercent
        self.vignetteColor = vignetteColor
        self.fadeDuration = fadeDuration
        self.magnifierLive = magnifierLive
        self.liveFrameRate = liveFrameRate
        self.lensShowsCursor = lensShowsCursor
        self.magnifierShape = magnifierShape
        self.magnifierScrollZoom = magnifierScrollZoom
        self.magnifierScrollMode = magnifierScrollMode
        self.magnifierCrisp = magnifierCrisp
    }

    // Every field is optional on decode, so config files written by earlier versions (and
    // hand-trimmed ones) still load, with defaults filling the gaps.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = EffectSettings()
        selected = try c.decodeIfPresent([EffectKind].self, forKey: .selected) ?? d.selected
        pointerMode = try c.decodeIfPresent(PointerMode.self, forKey: .pointerMode) ?? d.pointerMode
        centerOnStart = try c.decodeIfPresent(Bool.self, forKey: .centerOnStart) ?? d.centerOnStart
        freeze = try c.decodeIfPresent(Bool.self, forKey: .freeze) ?? d.freeze
        boxing = try c.decodeIfPresent(Bool.self, forKey: .boxing) ?? d.boxing
        onlyCurrentScreen = try c.decodeIfPresent(Bool.self, forKey: .onlyCurrentScreen) ?? d.onlyCurrentScreen
        motionScale = try c.decodeIfPresent(Double.self, forKey: .motionScale) ?? d.motionScale
        magnifierDiameterPercent = try c.decodeIfPresent(Double.self, forKey: .magnifierDiameterPercent) ?? d.magnifierDiameterPercent
        magnifierColor = try c.decodeIfPresent(RGBA.self, forKey: .magnifierColor) ?? d.magnifierColor
        magnification = try c.decodeIfPresent(Double.self, forKey: .magnification) ?? d.magnification
        vignetteDiameterPercent = try c.decodeIfPresent(Double.self, forKey: .vignetteDiameterPercent) ?? d.vignetteDiameterPercent
        vignetteColor = try c.decodeIfPresent(RGBA.self, forKey: .vignetteColor) ?? d.vignetteColor
        fadeDuration = try c.decodeIfPresent(Double.self, forKey: .fadeDuration) ?? d.fadeDuration
        magnifierLive = try c.decodeIfPresent(Bool.self, forKey: .magnifierLive) ?? d.magnifierLive
        liveFrameRate = try c.decodeIfPresent(Double.self, forKey: .liveFrameRate) ?? d.liveFrameRate
        lensShowsCursor = try c.decodeIfPresent(Bool.self, forKey: .lensShowsCursor) ?? d.lensShowsCursor
        magnifierShape = try c.decodeIfPresent(LensShape.self, forKey: .magnifierShape) ?? d.magnifierShape
        magnifierScrollZoom = try c.decodeIfPresent(Bool.self, forKey: .magnifierScrollZoom) ?? d.magnifierScrollZoom
        magnifierCrisp = try c.decodeIfPresent(Bool.self, forKey: .magnifierCrisp) ?? d.magnifierCrisp
        // A file from before the mode existed has only the on/off flag: on keeps scrolling the zoom whenever the lens is up.
        magnifierScrollMode = try c.decodeIfPresent(ScrollZoomMode.self, forKey: .magnifierScrollMode)
            ?? (magnifierScrollZoom ? .whileOpen : d.magnifierScrollMode)
    }
}

/// The slow-pointer ("sniper") mode, modelled on ELECOM Mouse Assistant's
/// "Change pointer speed" function (#522), which has hold and toggle variants.
public struct PointerSpeedSettings: Codable, Equatable, Sendable {
    /// Speed while slow mode is on, as a fraction of normal. 0.3 = 30%.
    public var factor: Double
    public init(factor: Double = 0.3) { self.factor = factor }
}

/// How a button drives an action that has an on and an off state.
public enum ActivationMode: String, Codable, Sendable {
    /// Active only while the button is held. Effects use the activation gate.
    case hold
    /// A click switches it on or off. For effects a double click cycles to the next
    /// effect; the effect follows the real pointer, since nothing is being held.
    case toggle
}

/// What physically starts a binding.
public struct Trigger: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// A bit in the button byte of the ELECOM mouse input report (0-based).
        /// Bit n also corresponds to macOS mouse button number n, which the tap
        /// swallows when the binding is active. Huge Fn1 to Fn3 are bits 5 to 7.
        case hidBit
        /// A macOS virtual key code, for devices that send a key (for example the
        /// IST Pro with a button macro'd to F13 to F20 in Mouse Assistant).
        case key
        /// A wheel or tilt notch. `value` is a `WheelDirection` raw value. Each notch
        /// fires the binding once, as an instant press and release.
        case wheel
        /// A Logitech control, by its HID++ control ID (CID): 0x53 is Back on every Logitech
        /// mouse, for example. The control's meaning belongs to the model, so these are
        /// normally stored in that model's profile.
        case control
        /// A trackpad gesture (a `TrackpadGesture` raw value), stored in the Trackpad device's profile. Older versions of
        /// Perch do not know this kind and cannot read a file that has one.
        case gesture
    }
    public var kind: Kind
    public var value: Int
    public init(_ kind: Kind, _ value: Int) { self.kind = kind; self.value = value }
}

public struct ActionSpec: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// Hold to show the selected effect, using the activation gate.
        case effects
        /// Press posts the shortcut, release lifts it, so held shortcuts stay held.
        case shortcut
        /// Swallow the button and do nothing.
        case none
        /// Slow the pointer, either while held or as a toggle. See `mode`.
        case pointerSpeed
        /// Turn the ball into a scroll wheel, held or toggled. See `mode`.
        case scrollMode
        /// A named macOS action such as Mission Control. See `systemAction`.
        case system
        /// Click a mouse button. See `button` and `clickCount`.
        case mouseClick
        /// A media or display key. See `mediaKey`.
        case media
        /// Open an app, file or URL. See `target`.
        case launch
        /// Run a shell command. See `target`.
        case shell
        /// Type text. See `target`.
        case typeText
        /// One step of scrolling. See `direction`.
        case scrollStep
        /// Leave the control alone in this scope, even though a more general scope remaps it.
        case passthrough
        /// Hold, swipe the ball, release. See `gesture`.
        case gesture
        /// A different action for a short press and a long press. See `press`.
        case press
        /// Play a haptic pattern on a device that can (Spotlight 2). See `waveform`.
        case haptic
        /// Play a macro. `target` is the macro's id (see `PerchMacro`). Older versions of Perch do not know this kind and
        /// cannot read a file that has one.
        case macro
        /// Hold, flick towards a bubble, release to run it. See `ring`. Older versions of Perch, and the Windows build, do
        /// not know this kind and cannot read a file that has one.
        case ring
    }
    public var kind: Kind
    /// macOS virtual key code, for `shortcut`.
    public var keyCode: Int?
    /// Any of: command, shift, option, control, fn.
    public var modifiers: [String]?
    /// For `effects` and `pointerSpeed`: `hold` or `toggle`. Defaults to `hold`.
    public var mode: ActivationMode?
    /// For `pointerSpeed`: overrides the global factor for this button.
    public var speedFactor: Double?
    /// For `system`: `missionControl`.
    public var systemAction: String?
    /// For `mouseClick`: 0 left, 1 right, 2 middle, 3 back, 4 forward.
    public var button: Int?
    /// For `mouseClick`: 2 makes a double click.
    public var clickCount: Int?
    /// For `media`: playPause, next, previous, volumeUp, volumeDown, mute,
    /// brightnessUp, brightnessDown.
    public var mediaKey: String?
    /// For `launch`, `shell` and `typeText`: the path or URL, command, or text.
    public var target: String?
    /// For `scrollStep`: up, down, left or right.
    public var direction: String?
    /// The catalogue entry this action was chosen from, so the settings window can
    /// show it again exactly (two entries can share a keystroke, such as Close
    /// window and Close tab).
    public var preset: String?
    /// For `gesture`: what each swipe does.
    public var gesture: GestureSpec?
    /// For `press`: what a short press and a long press do.
    public var press: PressSpec?
    /// For `haptic`: the pattern number.
    public var waveform: Int?
    /// For `ring`: the actions the ring offers.
    public var ring: ActionsRingSpec?

    public init(_ kind: Kind, keyCode: Int? = nil, modifiers: [String]? = nil,
                mode: ActivationMode? = nil, speedFactor: Double? = nil, systemAction: String? = nil,
                button: Int? = nil, clickCount: Int? = nil, mediaKey: String? = nil,
                target: String? = nil, direction: String? = nil, preset: String? = nil,
                gesture: GestureSpec? = nil, press: PressSpec? = nil, waveform: Int? = nil,
                ring: ActionsRingSpec? = nil) {
        self.kind = kind; self.keyCode = keyCode; self.modifiers = modifiers
        self.mode = mode; self.speedFactor = speedFactor; self.systemAction = systemAction
        self.button = button; self.clickCount = clickCount; self.mediaKey = mediaKey
        self.target = target; self.direction = direction; self.preset = preset
        self.gesture = gesture; self.press = press; self.waveform = waveform
        self.ring = ring
    }
}

public struct ButtonBinding: Codable, Equatable, Sendable {
    public var trigger: Trigger
    public var action: ActionSpec
    /// Free text so the file stays readable.
    public var note: String?
    public init(_ trigger: Trigger, _ action: ActionSpec, note: String? = nil) {
        self.trigger = trigger; self.action = action; self.note = note
    }
}

public struct AppConfig: Codable, Equatable, Sendable {
    public var version: Int
    public var gate: GateConfig
    public var effects: EffectSettings
    public var pointerSpeed: PointerSpeedSettings
    public var scroll: ScrollSettings
    public var bindings: [ButtonBinding]
    /// Overrides for one device and/or one app. See `BindingProfile`.
    public var profiles: [BindingProfile]
    /// Settings kept on each device, by `DeviceKind` raw value. See `DeviceSettings`.
    public var deviceSettings: [String: DeviceSettings]
    /// Effect, slow-pointer and scroll-mode settings a mouse has of its own, by `DeviceKind` raw value.
    public var deviceOverrides: [String: DeviceOverrides]
    /// The macros that bindings can play, or nil while there are none (the file then has no `macros` key at all). Use `macroList`
    /// to read and change them. A build before macros ignores the key, and drops it the next time it saves.
    public var macros: [PerchMacro]?
    /// What controls do while modifier keys are held, or nil while there are none. See `ModifierBinding`.
    public var modifierBindings: [ModifierBinding]?
    /// The cursor ring: one for the whole Mac, since there is one pointer.
    public var ring: RingSettings
    /// How the wheel behaves on every mouse that has not been given its own choice. Software only: nothing here is written to a device.
    public var sharedWheel: SharedWheelSettings
    /// Keystrokes: key caps on screen and keyboard sounds, one for the whole Mac.
    public var keystrokes: KeystrokeSettings
    /// The presenting tools' settings: Keep Awake, Hide Desktop and Focus Dim, and Mirror.
    public var keepAwake: KeepAwakeSettings
    public var desktop: DesktopSettings
    public var mirror: MirrorSettings
    /// The audio device switcher and persistent mute (Mac).
    public var audio: AudioSettings
    /// The Hyper key: a key (Caps Lock by default) that holds Command, Option, Control and Shift together (Mac, synced as `global/hyperKey`).
    public var hyperKey: HyperKeySettings
    /// Cursor Wrap, Auto Hide Cursor, the double-tap spotlight and Mouse Jump.
    public var pointerTools: PointerToolsSettings
    /// Always On Top (a floating live copy of a window on the Mac) and its settings.
    public var windowTools: WindowToolsSettings
    /// Named sets of apps and window places, run with one click.
    public var workspaces: [Workspace]
    /// Reversible bundles of presenting tools, audio choices and an optional workspace.
    public var scenes: [PerchScene]
    /// Zoom, Draw and the Break Timer (the ZoomIt-style presenting tool) and their settings.
    public var zoomTools: ZoomToolsSettings
    /// The Teleprompter (a floating script reader) and its settings.
    public var teleprompter: TeleprompterSettings
    /// Talk Timer & Haptic Pacing Coach settings.
    public var talkTimer: TalkTimerSettings
    /// Desk KVM Mode settings (opt-in Easy-Switch host switching and presets).
    public var deskKvm: DeskKvmSettings
    /// The hold-to-peek cheat sheet's optional global shortcut.
    public var cheatSheet: CheatSheetSettings
    /// What Home shows: the quick actions and their order.
    public var home: HomeSettings

    public init(version: Int = 1, gate: GateConfig = GateConfig(),
                effects: EffectSettings = EffectSettings(),
                pointerSpeed: PointerSpeedSettings = PointerSpeedSettings(),
                scroll: ScrollSettings = ScrollSettings(),
                bindings: [ButtonBinding], profiles: [BindingProfile] = [],
                deviceSettings: [String: DeviceSettings] = [:],
                deviceOverrides: [String: DeviceOverrides] = [:],
                macros: [PerchMacro]? = nil,
                ring: RingSettings = RingSettings(),
                sharedWheel: SharedWheelSettings = SharedWheelSettings(),
                keystrokes: KeystrokeSettings = KeystrokeSettings(),
                keepAwake: KeepAwakeSettings = KeepAwakeSettings(),
                desktop: DesktopSettings = DesktopSettings(),
                mirror: MirrorSettings = MirrorSettings(),
                audio: AudioSettings = AudioSettings(),
                hyperKey: HyperKeySettings = HyperKeySettings(),
                pointerTools: PointerToolsSettings = PointerToolsSettings(),
                windowTools: WindowToolsSettings = WindowToolsSettings(),
                workspaces: [Workspace] = [],
                scenes: [PerchScene] = [],
                zoomTools: ZoomToolsSettings = ZoomToolsSettings(),
                teleprompter: TeleprompterSettings = TeleprompterSettings(),
                talkTimer: TalkTimerSettings = TalkTimerSettings(),
                deskKvm: DeskKvmSettings = DeskKvmSettings(),
                cheatSheet: CheatSheetSettings = CheatSheetSettings(),
                home: HomeSettings = HomeSettings()) {
        self.home = home
        self.pointerTools = pointerTools
        self.windowTools = windowTools; self.workspaces = workspaces; self.scenes = scenes; self.zoomTools = zoomTools; self.teleprompter = teleprompter; self.talkTimer = talkTimer; self.deskKvm = deskKvm; self.cheatSheet = cheatSheet
        self.keystrokes = keystrokes
        self.keepAwake = keepAwake; self.desktop = desktop; self.mirror = mirror; self.audio = audio; self.hyperKey = hyperKey
        self.ring = ring
        self.sharedWheel = sharedWheel
        self.version = version; self.gate = gate; self.effects = effects
        self.pointerSpeed = pointerSpeed; self.scroll = scroll; self.bindings = bindings
        self.profiles = profiles
        self.deviceSettings = deviceSettings
        self.deviceOverrides = deviceOverrides
        self.macros = macros
    }

    // Files written by earlier versions have no `pointerSpeed`; fall back to defaults
    // rather than rejecting the whole file.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        gate = try c.decode(GateConfig.self, forKey: .gate)
        effects = try c.decode(EffectSettings.self, forKey: .effects)
        pointerSpeed = try c.decodeIfPresent(PointerSpeedSettings.self, forKey: .pointerSpeed) ?? PointerSpeedSettings()
        scroll = try c.decodeIfPresent(ScrollSettings.self, forKey: .scroll) ?? ScrollSettings()
        bindings = try c.decode([ButtonBinding].self, forKey: .bindings)
        profiles = try c.decodeIfPresent([BindingProfile].self, forKey: .profiles) ?? []
        deviceSettings = try c.decodeIfPresent([String: DeviceSettings].self, forKey: .deviceSettings) ?? [:]
        deviceOverrides = try c.decodeIfPresent([String: DeviceOverrides].self, forKey: .deviceOverrides) ?? [:]
        ring = try c.decodeIfPresent(RingSettings.self, forKey: .ring) ?? RingSettings()
        macros = try c.decodeIfPresent([PerchMacro].self, forKey: .macros)
        modifierBindings = (try? c.decodeIfPresent([ModifierBinding].self, forKey: .modifierBindings)) ?? nil
        sharedWheel = try c.decodeIfPresent(SharedWheelSettings.self, forKey: .sharedWheel) ?? SharedWheelSettings()
        keystrokes = try c.decodeIfPresent(KeystrokeSettings.self, forKey: .keystrokes) ?? KeystrokeSettings()
        keepAwake = try c.decodeIfPresent(KeepAwakeSettings.self, forKey: .keepAwake) ?? KeepAwakeSettings()
        desktop = try c.decodeIfPresent(DesktopSettings.self, forKey: .desktop) ?? DesktopSettings()
        mirror = try c.decodeIfPresent(MirrorSettings.self, forKey: .mirror) ?? MirrorSettings()
        audio = (try? c.decodeIfPresent(AudioSettings.self, forKey: .audio)) ?? AudioSettings()
        hyperKey = (try? c.decodeIfPresent(HyperKeySettings.self, forKey: .hyperKey)) ?? HyperKeySettings()
        pointerTools = try c.decodeIfPresent(PointerToolsSettings.self, forKey: .pointerTools) ?? PointerToolsSettings()
        windowTools = (try? c.decodeIfPresent(WindowToolsSettings.self, forKey: .windowTools)) ?? WindowToolsSettings()
        workspaces = (try? c.decodeIfPresent([Workspace].self, forKey: .workspaces)) ?? []
        scenes = (try? c.decodeIfPresent([PerchScene].self, forKey: .scenes)) ?? []
        zoomTools = (try? c.decodeIfPresent(ZoomToolsSettings.self, forKey: .zoomTools)) ?? ZoomToolsSettings()
        teleprompter = (try? c.decodeIfPresent(TeleprompterSettings.self, forKey: .teleprompter)) ?? TeleprompterSettings()
        talkTimer = (try? c.decodeIfPresent(TalkTimerSettings.self, forKey: .talkTimer)) ?? TalkTimerSettings()
        deskKvm = (try? c.decodeIfPresent(DeskKvmSettings.self, forKey: .deskKvm)) ?? DeskKvmSettings()
        cheatSheet = (try? c.decodeIfPresent(CheatSheetSettings.self, forKey: .cheatSheet)) ?? CheatSheetSettings()
        home = (try? c.decodeIfPresent(HomeSettings.self, forKey: .home)) ?? HomeSettings()
    }

    /// Starting point. These assume a HUGE on its own receiver, where Fn1 to Fn3
    /// are bits 5 to 7. Run the probe and adjust to your real buttons.
    public static var `default`: AppConfig {
        AppConfig(bindings: [
            ButtonBinding(Trigger(.hidBit, 5), ActionSpec(.effects),
                    note: "Huge Fn1: hold to show the selected effect"),
            ButtonBinding(Trigger(.hidBit, 6), ActionSpec(.shortcut, keyCode: 126, modifiers: ["control"]),
                    note: "Huge Fn2: Mission Control (Ctrl+Up)"),
        ])
    }

    public func binding(for trigger: Trigger) -> ButtonBinding? {
        bindings.first { $0.trigger == trigger }
    }

    /// macOS mouse button numbers the event tap must swallow for active bindings.
    public var swallowedMouseButtons: Set<Int> {
        Set(bindings.filter { $0.trigger.kind == .hidBit }.map { $0.trigger.value })
    }

    /// Wheel and tilt directions that have a binding, whose native scrolling must be
    /// swallowed so it does not also scroll the page.
    public var boundWheelDirections: Set<WheelDirection> {
        Set(bindings.filter { $0.trigger.kind == .wheel }.compactMap { WheelDirection(rawValue: $0.trigger.value) })
    }

    public var swallowedKeys: Set<Int> {
        Set(bindings.filter { $0.trigger.kind == .key }.map { $0.trigger.value })
    }
}

public enum ConfigStore {
    public static func encode(_ config: AppConfig) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(config)
    }

    public static func decode(_ data: Data) throws -> AppConfig {
        try JSONDecoder().decode(AppConfig.self, from: data)
    }

    /// Load from disk, writing the default file if none exists.
    public static func loadOrCreate(at url: URL) throws -> AppConfig {
        if FileManager.default.fileExists(atPath: url.path) {
            return try decode(Data(contentsOf: url))
        }
        let config = AppConfig.default
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encode(config).write(to: url, options: .atomic)
        return config
    }
}
