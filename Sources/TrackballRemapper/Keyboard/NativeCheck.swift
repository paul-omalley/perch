import AppKit
import RemapperCore

/// `--native-check <prefix>`: drives the real `KeyboardBoard` (reading, editing, undo, backup and restore of RMK native key actions) against a pretend Velvet
/// (`ErgohavenSimulator`) and writes `<prefix>-report.txt`. No hardware is touched: the board's transport is the simulator. It refuses to run unless
/// `PERCH_REGISTRY_DIR` points somewhere else, because the board writes safety copies into Perch's history folder.
@MainActor
enum NativeCheck {
    private struct Report {
        var lines: [String] = []
        var failures = 0
        mutating func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            lines.append((ok ? "ok    " : "FAIL  ") + name + (ok || detail.isEmpty ? "" : "  (\(detail))"))
            if !ok { failures += 1 }
        }
    }

    static func start(prefix: String) {
        guard let registry = ProcessInfo.processInfo.environment["PERCH_REGISTRY_DIR"], !registry.isEmpty else {
            print("native check: set PERCH_REGISTRY_DIR to an empty scratch folder first (the check writes safety copies there instead of into Perch's history)")
            exit(2)
        }
        let root = ProcessInfo.processInfo.environment["PERCH_DEMO_VELVET"] ?? FileManager.default.currentDirectoryPath
        Task { @MainActor in
            var report = Report()
            await run(root: URL(fileURLWithPath: root), registry: URL(fileURLWithPath: registry), &report)
            let text = "Perch native action check (against a pretend Velvet; no hardware)\n" + report.lines.joined(separator: "\n") + "\n\(report.failures == 0 ? "All passed" : "\(report.failures) failed")\n"
            try? text.write(toFile: prefix + "-report.txt", atomically: true, encoding: .utf8)
            print(text)
            exit(report.failures == 0 ? 0 : 1)
        }
    }

    private static func waitUntil(_ seconds: Double = 6, _ condition: @MainActor () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if condition() { return true }; try? await Task.sleep(for: .milliseconds(40)) }
        return condition()
    }

    private static func hex(_ bytes: [UInt8]?) -> String { bytes.map { $0.map { String(format: "%02x", $0) }.joined(separator: " ") } ?? "none" }

    /// A board on a pretend Velvet, read and ready.
    private static func board(root: URL, locked: Bool = false, populated: Bool = true, capabilities: Ergohaven.Capabilities = Ergohaven.Capabilities(rawValue: 0x00FF))
        async -> (board: KeyboardBoard, sim: ErgohavenSimulator)? {
        guard let demo = KeyboardService.makeDemoVelvet(root: root, locked: locked, populated: populated, capabilities: capabilities) else { return nil }
        let board = KeyboardBoard(kind: DeviceKind.keyboard(vendorID: 0xE126, productID: 0x00BE), vendorID: 0xE126, productID: 0x00BE,
                                  definition: demo.definition.definition, transport: demo.transport, vial: demo.info)
        board.load()
        _ = await waitUntil { !board.loading && board.keymap != nil && (!populated || capabilities.isEmpty || !board.nativeActions.isEmpty || !capabilities.contains(.keyActions)) }
        try? await Task.sleep(for: .milliseconds(300))
        return (board, demo.simulator)
    }

    private static func run(root: URL, registry: URL, _ r: inout Report) async {
        guard let (board, sim) = await board(root: root) else { r.check("the demo Velvet could be built from docs/fixtures/vial", false, root.path); return }
        let key = { (layer: Int, row: Int, col: Int) in KeyboardBoard.NativeKey(layer: layer, row: row, col: col) }
        let flat = { (layer: Int, row: Int, col: Int) in sim.flat(layer: layer, row: row, col: col) }

        // Reading.
        r.check("the scan found the 11 native keys", board.nativeActions.count == 11, "\(board.nativeActions.count)")
        r.check("capabilities are the Velvet's 0x00FF", board.ergohavenCapabilities?.rawValue == 0x00FF)
        r.check("a Universal comma reads as ,", board.nativeLabel(layer: 0, row: 6, col: 2)?.main == ",")
        r.check("a mod-tap reads as Esc with the hold under it", board.nativeLabel(layer: 0, row: 0, col: 0) == QMKKeycode.Label("Esc", sub: "⌃", kind: .modTap), "\(String(describing: board.nativeLabel(layer: 0, row: 0, col: 0)))")
        r.check("the tooltip says the key holds a native action", board.keyHelp(layer: 0, row: 6, col: 3)?.contains("native action") == true)
        r.check("a plain key keeps its own label", board.keyLabel(layer: 0, row: 0, col: 1)?.main == "Q")
        r.check("the combo and tap dance natives were found", board.dynamicNatives.count == 3, "\(board.dynamicNatives.count)")
        board.loadDynamicEntries(.combo); board.loadDynamicEntries(.tapDance); board.loadComboLayers()
        _ = await waitUntil { board.dynamicEntries[.combo] != nil && board.dynamicEntries[.tapDance] != nil && board.comboLayersRead && !board.comboLayers.isEmpty }
        let summary = board.dynamicEntries[.combo]?[0].map { board.dynamicSummary(.combo, index: 0, entry: $0) }
        r.check("the combo's list line names its native output and layer", summary == "A + S → ! Universal, layer 0 only", summary ?? "nil")
        let dance = board.dynamicEntries[.tapDance]?[4].map { board.dynamicSummary(.tapDance, index: 4, entry: $0) }
        r.check("the tap dance's list line names its native fields", dance?.contains("hold Repeat") == true && dance?.contains("double tap ( Universal") == true, dance ?? "nil")
        r.check("the snapshot state carries the 11 natives", board.currentState()?.nativeActions?.count == 11)
        let layout = try? board.layoutText(includeMacros: false)
        r.check("a VIA layout file can still be made, and is valid JSON", layout.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } != nil)

        // Editing: a new native action on a plain key, then undo.
        let target = (layer: 0, row: 1, col: 1)
        let bang = RMK.Universal.action(forSymbol: RMK.Universal.symbols[4])
        let codeBefore = board.code(layer: 0, row: 1, col: 1)
        var done = false
        board.setNativeAction(layer: target.layer, row: target.row, col: target.col, action: bang) { _ in done = true }
        _ = await waitUntil { done }
        r.check("the native action reached the keyboard", sim.natives[flat(0, 1, 1)] == bang.bytes, hex(sim.natives[flat(0, 1, 1)]))
        r.check("it was written with the set frame and read back", sim.writes.contains { $0.starts(with: [0x07, 0xE8, 0x03, 0x01, 0, 1, 1, 3, 0x02, 0x13, 0x94]) })
        r.check("the board shows it", board.nativeAction(layer: 0, row: 1, col: 1) == bang && board.nativeNote == nil)
        r.check("a backup was made before the first change", board.backupURL != nil)
        r.check("Undo is ready", board.canUndo)
        board.undo()
        _ = await waitUntil { sim.natives[flat(0, 1, 1)] == nil && board.nativeActions[key(0, 1, 1)] == nil }
        r.check("Undo took it back to the plain key", sim.natives[flat(0, 1, 1)] == nil && board.code(layer: 0, row: 1, col: 1) == codeBefore)

        // Editing: replace a native action, then undo puts the old one back.
        let oldComma = sim.natives[flat(0, 6, 2)]
        done = false
        board.setNativeAction(layer: 0, row: 6, col: 2, action: .single(.special(1))) { _ in done = true }
        _ = await waitUntil { done }
        r.check("a native action was replaced by the repeat key", sim.natives[flat(0, 6, 2)] == RMK.KeyAction.single(.special(1)).bytes)
        board.undo()
        _ = await waitUntil { sim.natives[flat(0, 6, 2)] == oldComma }
        r.check("Undo put the old native action back", sim.natives[flat(0, 6, 2)] == oldComma, hex(sim.natives[flat(0, 6, 2)]))

        // A plain key over a native one takes its place, even when the code under it is the same.
        let plainCode = board.code(layer: 0, row: 6, col: 3) ?? 0
        board.setKey(layer: 0, row: 6, col: 3, code: plainCode)
        _ = await waitUntil { sim.natives[flat(0, 6, 3)] == nil && board.nativeActions[key(0, 6, 3)] == nil }
        r.check("a plain key written over a native one replaced it", sim.natives[flat(0, 6, 3)] == nil && board.nativeActions[key(0, 6, 3)] == nil)
        board.undo()
        _ = await waitUntil { sim.natives[flat(0, 6, 3)] != nil }
        r.check("Undo brought the native action back", sim.natives[flat(0, 6, 3)] == RMK.Universal.action(forSymbol: RMK.Universal.symbols[0]).bytes)

        // Dynamic actions and combo layers.
        done = false
        board.setDynamicNative(.comboOutput(index: 2), action: RMK.Universal.action(forSymbol: RMK.Universal.symbols[5])) { _ in done = true }
        _ = await waitUntil { done }
        r.check("a combo output took a native action", sim.dynamicNatives[2] == RMK.Universal.action(forSymbol: RMK.Universal.symbols[5]).bytes && board.dynamicNative(.comboOutput(index: 2)) != nil)
        done = false
        board.setDynamicNative(.morse(index: 3, field: .doubleTap), action: .single(.special(1))) { _ in done = true }
        _ = await waitUntil { done }
        r.check("a tap dance field took a native action", sim.dynamicNatives[sim.comboCount + 3 * 4 + 2] == RMK.KeyAction.single(.special(1)).bytes)
        done = false
        board.setComboLayer(index: 2, layer: 3) { _ in done = true }
        _ = await waitUntil { done }
        r.check("a combo was limited to a layer and read back", sim.comboLayers[2] == 3 && board.comboLayers[2] == 3)
        done = false
        board.setComboLayer(index: 2, layer: nil) { _ in done = true }
        _ = await waitUntil { done }
        r.check("and set back to every layer", sim.comboLayers[2] == nil && board.comboLayers[2] == nil)

        // Backup, a change, restore.
        let file = registry.appendingPathComponent("native-check-backup.json")
        let original = sim.natives
        if let map = board.keymap { _ = try? board.writeBackup(map, to: file) }
        let saved = (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        r.check("the backup file lists the native actions", (saved?["nativeActions"] as? [[String: Any]])?.count == original.count, "\((saved?["nativeActions"] as? [Any])?.count ?? -1) of \(original.count)")
        r.check("each one is kept as hex bytes", (saved?["nativeActions"] as? [[String: Any]])?.allSatisfy { ($0["hex"] as? String)?.isEmpty == false } == true)
        done = false
        board.setNativeAction(layer: 0, row: 6, col: 2, action: .single(.layerOn(2)), recordUndo: false) { _ in done = true }
        _ = await waitUntil { done }
        board.setKey(layer: 0, row: 6, col: 3, code: 0x0004, recordUndo: false)
        done = false
        board.setNativeAction(layer: 1, row: 0, col: 0, action: .single(.user(0xB0)), recordUndo: false) { _ in done = true }
        _ = await waitUntil { done }
        r.check("the keys were changed after the backup", sim.natives != original)
        let restored = (try? board.restore(from: file)) ?? -1
        _ = await waitUntil { sim.natives == original }
        r.check("restoring the backup put every native action back and removed the extra one", sim.natives == original, "restored \(restored); \(sim.natives.count) vs \(original.count)")

        // An old backup (no native list) leaves the native keys alone.
        if var old = saved { old["nativeActions"] = nil
            let oldFile = registry.appendingPathComponent("native-check-old.json")
            if let data = try? JSONSerialization.data(withJSONObject: old) { try? data.write(to: oldFile) }
            sim.natives[flat(1, 0, 0)] = RMK.KeyAction.single(.user(0xB1)).bytes
            board.setNativeAction(layer: 1, row: 0, col: 0, action: .single(.user(0xB1)), recordUndo: false)
            _ = await waitUntil { board.nativeActions[key(1, 0, 0)] != nil }
            _ = try? board.restore(from: oldFile)
            try? await Task.sleep(for: .milliseconds(600))
            r.check("an old backup without native actions loads and leaves the native keys as they are", sim.natives[flat(1, 0, 0)] != nil && sim.natives[flat(0, 6, 2)] != nil)
            sim.natives[flat(1, 0, 0)] = nil
        }

        // A snapshot restore.
        if let state = board.currentState() {
            done = false
            board.setNativeAction(layer: 0, row: 7, col: 2, action: .single(.special(1)), recordUndo: false) { _ in done = true }
            _ = await waitUntil { done }
            let report = await board.restore(to: state)
            r.check("a snapshot restore put the native action back", sim.natives[flat(0, 7, 2)] == original[flat(0, 7, 2)] && report.failure == nil, report.failure ?? "")
        }

        // Refusals.
        if let (basic, basicSim) = await self.board(root: root, capabilities: [.keyActions]) {
            basic.setNativeAction(layer: 0, row: 1, col: 1, action: bang)
            try? await Task.sleep(for: .milliseconds(300))
            r.check("a keyboard without the Universal Symbols bit refuses a Universal symbol", basicSim.writes.isEmpty && basic.nativeNote?.contains("does not support") == true, basic.nativeNote ?? "no note")
            r.check("and offers no native editing of combos", !basic.canEditDynamicNative(.comboOutput(index: 0)) && !basic.canEditComboLayers)
        }
        if let (none, noneSim) = await self.board(root: root, capabilities: []) {
            none.setNativeAction(layer: 0, row: 1, col: 1, action: .single(.layerOn(1)))
            r.check("a keyboard with no native capability takes nothing", noneSim.writes.isEmpty && !none.canEditNative && none.nativeBackup == nil)
        }
        if let (locked, lockedSim) = await self.board(root: root, locked: true) {
            locked.setNativeAction(layer: 0, row: 1, col: 1, action: bang)
            locked.setDynamicNative(.comboOutput(index: 2), action: bang)
            locked.setComboLayer(index: 2, layer: 1)
            locked.setKey(layer: 0, row: 6, col: 3, code: 0x0004)
            try? await Task.sleep(for: .milliseconds(300))
            r.check("a locked keyboard takes no write at all", lockedSim.writes.isEmpty, "\(lockedSim.writes.count) writes")
            r.check("and the person is told to unlock it", locked.lockNotice == KeyboardBoard.lockedMessage)
        }
    }
}
