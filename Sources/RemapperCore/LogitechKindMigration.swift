import Foundation

/// Moves a Logitech mouse that was registered by the name it reports (`logi-mx-master-4`) onto the built-in kind that now
/// identifies it by model ID. The built-in kind always wins over a registered one (`DeviceKind.resolveLogitech`), so without this
/// the old record's settings and bindings would sit in the file doing nothing.
///
/// Pure and safe to run again: nothing is guessed, values already on the built-in kind win, and every binding that is not carried
/// across is reported (`dropped`, `unmapped`) so the app can log it and name it. The app keeps the photo file and forgets the
/// registry entry; `undo` puts the three config slices back exactly.
public enum LogitechKindMigration {
    public struct Rule: Sendable {
        public let from: DeviceKind
        public let to: DeviceKind
        /// Button numbers the generic record used (bit 0 is button 1) and the HID++ control each one is on the built-in kind.
        public let hidBitToControl: [Int: Int]
    }

    /// The MX Master 4: buttons 3, 4 and 5 (middle, back, forward) are its controls 0x52, 0x53 and 0x56. Buttons 1 and 2 (left and
    /// right click) are never remapped on a built-in Logitech mouse, so they are dropped; anything above 5 has no known control.
    public static let rules: [Rule] = [
        Rule(from: DeviceKind("logi-mx-master-4"), to: .mxMaster4, hidBitToControl: [2: 0x52, 3: 0x53, 4: 0x56]),
    ]

    public struct Outcome: Equatable, Sendable {
        public var config: AppConfig
        /// The profiles, device settings and overrides as they were before, for Undo.
        public var undo: ConfigUndo
        /// Registry entries to forget (their photo files are kept).
        public var forget: [DeviceKind]
        /// Bindings left out on purpose: left and right click (hidBit 0 and 1), and any binding that lost to one the built-in kind
        /// already had for the same control. By scope.
        public var dropped: [String]
        /// Buttons with no known control on the built-in kind (hidBit 5 and above), left out rather than guessed. By scope.
        public var unmapped: [String]
    }

    /// Nil when no rule's `from` is registered as a Logitech mouse, so there is nothing to do. A rule whose `from` is in `declined`
    /// (the person undid that move once) is skipped for good.
    public static func migrate(_ config: AppConfig, registered: [DeviceKind: DeviceTraits], declined: Set<DeviceKind> = []) -> Outcome? {
        let due = rules.filter { registered[$0.from]?.family == .logitech && !declined.contains($0.from) }
        guard !due.isEmpty else { return nil }
        var out = Outcome(config: config, undo: ConfigUndo.capture([.profiles, .deviceSettings, .deviceOverrides], from: config),
                          forget: [], dropped: [], unmapped: [])
        for rule in due {
            apply(rule, traits: registered[rule.from], to: &out)
            out.forget.append(rule.from)
        }
        return out
    }

    /// The toast shown after the move. It names every button that was not moved because it has no control on the new kind.
    public static func toastText(for outcome: Outcome) -> String {
        let base = "MX Master 4 settings moved to the built-in model"
        guard !outcome.unmapped.isEmpty else { return base }
        return base + ". Not moved: " + outcome.unmapped.joined(separator: "; ")
    }

    // MARK: The move

    private static func apply(_ rule: Rule, traits: DeviceTraits?, to out: inout Outcome) {
        let from = rule.from.rawValue, to = rule.to.rawValue

        if var moving = out.config.deviceSettings.removeValue(forKey: from) {
            moving.runOnMouse = nil      // a gaming-mouse switch; the MX Master 4 has no onboard mode to run
            let merged = fill(out.config.deviceSettings[to], from: moving)
            if merged.isEmpty { out.config.deviceSettings[to] = nil } else { out.config.deviceSettings[to] = merged }
        }
        if let moving = out.config.deviceOverrides.removeValue(forKey: from) {
            let merged = fill(out.config.deviceOverrides[to], from: moving)
            if merged.isEmpty { out.config.deviceOverrides[to] = nil } else { out.config.deviceOverrides[to] = merged }
        }

        let moving = out.config.profiles.filter { $0.device == rule.from }
        guard !moving.isEmpty else { return }
        var profiles = out.config.profiles.filter { $0.device != rule.from }
        for source in moving {
            let scope = source.app == nil ? "all apps" : (source.appName ?? source.app ?? "")
            func label(_ bit: Int) -> String { "\((traits ?? fallbackTraits).buttonName(bit + 1)) (hidBit-\(bit)) in \(scope)" }
            let index = profiles.firstIndex { $0.device == rule.to && $0.app == source.app }
            var target = index.map { profiles[$0] } ?? BindingProfile(device: rule.to, app: source.app, appName: source.appName)
            var taken = Set(target.bindings.map(\.trigger))
            for var binding in source.bindings {
                let original = binding.trigger
                if binding.trigger.kind == .hidBit {
                    let bit = binding.trigger.value
                    if bit == 0 || bit == 1 { out.dropped.append(label(bit)); continue }
                    guard let control = rule.hidBitToControl[bit] else { out.unmapped.append(label(bit)); continue }
                    binding.trigger = Trigger(.control, control)
                }
                guard !taken.contains(binding.trigger) else {
                    let what = binding.trigger.kind == .control ? String(format: "control 0x%02X", binding.trigger.value) : "\(binding.trigger.kind.rawValue)-\(binding.trigger.value)"
                    let name = original.kind == .hidBit ? label(original.value) : "\(what) in \(scope)"
                    out.dropped.append("\(name): the MX Master 4 already has a binding for \(what)")
                    continue
                }
                taken.insert(binding.trigger)
                target.bindings.append(binding)
            }
            if let index { profiles[index] = target } else if !target.bindings.isEmpty { profiles.append(target) }
        }
        out.config.profiles = profiles
    }

    private static let fallbackTraits = DeviceTraits(name: "", vendorID: 0, productID: 0, family: .logitech)

    /// `target` with every field it leaves unset taken from `source`: one field at a time, values already on the target win. Done
    /// through the JSON form so a field added later is carried across too. Unset optionals are left out of the JSON by Codable.
    static func fill<T: Codable>(_ target: T?, from source: T) -> T {
        guard let target else { return source }
        let encoder = JSONEncoder()
        guard let targetData = try? encoder.encode(target), let sourceData = try? encoder.encode(source),
              let t = try? JSONSerialization.jsonObject(with: targetData) as? [String: Any],
              let s = try? JSONSerialization.jsonObject(with: sourceData) as? [String: Any],
              let mergedData = try? JSONSerialization.data(withJSONObject: s.merging(t) { _, own in own }),
              let merged = try? JSONDecoder().decode(T.self, from: mergedData) else { return target }
        return merged
    }
}
