import Foundation

// The hold-to-peek cheat sheet: what each control does in the app in front, the Actions Rings, and the keyboard's layers.
// This file only decides what is on the sheet, so it can be tested. The app reads the devices and draws the panel.

/// The optional global shortcut that shows the sheet while it is held. Unset by default.
public struct CheatSheetSettings: Codable, Equatable, Sendable {
    public var keyCode: Int?
    public var modifiers: [String]

    public init(keyCode: Int? = nil, modifiers: [String] = []) { self.keyCode = keyCode; self.modifiers = modifiers }

    private enum CodingKeys: String, CodingKey { case keyCode, modifiers }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        keyCode = (try? c.decodeIfPresent(Int.self, forKey: .keyCode)) ?? nil
        modifiers = (try? c.decodeIfPresent([String].self, forKey: .modifiers)) ?? []
    }
}

public struct CheatSheetDevice: Equatable, Sendable {
    public struct Control: Equatable, Sendable {
        public var trigger: Trigger
        public var name: String
        public init(_ trigger: Trigger, _ name: String) { self.trigger = trigger; self.name = name }
    }
    public var kind: DeviceKind
    public var title: String
    public var controls: [Control]
    public init(kind: DeviceKind, title: String, controls: [Control]) { self.kind = kind; self.title = title; self.controls = controls }
}

public struct CheatSheetRow: Equatable, Sendable {
    public var control: String
    public var action: String
    /// This app has its own setting for the control; otherwise it is the same as everywhere.
    public var fromApp: Bool
    public init(control: String, action: String, fromApp: Bool) { self.control = control; self.action = action; self.fromApp = fromApp }
}

public struct CheatSheetRing: Equatable, Sendable {
    public var control: String
    /// The bubbles clockwise from the top; "" is an empty one.
    public var slots: [String]
    public var fromApp: Bool
    public init(control: String, slots: [String], fromApp: Bool) { self.control = control; self.slots = slots; self.fromApp = fromApp }
}

public struct CheatSheetSection: Equatable, Sendable {
    public var title: String
    public var rows: [CheatSheetRow]
    public var rings: [CheatSheetRing]
}

/// One key as drawn: its centre and size in key units, turned `r` degrees about that centre.
public struct CheatSheetKey: Equatable, Sendable {
    public var cx, cy, w, h, r: Double
    public var label: String
    public init(cx: Double, cy: Double, w: Double, h: Double, r: Double = 0, label: String) {
        self.cx = cx; self.cy = cy; self.w = w; self.h = h; self.r = r; self.label = label
    }
    /// Half the width and height of the box the turned key fills.
    public var reach: (x: Double, y: Double) {
        let a = r * .pi / 180
        return ((abs(w * cos(a)) + abs(h * sin(a))) / 2, (abs(w * sin(a)) + abs(h * cos(a))) / 2)
    }
}

/// Where a key is in the keyboard's definition: top left and size in key units, turned `r` degrees about (`rx`, `ry`).
public struct CheatSheetKeyPlace: Equatable, Sendable {
    public var x, y, w, h, r, rx, ry: Double
    public var row, col: Int
    public init(x: Double, y: Double, w: Double = 1, h: Double = 1, r: Double = 0, rx: Double = 0, ry: Double = 0, row: Int, col: Int) {
        self.x = x; self.y = y; self.w = w; self.h = h; self.r = r; self.rx = rx; self.ry = ry; self.row = row; self.col = col
    }
}

public struct CheatSheetLayer: Equatable, Sendable {
    public var index: Int
    public var keys: [CheatSheetKey]
}

public enum CheatSheet {
    public static let maxLayers = 4

    /// One section for each device, holding only the controls that do something other than their normal job.
    public static func sections(config: AppConfig, app: String?, devices: [CheatSheetDevice]) -> [CheatSheetSection] {
        devices.compactMap { device in
            let scope = BindingScope(device: device.kind, app: app)
            let resolved = config.resolved(device: device.kind, app: app)
            var section = CheatSheetSection(title: device.title, rows: [], rings: [])
            for control in device.controls {
                let fromApp = config.bindingSource(for: control.trigger, in: scope)?.app != nil
                guard let binding = resolved.binding(for: control.trigger) else {
                    // The app turns off what the control does elsewhere: worth saying.
                    if fromApp { section.rows.append(CheatSheetRow(control: control.name, action: "Normal action", fromApp: true)) }
                    continue
                }
                if binding.action.kind == .ring {
                    let ring = binding.action.ring ?? .optionsPlusDefaults
                    section.rings.append(CheatSheetRing(control: control.name, slots: ring.slots.map { $0.kind == .none ? "" : describe($0, config: config) }, fromApp: fromApp))
                } else {
                    section.rows.append(CheatSheetRow(control: control.name, action: describe(binding.action, config: config), fromApp: fromApp))
                }
            }
            return section.rows.isEmpty && section.rings.isEmpty ? nil : section
        }
    }

    /// What an action does, in a few words. Typed text and shell commands are never repeated: they can hold secrets.
    public static func describe(_ action: ActionSpec, config: AppConfig) -> String {
        switch action.kind {
        case .typeText: return "Type text"
        case .shell: return "Run a command"
        case .macro:
            if case .found(let macro) = config.resolveMacro(action) { return "Macro: \(macro.name)" }
            return "Macro"
        default: break
        }
        var action = action.translatedForMac          // a Windows shortcut reads like the same one recorded here
        if action.kind == .shortcut, action.keyCode != nil { action.target = nil }
        if let entry = ActionCatalog.entries.first(where: { $0.spec == action }) { return entry.title }
        switch action.kind {
        case .shortcut: return MacChord.describe(keyCode: action.keyCode, modifiers: action.modifiers) ?? "Keyboard shortcut"
        case .effects: return "Highlighter / magnifier"
        case .pointerSpeed: return "Slow pointer"
        case .scrollMode: return "Scroll mode"
        case .gesture: return "Gesture button"
        case .press: return "Short and long press"
        case .haptic: return "Haptic pulse"
        default: return SnapshotDiff.describe(action)
        }
    }

    /// The keyboard's layers: the base layer, then each layer that changes anything. `label` gives a key's cap; a see-through or empty key has none.
    public static func layers(count: Int, keys: [CheatSheetKeyPlace], label: (_ layer: Int, _ row: Int, _ col: Int) -> String) -> [CheatSheetLayer] {
        var out: [CheatSheetLayer] = []
        for layer in 0..<max(0, count) where out.count < maxLayers {
            var used = false
            let drawn = keys.map { k -> CheatSheetKey in
                var text = label(layer, k.row, k.col)
                if text == "▽" { text = "" }
                if !text.isEmpty { used = true }
                let a = k.r * .pi / 180, dx = k.x + k.w / 2 - k.rx, dy = k.y + k.h / 2 - k.ry
                let cx = k.r == 0 ? k.x + k.w / 2 : k.rx + dx * cos(a) - dy * sin(a)
                let cy = k.r == 0 ? k.y + k.h / 2 : k.ry + dx * sin(a) + dy * cos(a)
                return CheatSheetKey(cx: cx, cy: cy, w: k.w, h: k.h, r: k.r, label: text)
            }
            if layer == 0 || used { out.append(CheatSheetLayer(index: layer, keys: drawn)) }
        }
        return out
    }
}
