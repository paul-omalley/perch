import Foundation
import Testing
@testable import RemapperCore

@Suite("Profiles")
struct ProfileTests {
    private let back = Trigger(.hidBit, 3)        // hardware default: Back
    private let fn1 = Trigger(.hidBit, 5)         // hardware default: nothing

    private func scroll() -> ButtonRow { ButtonRow(actionID: ActionCatalog.scrollMode, mode: .toggle) }
    private func mission() -> ButtonRow { ButtonRow(actionID: "missionControl") }

    private var base: AppConfig {
        var c = AppConfig(bindings: [])
        c.setRow(scroll(), for: back)
        return c
    }

    @Test("Device and device kinds come from product IDs")
    func deviceKinds() {
        #expect(DeviceKind.from(productID: 0x01A9) == .istPro)
        #expect(DeviceKind.from(productID: 0x010D) == .huge)
        #expect(DeviceKind.from(productID: 0x1234) == nil)
    }

    @Test("Chain runs from the most specific scope to everything")
    func chain() {
        let c = AppConfig(bindings: [])
        let s = BindingScope(device: .huge, app: "com.x")
        #expect(c.scopeChain(s) == [s, BindingScope(app: "com.x"), BindingScope(device: .huge), .everything])
        #expect(c.scopeChain(.everything) == [.everything])
        #expect(c.scopeChain(BindingScope(device: .huge)) == [BindingScope(device: .huge), .everything])
    }

    @Test("A device profile overrides the base for that device only")
    func deviceOverride() {
        var c = base
        c.setRow(mission(), for: back, in: BindingScope(device: .huge))
        #expect(c.row(for: back, in: .everything).actionID == ActionCatalog.scrollMode)
        #expect(c.row(for: back, in: BindingScope(device: .huge)).actionID == "missionControl")
        // IST Pro has no profile, so it inherits the base.
        #expect(c.row(for: back, in: BindingScope(device: .istPro)).actionID == ActionCatalog.scrollMode)

        #expect(c.resolved(device: .huge, app: nil).binding(for: back)?.action.kind == .system)
        #expect(c.resolved(device: .istPro, app: nil).binding(for: back)?.action.kind == .scrollMode)
        #expect(c.resolved(device: nil, app: nil).binding(for: back)?.action.kind == .scrollMode)
    }

    @Test("An app profile beats a device profile, and applies on any device")
    func appBeatsDevice() {
        var c = base
        c.setRow(mission(), for: back, in: BindingScope(device: .istPro))
        c.setRow(ButtonRow(actionID: "closeWindow"), for: back, in: BindingScope(app: "com.app"))
        let inApp = c.resolved(device: .istPro, app: "com.app").binding(for: back)
        #expect(ButtonRow(binding: inApp).actionID == "closeWindow")
        let elsewhere = c.resolved(device: .istPro, app: "com.other").binding(for: back)
        #expect(ButtonRow(binding: elsewhere).actionID == "missionControl")
    }

    @Test("Choosing what is inherited stores nothing")
    func inheritedStoresNothing() {
        var c = base
        c.setRow(scroll(), for: back, in: BindingScope(device: .huge))
        #expect(c.profiles.isEmpty)
        #expect(!c.isCustomised(back, in: BindingScope(device: .huge)))
    }

    @Test("Choosing the hardware default where the base remaps stores a passthrough")
    func passthrough() {
        var c = base
        let huge = BindingScope(device: .huge)
        c.setRow(ButtonRow(actionID: ControlDefaults.actionID(for: back)), for: back, in: huge)
        #expect(c.profiles.first?.bindings.first?.action.kind == .passthrough)
        #expect(c.row(for: back, in: huge).actionID == ControlDefaults.actionID(for: back))
        // The HUGE leaves Back alone; the IST Pro still scrolls.
        #expect(c.resolved(device: .huge, app: nil).binding(for: back) == nil)
        #expect(c.resolved(device: .istPro, app: nil).binding(for: back) != nil)
        #expect(!c.resolved(device: .huge, app: nil).swallowedMouseButtons.contains(3))
    }

    @Test("Restoring the default inside a scope with nothing to inherit removes the profile")
    func restoreRemoves() {
        var c = AppConfig(bindings: [])
        let huge = BindingScope(device: .huge)
        c.setRow(mission(), for: fn1, in: huge)
        #expect(c.profiles.count == 1)
        c.setRow(ButtonRow(actionID: ControlDefaults.actionID(for: fn1)), for: fn1, in: huge)
        #expect(c.profiles.isEmpty)
    }

    @Test("An app profile is kept while empty so the app stays listed")
    func emptyAppProfileKept() {
        var c = AppConfig(bindings: [])
        let s = BindingScope(app: "com.app")
        c.setOwnBindings([], in: s, appName: "App")
        #expect(c.profiles.count == 1)
        #expect(c.profiles[0].appName == "App")
    }

    @Test("Profiles survive a round trip and old files load without them")
    func roundTrip() throws {
        var c = base
        c.setRow(mission(), for: back, in: BindingScope(device: .huge, app: "com.app"))
        let decoded = try ConfigStore.decode(ConfigStore.encode(c))
        #expect(decoded == c)
        var json = try JSONSerialization.jsonObject(with: ConfigStore.encode(AppConfig(bindings: []))) as! [String: Any]
        json.removeValue(forKey: "profiles")
        let old = try JSONSerialization.data(withJSONObject: json)
        #expect(try ConfigStore.decode(old).profiles.isEmpty)
    }

    @Test("Half-finished choices stick so their detail field can appear")
    func halfFinished() {
        var c = AppConfig(bindings: [])
        c.setRow(ButtonRow(actionID: ActionCatalog.launch), for: fn1)
        #expect(c.row(for: fn1).actionID == ActionCatalog.launch)
        c.setRow(ButtonRow(actionID: ActionCatalog.customShortcut), for: fn1)
        #expect(c.row(for: fn1).actionID == ActionCatalog.customShortcut)
        c.setRow(ButtonRow(actionID: ActionCatalog.shell, target: "echo hi"), for: fn1)
        #expect(c.row(for: fn1).target == "echo hi")
    }
}
