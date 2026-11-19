import Foundation

/// Which of the user's mice an event came from. The same hardware button number means
/// different physical buttons on different mice (bit 5 is Fn1 on the HUGE and Button 6 on
/// the IST Pro), so a binding can be limited to one of them.
///
/// The six mice Perch knows by heart are constants (`.istPro` and so on). Any other mouse that
/// is plugged in gets an ID made from its USB vendor and product (`usb-046d-c08b`), and what Perch
/// learned about it lives in `DeviceCatalog`. The ID is a plain string in the config either way.
public struct DeviceKind: RawRepresentable, Hashable, Codable, Sendable {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }

    public static let istPro = DeviceKind("istPro")
    public static let huge = DeviceKind("huge")
    public static let mxMaster3S = DeviceKind("mxMaster3S")
    public static let mxMaster4 = DeviceKind("mxMaster4")
    public static let spotlight1 = DeviceKind("spotlight1")
    public static let spotlight2 = DeviceKind("spotlight2")
    public static let proX2Superstrike = DeviceKind("proX2Superstrike")
    /// The Mac's trackpads (the built-in one and any Magic Trackpad), as one device whose controls are gestures. It is
    /// not a mouse, so it is not in `builtIn` or `allCases`; its ID is `trackpad` in the config file.
    public static let trackpad = DeviceKind("trackpad")

    /// The mice Perch has built-in support for, in the order they are listed.
    public static let builtIn: [DeviceKind] = [.istPro, .huge, .mxMaster3S, .mxMaster4, .spotlight1, .spotlight2, .proX2Superstrike]

    /// Every mouse Perch can show: the built-in ones, then any it has registered.
    public static var allCases: [DeviceKind] { builtIn + DeviceCatalog.shared.registeredKinds }

    public var isBuiltIn: Bool { Self.builtIn.contains(self) || self == .trackpad }

    /// The trackpad: its controls are gestures read from the pad itself, not buttons.
    public var isTrackpad: Bool { self == .trackpad }

    /// What Perch has learned about a mouse it does not know by heart.
    public var traits: DeviceTraits? { isBuiltIn ? nil : DeviceCatalog.shared.traits(for: self) }

    /// The ID for a VIA keyboard (a different thing from the mouse interface the same USB device may also show).
    public static func keyboard(vendorID: Int, productID: Int) -> DeviceKind {
        DeviceKind(String(format: "kbd-%04x-%04x", vendorID, productID))
    }

    /// A keyboard whose keys Perch can remap.
    public var isKeyboard: Bool { rawValue.hasPrefix("kbd-") }

    /// The ID for a mouse seen on USB.
    public static func custom(vendorID: Int, productID: Int) -> DeviceKind {
        DeviceKind(String(format: "usb-%04x-%04x", vendorID, productID))
    }

    /// The ID for a Logitech device known by the name it reports over HID++ (a receiver can hold several
    /// mice, so the receiver's USB ID would not tell them apart).
    public static func custom(logitechName name: String) -> DeviceKind {
        let slug = name.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
            .split(separator: "-", omittingEmptySubsequences: true).joined(separator: "-")
        return DeviceKind("logi-\(slug)")
    }

    public var title: String {
        switch self {
        case .istPro: return "IST Pro"
        case .huge: return "HUGE"
        case .mxMaster3S: return "MX Master 3S"
        case .mxMaster4: return "MX Master 4"
        case .spotlight1: return "Spotlight"
        case .spotlight2: return "Spotlight 2"
        case .proX2Superstrike: return "G PRO X2 Superstrike"
        case .trackpad: return "Trackpad"
        default: return traits?.name ?? rawValue
        }
    }

    /// An ELECOM mouse: the IST Pro and HUGE, or one registered as ELECOM's.
    public var isElecom: Bool {
        if self == .trackpad { return false }
        if isBuiltIn { return self == .istPro || self == .huge }
        return traits?.family == .elecom
    }

    public var isLogitech: Bool {
        if self == .trackpad { return false }
        if isBuiltIn { return self != .istPro && self != .huge }
        return traits?.family == .logitech
    }

    /// Gaming mice and every mouse Perch only learned about from USB send their buttons as ordinary
    /// mouse buttons (no HID++ diverting): Perch reads them from the mouse's own HID interface and
    /// remaps them like the ELECOM buttons.
    public var usesStandardButtons: Bool { self == .proX2Superstrike || (!isBuiltIn && !isKeyboard) }

    /// Whether the device has a scroll wheel.
    public var hasScrollWheel: Bool {
        if self == .trackpad { return false }
        if isBuiltIn { return self != .spotlight1 && self != .spotlight2 }
        return traits?.hasScrollWheel ?? true
    }

    /// Whether the mouse can reverse its own wheel, so Perch does not have to.
    public var reversesWheelInHardware: Bool { self == .mxMaster3S || self == .mxMaster4 }

    /// A trackball: the ball can scroll, and Perch has a scroll mode for it.
    public var isTrackball: Bool {
        if isBuiltIn { return self == .istPro || self == .huge }
        // The ball of a keyboard (the Keyball61) is one whatever its registered details say.
        return (traits?.isTrackball ?? false) || LinkedDevices.keyboard(of: self) != nil
    }

    /// A Logitech device by the name it reports over HID++.
    public static func from(logitechName name: String) -> DeviceKind? {
        let n = name.lowercased()
        if n.contains("mx master 4") { return .mxMaster4 }
        if n.contains("mx master 3s") { return .mxMaster3S }
        if n.contains("superstrike") { return .proX2Superstrike }
        if n.contains("spotlight 2") { return .spotlight2 }
        if n.contains("spotlight") { return .spotlight1 }
        return nil
    }

    /// The IST Pro reaches the Mac through the Bridge G1000 dongle (or directly); the HUGE
    /// has its own receiver or cable.
    /// A Logitech device by the model ID it reports (0x0003 function 0). The same over a receiver and over Bluetooth,
    /// so it is the better key; a receiver's own product ID (0xC548 and so on) never names a mouse.
    public static func from(logitechModelID id: Int) -> DeviceKind? {
        switch id {
        case 0xB042, 0xB048: return .mxMaster4
        case 0xB034: return .mxMaster3S
        default: return nil
        }
    }

    /// Which kind a Logitech device is: its model ID first, then a built-in model by name, then one registered under the
    /// name it reports. A built-in model is never shadowed by a registered one.
    public static func resolveLogitech(modelID: Int?, name: String, isRegistered: (DeviceKind) -> Bool) -> DeviceKind? {
        if let modelID, let known = from(logitechModelID: modelID) { return known }
        if let known = from(logitechName: name) { return known }
        let custom = custom(logitechName: name)
        return isRegistered(custom) ? custom : nil
    }

    public static func from(productID: Int) -> DeviceKind? {
        switch productID {
        case 0x01A9, 0x018A: return .istPro
        case 0x010C, 0x010D, 0x011C, 0x019B: return .huge
        default: return nil
        }
    }

    public init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

/// Where a set of bindings applies: any device or one, in any app or one (by bundle ID).
public struct BindingScope: Hashable, Codable, Sendable {
    public var device: DeviceKind?
    public var app: String?

    public init(device: DeviceKind? = nil, app: String? = nil) {
        self.device = device
        self.app = app
    }

    /// Applies everywhere. Its bindings are the file's top-level `bindings`.
    public static let everything = BindingScope()
    public var isEverything: Bool { device == nil && app == nil }
}

/// Bindings that apply only in a narrower scope. They override the more general ones, one
/// control at a time, so a profile only needs to hold what is different.
public struct BindingProfile: Codable, Equatable, Sendable {
    public var device: DeviceKind?
    /// Bundle identifier of the app this applies to while it is in front.
    public var app: String?
    /// Display name for `app`, kept so the file and the settings window stay readable.
    public var appName: String?
    public var bindings: [ButtonBinding]

    public init(device: DeviceKind? = nil, app: String? = nil, appName: String? = nil, bindings: [ButtonBinding] = []) {
        self.device = device; self.app = app; self.appName = appName; self.bindings = bindings
    }

    public var scope: BindingScope { BindingScope(device: device, app: app) }
}

/// The bindings in force for one device in one app, merged and ready for lookups on the
/// hot path (the event tap asks several times per mouse movement).
public struct ResolvedBindings: Sendable {
    public private(set) var byTrigger: [Trigger: ButtonBinding] = [:]

    public init(byTrigger: [Trigger: ButtonBinding] = [:]) { self.byTrigger = byTrigger }

    public func binding(for trigger: Trigger) -> ButtonBinding? { byTrigger[trigger] }

    /// macOS mouse button numbers the event tap must swallow.
    public var swallowedMouseButtons: Set<Int> {
        Set(byTrigger.keys.filter { $0.kind == .hidBit }.map(\.value))
    }

    /// Wheel and tilt directions that have a binding, whose native scrolling is swallowed.
    public var boundWheelDirections: Set<WheelDirection> {
        Set(byTrigger.keys.filter { $0.kind == .wheel }.compactMap { WheelDirection(rawValue: $0.value) })
    }

    public var swallowedKeys: Set<Int> {
        Set(byTrigger.keys.filter { $0.kind == .key }.map(\.value))
    }

    fileprivate mutating func overlay(_ bindings: [ButtonBinding]) {
        for b in bindings {
            // "Passthrough" means: leave this control alone here, even though a more general
            // scope remaps it.
            if b.action.kind == .passthrough { byTrigger.removeValue(forKey: b.trigger) }
            else { byTrigger[b.trigger] = b }
        }
    }
}

public extension AppConfig {
    /// Most specific first: device and app together, the app on any device, the device in
    /// any app, then everything. An app's profile beats a device's.
    func scopeChain(_ scope: BindingScope) -> [BindingScope] {
        var chain: [BindingScope] = []
        if scope.device != nil, scope.app != nil { chain.append(scope) }
        if let app = scope.app { chain.append(BindingScope(app: app)) }
        if let device = scope.device { chain.append(BindingScope(device: device)) }
        chain.append(.everything)
        return chain
    }

    /// The bindings stored for exactly this scope, with no inheritance.
    func ownBindings(in scope: BindingScope) -> [ButtonBinding] {
        if scope.isEverything { return bindings }
        return profiles.first { $0.scope == scope }?.bindings ?? []
    }

    /// Replace the bindings stored for exactly this scope. A device-only profile with
    /// nothing in it is dropped; an app profile is kept so the app stays in the list.
    mutating func setOwnBindings(_ list: [ButtonBinding], in scope: BindingScope, appName: String? = nil) {
        if scope.isEverything { bindings = list; return }
        if let i = profiles.firstIndex(where: { $0.scope == scope }) {
            profiles[i].bindings = list
            if let appName { profiles[i].appName = appName }
            if list.isEmpty, scope.app == nil { profiles.remove(at: i) }
        } else if !list.isEmpty || scope.app != nil {
            profiles.append(BindingProfile(device: scope.device, app: scope.app, appName: appName, bindings: list))
        }
    }

    /// The scope whose own binding decides `trigger` when looking from `scope`, or nil if
    /// no scope has one (the control keeps its hardware default).
    func bindingSource(for trigger: Trigger, in scope: BindingScope) -> BindingScope? {
        scopeChain(scope).first { s in ownBindings(in: s).contains { $0.trigger == trigger } }
    }

    /// The binding in force for `trigger` as seen from `scope`. A passthrough reads as none.
    func effectiveBinding(for trigger: Trigger, in scope: BindingScope) -> ButtonBinding? {
        guard let source = bindingSource(for: trigger, in: scope),
              let b = ownBindings(in: source).first(where: { $0.trigger == trigger }),
              b.action.kind != .passthrough else { return nil }
        return b
    }

    /// What `trigger` would do if `scope` had no binding of its own for it.
    func inheritedBinding(for trigger: Trigger, in scope: BindingScope) -> ButtonBinding? {
        guard !scope.isEverything else { return nil }
        let parent = scopeChain(scope).dropFirst()
        for s in parent {
            if let b = ownBindings(in: s).first(where: { $0.trigger == trigger }) {
                return b.action.kind == .passthrough ? nil : b
            }
        }
        return nil
    }

    /// Everything in force for `device` while `app` is in front.
    func resolved(device: DeviceKind?, app: String?) -> ResolvedBindings {
        var result = ResolvedBindings()
        for s in scopeChain(BindingScope(device: device, app: app)).reversed() {
            result.overlay(ownBindings(in: s))
        }
        return result
    }
}

public extension AppConfig {
    /// The file format that has a profile for every device (version 2). Earlier files kept one
    /// shared set of bindings for "all mice", but no two mice share a button layout, so that set
    /// moves into the ELECOM mice's own profiles, which keeps what each does exactly as it was.
    /// A profile that already exists wins over what is moved in.
    func migratedToPerDevice() -> AppConfig {
        guard version < 2 else { return self }
        var c = self
        c.version = 2
        let elecom: [DeviceKind] = [.istPro, .huge]

        func merge(_ bindings: [ButtonBinding], device: DeviceKind, app: String?, appName: String?) {
            guard !bindings.isEmpty else { return }
            let scope = BindingScope(device: device, app: app)
            var own = c.ownBindings(in: scope)
            for b in bindings where !own.contains(where: { $0.trigger == b.trigger }) { own.append(b) }
            c.setOwnBindings(own, in: scope, appName: appName)
        }

        let shared = c.bindings.filter { $0.trigger.kind != .control }
        for kind in elecom { merge(shared, device: kind, app: nil, appName: nil) }
        c.bindings = c.bindings.filter { $0.trigger.kind == .control }

        for p in c.profiles where p.device == nil {
            let own = p.bindings.filter { $0.trigger.kind != .control }
            for kind in elecom { merge(own, device: kind, app: p.app, appName: p.appName) }
        }
        c.profiles.removeAll { $0.device == nil }
        return c
    }
}
