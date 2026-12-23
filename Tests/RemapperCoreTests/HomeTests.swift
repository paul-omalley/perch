import Foundation
import Testing
@testable import RemapperCore

@Suite struct HomeTests {
    private func time(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_AU"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "h:mm a"
        return f.string(from: d).lowercased()
    }

    private func state(_ configure: (inout AutomationState.Features) -> Void = { _ in }, paused: Bool = false, settings: [String: JSONValue] = [:]) -> AutomationState {
        var f = AutomationState.Features(keepAwake: .init(on: false), focusDim: .init(on: false), hideDesktop: .init(on: false), mirror: .init(on: false),
                                         keystrokes: .init(on: false), cursorRing: .init(on: false))
        configure(&f)
        return AutomationState(version: "1", platform: "mac", paused: paused, features: f, settings: settings)
    }

    private let workspaces = [Workspace(id: "w1", name: "Demo day"), Workspace(id: "w2", name: "Coding")]

    // MARK: Settings

    @Test func aDragToAFinalPlaceMovesTheOneRowThere() {
        let all = ["a", "b", "c", "d", "e"]
        for from in all.indices {
            for to in all.indices {
                var home = HomeSettings(quickActions: all)
                home.move(shown: all, from: from, toIndex: to)
                var expected = all
                let row = expected.remove(at: from); expected.insert(row, at: to)
                #expect(home.quickActions == expected, "\(from) to \(to)")
            }
        }
        // Ones that are not shown keep their place among the rest.
        var home = HomeSettings(quickActions: ["a", "hidden", "b", "c"])
        home.move(shown: ["a", "b", "c"], from: 2, toIndex: 0)
        #expect(home.quickActions == ["c", "hidden", "a", "b"])
        var same = HomeSettings(quickActions: all); same.move(shown: all, from: 9, toIndex: 0)
        #expect(same.quickActions == all)
    }

    @Test func defaultsAreTheUsualEight() {
        #expect(HomeSettings().quickActions == ["keep-awake", "focus-dim", "hide-desktop", "mirror", "keystrokes", "cursor-ring", "cursor-wrap", "auto-hide-cursor"])
        #expect(AppConfig.default.home == HomeSettings())
    }

    @Test func jsonRoundTripAndShape() throws {
        let s = HomeSettings(quickActions: ["zoom", "workspace:w1"])
        let data = try JSONEncoder().encode(s)
        let object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        #expect(object["quickActions"] as? [String] == ["zoom", "workspace:w1"])
        #expect(try JSONDecoder().decode(HomeSettings.self, from: data) == s)
    }

    @Test func decodingIsTolerant() throws {
        func decode(_ json: String) throws -> HomeSettings { try JSONDecoder().decode(HomeSettings.self, from: Data(json.utf8)) }
        #expect(try decode("{}") == HomeSettings())
        #expect(try decode("{\"quickActions\": 5}") == HomeSettings())
        #expect(try decode("\"nonsense\"") == HomeSettings())
        // An odd entry is dropped and the rest kept; repeats go; ids this build does not know are kept.
        #expect(try decode("{\"quickActions\": [\"zoom\", 7, \"zoom\", \"future-thing\", null, \"draw\"]}").quickActions == ["zoom", "future-thing", "draw"])
        // An empty list is a choice: nothing on Home.
        #expect(try decode("{\"quickActions\": []}").quickActions == [])
    }

    @Test func unknownIdsAreKeptButNotShown() {
        let s = HomeSettings(quickActions: ["zoom", "future-thing", "workspace:gone", "workspace:w2", "mirror"])
        #expect(s.quickActions.count == 5)
        #expect(s.shown(workspaces: workspaces) == ["zoom", "workspace:w2", "mirror"])
        #expect(HomeCatalog.tiles(s, workspaces: workspaces).map(\.title) == ["Zoom", "Coding", "Mirror"])
    }

    @Test func settingOneOnAndOff() {
        var s = HomeSettings(quickActions: ["zoom", "future-thing"])
        s.set("draw", on: true); s.set("draw", on: true)
        #expect(s.quickActions == ["zoom", "future-thing", "draw"])
        s.set("zoom", on: false)
        #expect(s.quickActions == ["future-thing", "draw"])
        s.reset()
        #expect(s == HomeSettings())
    }

    @Test func movingKeepsTheHiddenIdsInPlace() {
        var s = HomeSettings(quickActions: ["a-unknown", "zoom", "draw", "b-unknown", "mirror"])
        let shown = ["zoom", "draw", "mirror"].filter { _ in true }
        // Move "mirror" (index 2) to the front of the shown list.
        s.move(shown: shown, from: IndexSet(integer: 2), to: 0)
        #expect(s.quickActions == ["a-unknown", "mirror", "zoom", "b-unknown", "draw"])
    }

    @Test func aConfigFileWithoutTheKeyStillLoads() throws {
        let data = try ConfigStore.encode(AppConfig.default)
        var object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        #expect(object["home"] != nil)
        object.removeValue(forKey: "home")
        #expect(try ConfigStore.decode(JSONSerialization.data(withJSONObject: object)).home == HomeSettings())
        object["home"] = "nonsense"
        #expect(try ConfigStore.decode(JSONSerialization.data(withJSONObject: object)).home == HomeSettings())
        object["home"] = ["quickActions": ["draw"]]
        #expect(try ConfigStore.decode(JSONSerialization.data(withJSONObject: object)).home.quickActions == ["draw"])
    }

    @Test func syncItemRoundTrip() {
        var config = AppConfig.default
        config.home.quickActions = ["zoom", "workspace:w1", "pause"]
        let items = SyncItems.items(config: config, registry: [:], keyboards: [:])
        #expect(items["global/home"] != nil && SyncItems.globalKeys.contains("global/home"))
        var other = AppConfig.default
        SyncItems.apply(items, to: &other)
        #expect(other.home == config.home)
        #expect(SyncItems.title("global/home", deviceName: { $0 }) == "Home (quick actions)")
    }

    // MARK: The catalogue

    @Test func theCatalogueHasUniqueIdsAndTheNamedCommands() {
        let ids = HomeCatalog.actions.map(\.id)
        #expect(Set(ids).count == ids.count)
        for id in ["keep-awake", "focus-dim", "hide-desktop", "mirror", "keystrokes", "key-caps", "key-sound", "cursor-ring", "cursor-wrap", "auto-hide-cursor",
                   "spotlight", "always-on-top", "mouse-jump", "zoom", "draw", "break", "pause"] {
            #expect(ids.contains(id), "\(id)")
        }
        // Every tile runs a command that exists, and the toggles are the automation toggle names.
        for a in HomeCatalog.actions { #expect(Automation.info(a.command) != nil, "\(a.command)") }
        for a in HomeCatalog.actions where a.kind == .toggle && a.id != "pause" && a.id != "talk-timer" { #expect(a.command == "\(a.id).toggle" && Automation.toggles.contains(a.id)) }
        #expect(HomeCatalog.actions.first { $0.id == "mouse-jump" }?.command == "mouse-jump.show")
        #expect(HomeCatalog.actions.first { $0.id == "break" }?.command == "break.start")
        #expect(HomeCatalog.actions.first { $0.id == "pause" }?.command == "perch.toggle")
        #expect(HomeCatalog.actions.first { $0.id == "talk-timer" }?.command == "talk-timer.toggle")
        // Every default is a known action.
        for id in HomeSettings.defaultQuickActions { #expect(HomeCatalog.action(for: id, workspaces: []) != nil) }
    }

    @Test func eachWorkspaceGetsATile() {
        let c = HomeCatalog.candidates(workspaces: workspaces)
        #expect(c.count == HomeCatalog.actions.count + 2)
        let tile = HomeCatalog.action(for: "workspace:w1", workspaces: workspaces)
        #expect(tile?.title == "Demo day" && tile?.command == "workspace.run" && tile?.args["id"] == .string("w1") && tile?.kind == .act)
        #expect(HomeCatalog.action(for: "workspace:nope", workspaces: workspaces) == nil)
        #expect(HomeCatalog.workspaceID(workspaces[1]) == "workspace:w2")
    }

    // MARK: A tile's state

    @Test func toggleTilesFollowTheState() {
        let s = state({ $0.focusDim = .init(on: true); $0.cursorWrap = .init(on: true); $0.alwaysOnTop = .init(on: true, detail: "2 windows") })
        func line(_ id: String) -> (on: Bool, line: String) { HomeCatalog.state(of: HomeCatalog.action(for: id, workspaces: [])!, in: s, formatTime: time) }
        #expect(line("focus-dim") == (true, "On"))
        #expect(line("mirror") == (false, "Off"))
        #expect(line("cursor-wrap") == (true, "On"))
        #expect(line("always-on-top") == (true, "2 pinned"))
        #expect(HomeCatalog.state(of: HomeCatalog.action(for: "focus-dim", workspaces: [])!, in: nil, formatTime: time) == (false, "Off"))
    }

    @Test func keepAwakeSaysUntilWhen() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let end = now.addingTimeInterval(3600)
        let iso = ISO8601DateFormatter().string(from: end)
        let timed = state({ $0.keepAwake = .init(on: true, detail: "until", endsAt: iso) })
        let a = HomeCatalog.actions[0]
        #expect(HomeCatalog.state(of: a, in: timed, now: now, formatTime: time) == (true, "Until " + time(end)))
        #expect(HomeCatalog.state(of: a, in: state({ $0.keepAwake = .init(on: true) }), now: now, formatTime: time) == (true, "On"))
        // An end in the past is just "On".
        #expect(HomeCatalog.state(of: a, in: timed, now: end.addingTimeInterval(5), formatTime: time) == (true, "On"))
        #expect(HomeCatalog.state(of: a, in: state(), now: now, formatTime: time) == (false, "Off"))
    }

    @Test func actionTilesAreNeverLit() {
        let s = state({ $0.keepAwake = .init(on: true) })
        for id in ["zoom", "draw", "break", "mouse-jump", "workspace:w1"] {
            let a = HomeCatalog.action(for: id, workspaces: workspaces)!
            let r = HomeCatalog.state(of: a, in: s, formatTime: time)
            #expect(r.on == false && !r.line.isEmpty, "\(id)")
        }
        #expect(HomeCatalog.state(of: HomeCatalog.action(for: "workspace:w1", workspaces: workspaces)!, in: s, formatTime: time).line == "Run")
    }

    @Test func pauseAndKeyTiles() {
        let pause = HomeCatalog.action(for: "pause", workspaces: [])!
        #expect(HomeCatalog.state(of: pause, in: state(paused: true), formatTime: time) == (true, "Paused"))
        #expect(HomeCatalog.state(of: pause, in: state(), formatTime: time) == (false, "Running"))
        let caps = HomeCatalog.action(for: "key-caps", workspaces: [])!
        let on = state({ $0.keystrokes = .init(on: true) }, settings: ["keystrokes.showKeys": .bool(true), "keystrokes.sound": .bool(false)])
        #expect(HomeCatalog.state(of: caps, in: on, formatTime: time).on)
        #expect(!HomeCatalog.state(of: HomeCatalog.action(for: "key-sound", workspaces: [])!, in: on, formatTime: time).on)
    }

    // MARK: The status line

    @Test func theStatusLineLeavesOutEmptyParts() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let end = now.addingTimeInterval(7200)
        let s = state({ $0.keepAwake = .init(on: true, endsAt: ISO8601DateFormatter().string(from: end)) })
        let line = HomeStatus.line(connectedDevices: 3, state: s, now: now, formatTime: time)
        #expect(line.parts == ["3 devices connected", "Keep Awake until " + time(end)])
        #expect(line.text == "3 devices connected  \u{00B7}  Keep Awake until " + time(end))
        #expect(!line.paused)
        #expect(HomeStatus.line(connectedDevices: 1, state: nil, formatTime: time).text == "1 device connected")
        #expect(HomeStatus.line(connectedDevices: 0, state: state(), formatTime: time).parts.isEmpty)
        let plain = state({ $0.keepAwake = .init(on: true); $0.mirror = .init(on: true); $0.cursorRing = .init(on: true) })
        #expect(HomeStatus.line(connectedDevices: 2, state: plain, formatTime: time).parts == ["2 devices connected", "Keep Awake on", "2 other tools on"])
    }

    @Test func pausedComesFirstAndIsFlagged() {
        let line = HomeStatus.line(connectedDevices: 2, state: state(paused: true), formatTime: time)
        #expect(line.paused && line.parts == ["Paused", "2 devices connected"])
    }

    // MARK: The hub rows

    @Test func presentingRow() {
        #expect(HomeHubs.presenting(state: state()).status == "Everything off")
        #expect(HomeHubs.presenting(state: state()).chips.map(\.text) == HomeHubs.presentingPages)
        let one = HomeHubs.presenting(state: state({ $0.keepAwake = .init(on: true) }))
        #expect(one.status == "Keep Awake is on" && one.chips.map(\.text) == ["Keep Awake"])
        let many = HomeHubs.presenting(state: state({ $0.keepAwake = .init(on: true); $0.mirror = .init(on: true); $0.cursorWrap = .init(on: true) }))
        #expect(many.status == "3 tools on" && many.chips.map(\.text) == ["Keep Awake", "Mirror", "Cursor Wrap"])
        #expect(HomeHubs.presenting(state: nil).chips.count == HomeHubs.presentingPages.count)
    }

    @Test func sharedRow() {
        let r = HomeHubs.shared(macros: 3, automationOn: true)
        #expect(r.status == "Automation on  \u{00B7}  3 macros")
        #expect(r.chips.map(\.text) == ["Pointer", "Wheel", "Macros", "Automation", "Backup"])
        #expect(HomeHubs.shared(macros: 1, automationOn: false).status == "Automation off  \u{00B7}  1 macro")
        #expect(HomeHubs.shared(macros: 0, automationOn: true).status.hasSuffix("0 macros"))
    }

    @Test func devicesRow() {
        typealias D = HomeHubs.Device
        let list = [D(id: "a", name: "MX Master 3S", connected: true, battery: 80), D(id: "b", name: "IST Pro", connected: true),
                    D(id: "c", name: "HUGE", connected: false), D(id: "d", name: "Trackpad", connected: true, battery: 15, charging: true)]
        let r = HomeHubs.devices(list)
        #expect(r.status == "3 connected, 1 not connected")
        #expect(r.chips.map(\.text) == ["MX Master 3S", "IST Pro", "Trackpad"])
        #expect(r.chips.map(\.battery) == [80, nil, 15] && r.chips[2].charging)
        #expect(r.chips.allSatisfy { $0.tone == .connected } && r.more == nil)
        #expect(HomeHubs.batteryText(r.chips[0]) == "80%" && HomeHubs.batteryText(r.chips[1]) == nil)
    }

    @Test func devicesRowCapsTheChipsAndCountsTheRest() {
        let many = (1...12).map { HomeHubs.Device(id: "d\($0)", name: "Device \($0)", connected: true) } + [HomeHubs.Device(id: "x", name: "Away", connected: false)]
        let r = HomeHubs.devices(many, limit: 8)
        #expect(r.chips.count == 8 && r.more == "and 4 more" && r.status == "12 connected, 1 not connected")
        #expect(!r.chips.contains { $0.text == "Away" })
        #expect(HomeHubs.devices(many, limit: 20).more == nil)
    }

    @Test func devicesRowWhenNothingIsConnected() {
        #expect(HomeHubs.devices([]).status == "No devices yet")
        let away = [HomeHubs.Device(id: "a", name: "A", connected: false), HomeHubs.Device(id: "b", name: "B", connected: false)]
        let r = HomeHubs.devices(away)
        #expect(r.status == "2 devices, none connected" && r.chips.isEmpty && r.more == nil)
        #expect(HomeHubs.devices([HomeHubs.Device(id: "a", name: "A", connected: false)]).status == "1 device, not connected")
    }
}
