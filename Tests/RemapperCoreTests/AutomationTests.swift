import Foundation
@testable import RemapperCore
import Testing

@Suite("Automation commands")
struct AutomationTests {
    private func inv(_ args: [String]) -> AutomationInvocation? { Automation.fromArguments(args) }

    @Test func independentKeyboardControlsAreDiscoverable() {
        for command in ["key-caps.on", "key-caps.off", "key-caps.toggle", "key-sound.on", "key-sound.off", "key-sound.toggle"] {
            #expect(Automation.commands.contains { $0.id == command })
        }
        #expect(Automation.checkedSetting(key: "keystrokes.showKeys", value: .bool(true)) == .success(.bool(true)))
    }

    @Test func linksBecomeCommands() {
        let a = Automation.fromURL(URL(string: "perch://keep-awake/on?minutes=30")!)
        #expect(a == AutomationInvocation(command: "keep-awake.on", args: ["minutes": .number(30)]))
        #expect(Automation.fromURL(URL(string: "perch://focus-dim/toggle")!)?.command == "focus-dim.toggle")
        let s = Automation.fromURL(URL(string: "perch://setting/set?key=scroll.direction&value=natural")!)
        #expect(s?.command == "setting.set" && s?.string("key") == "scroll.direction" && s?.string("value") == "natural")
        #expect(Automation.fromURL(URL(string: "perch://keep-awake/on?until=5pm")!)?.string("until") == "5pm")
        #expect(Automation.fromURL(URL(string: "https://example.com/a")!) == nil)
        #expect(Automation.fromURL(URL(string: "perch://keep-awake")!) == nil)
        #expect(Automation.fromURL(URL(string: "perch://a/b/c")!) == nil)
    }

    @Test func wordsBecomeCommands() {
        #expect(inv(["keep-awake", "on", "--minutes", "30"]) == AutomationInvocation(command: "keep-awake.on", args: ["minutes": .number(30)]))
        #expect(inv(["keep-awake", "on", "--until=5pm"])?.string("until") == "5pm")
        #expect(inv(["keep-awake", "on", "--app", "Keynote"])?.string("app") == "Keynote")
        #expect(inv(["focus-dim", "toggle", "--json"])?.command == "focus-dim.toggle")
        #expect(inv(["set", "scroll.smooth", "off"]) == AutomationInvocation(command: "setting.set", args: ["key": .string("scroll.smooth"), "value": .bool(false)]))
        #expect(inv(["get", "scroll.direction"])?.command == "setting.get")
        #expect(inv(["action", "snapLeft"]) == AutomationInvocation(command: "action.run", args: ["id": .string("snapLeft")]))
        #expect(inv(["macro", "Morning", "setup"])?.string("id") == "Morning setup")
        #expect(inv(["state"]) == nil && inv(["commands"]) == nil && inv([]) == nil && inv(["keep-awake"]) == nil)
    }

    @Test func valuesAreTyped() {
        #expect(Automation.coerce("30") == .number(30) && Automation.coerce("0.5") == .number(0.5))
        #expect(Automation.coerce("on") == .bool(true) && Automation.coerce("false") == .bool(false))
        #expect(Automation.coerce("natural") == .string("natural"))
    }

    @Test func tiers() {
        #expect(Automation.safety(of: "keep-awake.on") == .safe)
        #expect(Automation.safety(of: "perch.pause") == .safe)
        #expect(Automation.safety(of: "setting.set") == .safe)
        #expect(Automation.safety(of: "action.run") == .guarded)
        #expect(Automation.safety(of: "macro.run") == .guarded)
        #expect(Automation.safety(of: "nothing.here") == nil)
        let action = AutomationInvocation(command: "action.run", args: ["id": .string("snapLeft")])
        let toggle = AutomationInvocation(command: "mirror.toggle")
        #expect(!Automation.linkMayRun(action, allowAny: false) && Automation.linkMayRun(action, allowAny: true))
        #expect(Automation.linkMayRun(toggle, allowAny: false))
        #expect(!Automation.linkMayRun(AutomationInvocation(command: "nothing.here"), allowAny: true))
    }

    @Test func everyToggleFeatureHasThreeCommands() {
        for f in Automation.toggles { for v in ["on", "off", "toggle"] { #expect(Automation.info("\(f).\(v)") != nil, "\(f).\(v)") } }
    }

    @Test func problems() {
        #expect(Automation.problem(with: AutomationInvocation(command: "keep-awake.on")) == nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "keep-awake.on", args: ["minutes": .number(30)])) == nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "keep-awake.on", args: ["minutes": .number(0)])) != nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "keep-awake.on", args: ["minutes": .number(5), "until": .string("5pm")])) != nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "keep-awake.on", args: ["until": .string("soon")])) != nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "keep-awake.on", args: ["until": .string("5pm")])) == nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "bogus.on")) != nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "action.run")) != nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "setting.set", args: ["key": .string("scroll.direction"), "value": .string("sideways")])) != nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "setting.set", args: ["key": .string("scroll.direction"), "value": .string("Natural")])) == nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "setting.set", args: ["key": .string("bindings"), "value": .string("x")])) != nil)
    }

    @Test func settingValues() {
        #expect(Automation.checkedSetting(key: "scroll.smooth", value: .string("on")) == .success(.bool(true)))
        #expect(Automation.checkedSetting(key: "scroll.smooth", value: .number(0)) == .success(.bool(false)))     // `perch set scroll.smooth 0`
        #expect(Automation.checkedSetting(key: "scroll.smooth", value: .number(1)) == .success(.bool(true)))
        #expect(Automation.checkedSetting(key: "scroll.direction", value: .string("TRADITIONAL")) == .success(.string("traditional")))
        #expect(Automation.checkedSetting(key: "keystrokes.volume", value: .number(0.5)) == .success(.number(0.5)))
        if case .success = Automation.checkedSetting(key: "keystrokes.volume", value: .number(2)) { Issue.record("out of range accepted") }
        if case .success = Automation.checkedSetting(key: "secret", value: .string("x")) { Issue.record("unknown key accepted") }
    }

    @Test func stateRoundTrips() throws {
        let f = AutomationState.Feature(on: true, detail: "until 5:00 pm", endsAt: "2026-10-23T17:00:00+11:00")
        let off = AutomationState.Feature(on: false)
        let s = AutomationState(version: "1.14.0", platform: "mac", paused: false,
                                features: .init(keepAwake: f, focusDim: off, hideDesktop: off, mirror: off, keystrokes: off, cursorRing: off),
                                settings: ["scroll.direction": .string("natural")])
        let data = try JSONEncoder().encode(s)
        #expect(try JSONDecoder().decode(AutomationState.self, from: data) == s)
        let text = String(data: data, encoding: .utf8) ?? ""
        #expect(text.contains("\"keepAwake\"") && text.contains("\"cursorRing\"") && text.contains("\"app\":\"Perch\""))
    }
}
