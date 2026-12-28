import Foundation

// Home: which quick actions the Home page shows, and the words it builds from the live state. No system calls here, so all of it is
// tested. The model is shared with Windows (JSON item `global/home`), so it reads tolerantly and keeps ids it does not know. The design
// is in docs/home-design.md.

/// What the person chose for Home. Today that is the ordered list of quick action ids.
public struct HomeSettings: Codable, Equatable, Sendable {
    /// The ids of the quick actions, in the order shown. Ids this build does not know are kept (another version or platform may) but not shown.
    public var quickActions: [String]

    public static let defaultQuickActions = ["keep-awake", "focus-dim", "hide-desktop", "mirror", "keystrokes", "cursor-ring", "cursor-wrap", "auto-hide-cursor"]

    public init(quickActions: [String] = HomeSettings.defaultQuickActions) { self.quickActions = quickActions }

    private enum CodingKeys: String, CodingKey { case quickActions }

    /// A missing or odd list is the usual set; an odd entry in a good list is dropped and the rest kept; repeats are dropped.
    public init(from decoder: Decoder) throws {
        guard let c = try? decoder.container(keyedBy: CodingKeys.self), var list = try? c.nestedUnkeyedContainer(forKey: .quickActions) else {
            quickActions = HomeSettings.defaultQuickActions; return
        }
        var out: [String] = []
        while !list.isAtEnd {
            if let id = try? list.decode(String.self) { if !out.contains(id) { out.append(id) } } else { _ = try? list.decode(JSONValue.self) }
        }
        quickActions = out
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(quickActions, forKey: .quickActions)
    }

    /// The ids to show now: the known ones, in order, and a workspace's, scene's or Desk KVM preset's tile only while it still exists.
    public func shown(workspaces: [Workspace], scenes: [PerchScene] = [], deskKvmPresets: [DeskKvmPreset] = []) -> [String] {
        quickActions.filter { HomeCatalog.isShown($0, workspaces: workspaces, scenes: scenes, deskKvmPresets: deskKvmPresets) }
    }

    /// Adds or removes one id (a new one goes to the end). Everything else, unknown ids included, stays where it is.
    public mutating func set(_ id: String, on: Bool) {
        if on { if !quickActions.contains(id) { quickActions.append(id) } } else { quickActions.removeAll { $0 == id } }
    }

    /// Reorders the shown ids as a list move does (`onMove`): the ones shown are moved among themselves and the ones not shown keep their place.
    public mutating func move(shown: [String], from source: IndexSet, to destination: Int) {
        // The same rule as SwiftUI's `move(fromOffsets:toOffset:)`: the destination counts places before anything is taken out.
        let moving = source.sorted().filter { shown.indices.contains($0) }.map { shown[$0] }
        var ordered = shown
        for i in source.sorted(by: >) where ordered.indices.contains(i) { ordered.remove(at: i) }
        let insertAt = destination - source.filter { $0 < destination }.count
        ordered.insert(contentsOf: moving, at: min(max(insertAt, 0), ordered.count))
        var next = ordered.makeIterator()
        quickActions = quickActions.map { shown.contains($0) ? (next.next() ?? $0) : $0 }
        // Ids shown but not yet in the list (a workspace tile just added) are appended in their new order.
        for id in ordered where !quickActions.contains(id) { quickActions.append(id) }
    }

    /// The same move for a drag that ends with the row at a final position: the row at `from` ends up at `to` among the shown ones.
    public mutating func move(shown: [String], from: Int, toIndex to: Int) {
        guard shown.indices.contains(from), shown.indices.contains(to), from != to else { return }
        move(shown: shown, from: IndexSet(integer: from), to: to > from ? to + 1 : to)
    }

    public mutating func reset() { quickActions = HomeSettings.defaultQuickActions }
}

/// One thing that can sit among the quick actions.
public struct HomeAction: Equatable, Sendable, Identifiable {
    public enum Kind: Sendable { case toggle, act }
    public var id: String
    public var title: String
    public var symbol: String
    public var kind: Kind
    /// What the tile runs through the automation service.
    public var command: String
    /// For a workspace tile: the arguments the command needs.
    public var args: [String: JSONValue]
    /// What the Edit list says about it.
    public var summary: String
    public init(id: String, title: String, symbol: String, kind: Kind, command: String, args: [String: JSONValue] = [:], summary: String) {
        self.id = id; self.title = title; self.symbol = symbol; self.kind = kind; self.command = command; self.args = args; self.summary = summary
    }
}

public enum HomeCatalog {
    public static let workspacePrefix = "workspace:"

    /// Everything but the workspaces, in the order the Edit list shows them.
    public static let actions: [HomeAction] = [
        HomeAction(id: "keep-awake", title: "Keep Awake", symbol: "cup.and.saucer", kind: .toggle, command: "keep-awake.toggle", summary: "Stop the Mac sleeping"),
        HomeAction(id: "focus-dim", title: "Focus Dim", symbol: "moon", kind: .toggle, command: "focus-dim.toggle", summary: "Dim all but the active window"),
        HomeAction(id: "hide-desktop", title: "Hide Desktop", symbol: "rectangle.dashed", kind: .toggle, command: "hide-desktop.toggle", summary: "Hide the desktop icons"),
        HomeAction(id: "mirror", title: "Mirror", symbol: "person.crop.circle", kind: .toggle, command: "mirror.toggle", summary: "Your camera in a small window"),
        HomeAction(id: "keystrokes", title: "Keystrokes", symbol: "keyboard", kind: .toggle, command: "keystrokes.toggle", summary: "Key caps and keyboard sounds"),
        HomeAction(id: "key-caps", title: "Key Caps", symbol: "command", kind: .toggle, command: "key-caps.toggle", summary: "Show keys on screen"),
        HomeAction(id: "key-sound", title: "Key Sound", symbol: "speaker.wave.2", kind: .toggle, command: "key-sound.toggle", summary: "Keyboard click sounds"),
        HomeAction(id: "cursor-ring", title: "Cursor Ring", symbol: "circle.dashed", kind: .toggle, command: "cursor-ring.toggle", summary: "A ring that follows the pointer"),
        HomeAction(id: "cursor-wrap", title: "Cursor Wrap", symbol: "arrow.left.arrow.right", kind: .toggle, command: "cursor-wrap.toggle", summary: "The pointer wraps at the screen edge"),
        HomeAction(id: "auto-hide-cursor", title: "Auto Hide", symbol: "eye.slash", kind: .toggle, command: "auto-hide-cursor.toggle", summary: "Hide the pointer when it rests"),
        HomeAction(id: "spotlight", title: "Find my pointer", symbol: "flashlight.on.fill", kind: .toggle, command: "spotlight.toggle", summary: "Double tap a key to light up the pointer"),
        HomeAction(id: "always-on-top", title: "Always On Top", symbol: "pin", kind: .toggle, command: "always-on-top.toggle", summary: "Pin the front window above the rest"),
        HomeAction(id: "pause", title: "Pause Perch", symbol: "pause.circle", kind: .toggle, command: "perch.toggle", summary: "Pause every remap and effect"),
        HomeAction(id: "mouse-jump", title: "Mouse Jump", symbol: "rectangle.on.rectangle", kind: .act, command: "mouse-jump.show", summary: "Jump the pointer across displays"),
        HomeAction(id: "zoom", title: "Zoom", symbol: "plus.magnifyingglass", kind: .act, command: "zoom.show", summary: "Freeze the screen and zoom in"),
        HomeAction(id: "draw", title: "Draw", symbol: "pencil.tip", kind: .act, command: "draw.show", summary: "Draw on the screen"),
        HomeAction(id: "break", title: "Break Timer", symbol: "timer", kind: .act, command: "break.start", summary: "Start the break timer"),
        HomeAction(id: "teleprompter", title: "Teleprompter", symbol: "text.alignleft", kind: .act, command: "teleprompter.toggle", summary: "Show or hide your script"),
        HomeAction(id: "talk-timer", title: "Talk Timer", symbol: "stopwatch", kind: .toggle, command: "talk-timer.toggle", summary: "Countdown timer with haptic pacing cues"),
    ]

    public static func isWorkspaceID(_ id: String) -> Bool { id.hasPrefix(workspacePrefix) }
    public static func workspaceID(_ workspace: Workspace) -> String { workspacePrefix + workspace.id }

    public static let scenePrefix = "scene:"
    public static func isSceneID(_ id: String) -> Bool { id.hasPrefix(scenePrefix) }
    public static func sceneID(_ scene: PerchScene) -> String { scenePrefix + scene.id }

    public static let deskKvmPrefix = "desk-kvm:"
    public static func isDeskKvmID(_ id: String) -> Bool { id.hasPrefix(deskKvmPrefix) }
    public static func deskKvmID(_ preset: DeskKvmPreset) -> String { deskKvmPrefix + preset.id }

    /// The action behind an id: one of the fixed ones, a saved workspace's, scene's or Desk KVM preset's tile. Nil for an id this build does not know.
    public static func action(for id: String, workspaces: [Workspace], scenes: [PerchScene] = [], deskKvmPresets: [DeskKvmPreset] = []) -> HomeAction? {
        if let found = actions.first(where: { $0.id == id }) { return found }
        if isWorkspaceID(id), let w = workspaces.first(where: { workspacePrefix + $0.id == id }) {
            return workspaceAction(w)
        }
        if isSceneID(id), let s = scenes.first(where: { (scenePrefix + $0.id).caseInsensitiveCompare(id) == .orderedSame }) {
            return sceneAction(s)
        }
        if isDeskKvmID(id), let p = deskKvmPresets.first(where: { (deskKvmPrefix + $0.id).caseInsensitiveCompare(id) == .orderedSame }) {
            return deskKvmAction(p)
        }
        return nil
    }

    public static func workspaceAction(_ w: Workspace) -> HomeAction {
        HomeAction(id: workspaceID(w), title: w.name, symbol: "rectangle.3.group", kind: .act, command: "workspace.run", args: ["id": .string(w.id)],
                   summary: "Run the workspace \(w.name)")
    }

    public static func sceneAction(_ s: PerchScene) -> HomeAction {
        HomeAction(id: sceneID(s), title: s.name, symbol: s.safeIcon, kind: .toggle, command: "scene.toggle", args: ["id": .string(s.id)],
                   summary: "Toggle the scene \(s.name)")
    }

    public static func deskKvmAction(_ p: DeskKvmPreset) -> HomeAction {
        HomeAction(id: deskKvmID(p), title: p.name, symbol: p.safeIcon, kind: .act, command: "desk-kvm.preset", args: ["id": .string(p.id)],
                   summary: "Run the Desk KVM preset \(p.name)")
    }

    public static func isShown(_ id: String, workspaces: [Workspace], scenes: [PerchScene] = [], deskKvmPresets: [DeskKvmPreset] = []) -> Bool {
        action(for: id, workspaces: workspaces, scenes: scenes, deskKvmPresets: deskKvmPresets) != nil
    }

    /// Everything the Edit list offers: the fixed actions, then saved scenes, Desk KVM presets, then saved workspaces.
    public static func candidates(workspaces: [Workspace], scenes: [PerchScene] = [], deskKvmPresets: [DeskKvmPreset] = []) -> [HomeAction] {
        actions + scenes.map(sceneAction) + deskKvmPresets.map(deskKvmAction) + workspaces.map(workspaceAction)
    }

    /// The tiles in the order chosen, ready to draw.
    public static func tiles(_ settings: HomeSettings, workspaces: [Workspace], scenes: [PerchScene] = [], deskKvmPresets: [DeskKvmPreset] = []) -> [HomeAction] {
        settings.quickActions.compactMap { action(for: $0, workspaces: workspaces, scenes: scenes, deskKvmPresets: deskKvmPresets) }
    }

    // MARK: A tile's state

    /// Whether a toggle is on and what its second line says. `formatTime` writes a time of day ("5:00 pm") in the person's style.
    public static func state(of action: HomeAction, in state: AutomationState?, now: Date = Date(), formatTime: (Date) -> String) -> (on: Bool, line: String) {
        if action.kind == .act { return (false, actLine(action.id)) }
        guard let state else { return (false, "Off") }
        if isSceneID(action.id) {
            let sid = String(action.id.dropFirst(scenePrefix.count))
            let on = state.scene?.active == true && state.scene?.id?.caseInsensitiveCompare(sid) == .orderedSame
            return (on, on ? "Active" : "Off")
        }
        let f = state.features
        func plain(_ feature: AutomationState.Feature) -> (Bool, String) { (feature.on, feature.on ? "On" : "Off") }
        switch action.id {
        case "keep-awake":
            guard f.keepAwake.on else { return (false, "Off") }
            if let end = f.keepAwake.endsAt.flatMap(parseISO), end > now { return (true, "Until " + formatTime(end)) }
            return (true, "On")
        case "focus-dim": return plain(f.focusDim)
        case "hide-desktop": return plain(f.hideDesktop)
        case "mirror": return plain(f.mirror)
        case "keystrokes": return plain(f.keystrokes)
        case "cursor-ring": return plain(f.cursorRing)
        case "cursor-wrap": return plain(f.cursorWrap)
        case "auto-hide-cursor": return plain(f.autoHideCursor)
        case "spotlight": return plain(f.spotlight)
        case "always-on-top":
            guard f.alwaysOnTop.on else { return (false, "Off") }
            if let n = f.alwaysOnTop.detail.flatMap(leadingNumber) { return (true, "\(n) pinned") }
            return (true, "On")
        case "talk-timer":
            guard let t = state.talkTimer, t.isActive else { return (false, "Off") }
            return (true, t.displayText)
        case "pause": return state.paused ? (true, "Paused") : (false, "Running")
        case "key-caps":
            let on = (state.settings["keystrokes.showKeys"].flatMap(bool) ?? false) && f.keystrokes.on
            return (on, on ? "On" : "Off")
        case "key-sound":
            let on = (state.settings["keystrokes.sound"].flatMap(bool) ?? false) && f.keystrokes.on
            return (on, on ? "On" : "Off")
        default: return (false, "Off")
        }
    }

    private static func actLine(_ id: String) -> String {
        if isDeskKvmID(id) { return "Run preset" }
        switch id {
        case "zoom": return "Magnify"
        case "draw": return "Annotate"
        case "break": return "Start"
        case "mouse-jump": return "Jump"
        default: return "Run"
        }
    }

    private static func bool(_ v: JSONValue) -> Bool? { if case .bool(let b) = v { return b } else { return nil } }

    private static func leadingNumber(_ text: String) -> Int? { Int(text.prefix { $0.isNumber }) }

    static func parseISO(_ text: String) -> Date? {
        let f = ISO8601DateFormatter()
        if let d = f.date(from: text) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: text)
    }
}

// MARK: - The header's status line

/// The one live line under "Perch": how many devices are connected, Keep Awake, and how many other tools are on. Parts that are empty are left out.
public enum HomeStatus {
    public struct Line: Equatable, Sendable {
        public var parts: [String]
        public var paused: Bool
        public init(parts: [String], paused: Bool) { self.parts = parts; self.paused = paused }
        /// The parts, set apart by two spaces, a middle dot and two spaces.
        public var text: String { parts.joined(separator: "  \u{00B7}  ") }
    }

    public static func line(connectedDevices: Int, state: AutomationState?, now: Date = Date(), formatTime: (Date) -> String) -> Line {
        var parts: [String] = []
        let paused = state?.paused ?? false
        if paused { parts.append("Paused") }
        if connectedDevices > 0 { parts.append("\(connectedDevices) device\(connectedDevices == 1 ? "" : "s") connected") }
        if let f = state?.features {
            if f.keepAwake.on {
                let t = HomeCatalog.state(of: HomeCatalog.actions[0], in: state, now: now, formatTime: formatTime).line
                parts.append(t == "On" ? "Keep Awake on" : "Keep Awake \(t.prefix(1).lowercased())\(t.dropFirst())")
            }
            let others = otherToolsOn(f)
            if others > 0 { parts.append(others == 1 ? "1 other tool on" : "\(others) other tools on") }
        }
        return Line(parts: parts, paused: paused)
    }

    /// Tools that are on, not counting Keep Awake (it has its own part).
    public static func otherToolsOn(_ f: AutomationState.Features) -> Int {
        [f.focusDim, f.hideDesktop, f.mirror, f.keystrokes, f.cursorRing, f.cursorWrap, f.autoHideCursor, f.spotlight, f.alwaysOnTop].filter(\.on).count
    }
}

// MARK: - The three hub rows

/// What the three rows under "Your Perch" say: one status line and a few chips each.
public enum HomeHubs {
    public struct Chip: Equatable, Sendable, Identifiable {
        public enum Tone: Sendable { case neutral, connected }
        public var id: String
        public var text: String
        public var tone: Tone
        /// A battery percentage, where the device reports one.
        public var battery: Int?
        public var charging: Bool
        public init(id: String, text: String, tone: Tone = .neutral, battery: Int? = nil, charging: Bool = false) {
            self.id = id; self.text = text; self.tone = tone; self.battery = battery; self.charging = charging
        }
    }

    public struct Row: Equatable, Sendable {
        public var status: String
        public var chips: [Chip]
        /// "and 4 more", when there are more devices than chips.
        public var more: String?
        public init(status: String, chips: [Chip], more: String? = nil) { self.status = status; self.chips = chips; self.more = more }
    }

    /// The tools that are on, by feature, among the names one hub shows.
    private static func on(_ state: AutomationState?, _ names: [String]) -> [String] {
        guard let f = state?.features else { return [] }
        return [("Keep Awake", f.keepAwake.on), ("Focus Dim", f.focusDim.on), ("Hide Desktop", f.hideDesktop.on), ("Mirror", f.mirror.on), ("Keystrokes", f.keystrokes.on),
                ("Cursor Ring", f.cursorRing.on), ("Cursor Wrap", f.cursorWrap.on), ("Auto Hide", f.autoHideCursor.on), ("Find my pointer", f.spotlight.on), ("Always On Top", f.alwaysOnTop.on)]
            .filter { $0.1 && names.contains($0.0) }.map { $0.0 }
    }

    private static func onLine(_ on: [String]) -> String {
        switch on.count {
        case 0: return "Everything off"
        case 1: return "\(on[0]) is on"
        default: return "\(on.count) tools on"
        }
    }

    private static func named(_ names: [String]) -> [Chip] { names.map { Chip(id: $0, text: $0) } }

    public static let inputPages = ["Pointer", "Wheel", "Pointer tools", "Keyboard", "Macros"]
    public static let presentingPages = ["Effects", "Zoom and Draw", "Teleprompter", "Talk Timer", "Mirror", "Keystrokes", "Scenes"]
    public static let desktopPages = ["Workspaces", "Always On Top", "Hide Desktop", "Keep Awake"]
    public static let mediaPages = ["Audio", "Desk KVM"]
    public static let perchPages = ["Automation", "Backup", "Settings"]

    public static func input(state: AutomationState?, macros: Int) -> Row {
        let tools = on(state, ["Cursor Wrap", "Auto Hide", "Find my pointer"])
        let count = "\(macros) macro\(macros == 1 ? "" : "s")"
        return Row(status: tools.isEmpty ? count : "\(onLine(tools))  \u{00B7}  \(count)", chips: named(inputPages))
    }

    public static func presenting(state: AutomationState?) -> Row {
        guard state != nil else { return Row(status: "Tools for showing your screen", chips: named(presentingPages)) }
        let tools = on(state, ["Mirror", "Keystrokes", "Cursor Ring"])
        return Row(status: onLine(tools), chips: named(tools.isEmpty ? presentingPages : tools))
    }

    public static func desktop(state: AutomationState?) -> Row {
        guard state != nil else { return Row(status: "Windows, the desktop and sleep", chips: named(desktopPages)) }
        let tools = on(state, ["Keep Awake", "Focus Dim", "Hide Desktop", "Always On Top"])
        return Row(status: onLine(tools), chips: named(tools.isEmpty ? desktopPages : tools))
    }

    public static func media() -> Row { Row(status: "Speakers, microphones and monitors", chips: named(mediaPages)) }

    public static func perch(automationOn: Bool) -> Row { Row(status: "Automation \(automationOn ? "on" : "off")", chips: named(perchPages)) }

    /// A device as Home sees it.
    public struct Device: Equatable, Sendable {
        public var id: String
        public var name: String
        public var connected: Bool
        public var battery: Int?
        public var charging: Bool
        public init(id: String, name: String, connected: Bool, battery: Int? = nil, charging: Bool = false) {
            self.id = id; self.name = name; self.connected = connected; self.battery = battery; self.charging = charging
        }
    }

    /// Chips for the connected devices (with a battery where known), at most `limit`, and "and N more" for the rest. Away devices are counted in the
    /// status line but never listed.
    public static func devices(_ devices: [Device], limit: Int = 8) -> Row {
        let here = devices.filter(\.connected)
        let away = devices.count - here.count
        let status: String
        if devices.isEmpty { status = "No devices yet" }
        else if here.isEmpty { status = away == 1 ? "1 device, not connected" : "\(away) devices, none connected" }
        else { status = "\(here.count) connected" + (away > 0 ? ", \(away) not connected" : "") }
        let shown = here.prefix(max(limit, 0))
        let chips = shown.map { Chip(id: $0.id, text: $0.name, tone: .connected, battery: $0.battery, charging: $0.charging) }
        let rest = here.count - shown.count
        return Row(status: status, chips: chips, more: rest > 0 ? "and \(rest) more" : nil)
    }

    public static func batteryText(_ chip: Chip) -> String? { chip.battery.map { "\($0)%" } }
}
