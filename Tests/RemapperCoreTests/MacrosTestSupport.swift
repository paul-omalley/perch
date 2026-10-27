import Foundation
@testable import RemapperCore

/// A fake of the app's side of the macros area, built from the `macros` member of a conformance host fixture (docs/conformance/hosts/macros.json): the macro list in memory,
/// a player that finishes at once, holds until stopped, or refuses, and the keyboards. Writes it applies are noted so a test can see them. Never types or clicks.
final class FakeMacrosHost: MacrosHost, @unchecked Sendable {
    private let lock = NSLock()
    var list: [JSONValue]
    var bindings: [String: Int]
    var runMode: String
    var idCounter: Int
    var boards: [KeyboardBoardInfo]
    var running: [String: (Int, Int, String) -> Void] = [:]
    var ends: [String: (String, Int, Int) -> Void] = [:]
    var undoMessages: [String] = []
    var stopped: [String] = []
    var started: [String] = []
    var editCount = 0
    var onChange: () -> Void = {}

    init(fixture: JSONValue) {
        list = fixture["list"]?.asArray ?? []
        bindings = (fixture["bindings"]?.asObject ?? [:]).compactMapValues { $0.asInt }
        runMode = fixture["runMode"]?.asString ?? "instant"
        idCounter = fixture["idStart"]?.asInt ?? 1
        boards = (fixture["keyboards"]?.asArray ?? []).map { b in
            let slots: [[KeyboardMacroAction]] = (b["slots"]?.asArray ?? []).map { slot in
                (slot.asArray ?? []).map { a in
                    KeyboardMacroAction(type: a["type"]?.asString ?? "raw", text: a["text"]?.asString, keycode: a["keycode"]?.asInt, key: a["key"]?.asString, ms: a["ms"]?.asInt, bytes: a["bytes"]?.asArray?.compactMap { $0.asInt })
                }
            }
            return KeyboardBoardInfo(id: b["id"]?.asString ?? "", name: b["name"]?.asString ?? "", vendorId: b["vendorId"]?.asInt ?? 0, productId: b["productId"]?.asInt ?? 0,
                                     macrosRead: b["macrosRead"]?.asBool ?? true, macroCount: b["macroCount"]?.asInt, macroBufferSize: b["macroBufferSize"]?.asInt, slots: slots)
        }
    }

    func macros() -> Result<[JSONValue], Failure> { .success(list) }
    func bindingCounts() -> [String: Int] { bindings }
    func newMacroId() -> String { lock.lock(); defer { lock.unlock() }; let n = idCounter; idCounter += 1; return String(format: "00000000-0000-4000-8000-%012x", n) }

    func edit(source: String, apply: Bool, _ body: ([JSONValue], [String: Int]) -> Result<MacroEdit, Failure>) -> Result<MacroEdit, Failure> {
        let result = body(list, bindings)
        guard apply, case .success(let edit) = result, let newList = edit.newList else { return result }
        editCount += 1
        for id in edit.stop { stopRun(id: id) }
        if let m = edit.undoMessage { undoMessages.append(m) }
        list = newList
        onChange()
        return result
    }

    func runningIds() -> Set<String> { Set(running.keys) }

    func startRun(macro: JSONValue, onStep: @escaping (Int, Int, String) -> Void, onEnd: @escaping (String, Int, Int) -> Void) -> MacroRunStart {
        let id = (macro["id"]?.asString ?? "").lowercased()
        let steps = macro["steps"]?.asArray ?? []
        switch runMode {
        case "busy": return .busy
        case "paused": return .paused
        case "permission": return .needsPermission("accessibility")
        case "hold":
            started.append(id)
            running[id] = onStep; ends[id] = onEnd
            onStep(1, steps.count, steps.first?["type"]?.asString ?? "unknown")
            return .started
        default:
            started.append(id)
            onStep(1, steps.count, steps.first?["type"]?.asString ?? "unknown")
            onEnd("completed", 1, 20)
            return .started
        }
    }

    @discardableResult func stopRun(id: String) -> Bool {
        let key = id.lowercased()
        guard let end = ends[key] else { return false }
        ends[key] = nil; running[key] = nil
        stopped.append(key)
        end("stopped", 0, 500)
        return true
    }

    @discardableResult func stopAllRuns() -> Int {
        let ids = Array(running.keys)
        for id in ids { stopRun(id: id) }
        return ids.count
    }

    func keyboards() -> [KeyboardBoardInfo] { boards }
}
