import AppKit
import RemapperCore
import SwiftUI

/// The settings window's view of the configuration. Every edit is pushed to the
/// engine immediately (so changes take effect as you drag a slider) and saved to
/// disk shortly afterwards.
final class SettingsStore: ObservableObject {
    @Published var config: AppConfig {
        didSet { if config != oldValue { onChange?(config); onConfigDidChange?(oldValue, config) } }
    }
    var onChange: ((AppConfig) -> Void)?
    /// A second observer with the old value too, for the automation API (config revision and events); `onChange` belongs to the app.
    var onConfigDidChange: ((AppConfig, AppConfig) -> Void)?

    @Published var deviceSummary = "No ELECOM device found"
    /// The known mice that are connected to this Mac right now.
    @Published var connectedDevices: Set<DeviceKind> = [] {
        didSet { chooseFirstDeviceIfNeeded() }
    }
    /// A trackpad is attached to this Mac, and Perch is reading it. Both are set by `TrackpadService`.
    @Published var trackpadPresent = false
    @Published var trackpadWatching = false

    /// Whether a device is connected. The trackpad is built in, so it counts when the Mac has one, and a keyboard with a
    /// trackball when either half is found.
    func isConnected(_ kind: DeviceKind) -> Bool {
        kind.isTrackpad ? trackpadPresent : LinkedDevices.isConnected(kind, among: connectedDevices)
    }

    /// Every mouse on the Mac that Perch could manage, found from USB (registered or not).
    @Published var detectedMice: [DetectedMouse] = []
    /// Bumps whenever a mouse is registered, changed or forgotten, so views that read `DeviceCatalog` redraw.
    @Published var registryRevision = 0
    /// Mice the person said "not now" to this session.
    @Published var dismissedMice: Set<DeviceKind> = []
    /// Called after the registered mice change, so input watchers can follow.
    var onRegistryChanged: (() -> Void)?

    /// Mice that are plugged in but not set up yet: they show as a quiet card on Home.
    var pendingMice: [DetectedMouse] {
        _ = registryRevision
        let ignored = DeviceCatalog.shared.ignored
        return detectedMice.filter { DeviceCatalog.shared.traits(for: $0.kind) == nil && !dismissedMice.contains($0.kind) && !ignored.contains($0.kind) }
    }

    /// A VIA keyboard was found: remember it so it stays on Home. A name nobody chose (its shouty USB name) is tidied.
    func registerKeyboard(_ kind: DeviceKind, traits: DeviceTraits) {
        if let existing = DeviceCatalog.shared.traits(for: kind), existing.vendorID == traits.vendorID, existing.family == .keyboard {
            guard VIADefinition.looksUnchosen(existing.name), existing.name != traits.name else { return }
            var renamed = existing
            renamed.name = traits.name
            DeviceCatalog.shared.register(renamed, as: kind)
            registryChanged()
            return
        }
        DeviceCatalog.shared.register(traits, as: kind)
        registryChanged()
    }

    /// A keyboard with mouse keys also shows up as a mouse. Once it is known to be a keyboard, an earlier "Ignore" for
    /// its mouse side is no longer needed.
    func forgetIgnoredKeyboards(ids: Set<String>) {
        var changed = false
        for kind in DeviceCatalog.shared.ignored where kind.rawValue.hasPrefix("usb-") && ids.contains(String(kind.rawValue.dropFirst(4))) {
            DeviceCatalog.shared.unignore(kind); changed = true
        }
        if changed { DeviceRegistryStore.save(); registryRevision += 1 }
    }

    /// Never offers this one again (it is not a mouse Perch should manage).
    func ignore(_ mouse: DetectedMouse) {
        DeviceCatalog.shared.ignore(mouse.kind)
        registryChanged()
    }

    var ignoredCount: Int { _ = registryRevision; return DeviceCatalog.shared.ignored.count }

    func showIgnoredAgain() {
        DeviceCatalog.shared.clearIgnored()
        registryChanged()
    }

    /// Sets a detected mouse up as a device of its own. Returns its ID.
    @discardableResult
    func register(_ mouse: DetectedMouse, name: String? = nil) -> DeviceKind {
        var traits = mouse.traits
        if let name, !name.trimmingCharacters(in: .whitespaces).isEmpty { traits.name = name }
        let kind = mouse.kind
        DeviceCatalog.shared.register(traits, as: kind)
        registryChanged()
        return kind
    }

    /// Changes what is known about a registered mouse (name, photo, button names).
    func update(_ kind: DeviceKind, _ change: (inout DeviceTraits) -> Void) {
        guard var traits = DeviceCatalog.shared.traits(for: kind) else { return }
        change(&traits)
        DeviceCatalog.shared.register(traits, as: kind)
        registryChanged()
    }

    /// Removes a registered mouse and everything saved for it. It shows up as new again if still plugged in.
    func forget(_ kind: DeviceKind) {
        guard !kind.isBuiltIn else { return }
        DeviceRegistryStore.removePhoto(named: kind.traits?.photo)
        DeviceCatalog.shared.forget(kind)
        config.deviceSettings[kind.rawValue] = nil
        config.deviceOverrides[kind.rawValue] = nil
        config.profiles.removeAll { $0.device == kind }
        dismissedMice.remove(kind)
        registryChanged()
    }

    private func registryChanged() {
        DeviceRegistryStore.save()
        registryRevision += 1
        onRegistryChanged?()
    }

    /// The device being edited now comes from which device's workspace is open, so the old
    /// "move to the first connected mouse" behaviour is off.
    private var chosenFirstDevice = true

    /// Every device has its own buttons, so there is no "all devices" choice: the page is always
    /// for one device. If the one it opened on is not connected but another is, it moves to the
    /// first connected one, once. After that the choice is yours.
    private func chooseFirstDeviceIfNeeded() {
        guard !chosenFirstDevice, !connectedDevices.isEmpty else { return }
        chosenFirstDevice = true
        if let current = scope.device, connectedDevices.contains(current) { return }
        if let first = DeviceKind.allCases.first(where: { !$0.isKeyboard && connectedDevices.contains($0) }) { scope.device = first }
    }

    /// The devices to show on the Devices page: the ones connected, and any with settings or buttons of their own. A
    /// keyboard's trackball is part of its card, so it is listed alone only when the keyboard is not.
    var knownDevices: [DeviceKind] {
        LinkedDevices.homeDevices(DeviceKind.allCases.filter { kind in
            connectedDevices.contains(kind) || kind.isKeyboard || !config.deviceSettings(for: kind).isEmpty
                || config.profiles.contains { $0.device == kind && !$0.bindings.isEmpty }
        }) + [.trackpad]     // built in, so always listed, with its own status
    }

    /// Which Logitech program also manages this device: decided by the mouse's onboard profiles (0x8100), which are only known
    /// once it has reported its features (nil until then), never by how many standard buttons it has.
    func logitechManager(for kind: DeviceKind) -> LogitechManager? {
        LogitechManager.of(isLogitech: kind.isLogitech, hasOnboardProfiles: logitechStatuses.first { $0.kind == kind }?.hasOnboardProfiles)
    }

    /// Whether any listed device is managed by this program.
    func anyDevice(managedBy manager: LogitechManager) -> Bool {
        knownDevices.contains { logitechManager(for: $0) == manager }
    }

    /// The mice the Mouse menu offers: the ones connected, plus the one being edited, so the
    /// menu never shows a choice that is not on the list.
    var offeredDevices: [DeviceKind] {
        DeviceKind.allCases.filter { !$0.isKeyboard && (connectedDevices.contains($0) || $0 == scope.device) }
    }

    /// Which mouse and app the Buttons page is editing. Everything the page shows and every
    /// edit it makes is for this scope; a narrower scope only stores what differs.
    /// Only changed by the screenshot test flags.
    static var initialScope = BindingScope(device: .istPro)
    /// Set when a test flag chose the scope, so it is not moved to a connected device.
    static var initialScopeForced = false
    @Published var scope = SettingsStore.initialScope

    /// The picture and pins for the chosen device.
    var layout: DeviceLayout { DeviceLayout.layout(for: scope.device) }

    /// The line under the device's name: what the Mac can see of it.
    @Published var logitechSummaries: [String] = []
    @Published var logitechStatuses: [LogitechDeviceStatus] = []
    /// Logi Options+'s background agent is running. It also takes over the same buttons, so
    /// both it and Perch would act on a press.
    @Published var optionsPlusRunning = false
    @Published var gHubRunning = false
    /// ELECOM Mouse Assistant is running: it also takes the ELECOM mouse's buttons.
    @Published var mouseAssistantRunning = false
    @Published var elecomStatus = ElecomStatus()
    /// Asks the Buttons page to confirm removing the chosen app's profile (the menu lives in the toolbar).
    var headerSummary: String {
        guard let kind = scope.device else { return deviceSummary }
        if !kind.isLogitech {
            guard connectedDevices.contains(kind) else { return "Not connected" }
            if !kind.isBuiltIn { return "Connected" }     // the ELECOM summary is about ELECOM's own devices
            return deviceSummary == "No ELECOM device found" ? "Connected" : deviceSummary
        }
        if let line = logitechSummaries.first(where: { $0.hasPrefix(kind.title) }) { return "Connected: \(line)" }
        return connectedDevices.contains(kind) ? "Connected" : "Not connected. Press a button to wake it, or plug in its receiver."
    }

    /// A two-way binding to the row for any control (button, wheel or tilt), in the chosen scope.
    func row(for trigger: Trigger) -> Binding<ButtonRow> {
        Binding(get: { self.config.row(for: trigger, in: self.scope) },
                set: { self.config.setRow($0, for: trigger, in: self.scope) })
    }

    /// A readable name for a scope, for "inherited from ..." captions.
    func name(of scope: BindingScope) -> String {
        switch (scope.device, scope.app) {
        case (nil, nil): return "Everywhere"
        case (let d?, nil): return "the \(d.title)"
        case (nil, let a?): return appName(a)
        case (let d?, let a?): return "\(appName(a)) on the \(d.title)"
        }
    }

    func appName(_ bundleID: String) -> String {
        config.profiles.first { $0.app == bundleID && $0.appName != nil }?.appName
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
                .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
            ?? bundleID
    }

    /// Apps that have a profile, in the order they were added.
    var profiledApps: [(id: String, name: String)] {
        var seen = Set<String>()
        return config.profiles.compactMap { p in
            guard let id = p.app, seen.insert(id).inserted else { return nil }
            return (id, appName(id))
        }
    }

    func addApp(id: String, name: String) {
        if !config.profiles.contains(where: { $0.app == id }) {
            config.setOwnBindings([], in: BindingScope(app: id), appName: name)
        }
        scope.app = id
    }

    func removeAppProfiles(_ id: String) {
        config.profiles.removeAll { $0.app == id }
        scope.app = nil
    }

    init(config: AppConfig) {
        self.config = config
    }

    /// A two-way binding to the settings-window row for button `bit`.
    func row(bit: Int) -> Binding<ButtonRow> {
        Binding(get: { self.config.row(forBit: bit) },
                set: { self.config.setRow($0, forBit: bit) })
    }

    /// Bindings to one mouse's own effect, slow-pointer, scroll-mode and timing settings. The first
    /// change gives the mouse its own copy; until then it shows the shared ones.
    func effects<T>(_ device: DeviceKind?, _ keyPath: WritableKeyPath<EffectSettings, T>) -> Binding<T> {
        Binding(get: { self.config.effects(for: device)[keyPath: keyPath] },
                set: { v in self.config.updateEffects(for: device) { $0[keyPath: keyPath] = v } })
    }

    func pointerSpeed<T>(_ device: DeviceKind?, _ keyPath: WritableKeyPath<PointerSpeedSettings, T>) -> Binding<T> {
        Binding(get: { self.config.pointerSpeed(for: device)[keyPath: keyPath] },
                set: { v in self.config.updatePointerSpeed(for: device) { $0[keyPath: keyPath] = v } })
    }

    func scroll<T>(_ device: DeviceKind?, _ keyPath: WritableKeyPath<ScrollSettings, T>) -> Binding<T> {
        Binding(get: { self.config.scroll(for: device)[keyPath: keyPath] },
                set: { v in self.config.updateScroll(for: device) { $0[keyPath: keyPath] = v } })
    }

    func gate<T>(_ device: DeviceKind?, _ keyPath: WritableKeyPath<GateConfig, T>) -> Binding<T> {
        Binding(get: { self.config.gate(for: device)[keyPath: keyPath] },
                set: { v in self.config.updateGate(for: device) { $0[keyPath: keyPath] = v } })
    }

    /// A two-way binding to any part of the config.
    func bind<T>(_ keyPath: WritableKeyPath<AppConfig, T>) -> Binding<T> {
        Binding(get: { self.config[keyPath: keyPath] },
                set: { self.config[keyPath: keyPath] = $0 })
    }
}

extension RGBA {
    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: 1) }

    /// Take the colour's RGB and keep this value's alpha (alpha is edited separately
    /// as "dim strength").
    func withColor(_ color: Color) -> RGBA {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .black
        return RGBA(Double(ns.redComponent), Double(ns.greenComponent), Double(ns.blueComponent), a)
    }
}
