import Foundation

// The device shapes (docs/cli-api-v2.md section 9, `resources.schema.json#/$defs/device`), built from what the app knows (`DeviceFact`) and the bindings. Pure. Mirrors DeviceRecords.cs.

public enum DeviceRecords {
    public static let families = ["mouse", "trackball", "keyboard", "trackpad", "other"]

    static func hex4(_ n: Int?) -> JSONValue { n.map { .string(String(format: "%04x", $0)) } ?? .null }

    static func profiles(of id: String, _ snap: BindingSnapshot) -> [(scope: BindingScope2, appName: String?, bindings: [JSONValue])] {
        BindingTable.scopes(snap).filter { $0.scope.device == id }
    }

    public static func bindingCount(_ id: String, _ snap: BindingSnapshot) -> Int { profiles(of: id, snap).reduce(0) { $0 + $1.bindings.count } }
    public static func appProfileCount(_ id: String, _ snap: BindingSnapshot) -> Int { profiles(of: id, snap).filter { $0.scope.app != nil }.count }

    /// The device as `device list` prints it.
    public static func listEntry(_ f: DeviceFact, _ snap: BindingSnapshot) -> JSONValue {
        let n = bindingCount(f.id, snap)
        var battery: JSONValue = .null
        if let p = f.batteryPercent { var b: [String: JSONValue] = ["percent": .num(p)]; if let c = f.charging { b["charging"] = .bool(c) }; battery = .object(b) }
        return [
            "id": .string(f.id), "name": .string(f.name), "maker": .string(f.maker), "family": .string(f.family),
            "connected": .bool(f.connected), "state": .string(f.connected ? "connected" : "not-connected"), "transport": .opt(f.transport),
            "registered": .bool(f.registered), "builtIn": .bool(f.builtIn), "vendorId": hex4(f.vendorId), "productId": hex4(f.productId),
            "battery": battery, "firmware": .opt(f.firmware), "pages": .array(f.pages.map { .string($0) }),
            "hasOwnSettings": .bool(f.hasOwnSettings), "hasOwnBindings": .bool(n > 0), "bindingCount": .num(n), "appProfileCount": .num(appProfileCount(f.id, snap)),
            "canRename": .bool(f.renamable), "canForget": .bool(f.forgettable),
        ]
    }

    /// Everything the app knows about the device: the list entry plus its controls (each with the all-apps binding it has, if any), its app profiles and where its settings are.
    public static func show(_ f: DeviceFact, _ snap: BindingSnapshot, _ ctx: BindingCodec.ActionContext) -> JSONValue {
        var o = listEntry(f, snap).asObject ?? [:]
        let own = BindingTable.records(snap).filter { $0.scope == BindingScope2(device: f.id) }
        var controls: [JSONValue] = []
        for c in f.controls {
            let t = TriggerRef(kind: c.kind, value: c.value)
            var e: [String: JSONValue] = ["trigger": BindingTable.triggerView(t, controls: f.controls), "hardwareId": .string(BindingCodec.hardwareId(t))]
            if let r = own.first(where: { $0.trigger == t }) {
                e["bindingId"] = .string(r.id)
                e["action"] = BindingCodec.actionView(r.stored["action"] ?? ["kind": "none"], ctx)["title"] ?? .null
            }
            controls.append(.object(e))
        }
        o["controls"] = .array(controls)
        o["apps"] = .array(profiles(of: f.id, snap).filter { $0.scope.app != nil }.map { p in
            ["id": .string(BindingCodec.profileId(device: f.id, app: p.scope.app)), "app": .opt(p.scope.app), "appName": .opt(p.appName), "bindingCount": .num(p.bindings.count)]
        })
        o["settings"] = ["scope": "device", "device": .string(f.id), "command": .string("perch setting list --device \(f.id)"), "hasOwn": .bool(f.hasOwnSettings)]
        o["notes"] = .array(f.notes.map { .string($0) })
        return .object(o)
    }

    /// The payload of `device.connected`, `device.disconnected` and `device.changed`: the device's id (the same string the config uses), name and family.
    public static func eventDevice(id: String, name: String, family: String?) -> JSONValue {
        var o: [String: JSONValue] = ["id": .string(id), "name": .string(name)]
        if let family { o["family"] = .string(family) }
        return .object(o)
    }

    /// The family word for a device kind id when the host has nothing better (events about a device that is no longer listed).
    public static func familyOf(id: String, isTrackball: Bool = false) -> String {
        if id == "trackpad" { return "trackpad" }
        if id.hasPrefix("kbd-") { return "keyboard" }
        return isTrackball ? "trackball" : "mouse"
    }
}
