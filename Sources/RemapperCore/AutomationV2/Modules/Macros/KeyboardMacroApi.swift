import Foundation

/// Keyboard macros (VIA and Vial boards): what the keyboard holds, shown read-only (docs/cli-api-v2.md section 9). They are bytes in the keyboard's own memory and the firmware
/// plays them, so there is no run command, and in this release no write: the routes for writing exist only to say so.
public enum KeyboardMacroApi {
    public static let writeReason = "Keyboard macros are read-only through the API in this release. Edit them in the Perch app, under Keyboards, Macros."

    public static func actionJSON(_ a: KeyboardMacroAction) -> JSONValue {
        switch a.type {
        case "text": return ["type": "text", "text": .string(a.text ?? "")]
        case "delay": return ["type": "delay", "ms": .num(a.ms ?? 0)]
        case "raw": return ["type": "raw", "bytes": .array((a.bytes ?? []).map { .num($0) })]
        default:
            var o: [String: JSONValue] = ["type": .string(a.type), "keycode": .num(a.keycode ?? 0)]
            if let key = a.key { o["key"] = .string(key) }
            return .object(o)
        }
    }

    public static func isSensitive(_ a: KeyboardMacroAction) -> Bool { a.type == "text" && !(a.text ?? "").isEmpty }

    /// An action as an export item has it: typed text is set to null and named in `_redacted` unless `includeSensitive`.
    static func exportAction(_ a: KeyboardMacroAction, includeSensitive: Bool) -> JSONValue {
        guard !includeSensitive, isSensitive(a) else { return actionJSON(a) }
        return ["type": "text", "text": .null, "_redacted": ["text"]]
    }

    public static func boardEntry(_ b: KeyboardBoardInfo) -> JSONValue {
        ["id": .string(b.id), "name": .string(b.name), "vendorId": .num(b.vendorId), "productId": .num(b.productId), "connected": true,
         "macrosRead": .bool(b.macrosRead), "macroCount": b.macroCount.map { .num($0) } ?? .null, "macroBufferSize": b.macroBufferSize.map { .num($0) } ?? .null,
         "macrosWritable": false]
    }

    static func boardRef(_ b: KeyboardBoardInfo) -> JSONValue { ["id": .string(b.id), "name": .string(b.name)] }

    /// `GET /v2/keyboards/{board}/macros`.
    public static func slotList(_ b: KeyboardBoardInfo) -> JSONValue {
        let items: [JSONValue] = b.slots.enumerated().map { i, actions in
            ["slot": .num(i), "empty": .bool(actions.isEmpty), "actionCount": .num(actions.count), "containsSensitive": .bool(actions.contains(where: isSensitive))]
        }
        return ["board": boardRef(b), "macrosRead": .bool(b.macrosRead), "macroCount": b.macroCount.map { .num($0) } ?? .null,
                "macroBufferSize": b.macroBufferSize.map { .num($0) } ?? .null, "writable": false, "items": .array(items)]
    }

    /// `GET /v2/keyboards/{board}/macros/{slot}`.
    public static func slotShow(_ b: KeyboardBoardInfo, slot: Int) -> JSONValue {
        let actions = b.slots[slot]
        return ["board": boardRef(b), "slot": .num(slot), "empty": .bool(actions.isEmpty), "containsSensitive": .bool(actions.contains(where: isSensitive)),
                "actions": .array(actions.map(actionJSON))]
    }

    /// The export file for the given slots (all non-empty slots when none are given).
    public static func exportFile(_ b: KeyboardBoardInfo, slots: [Int]?, includeSensitive: Bool, version: String, platform: String, exportedAt: String) -> JSONValue {
        let wanted = slots ?? b.slots.indices.filter { !b.slots[$0].isEmpty }
        let items: [JSONValue] = wanted.map { slot in
            ["board": ["id": .string(b.id), "name": .string(b.name), "vendorId": .num(b.vendorId), "productId": .num(b.productId)], "slot": .num(slot),
             "actions": .array(b.slots[slot].map { exportAction($0, includeSensitive: includeSensitive) })]
        }
        let sensitive = includeSensitive && wanted.contains { b.slots[$0].contains(where: isSensitive) }
        return ["format": "perch.export", "version": 1, "kind": "keyboard-macros", "exportedAt": .string(exportedAt),
                "source": ["app": "Perch", "version": .string(version), "platform": .string(platform), "apiVersion": .string(AutomationAPI.version)],
                "redacted": .bool(!includeSensitive), "containsSensitive": .bool(sensitive), "items": .array(items)]
    }
}
