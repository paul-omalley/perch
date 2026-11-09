import Foundation
@testable import RemapperCore

/// A fake of the app's side of the devices area, built from the `devices` member of a conformance host fixture (docs/conformance/hosts/devices.json): the devices with their controls, the
/// stored bindings and profiles in the shared file format, the macros, the app in front and the keymaps. Writes it applies are noted so a test can see them. Never touches a device.
final class FakeDevicesHost: DevicesHost, @unchecked Sendable {
    var devs: [DeviceFact]
    var snap: BindingSnapshot
    var macroList: [(id: String, name: String)]
    var shortcuts: [String: JSONValue]
    var appRule: String
    var appExampleText: String
    var unsupported: [String: String]
    var active: ActiveContext
    var keymaps: [String: JSONValue]
    var undoMessages: [String] = []
    var editCount = 0
    var renamed: [String] = []
    var forgotten: [String] = []
    var onChange: () -> Void = {}

    init(fixture: JSONValue) {
        devs = (fixture["devices"]?.asArray ?? []).map { d in
            DeviceFact(id: d["id"]?.asString ?? "", name: d["name"]?.asString ?? "", maker: d["maker"]?.asString ?? "", family: d["family"]?.asString ?? "mouse", connected: d["connected"]?.asBool ?? false,
                       transport: d["transport"]?.asString, registered: d["registered"]?.asBool ?? true, builtIn: d["builtIn"]?.asBool ?? false, renamable: d["renamable"]?.asBool ?? false,
                       forgettable: d["forgettable"]?.asBool ?? false, vendorId: d["vendorId"]?.asInt, productId: d["productId"]?.asInt, batteryPercent: d["batteryPercent"]?.asInt, charging: d["charging"]?.asBool,
                       firmware: d["firmware"]?.asString, pages: (d["pages"]?.asArray ?? []).compactMap(\.asString),
                       controls: (d["controls"]?.asArray ?? []).map { ControlFact(kind: $0["kind"]?.asString ?? "", value: $0["value"]?.asInt ?? 0, name: $0["name"]?.asString ?? "") },
                       hasOwnSettings: d["hasOwnSettings"]?.asBool ?? false, notes: (d["notes"]?.asArray ?? []).compactMap(\.asString))
        }
        snap = BindingSnapshot(base: fixture["base"]?.asArray ?? [], profiles: fixture["profiles"]?.asArray ?? [])
        macroList = (fixture["macros"]?.asArray ?? []).map { (id: $0["id"]?.asString ?? "", name: $0["name"]?.asString ?? "") }
        shortcuts = fixture["shortcuts"]?.asObject ?? [:]
        appRule = fixture["appRule"]?.asString ?? "dotted"
        appExampleText = fixture["appExample"]?.asString ?? "com.apple.Safari"
        unsupported = (fixture["unsupported"]?.asObject ?? [:]).compactMapValues { $0.asString }
        let a = fixture["active"]
        active = ActiveContext(app: a?["app"]?.asString, appName: a?["appName"]?.asString, device: a?["device"]?.asString, paused: a?["paused"]?.asBool ?? false)
        keymaps = fixture["keymaps"]?.asObject ?? [:]
    }

    func devices() -> Result<[DeviceFact], Failure> { .success(devs) }
    func bindings() -> Result<BindingSnapshot, Failure> { .success(snap) }
    func macros() -> [(id: String, name: String)] { macroList }

    func editBindings(source: String, apply: Bool, _ body: (BindingSnapshot) -> Result<BindingEdit, Failure>) -> Result<BindingEdit, Failure> {
        let result = body(snap)
        guard apply, case .success(let edit) = result, edit.writes else { return result }
        editCount += 1
        if let m = edit.undoMessage { undoMessages.append(m) }
        if let b = edit.newBase { snap.base = b }
        if let p = edit.newProfiles { snap.profiles = p }
        onChange()
        return result
    }

    func renameDevice(id: String, name: String, source: String, apply: Bool) -> Result<Void, Failure> {
        guard apply else { return .success(()) }
        if let i = devs.firstIndex(where: { $0.id == id }) { devs[i].name = name; renamed.append("\(id)=\(name)") }
        onChange()
        return .success(())
    }

    func forgetDevice(id: String, source: String, apply: Bool) -> Result<ForgetOutcome, Failure> {
        guard let d = devs.first(where: { $0.id == id }) else { return .failure(.notFound(kind: "device", ref: id)) }
        let bindings = DeviceRecords.bindingCount(id, snap), profiles = BindingTable.scopes(snap).filter { $0.scope.device == id && $0.scope.app != nil }.count
        if apply {
            devs.removeAll { $0.id == id }
            snap.profiles.removeAll { BindingTable.profileScope($0).device == id }
            forgotten.append(id); undoMessages.append("Forgot \(d.name)")
            onChange()
        }
        return .success(ForgetOutcome(name: d.name, removedSettings: d.hasOwnSettings, removedBindings: bindings, removedProfiles: profiles))
    }

    func parseShortcut(_ text: String) -> [String: JSONValue]? { shortcuts[text.lowercased()]?.asObject }

    func describeShortcut(_ action: JSONValue) -> String? {
        func key(_ v: JSONValue) -> String { "\(v["keyCode"]?.asInt ?? -1)|" + (v["modifiers"]?.asArray ?? []).compactMap(\.asString).sorted().joined(separator: ",") }
        let want = key(action)
        return shortcuts.first { key($0.value) == want }?.key
    }

    func actionSupport(_ action: JSONValue) -> String? {
        if let k = action["kind"]?.asString, let r = unsupported[k] { return r }
        if let p = action["preset"]?.asString, let r = unsupported[p] { return r }
        return nil
    }

    func activeContext() -> ActiveContext { active }

    func keymap(board: String) -> KeymapResult {
        guard let k = keymaps[board] else { return .unknownBoard }
        if let why = k["notAvailable"]?.asString { return .notAvailable(why) }
        let keys: [[[String?]]] = (k["keys"]?.asArray ?? []).map { ($0.asArray ?? []).map { ($0.asArray ?? []).map { $0.asString } } }
        return .keymap(KeymapInfo(board: board, name: k["name"]?.asString ?? "", layers: k["layers"]?.asInt ?? keys.count, rows: k["rows"]?.asInt ?? 0, columns: k["columns"]?.asInt ?? 0, keys: keys))
    }

    func keymapSupport() -> String? { keymaps.isEmpty ? "No keyboard keymap has been read." : nil }

    func normaliseApp(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespaces)
        if appRule == "exe" { let l = t.lowercased(); return l.hasSuffix(".exe") && l.count > 4 ? l : nil }
        guard !t.lowercased().hasSuffix(".exe"), t.range(of: "^[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+$", options: .regularExpression) != nil else { return nil }
        return t
    }

    var appExample: String { appExampleText }
}
