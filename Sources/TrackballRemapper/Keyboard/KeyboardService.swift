import AppKit
import Foundation
import IOKit
import IOKit.hid
import RemapperCore

/// Finds the definition of a VIA keyboard: the JSON its configurator loads. Looked for in the app, then in the
/// folder the person can drop their own into.
enum KeyboardDefinitions {
    static func key(_ vendorID: Int, _ productID: Int) -> String { String(format: "%04x-%04x", vendorID, productID) }

    static var userFolder: URL {
        DeviceRegistryStore.folder.appendingPathComponent("keyboard-definitions", isDirectory: true)
    }

    /// A Vial keyboard's own definition, kept per keyboard (USB IDs and the keyboard's id) so a different keyboard, or one that has been
    /// given another id, reads its own again. It is the keyboard's own word, so it is preferred to any file the person supplied.
    static func vialCacheURL(vendorID: Int, productID: Int, keyboardID: String) -> URL {
        userFolder.appendingPathComponent("vial-\(key(vendorID, productID))-\(keyboardID).json")
    }

    static func cacheVial(_ definition: VialDefinition, vendorID: Int, productID: Int, keyboardID: String) {
        do {
            try FileManager.default.createDirectory(at: userFolder, withIntermediateDirectories: true)
            try definition.json.write(to: vialCacheURL(vendorID: vendorID, productID: productID, keyboardID: keyboardID), options: .atomic)
        } catch { Log.info("could not keep the Vial definition for \(key(vendorID, productID)): \(error.localizedDescription)") }
    }

    /// The most recently kept Vial definition for these USB IDs, or the one for this exact keyboard id.
    static func cachedVial(vendorID: Int, productID: Int, keyboardID: String? = nil) -> VialDefinition? {
        let prefix = "vial-\(key(vendorID, productID))-"
        let urls: [URL]
        if let keyboardID { urls = [vialCacheURL(vendorID: vendorID, productID: productID, keyboardID: keyboardID)] }
        else {
            let all = (try? FileManager.default.contentsOfDirectory(at: userFolder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            urls = all.filter { $0.lastPathComponent.hasPrefix(prefix) && $0.pathExtension == "json" }.sorted {
                let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return a > b
            }
        }
        for url in urls { if let data = try? Data(contentsOf: url), let def = try? VialDefinition.parse(json: data) { return def } }
        return nil
    }

    static func load(vendorID: Int, productID: Int) -> VIADefinition? {
        // A Vial keyboard's own definition beats a file for the same USB IDs.
        if let vial = cachedVial(vendorID: vendorID, productID: productID) { return vial.definition }
        let k = key(vendorID, productID)
        let candidates = [Bundle.main.url(forResource: "via-def-\(k)", withExtension: "json"),
                          userFolder.appendingPathComponent("\(k).json")]
        for url in candidates.compactMap({ $0 }) {
            if let data = try? Data(contentsOf: url), let def = try? VIADefinition.decodeAny(data) { return def }
        }
        return nil
    }

    /// Keep a definition the person supplied.
    @discardableResult
    static func install(_ data: Data, vendorID: Int, productID: Int) throws -> VIADefinition {
        let def = try VIADefinition.decodeAny(data)
        try FileManager.default.createDirectory(at: userFolder, withIntermediateDirectories: true)
        try data.write(to: userFolder.appendingPathComponent("\(key(vendorID, productID)).json"), options: .atomic)
        return def
    }
}

/// One VIA keyboard that is plugged in: what it holds (read from it) and the edits Perch makes to it.
final class KeyboardBoard: ObservableObject, Identifiable {
    let kind: DeviceKind
    let vendorID: Int
    let productID: Int
    let definition: VIADefinition
    fileprivate let transport: VIATransport
    private let work: DispatchQueue

    var id: String { kind.rawValue }

    // MARK: Vial

    /// What Perch knows about a Vial keyboard's lock, beyond the definition it was drawn from. Nil for a plain VIA keyboard.
    struct VialState: Equatable {
        var protocolVersion: Int
        var keyboardID: String
        var extras: VialExtras
        var unlock = VialUnlock()
        /// False until the keyboard has said whether it is locked (a failed read leaves it unknown, and Perch then lets the keyboard decide).
        var lockRead = false
        var isUnlocked: Bool { unlock.isUnlocked }
        var isLocked: Bool { lockRead && !unlock.isUnlocked }
    }

    @Published private(set) var vial: VialState?
    var isVial: Bool { vial != nil }
    /// Set when a change was refused because the keyboard is locked; the page shows it. Cleared once the keyboard is unlocked.
    @Published private(set) var lockNotice: String?
    static let lockedMessage = "Unlock the keyboard first. Vial keeps a locked keyboard from being changed: press Unlock and hold the keys it shows."
    private var vialBackgroundWork: DispatchWorkItem?
    /// The lock as the transport's worker thread sees it.
    private let lockGate = LockGate()
    private var unlockStartedAt = Date()

    /// "row 1, column 3 and row 1, column 4".
    static func holdText(_ keys: [Vial.UnlockKey]) -> String {
        let parts = keys.map { "row \($0.row), column \($0.col)" }
        return parts.count < 3 ? parts.joined(separator: " and ") : parts.dropLast().joined(separator: ", ") + " and " + parts[parts.count - 1]
    }

    /// True when a Vial keyboard is known to be locked.
    var writesAreLocked: Bool { vial?.isLocked ?? false }

    /// Refuse a change to a locked keyboard, saying why. False means go ahead (and always for a plain VIA keyboard).
    @discardableResult
    private func refuseWhileLocked() -> Bool {
        guard writesAreLocked else { return false }
        lockNotice = Self.lockedMessage
        Log.info("keyboard \(definition.name): a change was refused because the keyboard is locked")
        return true
    }

    @Published private(set) var keymap: VIAKeymap?
    @Published private(set) var layoutOptions: [Int] = []
    @Published private(set) var protocolVersion = 0
    /// Perch numbers keys the way VIA protocol 12 and later does; an older board numbers some of them differently.
    /// A Vial board numbers its keys by its Vial protocol instead (6 and later is the current QMK numbering), whatever VIA protocol it also reports.
    var hasOlderProtocol: Bool {
        if let vial { return vial.protocolVersion < 6 }
        return protocolVersion != 0 && protocolVersion < 12
    }
    /// The protocol number the key tables and layout files go by: a Vial board on the current numbering counts as VIA 12.
    private var numberingProtocol: Int { vial.map { $0.protocolVersion >= 6 ? max(protocolVersion, 12) : protocolVersion } ?? protocolVersion }
    @Published private(set) var macroCount = 0
    @Published private(set) var macroBufferSize = 0
    /// Every macro, read from the keyboard.
    @Published private(set) var macros: [[MacroAction]] = []
    @Published private(set) var macrosSaving = false
    /// The raw macro buffer as last read or written (used for backups and to know how much to overwrite).
    private var macroBytes: [UInt8] = []
    @Published private(set) var loading = true
    @Published private(set) var progress = 0.0
    @Published private(set) var problem: String?
    /// The backup made before this session's first change.
    @Published private(set) var backupURL: URL?
    @Published private(set) var canUndo = false

    /// `joined` means "undo the entry before this one too": a pair of layers edited together, or a whole copy of one set of layers onto the other.
    /// `native` is the native action the key held before the change (the firmware's bytes), nil for a plain key.
    private var undoStack: [(layer: Int, row: Int, col: Int, old: UInt16, joined: Bool, native: [UInt8]?)] = []
    private var backedUp = false

    /// One turn of a knob on one layer. A knob's turns are stored apart from the matrix, so Perch addresses them as
    /// keys on negative rows: row -1 is the first knob, column 0 its anticlockwise turn and column 1 its clockwise one.
    struct EncoderSlot: Hashable { let layer: Int; let index: Int; let clockwise: Bool }
    @Published private(set) var encoderCodes: [EncoderSlot: UInt16] = [:]

    static func encoderRow(_ index: Int) -> Int { -1 - index }

    /// Where a key or knob turn is, in words.
    static func placeName(row: Int, col: Int) -> String {
        row < 0 ? "knob \(-row), turning \(col == 1 ? "right" : "left")" : "row \(row), column \(col)"
    }

    /// The code at a key, or at a knob turn (negative row).
    func code(layer: Int, row: Int, col: Int) -> UInt16? {
        row < 0 ? encoderCodes[EncoderSlot(layer: layer, index: -1 - row, clockwise: col == 1)] : keymap?.code(layer: layer, row: row, col: col)
    }

    /// The current value of each of the keyboard's own menu controls (lighting, settings), by control name.
    @Published private(set) var menuValues: [String: Int] = [:]
    @Published private(set) var menusLoading = false
    private var menuPending: [String: (VIAMenu, Int)] = [:]
    private var menuFlushScheduled = false
    private var menuSaveChannels: Set<UInt8> = []
    private var menuSaveWork: DispatchWorkItem?

    /// A board made for the pictures and the accessibility check (`KeyboardPictures`), on a pretend keyboard: it writes nothing outside itself (no history
    /// snapshot, no safety copy, no remembered layout, no saved preference), and `pictureKeychron` / `pictureOSLayers` stand in for the photo variables.
    let isPicture: Bool
    var pictureKeychron = false
    var pictureOSLayers = false
    private var pictureFlags: [String: Bool] = [:]

    init(kind: DeviceKind, vendorID: Int, productID: Int, definition: VIADefinition, transport: VIATransport, vial: VialBoardInfo? = nil, isPicture: Bool = false) {
        self.isPicture = isPicture
        self.kind = kind; self.vendorID = vendorID; self.productID = productID
        self.definition = definition; self.transport = transport
        self.work = DispatchQueue(label: "perch.via.board.\(kind.rawValue)", qos: .userInitiated)
        if let vial {
            self.vial = VialState(protocolVersion: vial.protocolVersion, keyboardID: vial.keyboardID, extras: vial.extras)
            let gate = lockGate
            transport.lockState = { gate.state }
        }
    }

    /// The layout options last read from a keyboard, so its picture is right while it is unplugged.
    private static func optionsKey(_ kind: DeviceKind) -> String { "perch.keyboardLayoutOptions.\(kind.rawValue)" }
    static func remember(_ options: [Int], for kind: DeviceKind) { UserDefaults.standard.set(options, forKey: optionsKey(kind)) }
    static func rememberedOptions(for kind: DeviceKind) -> [Int] { UserDefaults.standard.array(forKey: optionsKey(kind)) as? [Int] ?? [] }

    var customNames: [String] { (definition.customKeycodes ?? []).map { $0.shortName ?? $0.name } }
    /// How the board's own keycodes are named in a saved layout (none for most boards, which use `CUSTOM(n)`).
    private var layoutCustomNames: [String] { definition.customNamesForLayouts(vendorID: vendorID, productID: productID) }
    /// A split board: VIA only answers on the half that has the cable.
    var isSplitBoard: Bool { VIADefinition.isSplit(vendorID: vendorID, productID: productID) }
    var visibleKeys: [VIADefinition.Key] { definition.visibleKeys(options: layoutOptions) }
    /// Keys the layout options leave off the drawing. They are still part of the matrix, so they are still edited (and kept in backups and layout files) like any other.
    var hiddenKeys: [VIADefinition.HiddenKey] {
        var linked: [Int: String] = [:]
        for field in vial?.extras.settings.flatMap(\.fields) ?? [] { if case .boolean(_, let option?) = field.kind { linked[option] = field.title } }
        return definition.hiddenKeys(options: layoutOptions, linkedTitles: linked)
    }

    // MARK: Reading

    func load() {
        work.async { [self] in
            DispatchQueue.main.async { self.loading = true; self.problem = nil; self.progress = 0 }
            guard transport.open() else { fail("Could not open the keyboard's configuration channel."); return }
            if isVial { readLockState() }                      // a read: the lock decides what Perch may write
            guard let version = transport.transact(VIA.requestProtocolVersion()).flatMap(VIA.protocolVersion(from:)) else {
                fail("The keyboard did not answer. Is it plugged in by cable (not Bluetooth or the 2.4 GHz receiver)?"); return
            }
            let layers = transport.transact(VIA.requestLayerCount()).flatMap(VIA.layerCount(from:)) ?? 4
            let optionValue = transport.transact(VIA.requestLayoutOptions()).flatMap(VIA.layoutOptions(from:)) ?? 0
            let rows = definition.matrix.rows, cols = definition.matrix.cols
            let total = layers * rows * cols * 2
            guard let bytes = transport.readBuffer(total: total, command: { VIA.requestKeymapBuffer(offset: $0, size: $1) },
                                                   progress: { p in DispatchQueue.main.async { self.progress = p } }),
                  let map = VIAKeymap(layers: layers, rows: rows, cols: cols, bytes: bytes) else {
                fail("The keymap could not be read from the keyboard."); return
            }
            let macros = transport.transact(VIA.requestMacroCount()).flatMap(VIA.macroCount(from:)) ?? 0
            let macroSize = transport.transact(VIA.requestMacroBufferSize()).flatMap(VIA.macroBufferSize(from:)) ?? 0
            let options = definition.selectedOptions(from: optionValue)
            var knobs: [EncoderSlot: UInt16] = [:]
            for index in 0..<definition.encoderCount {
                for layer in 0..<layers {
                    for clockwise in [false, true] {
                        if let reply = transport.transact(VIA.requestEncoder(layer: layer, index: index, clockwise: clockwise), timeout: 0.4, retries: 1),
                           let code = VIA.encoderCode(from: reply) { knobs[EncoderSlot(layer: layer, index: index, clockwise: clockwise)] = code }
                    }
                }
            }
            let macroData = macroSize > 0 ? transport.readBuffer(total: macroSize, command: { VIA.requestMacroBuffer(offset: $0, size: $1) }) : []
            let vialReads = isVial ? readVialConnectExtras(layers: layers, rows: rows, cols: cols) : nil
            DispatchQueue.main.async {
                if let vialReads { self.applyVialConnectExtras(vialReads) }
                self.protocolVersion = version; self.keymap = map; self.layoutOptions = options; self.encoderCodes = knobs
                if !self.isPicture { Self.remember(options, for: self.kind) }
                self.macroCount = macros; self.macroBufferSize = macroSize
                if let macroData { self.macroBytes = macroData; self.macros = VIAMacros.decode(macroData, count: macros) }
                self.loading = false; self.progress = 1
                self.loadMenuValues()
                self.loadKeychron()
                self.scheduleConnectSnapshot()
            }
            Log.info("keyboard \(definition.name): protocol \(version), \(layers) layers, \(macros) macros, options \(options)")
        }
    }

    private func fail(_ message: String) {
        Log.info("keyboard \(definition.name): \(message)")
        DispatchQueue.main.async { self.problem = message; self.loading = false }
    }

    // MARK: Editing

    /// Change one key. Written to the keyboard at once, the way VIA does it; a backup is made before the first change.
    func setKey(layer: Int, row: Int, col: Int, code: UInt16, recordUndo: Bool = true, joined: Bool = false) {
        if row < 0 { setEncoder(layer: layer, index: -1 - row, clockwise: col == 1, code: code, recordUndo: recordUndo); return }
        // A key that holds a native action is changed even if the code the keymap shows for it is the one asked for: the action under it is what is replaced.
        let native = nativeActions[NativeKey(layer: layer, row: row, col: col)]
        guard var map = keymap, let old = map.code(layer: layer, row: row, col: col), old != code || native != nil else { return }
        if refuseWhileLocked() { return }
        ensureBackup()
        map.set(code, layer: layer, row: row, col: col)
        keymap = map
        if recordUndo { undoStack.append((layer, row, col, old, joined, native)); canUndo = true }
        noteChanged()
        work.async { [self] in
            let reply = transport.transact(VIA.setKeycode(layer: layer, row: row, col: col, code: code))
            if reply == nil {
                fail("The keyboard did not accept that change. Its keys have been read again.")
                load()
                return
            }
            if native != nil { rereadNative(layer: layer, row: row, col: col, expectNative: false) }
        }
    }

    private func setEncoder(layer: Int, index: Int, clockwise: Bool, code: UInt16, recordUndo: Bool) {
        let slot = EncoderSlot(layer: layer, index: index, clockwise: clockwise)
        guard let old = encoderCodes[slot], old != code else { return }
        if refuseWhileLocked() { return }
        ensureBackup()
        encoderCodes[slot] = code
        if recordUndo { undoStack.append((layer, Self.encoderRow(index), clockwise ? 1 : 0, old, false, nil)); canUndo = true }
        noteChanged()
        work.async { [self] in
            if transport.transact(VIA.setEncoder(layer: layer, index: index, clockwise: clockwise, code: code)) == nil {
                fail("The keyboard did not accept that change. Its keys have been read again.")
                load()
            }
        }
    }

    func undo() {
        guard var last = undoStack.popLast() else { return }
        while true {
            if let payload = last.native {
                setNativeAction(layer: last.layer, row: last.row, col: last.col, action: RMK.KeyAction.decode(payload), recordUndo: false)
            } else {
                setKey(layer: last.layer, row: last.row, col: last.col, code: last.old, recordUndo: false)
            }
            guard last.joined, let before = undoStack.popLast() else { break }
            last = before
        }
        canUndo = !undoStack.isEmpty
    }

    func setLayoutOptions(_ choices: [Int]) {
        if refuseWhileLocked() { return }
        layoutOptions = choices
        let value = definition.packOptions(choices)
        let packet = VIA.pad([VIA.Command.setKeyboardValue, VIA.KeyboardValue.layoutOptions,
                              UInt8(value >> 24), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)])
        work.async { [self] in _ = transport.transact(packet) }
    }

    // MARK: Vial: the lock

    /// Update the Vial state on the main thread, and let the transport know whether changes may be sent.
    private func updateVial(_ change: (inout VialState) -> Void) {
        guard var state = vial else { return }
        change(&state)
        vial = state
        lockGate.state = !state.lockRead ? .unknown : (state.isUnlocked ? .unlocked : .locked)
        if !state.isLocked { lockNotice = nil }
    }

    /// Ask the keyboard whether it is locked (a read). Run on `work`; the answer is published on the main thread.
    private func readLockState() {
        guard isVial, let status = transport.transact(Vial.requestUnlockStatus(), timeout: 0.5, retries: 1).flatMap(Vial.unlockStatus(from:)) else {
            Log.info("keyboard \(definition.name): could not read the Vial lock state")
            return
        }
        let name = definition.name
        let apply = { [self] in
            updateVial { $0.unlock.statusRead(status); $0.lockRead = true }
            Log.info("keyboard \(name): Vial lock state: \(status.unlocked ? "unlocked" : "locked")")
        }
        // The first read happens on the loading path before the page is up; both ways end on the main thread.
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    /// Read the lock state again. Called when the keyboard connects and every few seconds while its page is open. Never writes.
    func refreshLockState() {
        guard isVial else { return }
        work.async { [self] in
            // An unlock under way is followed by its own poll; asking twice would only muddle the two.
            if DispatchQueue.main.sync(execute: { vial?.unlock.isBusy ?? false }) { return }
            readLockState()
        }
    }

    /// Start the unlock the person asked for: ask which keys to hold, tell the keyboard to start (the one write here), and poll every
    /// 200 ms until it is unlocked, it gives up, or 60 seconds have passed. The keys to hold are published as `vial.unlock.keysToHold`.
    func unlock() {
        guard isVial else { return }
        work.async { [self] in
            readLockState()
            let began = DispatchQueue.main.sync { () -> Bool in
                var ok = false
                updateVial { ok = $0.unlock.begin() }
                if ok { unlockStartedAt = Date() }
                return ok
            }
            guard began else { return }
            // No reply to the start is not taken as failure: the poll that follows says whether the keyboard is waiting for the keys.
            let reply = transport.transact(Vial.startUnlock(), timeout: 0.7, retries: 0)
            if reply == nil { Log.info("keyboard \(definition.name): no reply to the Vial unlock request, polling anyway") }
            DispatchQueue.main.async { [self] in updateVial { $0.unlock.startAccepted() } }
            scheduleUnlockPoll()
        }
    }

    private func scheduleUnlockPoll() {
        work.asyncAfter(deadline: .now() + 0.2) { [self] in
            let started = DispatchQueue.main.sync { unlockStartedAt }
            let reply = transport.transact(Vial.requestUnlockPoll(), timeout: 0.4, retries: 0).flatMap(Vial.unlockPoll(from:))
            let elapsed = Date().timeIntervalSince(started)
            let busy = DispatchQueue.main.sync { () -> Bool in
                updateVial { state in
                    if let reply { state.unlock.poll(reply, elapsed: elapsed) } else { state.unlock.pollLost(elapsed: elapsed) }
                }
                return vial?.unlock.isBusy ?? false
            }
            if busy { scheduleUnlockPoll() }
            else { Log.info("keyboard \(definition.name): the Vial unlock ended: \(DispatchQueue.main.sync { vial?.unlock.phase.description ?? "" })") }
        }
    }

    /// Stop waiting for the keys. The keyboard is told nothing; it drops the unlock itself.
    func cancelUnlock() { updateVial { $0.unlock.cancel() } }

    /// Lock the keyboard again (the person asked). Then read the lock state back.
    func lock() {
        guard isVial else { return }
        work.async { [self] in
            _ = transport.transact(Vial.lock(), timeout: 0.7, retries: 0)
            DispatchQueue.main.sync { updateVial { $0.unlock.locked() } }
            readLockState()
        }
    }

    // MARK: Vial: what is read when it connects

    struct VialConnectExtras {
        var counts: Vial.DynamicCounts?
        var capabilities: Ergohaven.Capabilities?
        var battery: Ergohaven.Battery?
        var nativeActions: [Ergohaven.KeyAction] = []
        var dynamicNatives: [Ergohaven.DynamicTarget: [UInt8]] = [:]
        var supportedSettings: [Int]?
    }

    /// Reads only: how many dynamic entries there are, and (for an Ergohaven board) its capabilities, battery and native key actions. Run on `work`.
    private func readVialConnectExtras(layers: Int, rows: Int, cols: Int) -> VialConnectExtras {
        var out = VialConnectExtras()
        out.counts = transport.transact(Vial.requestDynamicEntryCounts(), timeout: 0.5, retries: 1).flatMap(Vial.dynamicEntryCounts(from:))
        out.supportedSettings = Vial.querySettings { self.transport.transact($0, timeout: 0.4, retries: 0) }
        guard vial?.extras.entropy != nil || vial?.extras.firmware?.name == "RMK" else { return out }
        out.capabilities = transport.transact(Ergohaven.requestCapabilities(), timeout: 0.4, retries: 0).flatMap(Ergohaven.capabilities(from:))
        if vial?.extras.entropy?.batteryHalves == true {
            out.battery = transport.transact(Ergohaven.requestBattery(), timeout: 0.4, retries: 0).flatMap(Ergohaven.battery(from:))
        }
        if out.capabilities?.contains(.keyActions) == true {
            out.nativeActions = Ergohaven.scanKeyActions(rows: rows, cols: cols) { self.transport.transact($0, timeout: 0.4, retries: 0) }
            // The native actions behind combo outputs and morse (tap dance) fields: combos first, then four fields for each morse entry.
            if out.capabilities?.contains(.comboOutput) == true || out.capabilities?.contains(.morse) == true {
                let combos = out.counts?.combos ?? 0
                for found in Ergohaven.scanDynamicActions(ask: { self.transport.transact($0, timeout: 0.4, retries: 0) }) {
                    if let target = Ergohaven.dynamicTarget(ofFlatIndex: found.index, comboCount: combos) { out.dynamicNatives[target] = found.payload }
                }
            }
        }
        return out
    }

    private func applyVialConnectExtras(_ extras: VialConnectExtras) {
        dynamicCounts = extras.counts
        supportedSettingIDs = extras.supportedSettings ?? []
        advancedGroups = VialQMKSettings.groups(supported: Set(supportedSettingIDs), excluding: Set(vial?.extras.settingIDs ?? []))
        ergohavenCapabilities = extras.capabilities
        battery = extras.battery
        nativeActions = Dictionary(extras.nativeActions.map { (NativeKey(layer: $0.layer, row: $0.row, col: $0.col), $0.payload) }, uniquingKeysWith: { a, _ in a })
        dynamicNatives = extras.dynamicNatives
        Log.info("keyboard \(definition.name): Vial counts \(extras.counts.map { "tap dance \($0.tapDance), combos \($0.combos), overrides \($0.keyOverrides), alt repeat \($0.altRepeat)" } ?? "unknown"); "
                 + "Ergohaven capabilities \(extras.capabilities.map { $0.names.joined(separator: ", ") } ?? "none"); battery \(extras.battery.map { "\($0.left.map(String.init) ?? "?")/\($0.right.map(String.init) ?? "?")" } ?? "none"); "
                 + "\(extras.nativeActions.count) native key actions, \(extras.dynamicNatives.count) native combo or tap dance actions")
        for action in extras.nativeActions {
            Log.info("keyboard \(definition.name): native action at layer \(action.layer) row \(action.row) col \(action.col): \(RMK.rustName(RMK.KeyAction.decode(action.payload)))")
        }
        // The sidebar decides which pages to show from these.
        KeyboardService.shared.objectWillChange.send()
    }

    /// Why macros cannot be saved on this keyboard, if they cannot. Vial macros are the same bytes Perch writes for VIA (a typed character is its own byte,
    /// an action starts with 1, keys above 0xFF are 16-bit, a delay is two bytes, each macro ends in a zero): checked against Vial's own macro reader. Vial
    /// protocol 4 and later reads the 16-bit form; before that only 8-bit keycodes, which Perch's macros do not stay within.
    var macroEditingBlock: String? {
        guard let vial, vial.protocolVersion < 4 else { return nil }
        return "This keyboard speaks Vial protocol \(vial.protocolVersion), whose macros cannot hold every key Perch can put in one, so Perch shows its macros but does not change them."
    }

    // MARK: Vial: settings

    /// The stored value of each setting the keyboard's pages show, by setting id. Absent where the keyboard did not answer.
    @Published private(set) var settingValues: [Int: UInt32] = [:]
    @Published private(set) var settingsLoading = false
    /// Set when a settings change was not kept; the page shows it.
    @Published var settingsNote: String?

    var hasVialSettings: Bool { !(vial?.extras.settings.isEmpty ?? true) }

    /// Every setting id the keyboard says it has (`FE 09`), and the part of Vial's standard list among them that the definition's own pages do not already show.
    @Published private(set) var supportedSettingIDs: [Int] = []
    @Published private(set) var advancedGroups: [VialExtras.SettingsGroup] = []

    /// How many bytes a setting takes, from the definition's pages or Vial's standard list.
    private func settingWidth(_ qsid: Int) -> Int {
        let own = vial?.extras.settings.flatMap(\.fields).filter { $0.qsid == qsid } ?? []
        let standard = advancedGroups.flatMap(\.fields).filter { $0.qsid == qsid }
        return (own + standard).map(\.byteWidth).max() ?? 1
    }

    private func readSetting(_ qsid: Int, width: Int) -> UInt32? {
        transport.transact(Vial.requestSetting(qsid: qsid), timeout: 0.5, retries: 1).flatMap(Vial.setting(from:)).flatMap { $0.value(width: width) }
    }

    /// Read every setting the pages show. Reads only.
    func loadVialSettings() {
        guard let extras = vial?.extras, !settingsLoading else { return }
        let ids = extras.settingIDs + advancedGroups.flatMap(\.fields).map(\.qsid).filter { !extras.settingIDs.contains($0) }
        guard !ids.isEmpty else { return }
        settingsLoading = true
        work.async { [self] in
            var found: [Int: UInt32] = [:]
            for qsid in Set(ids).sorted() { if let v = readSetting(qsid, width: settingWidth(qsid)) { found[qsid] = v } }
            DispatchQueue.main.async {
                self.settingValues = found; self.settingsLoading = false
                self.syncLayoutOptionsFromSettings(extras)
                Log.info("keyboard \(self.definition.name): read \(found.count) of \(Set(ids).count) Vial settings")
            }
        }
    }

    /// A switch tied to a layout option also decides how the keyboard is drawn (the trackball in place of a key). The picture only: nothing is sent.
    private func syncLayoutOptionsFromSettings(_ extras: VialExtras) {
        var options = layoutOptions
        for field in extras.settings.flatMap(\.fields) {
            guard case .boolean(_, let option?) = field.kind, options.indices.contains(option), let raw = settingValues[field.qsid],
                  case .flag(let on) = VialSettingsModel.value(of: field, raw: raw) else { continue }
            options[option] = on ? 1 : 0
        }
        if options != layoutOptions { layoutOptions = options; if !isPicture { Self.remember(options, for: kind) } }
    }

    /// Change one setting the person asked to change: read the setting fresh (a bit shares its setting with others), change only this field, write it,
    /// then read it back to be sure. A locked keyboard is not asked.
    func setVialSetting(_ field: VialExtras.SettingField, _ new: VialSettingValue) {
        guard let extras = vial?.extras else { return }
        if refuseWhileLocked() { return }
        let width = settingWidth(field.qsid)
        work.async { [self] in
            func note(_ text: String) { DispatchQueue.main.async { self.settingsNote = text } }
            guard let current = readSetting(field.qsid, width: width) else { note("The keyboard did not give the current value of \(field.title), so nothing was changed."); return }
            guard let raw = VialSettingsModel.raw(setting: new, for: field, current: current) else { note("\(field.title) cannot be set to that."); return }
            guard raw != current else { return }
            let request = Vial.setSetting(qsid: field.qsid, value: raw, width: width)
            let accepted = transport.transact(request, timeout: 0.7, retries: 0).map { Vial.settingWriteAccepted(reply: $0, request: request) } ?? false
            let back = readSetting(field.qsid, width: width)
            Log.info("keyboard \(definition.name): set Vial setting \(field.qsid) (\(field.title)): \(accepted ? "accepted" : "refused"), reads back \(back.map(String.init) ?? "nothing")")
            DispatchQueue.main.async {
                if let back { self.settingValues[field.qsid] = back }
                if !accepted || back != raw { self.settingsNote = "The keyboard did not keep that change to \(field.title). It shows what the keyboard has now." }
                else { self.settingsNote = nil; self.syncLayoutOptionsFromSettings(extras) }
            }
        }
    }

    // MARK: Vial: tap dance, combos, key overrides, alt repeat

    @Published private(set) var dynamicCounts: Vial.DynamicCounts?
    @Published private(set) var dynamicEntries: [VialDynamicKind: [Int: VialDynamicEntry]] = [:]
    @Published private(set) var dynamicLoading: Set<VialDynamicKind> = []
    @Published var dynamicNote: String?

    /// The kinds the keyboard has slots for (none are shown for a count of zero).
    var dynamicKinds: [VialDynamicKind] {
        guard let counts = dynamicCounts else { return [] }
        return VialDynamicKind.allCases.filter { $0.count(in: counts) > 0 }
    }

    func dynamicSlotCount(_ kind: VialDynamicKind) -> Int { dynamicCounts.map { kind.count(in: $0) } ?? 0 }

    /// Read every slot of one kind. Reads only.
    func loadDynamicEntries(_ kind: VialDynamicKind) {
        let count = dynamicSlotCount(kind)
        guard count > 0, !dynamicLoading.contains(kind) else { return }
        dynamicLoading.insert(kind)
        work.async { [self] in
            var found: [Int: VialDynamicEntry] = [:]
            var sent = 0
            for i in 0..<count {
                if let entry = transport.transact(Vial.requestDynamicEntry(kind, index: i), timeout: 0.4, retries: 1).flatMap({ VialDynamicEntry(kind: kind, reply: $0) }) { found[i] = entry }
                // Show the slots as they arrive (every few reads, so the page is not redrawn for each one).
                if i + 1 - sent >= 4 && i + 1 < count {
                    sent = i + 1
                    let snapshot = found
                    DispatchQueue.main.async { if self.dynamicLoading.contains(kind) { self.dynamicEntries[kind] = snapshot } }
                }
            }
            DispatchQueue.main.async {
                self.dynamicEntries[kind] = found; self.dynamicLoading.remove(kind)
                Log.info("keyboard \(self.definition.name): read \(found.count) of \(count) \(kind.singular) slots")
            }
        }
    }

    /// Write one slot the person edited, then read it back to be sure. Only while unlocked. On a keyboard with native dynamic actions the slot's native
    /// fields are read again afterwards, because the ordinary entry and a native action are two views of the same field.
    func saveDynamicEntry(_ entry: VialDynamicEntry, index: Int) {
        if refuseWhileLocked() { return }
        let kind = entry.kind
        guard index >= 0, index < dynamicSlotCount(kind) else { return }
        let rereadNatives = (kind == .combo || kind == .tapDance) && ergohavenCapabilities?.contains(.keyActions) == true
        let combos = dynamicSlotCount(.combo)
        work.async { [self] in
            let request = Vial.setDynamicEntry(kind, index: index, bytes: entry.bytes)
            let accepted = transport.transact(request, timeout: 0.7, retries: 0).map(Vial.dynamicWriteAccepted(reply:)) ?? false
            let back = transport.transact(Vial.requestDynamicEntry(kind, index: index), timeout: 0.5, retries: 1).flatMap { VialDynamicEntry(kind: kind, reply: $0) }
            Log.info("keyboard \(definition.name): wrote \(kind.singular) \(index): \(accepted ? "accepted" : "refused"), reads back \(back == entry ? "the same" : "different")")
            var natives: [(Ergohaven.DynamicTarget, [UInt8]?)] = []
            if rereadNatives {
                let targets: [Ergohaven.DynamicTarget] = kind == .combo ? [.comboOutput(index: index)] : Ergohaven.DynamicTarget.Field.allCases.map { .morse(index: index, field: $0) }
                for target in targets {
                    let flat: Int
                    switch target { case .comboOutput(let i): flat = i; case .morse(let i, let f): flat = combos + i * 4 + f.rawValue }
                    if let step = transport.transact(Ergohaven.requestDynamicScan(from: flat), timeout: 0.4, retries: 1).flatMap({ Ergohaven.scanStep(from: $0, sub: Ergohaven.Sub.scanDynamicActions) }) {
                        if case .found(let found, let payload) = step, found == flat { natives.append((target, payload)) } else { natives.append((target, nil)) }
                    }
                }
            }
            DispatchQueue.main.async {
                if let back { self.dynamicEntries[kind, default: [:]][index] = back }
                for (target, payload) in natives { self.dynamicNatives[target] = payload }
                self.dynamicNote = accepted && back == entry ? nil : "The keyboard did not keep that \(kind.singular). It shows what the keyboard has now."
            }
        }
    }

    func clearDynamicEntry(_ kind: VialDynamicKind, index: Int) { saveDynamicEntry(kind.blank, index: index) }

    // MARK: Ergohaven: battery and native key actions

    struct NativeKey: Hashable { let layer: Int, row: Int, col: Int }
    @Published private(set) var ergohavenCapabilities: Ergohaven.Capabilities?
    @Published private(set) var battery: Ergohaven.Battery?
    /// Keys that hold a native firmware action, with the firmware's own bytes for it.
    @Published private(set) var nativeActions: [NativeKey: [UInt8]] = [:]

    var hasBattery: Bool { vial?.extras.entropy?.batteryHalves == true }

    /// Read the battery of each half again. A read; called every minute while the page is open.
    func refreshBattery() {
        guard hasBattery else { return }
        work.async { [self] in
            let level = transport.transact(Ergohaven.requestBattery(), timeout: 0.4, retries: 1).flatMap(Ergohaven.battery(from:))
            DispatchQueue.main.async { if let level { self.battery = level } }
        }
    }

    // MARK: Ergohaven: reading native key actions

    /// The native action a key holds, decoded. An action Perch cannot read comes back as `.raw`, with its bytes kept.
    func nativeAction(layer: Int, row: Int, col: Int) -> RMK.KeyAction? {
        nativeActions[NativeKey(layer: layer, row: row, col: col)].map(RMK.KeyAction.decode)
    }

    /// What a key with a native action shows on its cap, instead of a number it has no name for.
    func nativeLabel(layer: Int, row: Int, col: Int) -> QMKKeycode.Label? {
        nativeAction(layer: layer, row: row, col: col)?.label(naming: namingForLayer(layer))
    }

    func nativeDetail(layer: Int, row: Int, col: Int) -> String? {
        nativeAction(layer: layer, row: row, col: col).map { $0.detail(naming: namingForLayer(layer)) }
    }

    /// The cap of a key: its native action if it has one, otherwise its code.
    func keyLabel(layer: Int, row: Int, col: Int) -> QMKKeycode.Label? {
        nativeLabel(layer: layer, row: row, col: col) ?? code(layer: layer, row: row, col: col).map { label($0, layer: layer) }
    }

    /// The tooltip of a key: what it does, in a sentence, and (for a native action) that it is one.
    func keyHelp(layer: Int, row: Int, col: Int) -> String? {
        if let action = nativeAction(layer: layer, row: row, col: col) {
            let naming = namingForLayer(layer)
            return "\(action.title(naming: naming)) (native action)\n\(action.detail(naming: naming))"
        }
        return code(layer: layer, row: row, col: col).map { detail($0) }
    }

    /// True for a keyboard whose firmware takes native key actions (the capability bit), whatever its lock is.
    var canEditNative: Bool { ergohavenCapabilities?.contains(.keyActions) == true }

    /// The native actions as a backup keeps them: nil for a keyboard that has none to give, a list (maybe empty) for one that has.
    var nativeBackup: [NativeActionBackup]? {
        guard canEditNative else { return nil }
        return NativeActionBackup.list(nativeActions.map { ($0.key.layer, $0.key.row, $0.key.col, $0.value) })
    }

    // MARK: Ergohaven: editing native key actions

    /// A sentence about the last native change that did not go as asked; the Keys page shows it.
    @Published var nativeNote: String?

    /// What a key stands at after a write, read from the keyboard: whether it holds a native action (and its bytes), and the code the keymap shows.
    private struct NativeReading { var answered = false; var payload: [UInt8]?; var code: UInt16? }

    /// Reads only. Run on `work`.
    private func readNative(layer: Int, row: Int, col: Int) -> NativeReading {
        let rows = definition.matrix.rows, cols = definition.matrix.cols
        let flat = layer * rows * cols + row * cols + col
        var out = NativeReading()
        if let step = transport.transact(Ergohaven.requestKeyActionScan(from: flat), timeout: 0.5, retries: 1).flatMap(Ergohaven.scanStep(from:)) {
            out.answered = true
            if case .found(let index, let payload) = step, index == flat { out.payload = payload }
        }
        out.code = transport.transact(VIA.requestKeymapBuffer(offset: 2 * flat, size: 2), timeout: 0.5, retries: 1)
            .flatMap { VIA.bufferData(from: $0, size: 2) }.map { UInt16($0[0]) << 8 | UInt16($0[1]) }
        return out
    }

    private func applyNative(_ reading: NativeReading, layer: Int, row: Int, col: Int) {
        let key = NativeKey(layer: layer, row: row, col: col)
        if reading.answered { nativeActions[key] = reading.payload }
        if let code = reading.code { keymap?.set(code, layer: layer, row: row, col: col) }
    }

    /// After a plain write over a native key: read where it stands now (the firmware is expected to have replaced the action). Run on `work`.
    private func rereadNative(layer: Int, row: Int, col: Int, expectNative: Bool) {
        let reading = readNative(layer: layer, row: row, col: col)
        DispatchQueue.main.async {
            self.applyNative(reading, layer: layer, row: row, col: col)
            if reading.payload != nil && !expectNative {
                self.nativeNote = "The keyboard still holds a native action on that key. Try the change again, or check the key on the keyboard."
            }
        }
    }

    /// Why this keyboard cannot take `action`, in words; nil if it can.
    func nativeRefusal(for action: RMK.KeyAction) -> String? {
        guard let caps = ergohavenCapabilities, caps.contains(.keyActions) else { return "This keyboard does not take native actions." }
        let missing = Ergohaven.Capabilities.required(for: action).subtracting(caps)
        if !missing.isEmpty { return "This keyboard's firmware does not support " + missing.names.joined(separator: " and ") + "." }
        return Ergohaven.setKeyAction(layer: 0, row: 0, col: 0, action: action) == nil ? "That action is too long for the keyboard to take." : nil
    }

    /// Put a native action on one key. Only on the person's action, only while unlocked: the action is written, read back, and the key read again. A backup
    /// of the keyboard is made first. One Undo takes it back (the key's old native action, or its old code). `completion` gets a sentence if it did not go as asked.
    func setNativeAction(layer: Int, row: Int, col: Int, action: RMK.KeyAction, recordUndo: Bool = true, completion: ((String?) -> Void)? = nil) {
        func stop(_ message: String) { nativeNote = message; completion?(message) }
        if let why = nativeRefusal(for: action) { stop(why); return }
        guard row >= 0, let map = keymap, layer >= 0, layer < map.layers, row < map.rows, col >= 0, col < map.cols,
              let request = Ergohaven.setKeyAction(layer: layer, row: row, col: col, action: action) else { stop("That is not a key position on this keyboard."); return }
        if refuseWhileLocked() { completion?(Self.lockedMessage); return }
        nativeNote = nil
        ensureBackup()
        let oldNative = nativeActions[NativeKey(layer: layer, row: row, col: col)]
        let oldCode = map.code(layer: layer, row: row, col: col) ?? 0
        work.async { [self] in
            let status = transport.transact(request, timeout: 0.8, retries: 1).flatMap { Ergohaven.setReply(from: $0, to: request) }
            guard status == .ok else {
                let why = status?.problem ?? "The keyboard did not answer."
                Log.info("keyboard \(definition.name): native action at layer \(layer) row \(row) col \(col) was not accepted: \(why)")
                DispatchQueue.main.async { stop(why) }
                return
            }
            let ask = Ergohaven.requestKeyAction(layer: layer, row: row, col: col)
            let back = transport.transact(ask, timeout: 0.6, retries: 1).flatMap { Ergohaven.keyActionReply(from: $0, to: ask) }
            let kept = back.map { $0.status == .ok && ($0.payload == action.bytes || RMK.KeyAction.decode($0.payload) == action) } ?? false
            let reading = readNative(layer: layer, row: row, col: col)
            Log.info("keyboard \(definition.name): wrote native action \(RMK.rustName(action)) at layer \(layer) row \(row) col \(col); reads back \(kept ? "the same" : "different")")
            DispatchQueue.main.async {
                self.applyNative(reading, layer: layer, row: row, col: col)
                if recordUndo { self.undoStack.append((layer, row, col, oldCode, false, oldNative)); self.canUndo = true }
                self.noteChanged()
                self.nativeNote = kept ? nil : "The keyboard did not keep that exactly as written. It shows what the keyboard has now."
                completion?(self.nativeNote)
            }
        }
    }

    // MARK: Ergohaven: dynamic native actions (combo outputs, morse fields) and combo layers

    /// The native action behind a combo's output or a morse (tap dance) field, as the firmware's bytes. Only the ones the keyboard says are native.
    @Published private(set) var dynamicNatives: [Ergohaven.DynamicTarget: [UInt8]] = [:]
    /// The layer a combo is limited to, by combo index. A combo not in the list works on every layer.
    @Published private(set) var comboLayers: [Int: Int] = [:]
    @Published private(set) var comboLayersRead = false

    func dynamicNative(_ target: Ergohaven.DynamicTarget) -> RMK.KeyAction? { dynamicNatives[target].map(RMK.KeyAction.decode) }

    /// Can combo outputs, or morse fields, hold a native action on this keyboard?
    func canEditDynamicNative(_ target: Ergohaven.DynamicTarget) -> Bool {
        guard let caps = ergohavenCapabilities, caps.contains(.keyActions) else { return false }
        switch target { case .comboOutput: return caps.contains(.comboOutput); case .morse: return caps.contains(.morse) }
    }
    var canEditComboLayers: Bool { ergohavenCapabilities?.contains([.keyActions, .comboLayers]) == true && dynamicSlotCount(.combo) > 0 }

    private func dynamicFlat(_ target: Ergohaven.DynamicTarget) -> Int {
        switch target {
        case .comboOutput(let i): return i
        case .morse(let i, let field): return dynamicSlotCount(.combo) + i * 4 + field.rawValue
        }
    }
    private func dynamicWire(_ target: Ergohaven.DynamicTarget) -> (kind: Ergohaven.DynamicKind, index: Int, field: Int) {
        switch target {
        case .comboOutput(let i): return (.comboOutput, i, 0)
        case .morse(let i, let field): return (.morse, i, field.rawValue)
        }
    }

    /// Put a native action on a combo's output or one field of a morse entry. Same care as a key: written, read back, scanned again. Only while unlocked.
    func setDynamicNative(_ target: Ergohaven.DynamicTarget, action: RMK.KeyAction, completion: ((String?) -> Void)? = nil) {
        func stop(_ message: String) { dynamicNote = message; completion?(message) }
        guard canEditDynamicNative(target) else { stop("This keyboard's firmware does not take native actions there."); return }
        if let why = nativeRefusal(for: action) { stop(why); return }
        let wire = dynamicWire(target)
        guard let request = Ergohaven.setDynamicAction(kind: wire.kind, index: wire.index, field: wire.field, action: action) else { stop("That action is too long for the keyboard to take."); return }
        if refuseWhileLocked() { completion?(Self.lockedMessage); return }
        dynamicNote = nil
        let flat = dynamicFlat(target)
        work.async { [self] in
            let status = transport.transact(request, timeout: 0.8, retries: 1).flatMap { Ergohaven.setReply(from: $0, sub: Ergohaven.Sub.dynamicAction, to: request) }
            guard status == .ok else {
                let why = status?.problem ?? "The keyboard did not answer."
                DispatchQueue.main.async { stop(why) }
                return
            }
            let ask = Ergohaven.requestDynamicAction(kind: wire.kind, index: wire.index, field: wire.field)
            let back = transport.transact(ask, timeout: 0.6, retries: 1).flatMap { Ergohaven.dynamicActionReply(from: $0, to: ask) }
            let kept = back.map { $0.status == .ok && ($0.payload == action.bytes || RMK.KeyAction.decode($0.payload) == action) } ?? false
            var payload: [UInt8]?
            var answered = false
            if let step = transport.transact(Ergohaven.requestDynamicScan(from: flat), timeout: 0.5, retries: 1).flatMap({ Ergohaven.scanStep(from: $0, sub: Ergohaven.Sub.scanDynamicActions) }) {
                answered = true
                if case .found(let index, let bytes) = step, index == flat { payload = bytes }
            }
            Log.info("keyboard \(definition.name): wrote dynamic native action \(RMK.rustName(action)) to \(target); reads back \(kept ? "the same" : "different")")
            DispatchQueue.main.async {
                if answered { self.dynamicNatives[target] = payload }
                self.noteChanged()
                self.dynamicNote = kept ? nil : "The keyboard did not keep that exactly as written. It shows what the keyboard has now."
                completion?(self.dynamicNote)
            }
        }
    }

    /// Take a native action off a combo output or morse field. The firmware has no "remove" frame that Perch knows of, so this writes the empty action
    /// (`No`) there; the field's ordinary 16-bit entry is untouched. Not checked on a real keyboard.
    func clearDynamicNative(_ target: Ergohaven.DynamicTarget, completion: ((String?) -> Void)? = nil) {
        setDynamicNative(target, action: .no, completion: completion)
    }

    /// Read every combo's layer. Reads only.
    func loadComboLayers() {
        guard canEditComboLayers, !comboLayersRead else { return }
        let count = dynamicSlotCount(.combo)
        comboLayersRead = true
        work.async { [self] in
            var found: [Int: Int] = [:]
            for i in 0..<count {
                let request = Ergohaven.requestComboLayer(index: i)
                if let reply = transport.transact(request, timeout: 0.4, retries: 1).flatMap({ Ergohaven.comboLayerReply(from: $0, index: i) }), reply.status == .ok, let layer = reply.layer { found[i] = layer }
            }
            DispatchQueue.main.async { self.comboLayers = found; Log.info("keyboard \(self.definition.name): read the layer of \(count) combos, \(found.count) limited to one") }
        }
    }

    /// Limit a combo to one layer, or (nil) let it work on every layer. Written, read back. Only while unlocked.
    func setComboLayer(index: Int, layer: Int?, completion: ((String?) -> Void)? = nil) {
        func stop(_ message: String) { dynamicNote = message; completion?(message) }
        guard canEditComboLayers, index >= 0, index < dynamicSlotCount(.combo) else { stop("This keyboard's firmware does not take combo layers."); return }
        if refuseWhileLocked() { completion?(Self.lockedMessage); return }
        dynamicNote = nil
        let request = Ergohaven.setComboLayer(index: index, layer: layer)
        work.async { [self] in
            let answer = transport.transact(request, timeout: 0.8, retries: 1).flatMap { Ergohaven.comboLayerReply(from: $0, index: index) }
            let back = transport.transact(Ergohaven.requestComboLayer(index: index), timeout: 0.6, retries: 1).flatMap { Ergohaven.comboLayerReply(from: $0, index: index) }
            let kept = answer?.status == .ok && back?.status == .ok && back?.layer == layer
            DispatchQueue.main.async {
                if let back, back.status == .ok { self.comboLayers[index] = back.layer }
                self.noteChanged()
                self.dynamicNote = kept ? nil : (answer?.status.problem ?? "The keyboard did not keep that combo layer. It shows what the keyboard has now.")
                completion?(self.dynamicNote)
            }
        }
    }

    /// True when nothing is set in a slot: the entry is empty and no native action sits behind any of its fields.
    func dynamicSlotIsEmpty(_ kind: VialDynamicKind, index: Int) -> Bool {
        guard let entry = dynamicEntries[kind]?[index], entry.isEmpty else { return false }
        switch kind {
        case .combo: return dynamicNatives[.comboOutput(index: index)] == nil && comboLayers[index] == nil
        case .tapDance: return Ergohaven.DynamicTarget.Field.allCases.allSatisfy { dynamicNatives[.morse(index: index, field: $0)] == nil }
        default: return true
        }
    }

    /// A line for the Combos & More list that includes any native action behind a tap dance field or a combo's output.
    func dynamicSummary(_ kind: VialDynamicKind, index: Int, entry: VialDynamicEntry) -> String {
        let base = entry.summary(label: { label($0, layer: 0).main.replacingOccurrences(of: "\n", with: " ") }, naming: naming)
        var extras: [String] = []
        switch kind {
        case .combo:
            // A combo with a native output reads "A + S → ! Universal", not "→ none".
            if let a = dynamicNative(.comboOutput(index: index)), case .combo(let keys, _) = entry.value {
                let names = keys.filter { $0 != 0 }.map { label($0, layer: 0).main.replacingOccurrences(of: "\n", with: " ") }
                var line = (names.isEmpty ? "" : names.joined(separator: " + ") + " → ") + a.summary(naming: naming)
                if let layer = comboLayers[index] { line += ", layer \(layer) only" }
                return line
            }
            if let layer = comboLayers[index] { extras.append("layer \(layer) only") }
        case .tapDance:
            for field in Ergohaven.DynamicTarget.Field.allCases {
                if let a = dynamicNative(.morse(index: index, field: field)) { extras.append("\(field.title.lowercased()) " + a.summary(naming: naming)) }
            }
        default: break
        }
        if extras.isEmpty { return base }
        return (entry.isEmpty ? "" : base + ", ") + extras.joined(separator: ", ")
    }

    // MARK: Matrix tester (reads only)

    @Published private(set) var matrix = MatrixTesterState()
    /// Why the matrix cannot be shown, when it cannot.
    @Published private(set) var matrixNote: String?
    private var matrixBusy = false

    /// Ask the keyboard which switches are down now (VIA's "switch matrix state", a read) and update the tester. Skips if the last question is still out, so
    /// polling about 30 times a second never queues up. Only called while the tester page is open.
    func pollMatrix() {
        guard !matrixBusy else { return }
        let rows = definition.matrix.rows, cols = definition.matrix.cols
        matrixBusy = true
        work.async { [self] in
            var all: [UInt32] = []
            var failed = false
            for first in SwitchMatrix.firstRows(rows: rows, cols: cols) {
                guard let reply = transport.transact(SwitchMatrix.request(firstRow: first), timeout: 0.25, retries: 0, accept: SwitchMatrix.isReply),
                      let part = SwitchMatrix.rows(from: reply, firstRow: first, totalRows: rows, cols: cols) else { failed = true; break }
                all += part
            }
            DispatchQueue.main.async {
                self.matrixBusy = false
                if failed || all.count < rows {
                    self.matrixNote = "The keyboard did not answer the question about its switches. Some keyboards leave it out of their firmware."
                } else {
                    self.matrixNote = nil
                    self.matrix.update(down: SwitchMatrix.pressed(rows: all, cols: cols))
                }
            }
        }
    }

    func resetMatrix() { matrix.reset() }

    // MARK: Keychron extras

    /// What a Keychron board says it has beyond VIA, and its current settings. Nil for any other keyboard.
    struct KeychronSettings: Equatable {
        var firmware: String?
        var features: Keychron.Features
        var misc: Keychron.MiscFeatures
        var debounce: Keychron.Debounce?
        var snapClicks: [Keychron.SnapClick] = []
        var lowPower: Keychron.LowPower?
        var hasSettings: Bool { debounce != nil || !snapClicks.isEmpty || lowPower != nil }
    }

    @Published private(set) var keychron: KeychronSettings?
    @Published var keychronNote: String?

    /// Ask a Keychron board which extras it has, and read each one it has. A board that is not Keychron is never asked.
    func loadKeychron() {
        // PERCH_FAKE_KEYCHRON fills in sample values so the page can be photographed without a Keychron plugged in.
        if ProcessInfo.processInfo.environment["PERCH_FAKE_KEYCHRON"] != nil || pictureKeychron, vendorID != Keychron.vendorID {
            keychron = KeychronSettings(firmware: "v1.0.2 (sample)", features: [.bluetooth, .receiver24G, .dynamicDebounce, .snapClick], misc: [.debounce, .snapClick, .wirelessLowPower],
                                        debounce: Keychron.Debounce(type: .symmetricEagerPerKey, milliseconds: 20),
                                        snapClicks: [Keychron.SnapClick(type: .regular, first: 0x04, second: 0x07), Keychron.SnapClick(type: .off, first: 0, second: 0)],
                                        lowPower: Keychron.LowPower(backlightSeconds: 600, sleepSeconds: 7200))
            return
        }
        guard vendorID == Keychron.vendorID else { return }
        work.async { [self] in
            guard let features = transport.transact(Keychron.requestFeatures(), timeout: 0.5, retries: 0).flatMap(Keychron.features(from:)) else {
                Log.info("keyboard \(definition.name): no Keychron feature answer"); return
            }
            var found = KeychronSettings(firmware: transport.transact(Keychron.requestFirmwareVersion(), timeout: 0.5, retries: 0).flatMap(Keychron.firmwareVersion(from:)),
                                         features: features, misc: [])
            if let misc = transport.transact(Keychron.requestMiscVersion(), timeout: 0.5, retries: 0).flatMap(Keychron.miscFeatures(from:)) {
                found.misc = misc.features
                if misc.features.contains(.debounce), features.contains(.dynamicDebounce) {
                    found.debounce = transport.transact(Keychron.requestDebounce(), timeout: 0.5, retries: 0).flatMap(Keychron.debounce(from:))
                }
                if misc.features.contains(.snapClick), features.contains(.snapClick),
                   let count = transport.transact(Keychron.requestSnapClickCount(), timeout: 0.5, retries: 0).flatMap(Keychron.snapClickCount(from:)), count > 0 {
                    found.snapClicks = transport.transact(Keychron.requestSnapClick(start: 0, count: min(count, 9)), timeout: 0.5, retries: 0)
                        .flatMap { Keychron.snapClicks(from: $0, count: min(count, 9)) } ?? []
                }
                if misc.features.contains(.wirelessLowPower) {
                    found.lowPower = transport.transact(Keychron.requestLowPower(), timeout: 0.5, retries: 0).flatMap(Keychron.lowPower(from:))
                }
            }
            Log.info("keyboard \(definition.name): Keychron features \(features.rawValue), misc \(found.misc.rawValue), firmware \(found.firmware ?? "unknown"), "
                     + "debounce \(found.debounce != nil), snap click pairs \(found.snapClicks.count), power saving \(found.lowPower != nil)")
            DispatchQueue.main.async { self.keychron = found; self.startOSLayerWatch() }
        }
    }

    // MARK: Keychron: the Mac and Windows layers

    /// The base layer the keyboard is using now, as the board itself reports it: 0 at the Mac position of its switch, 2 at the Windows position.
    @Published private(set) var liveDefaultLayer: Int?
    private var osTimer: Timer?
    /// PERCH_FAKE_KEYCHRON_OS makes any four-layer board act like a Keychron (live layer 2, Windows) so the page can be tried without one.
    private var fakeOS: Bool { ProcessInfo.processInfo.environment["PERCH_FAKE_KEYCHRON_OS"] != nil || pictureOSLayers }

    /// True for a Keychron with the four layers (Mac, Mac Fn, Windows, Windows Fn).
    /// A Keychron whose firmware does not answer the default-layer question (the Q13 Pro as shipped does not) still has the two sets of layers, so the
    /// tools also switch on for a Keychron with four layers and Keychron's own Option and Command keycodes in its definition.
    var hasOSLayers: Bool {
        guard (keymap?.layers ?? 0) >= 4 else { return false }
        return fakeOS || keychron?.features.contains(.defaultLayer) == true || (vendorID == Keychron.vendorID && !macModifiers.isEmpty)
    }

    /// "Layer 2 · Windows" for a layer of such a board, else "Layer 2".
    func layerTitle(_ layer: Int) -> String {
        guard hasOSLayers, let name = KeychronOS.name(of: layer, layerCount: keymap?.layers ?? 0) else { return "Layer \(layer)" }
        return "Layer \(layer) · \(name)"
    }

    /// Keys on the Windows layers are named for Windows, the others for the Mac, on a board with the two sets.
    func namingForLayer(_ layer: Int) -> KeyNaming { hasOSLayers ? (KeychronOS.isWindows(layer) ? .windows : .mac) : naming }

    func label(_ storedCode: UInt16, layer: Int) -> QMKKeycode.Label {
        QMKKeycode.label(shown(storedCode), custom: customNames, naming: namingForLayer(layer))
    }

    private func startOSLayerWatch() {
        if fakeOS { liveDefaultLayer = 2; return }
        guard keychron?.features.contains(.defaultLayer) == true, osTimer == nil else { return }
        pollDefaultLayer()
        osTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.pollDefaultLayer()
        }
    }

    /// One small read-only question every few seconds, so the page follows the switch.
    private func pollDefaultLayer() {
        work.async { [self] in
            guard let layer = transport.transact(KeychronOS.requestDefaultLayer(), timeout: 0.4, retries: 0).flatMap(KeychronOS.defaultLayer(from:)) else { return }
            DispatchQueue.main.async {
                guard self.liveDefaultLayer != layer else { return }
                self.liveDefaultLayer = layer
                Log.info("keyboard \(self.definition.name): base layer is now \(layer) (\(layer >= 2 ? "Windows" : "Mac") position)")
            }
        }
    }

    private var mirrorKey: String { "perch.keyboardMirrorOSLayers.\(kind.rawValue)" }
    /// When on, a change to a key on one system's layer is also made on the other's (0 with 2, 1 with 3).
    var mirrorsOSLayers: Bool {
        get { isPicture ? pictureFlags[mirrorKey] ?? false : UserDefaults.standard.bool(forKey: mirrorKey) }
        set { objectWillChange.send(); if isPicture { pictureFlags[mirrorKey] = newValue } else { UserDefaults.standard.set(newValue, forKey: mirrorKey) } }
    }

    private var macModifiers: [Int: UInt16] {
        KeychronOS.macModifierIndexes(custom: (definition.customKeycodes ?? []).map { ($0.name, $0.shortName, $0.title) })
    }

    /// Change a key, and its twin on the other system's layer too when "edit both together" is on. One Undo takes back both.
    func setKeyEverywhere(layer: Int, row: Int, col: Int, code: UInt16) {
        let count = keymap?.layers ?? 0
        guard hasOSLayers, mirrorsOSLayers, row >= 0, let twin = KeychronOS.partner(of: layer, layerCount: count),
              case .code(let other) = KeychronOS.mirrored(code, from: layer, layerCount: count, macModifiers: macModifiers) else {
            setKey(layer: layer, row: row, col: col, code: code); return
        }
        let before = undoStack.count
        setKey(layer: layer, row: row, col: col, code: code)
        let changed = undoStack.count > before
        setKey(layer: twin, row: row, col: col, code: other, joined: changed)
    }

    /// What copying a system's layers (`source` is 0 for Mac, 2 for Windows; its Fn layer comes with it) onto the other system's would change.
    func mirrorPlan(from source: Int) -> [KeychronOS.Change] {
        guard hasOSLayers, let map = keymap, source == 0 || source == 2 else { return [] }
        return KeychronOS.plan(map, from: source, macModifiers: macModifiers) + KeychronOS.plan(map, from: source + 1, macModifiers: macModifiers)
    }

    /// Make the other system's layers match `source`'s (base and Fn together). One Undo takes the whole copy back.
    func applyMirror(from source: Int) {
        let changes = mirrorPlan(from: source)
        for (i, c) in changes.enumerated() { setKey(layer: c.layer, row: c.row, col: c.col, code: c.code, joined: i > 0) }
        Log.info("keyboard \(definition.name): copied layers from \(source == 0 ? "Mac" : "Windows") to the other system, \(changes.count) keys changed")
    }

    func setDebounce(_ new: Keychron.Debounce) {
        guard keychron?.debounce != new else { return }
        ensureBackup(); noteChanged()
        keychron?.debounce = new
        sendKeychron(Keychron.setDebounce(type: new.type.rawValue, milliseconds: UInt8(clamping: new.milliseconds)), sub: Keychron.setDebounceSub, what: "debounce")
    }

    func setSnapClick(index: Int, _ pair: Keychron.SnapClick) {
        guard var list = keychron?.snapClicks, list.indices.contains(index), list[index] != pair else { return }
        // The firmware refuses a pair that is on but missing a key.
        guard pair.type == .off || (pair.first != 0 && pair.second != 0) else { keychronNote = "Choose both keys for a snap click pair."; return }
        list[index] = pair
        ensureBackup(); noteChanged()
        keychron?.snapClicks = list
        sendKeychron(Keychron.setSnapClick(start: index, pairs: [pair]), sub: Keychron.setSnapClickSub, what: "snap click", then: Keychron.saveSnapClick())
    }

    func setLowPower(_ new: Keychron.LowPower) {
        guard new.isAcceptable else { keychronNote = "The keyboard needs at least \(Keychron.LowPower.minimumBacklight) seconds before the backlight turns off and \(Keychron.LowPower.minimumSleep) before it sleeps."; return }
        guard keychron?.lowPower != new else { return }
        ensureBackup(); noteChanged()
        keychron?.lowPower = new
        sendKeychron(Keychron.setLowPower(new), sub: Keychron.setLowPowerSub, what: "power saving")
    }

    /// Send one Keychron setting; if the keyboard does not accept it, read everything again so the page shows the truth.
    private func sendKeychron(_ packet: [UInt8], sub: UInt8, what: String, then follow: [UInt8]? = nil) {
        if refuseWhileLocked() { return }
        work.async { [self] in
            let accepted = transport.transact(packet, timeout: 0.6, retries: 1).map { Keychron.accepted($0, sub: sub) } ?? false
            if accepted, let follow { _ = transport.transact(follow, timeout: 0.6, retries: 1) }
            Log.info("keyboard \(definition.name): set Keychron \(what): \(accepted ? "accepted" : "refused")")
            if !accepted {
                DispatchQueue.main.async { self.keychronNote = "The keyboard did not accept that \(what) setting. It has been read again."; self.loadKeychron() }
            }
        }
    }

    // MARK: Firmware

    struct FirmwareReport: Equatable {
        var standard: String?
        var alice: [String]?
        var keychron: FirmwareBuild?
        var chip: String?
        var bootloader: Keychron.Bootloader?
    }

    /// What the keyboard says about its own firmware. Read-only.
    func readFirmware() async -> FirmwareReport {
        await withCheckedContinuation { continuation in
            work.async { [self] in
                var report = FirmwareReport()
                report.standard = transport.transact(QMKFirmwareVersions.standardPacket, timeout: 0.5, retries: 0).flatMap(QMKFirmwareVersions.standard(from:))
                if vendorID == 0x4F57 { report.alice = transport.transact(QMKFirmwareVersions.alicePacket, timeout: 0.5, retries: 0).flatMap(QMKFirmwareVersions.alice(from:)) }
                if vendorID == Keychron.vendorID {
                    report.keychron = transport.transact(Keychron.requestFirmwareVersion(), timeout: 0.5, retries: 0).flatMap(Keychron.firmwareVersion(from:)).map(FirmwareBuild.parseKeychron)
                    if let info = transport.transact(Keychron.requestDFUInfo(), timeout: 0.5, retries: 0).flatMap(Keychron.dfuInfo(from:)) { report.chip = info.chip; report.bootloader = info.bootloader }
                }
                continuation.resume(returning: report)
            }
        }
    }

    /// Restart the keyboard into its bootloader. It stops being a keyboard until it is unplugged and plugged in again, or flashed.
    func jumpToBootloader() {
        if refuseWhileLocked() { return }
        Log.info("keyboard \(definition.name): jumping to the bootloader")
        work.async { [self] in _ = transport.transact(VIA.bootloaderJump(), timeout: 0.4, retries: 0) }
    }

    // MARK: Menus (lighting and settings the keyboard offers)

    /// Controls that run something in the firmware rather than hold a setting.
    enum FirmwareAction: String, CaseIterable {
        case reboot = "id_cp_kbd_reboot", bootloader = "id_cp_kbd_dfu", clearSettings = "id_cp_eeprom_reset"      // gentlest first
    }

    static func firmwareAction(_ control: VIAMenu) -> FirmwareAction? { control.address.flatMap { FirmwareAction(rawValue: $0.name) } }

    /// The controls whose value can be read and set (not the firmware actions, not ones this version cannot show).
    var settingControls: [VIAMenu] {
        definition.menus.flatMap(\.controls).filter { $0.kind != .unsupported && Self.firmwareAction($0) == nil }
    }

    /// Read every control's value from the keyboard.
    func loadMenuValues() {
        let controls = settingControls
        guard !controls.isEmpty else { return }
        menusLoading = true
        work.async { [self] in
            var found: [String: Int] = [:]
            for control in controls {
                guard let address = control.address,
                      let reply = transport.transact(VIA.requestMenuValue(address), timeout: 0.4, retries: 0),
                      let bytes = VIA.menuValueBytes(from: reply, address: address, size: control.valueSize),
                      let value = control.decode(bytes) else { continue }
                found[address.name] = value
            }
            DispatchQueue.main.async {
                self.menuValues = found; self.menusLoading = false
                self.swapSeen(found[Self.swapName])
                self.startSwapWatch()
            }
            Log.info("keyboard \(definition.name): read \(found.count) of \(controls.count) menu values")
        }
    }

    // MARK: The Windows / macOS switch

    /// Boards with a Windows/macOS switch (the QK Alice Duo's dongle) change one firmware setting when it moves: "swap Alt
    /// and GUI". The keymap itself is not touched, so Perch reads that setting to know which way the switch is.
    static let swapName = "id_cp_magic_alt_gui"
    private var swapControl: VIAMenu? { settingControls.first { $0.address?.name == Self.swapName } }
    /// True while the board is swapping Option and Command (its switch is at macOS), so its keys do the opposite of what the keymap says.
    var swapsAltGui: Bool { menuValues[Self.swapName] == 1 }
    /// True when the board has such a setting at all.
    var hasMacSwitch: Bool { swapControl != nil }

    private var keepKey: String { "perch.keyboardKeepLayoutOnMac.\(kind.rawValue)" }
    /// When on, Perch turns the swap off whenever the switch turns it on, so the keys are the same at both switch positions
    /// (Command where the Windows key is). Perch has to be running to do it.
    var keepsLayoutOnMac: Bool {
        get { isPicture ? pictureFlags[keepKey] ?? false : UserDefaults.standard.bool(forKey: keepKey) }
        set {
            objectWillChange.send()
            if isPicture { pictureFlags[keepKey] = newValue } else { UserDefaults.standard.set(newValue, forKey: keepKey) }
            if newValue { swapSeen(menuValues[Self.swapName]) }
        }
    }

    private func swapSeen(_ value: Int?) {
        guard value == 1, keepsLayoutOnMac, let c = swapControl else { return }
        Log.info("keyboard \(definition.name): the switch turned the Alt/GUI swap on; turning it off (same layout at both positions)")
        setMenuValue(c, 0)
    }

    private var swapTimer: Timer?
    private func startSwapWatch() {
        guard swapControl != nil, swapTimer == nil else { return }
        swapTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.pollSwap()
        }
    }

    /// One small read every few seconds, so the picture follows the switch.
    private func pollSwap() {
        guard let control = swapControl, let address = control.address, !menusLoading else { return }
        work.async { [self] in
            guard let reply = transport.transact(VIA.requestMenuValue(address), timeout: 0.4, retries: 0),
                  let bytes = VIA.menuValueBytes(from: reply, address: address, size: control.valueSize),
                  let value = control.decode(bytes) else { return }
            DispatchQueue.main.async {
                guard self.menuPending[Self.swapName] == nil, self.menuValues[Self.swapName] != value else { return }
                self.menuValues[Self.swapName] = value
                Log.info("keyboard \(self.definition.name): Alt/GUI swap is now \(value == 1 ? "on (macOS)" : "off (Windows)")")
                self.swapSeen(value)
            }
        }
    }

    /// The code as the keyboard really behaves at the switch's position, for drawing key caps. The swap is its own inverse, so the same
    /// function turns a code the user picks (what the key should send now) into the code to store.
    func shown(_ code: UInt16) -> UInt16 { swapsAltGui && !keepsLayoutOnMac ? QMKKeycode.swappingAltGui(code) : code }
    func stored(_ code: UInt16) -> UInt16 { shown(code) }

    /// With "same layout" on, the names of the computer Perch runs on (Mac names here). Otherwise Windows names while the switch is at Windows and Mac names at macOS.
    var naming: KeyNaming { !keepsLayoutOnMac && hasMacSwitch && !swapsAltGui ? .windows : .mac }
    /// The key cap for a stored code, as it behaves now.
    func label(_ storedCode: UInt16) -> QMKKeycode.Label { QMKKeycode.label(shown(storedCode), custom: customNames, naming: naming) }
    func detail(_ storedCode: UInt16) -> String {
        QMKKeycode.detail(shown(storedCode), custom: (definition.customKeycodes ?? []).map { ($0.name, $0.title) }, naming: naming)
    }

    /// Change one control. It is sent at once (changes made while dragging a slider are batched), and saved in the
    /// keyboard's memory a moment after the last change, the way VIA does it.
    func setMenuValue(_ control: VIAMenu, _ value: Int) {
        guard let address = control.address else { return }
        if refuseWhileLocked() { return }
        ensureBackup()
        noteChanged()
        menuValues[address.name] = value
        menuPending[address.name] = (control, value)
        menuSaveChannels.insert(address.channel)
        scheduleMenuSave()
        guard !menuFlushScheduled else { return }
        menuFlushScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [self] in
            let batch = menuPending
            menuPending = [:]; menuFlushScheduled = false
            work.async { [self] in
                for (control, value) in batch.values {
                    if let address = control.address { _ = transport.transact(VIA.setMenuValue(address, data: control.encode(value)), timeout: 0.4, retries: 1) }
                }
            }
        }
    }

    private func scheduleMenuSave() {
        menuSaveWork?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.flushMenuSaves() }
        menuSaveWork = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: item)
    }

    /// Store changed settings in the keyboard's memory so they survive unplugging. Also run when the page closes.
    func flushMenuSaves() {
        menuSaveWork?.cancel()
        let channels = menuSaveChannels
        menuSaveChannels = []
        guard !channels.isEmpty else { return }
        work.asyncAfter(deadline: .now() + 0.15) { [self] in
            for channel in channels.sorted() { _ = transport.transact(VIA.saveCustomChannel(channel), timeout: 0.5, retries: 1) }
        }
    }

    /// Test aid: set one control and report what the keyboard says (raw bytes), without the batching.
    func probeMenuWrite(_ control: VIAMenu, to value: Int, save: Bool) async -> String {
        await withCheckedContinuation { continuation in
            work.async { [self] in
                guard let a = control.address else { continuation.resume(returning: "no address"); return }
                func hex(_ b: [UInt8]?) -> String { b.map { $0.prefix(8).map { String(format: "%02X", $0) }.joined(separator: " ") } ?? "none" }
                let setReply = transport.transact(VIA.setMenuValue(a, data: control.encode(value)), timeout: 0.5, retries: 0)
                let afterSet = transport.transact(VIA.requestMenuValue(a), timeout: 0.5, retries: 0)
                var afterSave: [UInt8]?
                if save {
                    _ = transport.transact(VIA.saveCustomChannel(a.channel), timeout: 0.5, retries: 0)
                    afterSave = transport.transact(VIA.requestMenuValue(a), timeout: 0.5, retries: 0)
                }
                continuation.resume(returning: "set reply [\(hex(setReply))] get after set [\(hex(afterSet))] get after save [\(hex(afterSave))]")
            }
        }
    }

    /// Test aid: the keyboard scales some values a little on the way in, so find what to write for it to read back as `target`.
    func settleMenuValue(_ control: VIAMenu, target: Int) async -> Int? {
        await withCheckedContinuation { continuation in
            work.async { [self] in
                guard let a = control.address else { continuation.resume(returning: nil); return }
                if let reply = transport.transact(VIA.requestMenuValue(a), timeout: 0.5, retries: 0),
                   let bytes = VIA.menuValueBytes(from: reply, address: a, size: control.valueSize), control.decode(bytes) == target {
                    continuation.resume(returning: -1); return       // already reads as the target: leave it alone
                }
                for attempt in target...(target + 12) {
                    _ = transport.transact(VIA.setMenuValue(a, data: control.encode(attempt)), timeout: 0.5, retries: 0)
                    if let reply = transport.transact(VIA.requestMenuValue(a), timeout: 0.5, retries: 0),
                       let bytes = VIA.menuValueBytes(from: reply, address: a, size: control.valueSize), control.decode(bytes) == target {
                        _ = transport.transact(VIA.saveCustomChannel(a.channel), timeout: 0.5, retries: 0)
                        continuation.resume(returning: attempt); return
                    }
                }
                continuation.resume(returning: nil)
            }
        }
    }

    /// Run a firmware action. The keyboard may stop answering straight away, so no reply is waited for.
    func run(_ action: FirmwareAction, in control: VIAMenu) {
        if refuseWhileLocked() { return }
        guard let address = control.address else { return }
        if action == .clearSettings { ensureBackup() }
        Log.info("keyboard \(definition.name): firmware action \(action)")
        work.async { [self] in _ = transport.transact(VIA.setMenuValue(address, data: [1]), timeout: 0.4, retries: 0) }
    }

    // MARK: Backups

    struct Backup: Codable {
        var name: String
        var vendorID: Int
        var productID: Int
        var date: Date
        var layers: Int
        var rows: Int
        var cols: Int
        var codes: [UInt16]
        var layoutOptions: [Int]
        /// The macro buffer, if this backup has one.
        var macros: Data?
        /// What each knob turn does: knob by knob, layer by layer, anticlockwise then clockwise. Absent for a keyboard with no knob.
        var encoders: [UInt16]?
        /// RMK native key actions (Ergohaven Velvet), by position, as the firmware's own bytes in hex. Absent for a keyboard that has none to give and
        /// for a backup made before Perch knew them (the keys that hold one are then left as they are on a restore); an empty list says there were none.
        var nativeActions: [NativeActionBackup]?
    }

    /// The knob settings in the order a backup keeps them.
    private var encoderBackup: [UInt16]? {
        guard definition.encoderCount > 0, let layers = keymap?.layers else { return nil }
        let flat = (0..<definition.encoderCount).flatMap { i in (0..<layers).flatMap { l in
            [false, true].map { encoderCodes[EncoderSlot(layer: l, index: i, clockwise: $0)] ?? 0 }
        } }
        return flat
    }

    /// Before the first change of a session, save the keyboard as it is into its history (and say where).
    func ensureBackup() {
        guard !backedUp, keymap != nil else { return }
        backedUp = true
        guard !isPicture else { return }
        backupURL = MainActor.assumeIsolated { ConfigHistory.shared.recordKeyboard(self, reason: .beforeChange) }
    }

    // MARK: History

    /// Everything Perch can read back from this keyboard, as a snapshot's contents.
    func currentState() -> KeyboardState? {
        guard let map = keymap else { return nil }
        var keychronState: KeychronSnapshot?
        if let k = keychron {
            keychronState = KeychronSnapshot(debounceType: k.debounce.map { Int($0.type.rawValue) }, debounceMilliseconds: k.debounce?.milliseconds,
                                             snapClicks: k.snapClicks.map { [Int($0.type.rawValue), Int($0.first), Int($0.second)] },
                                             backlightSeconds: k.lowPower?.backlightSeconds, sleepSeconds: k.lowPower?.sleepSeconds)
        }
        return KeyboardState(vendorID: vendorID, productID: productID, protocolVersion: protocolVersion, layers: map.layers, rows: map.rows, cols: map.cols,
                             codes: map.codes, layoutOptions: layoutOptions, macroCount: macroCount, macros: macroBytes.isEmpty ? nil : Data(macroBytes),
                             encoders: encoderBackup, menuValues: menuValues, keychron: keychronState, nativeActions: nativeBackup)
    }

    private var connectSnapshotTaken = false

    /// A first snapshot once the keyboard's settings have been read, so there is always a "before".
    func scheduleConnectSnapshot() {
        guard !connectSnapshotTaken, !isPicture else { return }
        connectSnapshotTaken = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self else { return }
            MainActor.assumeIsolated { _ = ConfigHistory.shared.recordKeyboard(self, reason: .connected) }
        }
    }

    private var afterChangeWork: DispatchWorkItem?

    /// Something changed: take a snapshot of the result a little after the last change.
    func noteChanged() {
        afterChangeWork?.cancel()
        guard !isPicture else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            MainActor.assumeIsolated { _ = ConfigHistory.shared.recordKeyboard(self, reason: .afterChange) }
        }
        afterChangeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: work)
    }

    /// Put the keyboard back the way a snapshot had it, then read everything back and say what still differs.
    @MainActor
    func restore(to target: KeyboardState) async -> RestoreReport {
        if writesAreLocked { lockNotice = Self.lockedMessage; return RestoreReport(failure: Self.lockedMessage) }
        guard let current = currentState() else { return RestoreReport(failure: "The keyboard's settings have not been read yet.") }
        guard target.vendorID == vendorID, target.productID == productID else { return RestoreReport(failure: "That snapshot is for a different keyboard.") }
        guard (target.layers, target.rows, target.cols) == (current.layers, current.rows, current.cols) else {
            return RestoreReport(failure: "That snapshot has a different number of layers or keys than the keyboard has now (a firmware change, perhaps), so it cannot be applied.")
        }
        var changes = 0
        // Keys.
        let per = target.rows * target.cols
        // A key the snapshot holds a native action on is written below, not with the code it read as.
        let nativeWanted = Set((canEditNative ? target.nativeActions : nil)?.map(\.position) ?? [])
        for i in 0..<min(target.codes.count, current.codes.count) where target.codes[i] != current.codes[i] {
            let layer = i / per, row = (i % per) / target.cols, col = (i % per) % target.cols
            if nativeWanted.contains(NativeActionBackup.Position(layer: layer, row: row, col: col)) { continue }
            setKey(layer: layer, row: row, col: col, code: target.codes[i], recordUndo: false); changes += 1
        }
        if canEditNative, let wanted = target.nativeActions { changes += restoreNative(wanted, codes: target.codes, rows: target.rows, cols: target.cols) }
        // Knobs.
        if let wanted = target.encoders, let have = current.encoders, wanted.count == have.count {
            let perKnob = target.layers * 2
            for i in 0..<wanted.count where wanted[i] != have[i] {
                setKey(layer: (i % perKnob) / 2, row: Self.encoderRow(i / perKnob), col: i % 2, code: wanted[i], recordUndo: false); changes += 1
            }
        }
        if target.layoutOptions != current.layoutOptions, target.layoutOptions.count == current.layoutOptions.count { setLayoutOptions(target.layoutOptions); changes += 1 }
        // Macros (only the ones that differ, and only if the memory is the same size).
        if let wanted = target.macros, wanted != current.macros, wanted.count == macroBufferSize {
            let failure: String? = await withCheckedContinuation { c in saveMacros(VIAMacros.decode([UInt8](wanted), count: macroCount)) { c.resume(returning: $0) } }
            if let failure { return RestoreReport(changed: changes, failure: failure) }
            changes += 1
        }
        // Lighting and settings. The keyboard rescales some values a little, so a value is written the way that reads back as asked.
        let controls = Dictionary(settingControls.compactMap { c in c.address.map { ($0.name, c) } }, uniquingKeysWith: { first, _ in first })
        for (name, value) in target.menuValues.sorted(by: { $0.key < $1.key }) where menuValues[name] != value {
            guard let control = controls[name] else { continue }
            if case .range = control.kind, let result = await settleMenuValue(control, target: value), result != -1 { changes += 1; continue }
            setMenuValue(control, value); changes += 1
        }
        flushMenuSaves()
        // Keychron's own settings.
        if let want = target.keychron, keychron != nil {
            if let t = want.debounceType.flatMap({ Keychron.DebounceType(rawValue: UInt8(clamping: $0)) }), let ms = want.debounceMilliseconds,
               keychron?.debounce != Keychron.Debounce(type: t, milliseconds: ms) { setDebounce(Keychron.Debounce(type: t, milliseconds: ms)); changes += 1 }
            for (i, pair) in want.snapClicks.enumerated() where pair.count == 3 && (keychron?.snapClicks.indices.contains(i) ?? false) {
                if let type = Keychron.SnapClickType(rawValue: UInt8(clamping: pair[0])) {
                    let wanted = Keychron.SnapClick(type: type, first: UInt8(clamping: pair[1]), second: UInt8(clamping: pair[2]))
                    if keychron?.snapClicks[i] != wanted { setSnapClick(index: i, wanted); changes += 1 }
                }
            }
            if let b = want.backlightSeconds, let s = want.sleepSeconds, keychron?.lowPower != Keychron.LowPower(backlightSeconds: b, sleepSeconds: s) {
                setLowPower(Keychron.LowPower(backlightSeconds: b, sleepSeconds: s)); changes += 1
            }
        }
        // Read everything back and compare.
        try? await Task.sleep(for: .seconds(2))
        load()
        for _ in 0..<80 where loading || menusLoading { try? await Task.sleep(for: .seconds(0.25)) }
        try? await Task.sleep(for: .seconds(1))
        guard let after = currentState() else { return RestoreReport(changed: changes, failure: "The keyboard did not answer when it was read back.") }
        // A lighting value the keyboard rounded (a few steps) still counts as restored.
        var comparable = target
        var rounded = 0
        for (name, wanted) in target.menuValues { if let got = after.menuValues[name], got != wanted, abs(got - wanted) <= 4 { comparable.menuValues[name] = got; rounded += 1 } }
        let left = SnapshotDiff.between(DeviceSnapshot(deviceID: kind.rawValue, deviceName: "", reason: .manual, keyboard: after),
                                        DeviceSnapshot(deviceID: kind.rawValue, deviceName: "", reason: .manual, keyboard: comparable))
        return RestoreReport(changed: changes, remaining: left, notes: rounded > 0 ? ["\(rounded) lighting \(rounded == 1 ? "value was" : "values were") rounded a step or two by the keyboard."] : [])
    }

    /// Put the native actions of a backup back. A key that holds one the backup does not have goes back to the code the backup had for it; a key the
    /// backup holds one on is written natively (only where it differs). Returns how many keys it changed. Only while unlocked (the callers check).
    @discardableResult
    private func restoreNative(_ wanted: [NativeActionBackup], codes: [UInt16], rows: Int, cols: Int) -> Int {
        var changes = 0
        let want = Dictionary(wanted.map { ($0.position, $0) }, uniquingKeysWith: { first, _ in first })
        for key in nativeActions.keys.sorted(by: { ($0.layer, $0.row, $0.col) < ($1.layer, $1.row, $1.col) })
        where want[NativeActionBackup.Position(layer: key.layer, row: key.row, col: key.col)] == nil {
            let i = key.layer * rows * cols + key.row * cols + key.col
            guard codes.indices.contains(i) else { continue }
            setKey(layer: key.layer, row: key.row, col: key.col, code: codes[i], recordUndo: false); changes += 1
        }
        for entry in wanted.sorted(by: { ($0.layer, $0.row, $0.col) < ($1.layer, $1.row, $1.col) }) {
            guard let payload = entry.payload, !payload.isEmpty else { continue }
            if nativeActions[NativeKey(layer: entry.layer, row: entry.row, col: entry.col)] == payload { continue }
            setNativeAction(layer: entry.layer, row: entry.row, col: entry.col, action: RMK.KeyAction.decode(payload), recordUndo: false)
            changes += 1
        }
        return changes
    }

    // MARK: Macros

    /// Write the macros to the keyboard, then read them back to be sure. A backup is made before the first change.
    func saveMacros(_ new: [[MacroAction]], completion: @escaping (String?) -> Void) {
        if let block = macroEditingBlock { completion(block); return }
        if writesAreLocked { lockNotice = Self.lockedMessage; completion(Self.lockedMessage); return }
        guard macroBufferSize > 0, let bytes = VIAMacros.buffer(for: new, bufferSize: macroBufferSize) else {
            completion("Those macros do not fit in the keyboard's \(macroBufferSize) bytes of macro memory."); return
        }
        ensureBackup()
        noteChanged()
        macrosSaving = true
        let old = macroBytes
        work.async { [self] in
            // Only the part that can differ: up to the end of whichever is longer, the old data or the new.
            let end = max(VIAMacros.lastUsedByte(in: old), VIAMacros.lastUsedByte(in: bytes))
            let slice = Array(bytes[0..<min(bytes.count, end)])
            var failure: String?
            if !slice.isEmpty, !transport.writeBuffer(slice, command: { VIA.writeMacroBuffer(offset: $0, data: $1) }) {
                failure = "The keyboard stopped answering while the macros were being written."
            } else if let back = transport.readBuffer(total: macroBufferSize, command: { VIA.requestMacroBuffer(offset: $0, size: $1) }), back == bytes {
                Log.info("keyboard \(definition.name): saved \(new.count) macros (\(slice.count) bytes)")
            } else {
                failure = "The macros were written but did not read back the same. Check them before relying on them."
            }
            let reread = transport.readBuffer(total: macroBufferSize, command: { VIA.requestMacroBuffer(offset: $0, size: $1) })
            DispatchQueue.main.async {
                if let reread { self.macroBytes = reread; self.macros = VIAMacros.decode(reread, count: self.macroCount) }
                self.macrosSaving = false
                completion(failure)
            }
        }
    }

    @discardableResult
    func writeBackup(_ map: VIAKeymap, to url: URL? = nil) throws -> URL {
        let dir = DeviceRegistryStore.folder.appendingPathComponent("backups", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
        let target = url ?? dir.appendingPathComponent("keyboard-\(KeyboardDefinitions.key(vendorID, productID))-\(stamp).json")
        let backup = Backup(name: definition.name, vendorID: vendorID, productID: productID, date: Date(), layers: map.layers,
                            rows: map.rows, cols: map.cols, codes: map.codes, layoutOptions: layoutOptions,
                            macros: macroBytes.isEmpty ? nil : Data(macroBytes), encoders: encoderBackup, nativeActions: nativeBackup)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; encoder.outputFormatting = [.prettyPrinted]
        try encoder.encode(backup).write(to: target, options: .atomic)
        return target
    }

    func exportBackup(to url: URL) throws { if let map = keymap { try writeBackup(map, to: url) } }

    /// Put a saved keymap back, writing only the keys that differ.
    func restore(from url: URL) throws -> Int {
        if writesAreLocked { lockNotice = Self.lockedMessage; throw VialLockedError() }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let backup = try decoder.decode(Backup.self, from: Data(contentsOf: url))
        guard let current = keymap, backup.layers == current.layers, backup.rows == current.rows, backup.cols == current.cols else {
            throw NSError(domain: "perch", code: 1, userInfo: [NSLocalizedDescriptionKey: "That backup is for a different keyboard layout."])
        }
        let target = VIAKeymap(layers: backup.layers, rows: backup.rows, cols: backup.cols, codes: backup.codes)
        let nativeWanted = Set((canEditNative ? backup.nativeActions : nil)?.map(\.position) ?? [])
        let plain = target.differences(from: current).filter { !nativeWanted.contains(NativeActionBackup.Position(layer: $0.layer, row: $0.row, col: $0.col)) }
        var changes = plain.count
        for c in plain { setKey(layer: c.layer, row: c.row, col: c.col, code: c.code) }
        if canEditNative, let wanted = backup.nativeActions { changes += restoreNative(wanted, codes: backup.codes, rows: backup.rows, cols: backup.cols) }
        if let saved = backup.encoders, saved.count == definition.encoderCount * backup.layers * 2 {
            for i in 0..<definition.encoderCount { for l in 0..<backup.layers { for (d, clockwise) in [false, true].enumerated() {
                let code = saved[(i * backup.layers + l) * 2 + d]
                if encoderCodes[EncoderSlot(layer: l, index: i, clockwise: clockwise)] != code {
                    setKey(layer: l, row: Self.encoderRow(i), col: clockwise ? 1 : 0, code: code); changes += 1
                }
            } } }
        }
        if let data = backup.macros, [UInt8](data) != macroBytes, data.count == macroBufferSize {
            saveMacros(VIAMacros.decode([UInt8](data), count: macroCount)) { _ in }
        }
        return changes
    }

    // MARK: Saved layouts (VIA's file format)

    /// A suggested file name the way VIA makes one.
    var layoutFileName: String {
        definition.name.map { $0.isLetter || $0.isNumber ? String($0) : "_" }.joined().lowercased() + ".layout.json"
    }

    /// The keyboard's keys, knobs and (if asked) macros as a VIA saved layout.
    func layoutText(includeMacros: Bool) throws -> String {
        guard let map = keymap else { throw VIALayoutFile.Failure.notALayout }
        guard numberingProtocol >= 12 else { throw VIALayoutFile.Failure.olderProtocol(protocolVersion) }
        let layers = map.layers
        let knobs: VIALayoutFile.EncoderMap = (0..<definition.encoderCount).map { i in
            (0..<layers).map { l in (encoderCodes[EncoderSlot(layer: l, index: i, clockwise: false)] ?? 0,
                                     encoderCodes[EncoderSlot(layer: l, index: i, clockwise: true)] ?? 0) }
        }
        let file = try VIALayoutFile(name: definition.name, vendorID: vendorID, productID: productID, keymap: map,
                                     macros: includeMacros ? macros : nil, encoders: knobs, protocolVersion: numberingProtocol,
                                     customNames: layoutCustomNames)
        return file.text(columns: definition.matrix.cols)
    }

    /// Put a VIA saved layout on the keyboard. Everything is checked first, so a file that does not fit changes nothing.
    /// A backup of the keyboard as it was is made before the first change. Returns a sentence saying what was done.
    func applyLayout(_ data: Data, includeMacros: Bool, completion: @escaping (Result<String, Error>) -> Void) {
        do {
            if writesAreLocked { lockNotice = Self.lockedMessage; throw VialLockedError() }
            guard let current = keymap else { throw VIALayoutFile.Failure.notALayout }
            guard numberingProtocol >= 12 else { throw VIALayoutFile.Failure.olderProtocol(protocolVersion) }
            let file = try VIALayoutFile.read(data)
            let resolved = try file.resolve(vendorID: vendorID, productID: productID, current: current, macroCount: macroCount,
                                            encoderCount: definition.encoderCount, includeMacros: includeMacros,
                                            customNames: layoutCustomNames)
            if let wanted = resolved.macros, VIAMacros.buffer(for: wanted, bufferSize: macroBufferSize) == nil {
                throw VIALayoutFile.Failure.macroUnstorable(0)
            }
            let keyChanges = resolved.keymap.differences(from: current)
            var knobChanges: [(layer: Int, index: Int, clockwise: Bool, code: UInt16)] = []
            for (i, layers) in (resolved.encoders ?? []).enumerated() { for (l, turn) in layers.enumerated() {
                for (clockwise, code) in [(false, turn.ccw), (true, turn.cw)] where encoderCodes[EncoderSlot(layer: l, index: i, clockwise: clockwise)] != code {
                    knobChanges.append((l, i, clockwise, code))
                }
            } }
            let macrosChanged = resolved.macros.map { new in
                VIAMacros.buffer(for: new, bufferSize: macroBufferSize).map { $0 != macroBytes } ?? false
            } ?? false
            if !keyChanges.isEmpty || !knobChanges.isEmpty || macrosChanged { ensureBackup() }
            for c in keyChanges { setKey(layer: c.layer, row: c.row, col: c.col, code: c.code, recordUndo: false) }
            for c in knobChanges { setKey(layer: c.layer, row: Self.encoderRow(c.index), col: c.clockwise ? 1 : 0, code: c.code, recordUndo: false) }
            let summary = "\(keyChanges.count) key\(keyChanges.count == 1 ? "" : "s")" + (knobChanges.isEmpty ? "" : ", \(knobChanges.count) knob setting\(knobChanges.count == 1 ? "" : "s")")
            let done: (String?) -> Void = { failure in
                if let failure { completion(.failure(NSError(domain: "perch", code: 2, userInfo: [NSLocalizedDescriptionKey: failure]))); return }
                let macroNote = resolved.macros == nil ? (includeMacros ? "" : "; macros left as they were") : (macrosChanged ? "; macros replaced" : "; macros already matched")
                completion(.success(keyChanges.isEmpty && knobChanges.isEmpty && !macrosChanged ? "The keyboard already matched that layout." : "Loaded: \(summary) changed\(macroNote). A backup of how it was is saved."))
            }
            if let wanted = resolved.macros, macrosChanged { saveMacros(wanted, completion: done) } else { done(nil) }
        } catch {
            completion(.failure(error))
        }
    }
}

/// A VIA keyboard that is plugged in but has no definition yet, so Perch cannot draw or read its keys.
struct UnknownBoard: Identifiable {
    let name: String
    let maker: String
    let vendorID: Int
    let productID: Int
    let device: IOHIDDevice
    var id: String { KeyboardDefinitions.key(vendorID, productID) }
}

/// Watches for VIA keyboards (raw-HID usage page 0xFF60) and keeps a board for each one that has a definition.
final class KeyboardService: ObservableObject {
    static let shared = KeyboardService()

    @Published private(set) var boards: [KeyboardBoard] = []
    /// VIA keyboards found that have no definition yet.
    @Published private(set) var unknown: [UnknownBoard] = []
    /// Every VIA keyboard that is plugged in, with or without a definition: these are keyboards, never mice.
    @Published private(set) var viaIDs: Set<String> = []

    /// Called when a keyboard is first seen, so it can be remembered as a device.
    var onDiscovered: ((DeviceKind, DeviceTraits) -> Void)?
    var onBoardsChanged: (() -> Void)?

    private var manager: IOHIDManager?
    private var devices: [UnsafeMutableRawPointer: String] = [:]
    /// Keyboards that are being asked whether they speak Vial, by device.
    private var probing: Set<UnsafeMutableRawPointer> = []
    private let vialQueue = DispatchQueue(label: "perch.vial.probe", qos: .userInitiated)
    /// How far the read of a Vial keyboard's own definition has got (0 to 1), by "vvvv-pppp", while it is being read.
    @Published private(set) var vialReading: [String: Double] = [:]

    // MARK: Keyboards that are here but not on a cable

    /// Keyboards Perch knows that are connected without VIA's settings channel (on Bluetooth, or a receiver): "vvvv-pppp" to how ("Bluetooth"),
    /// so they show as connected and their last-known keys can be looked at. A board on a cable is in `viaIDs` instead.
    @Published private(set) var wirelessIDs: [String: String] = [:]
    var onPresenceChanged: (() -> Void)?
    private var presenceManager: IOHIDManager?
    private var presentDevices: [UnsafeMutableRawPointer: (key: String, transport: String)] = [:]

    func kinds(forWireless ids: [String: String]) -> Set<DeviceKind> {
        Set(ids.keys.compactMap { id -> DeviceKind? in
            let parts = id.split(separator: "-").compactMap { Int($0, radix: 16) }
            guard parts.count == 2 else { return nil }
            let kind = DeviceKind.keyboard(vendorID: parts[0], productID: parts[1])
            return DeviceCatalog.shared.traits(for: kind)?.family == .keyboard ? kind : nil
        })
    }

    /// "Bluetooth" (or "wireless") for a keyboard that is connected without the settings channel, else nil.
    func wirelessTransport(for kind: DeviceKind) -> String? {
        guard let t = kind.traits else { return nil }
        return wirelessIDs[KeyboardDefinitions.key(t.vendorID, t.productID)]
    }

    func startPresence() {
        guard presenceManager == nil else { return }
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(mgr, [kIOHIDPrimaryUsagePageKey: 0x01, kIOHIDPrimaryUsageKey: 0x06] as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(mgr, { context, _, _, device in
            guard let context else { return }
            Unmanaged<KeyboardService>.fromOpaque(context).takeUnretainedValue().presenceAdded(device)
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(mgr, { context, _, _, device in
            guard let context else { return }
            Unmanaged<KeyboardService>.fromOpaque(context).takeUnretainedValue().presenceRemoved(device)
        }, context)
        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        _ = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        presenceManager = mgr
    }

    private func presenceAdded(_ device: IOHIDDevice) {
        func prop<T>(_ key: String) -> T? { IOHIDDeviceGetProperty(device, key as CFString) as? T }
        let vendor: Int = prop(kIOHIDVendorIDKey) ?? 0, product: Int = prop(kIOHIDProductIDKey) ?? 0
        let transport: String = prop(kIOHIDTransportKey) ?? ""
        guard vendor != 0, !transport.isEmpty, transport != "USB" else { return }          // a cable is read through VIA
        presentDevices[Unmanaged.passUnretained(device).toOpaque()] = (KeyboardDefinitions.key(vendor, product), transport.contains("Bluetooth") ? "Bluetooth" : "wirelessly")
        publishPresence()
    }

    private func presenceRemoved(_ device: IOHIDDevice) {
        guard presentDevices.removeValue(forKey: Unmanaged.passUnretained(device).toOpaque()) != nil else { return }
        publishPresence()
    }

    private func publishPresence() {
        var ids: [String: String] = [:]
        for d in presentDevices.values { ids[d.key] = d.transport }
        guard ids != wirelessIDs else { return }
        wirelessIDs = ids
        Log.info("keyboards connected without a cable: \(ids.isEmpty ? "none" : ids.map { "\($0.key) (\($0.value))" }.sorted().joined(separator: ", "))")
        onPresenceChanged?()
    }

    func start() {
        guard manager == nil else { return }
        addDemoVelvetIfAsked()
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(mgr, [kIOHIDPrimaryUsagePageKey: VIA.usagePage, kIOHIDPrimaryUsageKey: VIA.usage] as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(mgr, { context, _, _, device in
            guard let context else { return }
            Unmanaged<KeyboardService>.fromOpaque(context).takeUnretainedValue().added(device)
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(mgr, { context, _, _, device in
            guard let context else { return }
            Unmanaged<KeyboardService>.fromOpaque(context).takeUnretainedValue().removed(device)
        }, context)
        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        _ = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = mgr
    }

    // MARK: A pretend Velvet, for photographs and checks

    /// The simulator behind the demo Velvet, kept so a check can read what was sent to it.
    private(set) var demoSimulator: ErgohavenSimulator?

    /// `PERCH_DEMO_VELVET=<the Perch source folder>` adds an Ergohaven Velvet that does not exist: its definition and keymap are the fixtures in `docs/fixtures/vial`,
    /// and it answers from `ErgohavenSimulator`, with a few native key actions, combos and tap dances made up for the picture. `PERCH_DEMO_LOCKED=1` starts it locked.
    /// Nothing is sent to any hardware and nothing is cached. Use it with `--config-file` and `PERCH_REGISTRY_DIR` so the real settings are not touched.
    func addDemoVelvetIfAsked() {
        guard let root = ProcessInfo.processInfo.environment["PERCH_DEMO_VELVET"], !boards.contains(where: { $0.vendorID == 0xE126 && $0.productID == 0x00BE }) else { return }
        guard let demo = Self.makeDemoVelvet(root: URL(fileURLWithPath: root), locked: ProcessInfo.processInfo.environment["PERCH_DEMO_LOCKED"] != nil) else {
            Log.info("demo Velvet: could not read the fixtures under \(root)"); return
        }
        demoSimulator = demo.simulator
        finishAdding(nil, transport: demo.transport, vendor: 0xE126, product: 0x00BE, name: "Ergohaven Velvet (demo)", maker: "Ergohaven", vial: (demo.info, demo.definition), cache: false)
    }

    /// The pieces of a pretend Velvet. `populated` puts a few native actions, a combo and a tap dance in it.
    static func makeDemoVelvet(root: URL, locked: Bool, populated: Bool = true, capabilities: Ergohaven.Capabilities = Ergohaven.Capabilities(rawValue: 0x00FF))
        -> (info: VialBoardInfo, definition: VialDefinition, simulator: ErgohavenSimulator, transport: VIATransport)? {
        let fixtures = root.appendingPathComponent("docs/fixtures/vial")
        guard let json = try? Data(contentsOf: fixtures.appendingPathComponent("velvet-definition.json")), let parsed = try? VialDefinition.parse(json: json),
              let text = try? String(contentsOf: fixtures.appendingPathComponent("velvet-keymap.txt"), encoding: .utf8) else { return nil }
        let rows = parsed.definition.matrix.rows, cols = parsed.definition.matrix.cols
        var codes: [UInt16] = []
        for line in text.split(separator: "\n") where !line.hasPrefix("layer") { codes += line.split(separator: " ").compactMap { UInt16($0, radix: 16) } }
        let layers = max(1, codes.count / (rows * cols))
        let sim = ErgohavenSimulator(layers: layers, rows: rows, cols: cols, codes: codes + [UInt16](repeating: 0, count: max(0, layers * rows * cols - codes.count)),
                                     capabilities: capabilities, locked: locked)
        if populated {
            func put(_ layer: Int, _ row: Int, _ col: Int, _ action: RMK.KeyAction) { sim.natives[sim.flat(layer: layer, row: row, col: col)] = action.bytes }
            let key = { (name: String) in RMK.hidIndex(named: name) ?? 0 }
            put(0, 0, 0, .tapHold(tap: .key(.hid(key("Escape"))), hold: .modifier(.leftControl), profile: RMK.MorseProfile()))          // Esc, Ctrl on hold
            put(0, 3, 1, .tapHold(tap: .key(.hid(key("Space"))), hold: .layerOn(1), profile: RMK.MorseProfile()))                          // Space, layer 1 on hold
            put(0, 6, 2, RMK.Universal.action(forSymbol: RMK.Universal.symbols[1]))                                                        // Universal ,
            put(0, 6, 3, RMK.Universal.action(forSymbol: RMK.Universal.symbols[0]))                                                        // Universal .
            put(0, 5, 4, RMK.Universal.action(forLetter: RMK.Universal.russianLetters[2]))                                                 // Russian ю
            put(0, 4, 5, .single(.keyWithModifier(hid: key("Backspace"), mods: .leftControl)))                                             // Ctrl+Backspace
            put(0, 7, 2, .tapHold(tap: .keyWithModifier(hid: key("Kc0"), mods: .leftShift), hold: .modifier(.rightControl), profile: RMK.MorseProfile()))
            put(0, 2, 0, .single(.oneShotModifier(.leftShift)))
            put(2, 0, 2, RMK.Universal.action(forSymbol: RMK.Universal.symbols[4]))                                                        // Universal !
            put(2, 1, 2, .single(.special(1)))                                                                                             // Repeat key
            put(2, 2, 2, .morse(4))                                                                                                        // Tap dance 4
            sim.entries[.combo] = [0: VialDynamicEntry(kind: .combo, value: .combo(keys: [0x0004, 0x0016, 0, 0], output: 0)).bytes]
            sim.dynamicNatives[0] = RMK.Universal.action(forSymbol: RMK.Universal.symbols[4]).bytes                                          // combo 0 sends Universal !
            sim.entries[.tapDance] = [4: VialDynamicEntry(kind: .tapDance, value: .tapDance(onTap: 0x0006, onHold: 0, onDoubleTap: 0, onTapHold: 0, tappingTerm: 0)).bytes]
            sim.dynamicNatives[sim.comboCount + 4 * 4 + 1] = RMK.KeyAction.single(.special(1)).bytes                                         // tap dance 4, hold: Repeat
            sim.dynamicNatives[sim.comboCount + 4 * 4 + 2] = RMK.Universal.action(forSymbol: RMK.Universal.symbols[11]).bytes               // double tap: Universal (
            sim.comboLayers[0] = 0
        }
        let info = VialBoardInfo(protocolVersion: 6, keyboardID: "demo0000demo0000", extras: parsed.extras)
        return (info, parsed, sim, VIATransport(simulator: { sim.respond($0) }))
    }

    func stop() {
        guard let mgr = manager else { return }
        IOHIDManagerUnscheduleFromRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = nil
        boards.forEach { $0.transport.close() }
        boards = []
    }

    func board(for kind: DeviceKind) -> KeyboardBoard? { boards.first { $0.kind == kind } }

    /// A raw-HID keyboard was plugged in. First it is asked whether it speaks Vial (a read), and if so its own definition is read from it; a keyboard
    /// that is not Vial, or whose Vial read fails, is a VIA keyboard exactly as before. All of that happens off the main thread.
    private func added(_ device: IOHIDDevice) {
        func prop<T>(_ key: String) -> T? { IOHIDDeviceGetProperty(device, key as CFString) as? T }
        let vendor: Int = prop(kIOHIDVendorIDKey) ?? 0, product: Int = prop(kIOHIDProductIDKey) ?? 0
        let name: String = (prop(kIOHIDProductKey) ?? "Keyboard")
        let maker: String = (prop(kIOHIDManufacturerKey) ?? "").trimmingCharacters(in: .whitespaces)
        let kind = DeviceKind.keyboard(vendorID: vendor, productID: product)
        let pointer = Unmanaged.passUnretained(device).toOpaque()
        viaIDs.insert(KeyboardDefinitions.key(vendor, product))
        guard !boards.contains(where: { $0.kind == kind }), !probing.contains(pointer) else { return }
        devices[pointer] = kind.rawValue
        probing.insert(pointer)
        let transport = VIATransport(device: device)
        let key = KeyboardDefinitions.key(vendor, product)
        vialQueue.async { [self] in
            var found: (info: VialBoardInfo, definition: VialDefinition)?
            if transport.open(), let identity = VialReader.identify(transport) {
                Log.info("keyboard \(name) (\(key)) answers as Vial \(identity.protocolVersion), keyboard id \(identity.keyboardIDText)")
                DispatchQueue.main.async { self.vialReading[key] = 0 }
                do {
                    let definition = try VialReader.readDefinition(transport) { p in DispatchQueue.main.async { self.vialReading[key] = p } }
                    found = (VialBoardInfo(protocolVersion: identity.protocolVersion, keyboardID: identity.keyboardIDText, extras: definition.extras), definition)
                } catch {
                    Log.info("keyboard \(name): could not read its Vial definition (\(error.localizedDescription)); using it as a VIA keyboard")
                }
            }
            DispatchQueue.main.async { [self] in
                vialReading[key] = nil
                probing.remove(pointer)
                // Taken out while it was being asked: nothing to add.
                guard devices[pointer] != nil else { transport.close(); return }
                finishAdding(device, transport: transport, vendor: vendor, product: product, name: name, maker: maker, vial: found)
            }
        }
    }

    private func finishAdding(_ device: IOHIDDevice?, transport: VIATransport, vendor: Int, product: Int, name: String, maker: String,
                              vial: (info: VialBoardInfo, definition: VialDefinition)?, cache: Bool = true) {
        let kind = DeviceKind.keyboard(vendorID: vendor, productID: product)
        guard !boards.contains(where: { $0.kind == kind }) else { return }
        // The keyboard's own definition comes first and is kept; a file the person supplied only serves a keyboard that has none.
        if let vial, cache { KeyboardDefinitions.cacheVial(vial.definition, vendorID: vendor, productID: product, keyboardID: vial.info.keyboardID) }
        guard let definition = vial?.definition.definition ?? KeyboardDefinitions.load(vendorID: vendor, productID: product) else {
            Log.info("VIA keyboard \(name) (\(KeyboardDefinitions.key(vendor, product))) has no definition")
            if let device, !unknown.contains(where: { $0.vendorID == vendor && $0.productID == product }) {
                unknown.append(UnknownBoard(name: name, maker: maker, vendorID: vendor, productID: product, device: device))
            }
            transport.close()
            onBoardsChanged?()
            return
        }
        let board = KeyboardBoard(kind: kind, vendorID: vendor, productID: product, definition: definition, transport: transport, vial: vial?.info)
        boards.append(board)
        var traits = DeviceTraits(name: VIADefinition.displayName(vendorID: vendor, productID: product, definitionName: definition.name),
                                  maker: maker, vendorID: vendor, productID: product, family: .keyboard,
                                  buttonCount: 0, hasScrollWheel: false, source: vial == nil ? "VIA definition" : "Vial definition")
        if let existing = DeviceCatalog.shared.traits(for: kind), !VIADefinition.looksUnchosen(existing.name) { traits.name = existing.name }
        onDiscovered?(kind, traits)
        board.load()
        onBoardsChanged?()
    }

    /// A definition was supplied for a keyboard that was waiting for one: start it now.
    func definitionAdded(vendorID: Int, productID: Int) {
        guard let waiting = unknown.first(where: { $0.vendorID == vendorID && $0.productID == productID }) else { return }
        unknown.removeAll { $0.id == waiting.id }
        added(waiting.device)
    }

    private func removed(_ device: IOHIDDevice) {
        let key = Unmanaged.passUnretained(device).toOpaque()
        guard let id = devices.removeValue(forKey: key) else { return }
        unknown.removeAll { KeyboardDefinitions.key($0.vendorID, $0.productID) == String(id.dropFirst(4)) }
        if !devices.values.contains(id) { viaIDs.remove(String(id.dropFirst(4))) }
        boards.first { $0.kind.rawValue == id }?.transport.close()
        boards.removeAll { $0.kind.rawValue == id }
        onBoardsChanged?()
    }
}

/// A Vial keyboard's lock, readable from the transport's worker thread and set from the main thread.
final class LockGate: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Vial.LockState = .unknown
    var state: Vial.LockState {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); value = newValue; lock.unlock() }
    }
}

/// A change was refused because the Vial keyboard is locked.
struct VialLockedError: LocalizedError {
    var errorDescription: String? { KeyboardBoard.lockedMessage }
}
