import Foundation
import RemapperCore

/// Made-up content for photographing Home (`PERCH_DEMO_HOME=1`): a long list of devices with batteries, several quick actions lit, two workspaces
/// and a long list of quick actions. Used with `--config-file <scratch>` and `PERCH_REGISTRY_DIR=<scratch>`, so the real settings and registry are
/// untouched; the app also starts no device watchers or event tap in this mode, so nothing is read from or sent to any hardware. `PERCH_DEMO_ATTENTION=1`
/// adds sample "needs attention" cards. Nothing here runs unless the variable is set.
enum HomeDemo {
    private static let env = ProcessInfo.processInfo.environment

    /// The same demo switched on inside the process, for the offscreen pictures and the accessibility check (`MaterialSnapshot.shellFixture`'s
    /// home-* screens) only: they cannot set environment variables. Nil in the app. `paused` shows Perch paused.
    struct Pictures { var attention = true; var paused = false }
    nonisolated(unsafe) static var pictures: Pictures?

    static var active: Bool { env["PERCH_DEMO_HOME"] != nil || pictures != nil }
    static var showAttention: Bool { (env["PERCH_DEMO_HOME"] != nil && env["PERCH_DEMO_ATTENTION"] != nil) || pictures?.attention == true }
    /// `PERCH_DEMO_EDIT=1` opens the Edit sheet at once.
    static var openEdit: Bool { active && env["PERCH_DEMO_EDIT"] != nil }

    /// `PERCH_DEMO_SEARCH=1` opens the search palette at once (`PERCH_DEMO_SEARCH_QUERY` types a query into it first).
    static var openSearch: Bool { active && env["PERCH_DEMO_SEARCH"] != nil }
    static var searchQuery: String? { active ? env["PERCH_DEMO_SEARCH_QUERY"] : nil }
    /// `PERCH_DEMO_JUMP=<anchor>` asks the page that opens to scroll to that row and light it, as choosing a search result does.
    static var jumpAnchor: String? { active ? env["PERCH_DEMO_JUMP"] : nil }

    /// `PERCH_DEMO_DRAG=<column>:<row>:<points>` shows a drag in progress (row <row> of the column called <column>, lifted <points> down), for pictures.
    static func dragDemo(for column: String) -> (row: Int, points: Double)? {
        guard active, let spec = env["PERCH_DEMO_DRAG"] else { return nil }
        let parts = spec.split(separator: ":").map(String.init)
        guard parts.count == 3, parts[0] == column, let row = Int(parts[1]), let points = Double(parts[2]) else { return nil }
        return (row, points)
    }

    static let attentionItems: [(String, String, String, String?)] = [
        ("demo-assistant", "exclamationmark.triangle.fill", "ELECOM Mouse Assistant is running. It also takes your ELECOM mouse's buttons, so a press can do two things.", "Quit Mouse Assistant"),
        ("demo-ax", "lock.trianglebadge.exclamationmark", "Always On Top is on, but it needs Screen Recording permission to show its live copy.", "Open Settings"),
    ]

    private static var workspaces: [Workspace] { [Workspace(id: "demo-1", name: "Conference talk"), Workspace(id: "demo-2", name: "Coding"), Workspace(id: "demo-3", name: "Video call")] }

    /// Registers the made-up devices (in memory only: the registry is never saved from here) and puts the lists in the store.
    @MainActor static func apply(to store: SettingsStore) {
        guard active else { return }
        func keyboard(_ vendor: Int, _ product: Int, _ name: String) -> DeviceKind {
            let kind = DeviceKind.keyboard(vendorID: vendor, productID: product)
            DeviceCatalog.shared.register(DeviceTraits(name: name, maker: "", vendorID: vendor, productID: product, family: .keyboard, source: "demo"), as: kind)
            return kind
        }
        func mouse(_ name: String, _ vendor: Int, _ product: Int, trackball: Bool = false) -> DeviceKind {
            let kind = DeviceKind.custom(vendorID: vendor, productID: product)
            DeviceCatalog.shared.register(DeviceTraits(name: name, maker: "", vendorID: vendor, productID: product, family: .other, isTrackball: trackball, source: "demo"), as: kind)
            return kind
        }
        let alice = keyboard(0x4F57, 0x4110, "QK Alice Duo")
        let q1 = keyboard(0x3434, 0x0610, "Keychron Q1 Pro")
        let velvet = keyboard(0xE126, 0x00BE, "Ergohaven Velvet")
        _ = keyboard(0x3434, 0x0A10, "Keychron K8 Max")     // away
        let orbit = mouse("Kensington Orbit Fusion", 0x047D, 0x80D4, trackball: true)
        let ergo = mouse("MX Ergo S", 0x046D, 0xB01D, trackball: true)
        _ = mouse("Razer Basilisk V3", 0x1532, 0x0099)       // away

        store.connectedDevices = [.istPro, .mxMaster3S, .mxMaster4, .spotlight2, .proX2Superstrike, alice, q1, velvet, orbit, ergo]
        store.registryRevision += 1
        store.logitechStatuses = [
            LogitechDeviceStatus(id: "a", kind: .mxMaster3S, name: "MX Master 3S", connection: "Connected over Bolt", batteryPercent: 82),
            LogitechDeviceStatus(id: "e", kind: .mxMaster4, name: "MX Master 4", modelID: 0xB042, connection: "Connected over Bluetooth", batteryPercent: 60),
            LogitechDeviceStatus(id: "b", kind: .proX2Superstrike, name: "G PRO X2 Superstrike", connection: "Connected over Lightspeed", batteryPercent: 14),
            LogitechDeviceStatus(id: "c", kind: .spotlight2, name: "Spotlight 2", connection: "Connected", batteryPercent: 57, charging: true),
            LogitechDeviceStatus(id: "d", kind: ergo, name: "MX Ergo S", connection: "Connected over Bolt", batteryPercent: 63),
        ]
        store.config.workspaces = workspaces
        store.config.workspaces[0].items = ["Keynote", "Zoom", "Slack", "Notes"].map { WorkspaceItem(appName: $0, mac: WorkspaceMacApp(bundleID: "com.demo.\($0.lowercased())")) }
        store.config.workspaces[1].items = ["Xcode", "Terminal"].map { WorkspaceItem(appName: $0, mac: WorkspaceMacApp(bundleID: "com.demo.\($0.lowercased())")) }
        store.config.macroList = [PerchMacro(id: "demo-macro", name: "Open a new note", steps: [.key(0xE3), .key(0x11), .wait(120), .text("Meeting notes"), .key(0x28), .wait(300), .key(0x2B)])]
        store.config.home.quickActions = ["keep-awake", "focus-dim", "hide-desktop", "mirror", "keystrokes", "cursor-ring", "cursor-wrap", "auto-hide-cursor",
                                          "always-on-top", "zoom", "draw", "break", "mouse-jump", "workspace:demo-1", "workspace:demo-2", "pause"]
    }

    /// The automation state with several tools lit: Keep Awake until a set time, and a few more.
    @MainActor static func patched(_ state: AutomationState?) -> AutomationState? {
        guard active else { return state }
        // Offscreen there is no engine to ask, so the pictures start from everything off.
        guard var s = state ?? (pictures == nil ? nil : AutomationState(version: "demo", platform: "mac", paused: false,
            features: .init(keepAwake: .init(on: false), focusDim: .init(on: false), hideDesktop: .init(on: false), mirror: .init(on: false),
                            keystrokes: .init(on: false), cursorRing: .init(on: false)), settings: [:])) else { return state }
        if pictures?.paused == true { s.paused = true }
        let iso = ISO8601DateFormatter(); iso.timeZone = .current
        let five = Calendar.current.date(bySettingHour: 17, minute: 0, second: 0, of: Date()) ?? Date().addingTimeInterval(7_200)
        s.features.keepAwake = .init(on: true, detail: "until 5:00 pm", endsAt: iso.string(from: five > Date() ? five : five.addingTimeInterval(86_400)))
        s.features.mirror = .init(on: true)
        s.features.cursorRing = .init(on: true)
        s.features.cursorWrap = .init(on: true)
        s.features.alwaysOnTop = .init(on: true, detail: "2 windows")
        s.features.keystrokes = .init(on: true)
        return s
    }
}
