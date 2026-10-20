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

    static func load(vendorID: Int, productID: Int) -> VIADefinition? {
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

    @Published private(set) var keymap: VIAKeymap?
    @Published private(set) var layoutOptions: [Int] = []
    @Published private(set) var protocolVersion = 0
    /// Perch numbers keys the way VIA protocol 12 and later does; an older board numbers some of them differently.
    var hasOlderProtocol: Bool { protocolVersion != 0 && protocolVersion < 12 }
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
    private var undoStack: [(layer: Int, row: Int, col: Int, old: UInt16, joined: Bool)] = []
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

    init(kind: DeviceKind, vendorID: Int, productID: Int, definition: VIADefinition, transport: VIATransport) {
        self.kind = kind; self.vendorID = vendorID; self.productID = productID
        self.definition = definition; self.transport = transport
        self.work = DispatchQueue(label: "perch.via.board.\(kind.rawValue)", qos: .userInitiated)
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

    // MARK: Reading

    func load() {
        work.async { [self] in
            DispatchQueue.main.async { self.loading = true; self.problem = nil; self.progress = 0 }
            guard transport.open() else { fail("Could not open the keyboard's configuration channel."); return }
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
            DispatchQueue.main.async {
                self.protocolVersion = version; self.keymap = map; self.layoutOptions = options; self.encoderCodes = knobs
                Self.remember(options, for: self.kind)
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
        guard var map = keymap, let old = map.code(layer: layer, row: row, col: col), old != code else { return }
        ensureBackup()
        map.set(code, layer: layer, row: row, col: col)
        keymap = map
        if recordUndo { undoStack.append((layer, row, col, old, joined)); canUndo = true }
        noteChanged()
        work.async { [self] in
            let reply = transport.transact(VIA.setKeycode(layer: layer, row: row, col: col, code: code))
            if reply == nil {
                fail("The keyboard did not accept that change. Its keys have been read again.")
                load()
            }
        }
    }

    private func setEncoder(layer: Int, index: Int, clockwise: Bool, code: UInt16, recordUndo: Bool) {
        let slot = EncoderSlot(layer: layer, index: index, clockwise: clockwise)
        guard let old = encoderCodes[slot], old != code else { return }
        ensureBackup()
        encoderCodes[slot] = code
        if recordUndo { undoStack.append((layer, Self.encoderRow(index), clockwise ? 1 : 0, old, false)); canUndo = true }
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
            setKey(layer: last.layer, row: last.row, col: last.col, code: last.old, recordUndo: false)
            guard last.joined, let before = undoStack.popLast() else { break }
            last = before
        }
        canUndo = !undoStack.isEmpty
    }

    func setLayoutOptions(_ choices: [Int]) {
        layoutOptions = choices
        let value = definition.packOptions(choices)
        let packet = VIA.pad([VIA.Command.setKeyboardValue, VIA.KeyboardValue.layoutOptions,
                              UInt8(value >> 24), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)])
        work.async { [self] in _ = transport.transact(packet) }
    }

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
        if ProcessInfo.processInfo.environment["PERCH_FAKE_KEYCHRON"] != nil, vendorID != Keychron.vendorID {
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
    private var fakeOS: Bool { ProcessInfo.processInfo.environment["PERCH_FAKE_KEYCHRON_OS"] != nil }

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
        get { UserDefaults.standard.bool(forKey: mirrorKey) }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: mirrorKey) }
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
        get { UserDefaults.standard.bool(forKey: keepKey) }
        set {
            objectWillChange.send()
            UserDefaults.standard.set(newValue, forKey: keepKey)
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
                             encoders: encoderBackup, menuValues: menuValues, keychron: keychronState)
    }

    private var connectSnapshotTaken = false

    /// A first snapshot once the keyboard's settings have been read, so there is always a "before".
    func scheduleConnectSnapshot() {
        guard !connectSnapshotTaken else { return }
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
        guard let current = currentState() else { return RestoreReport(failure: "The keyboard's settings have not been read yet.") }
        guard target.vendorID == vendorID, target.productID == productID else { return RestoreReport(failure: "That snapshot is for a different keyboard.") }
        guard (target.layers, target.rows, target.cols) == (current.layers, current.rows, current.cols) else {
            return RestoreReport(failure: "That snapshot has a different number of layers or keys than the keyboard has now (a firmware change, perhaps), so it cannot be applied.")
        }
        var changes = 0
        // Keys.
        let per = target.rows * target.cols
        for i in 0..<min(target.codes.count, current.codes.count) where target.codes[i] != current.codes[i] {
            setKey(layer: i / per, row: (i % per) / target.cols, col: (i % per) % target.cols, code: target.codes[i], recordUndo: false); changes += 1
        }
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

    // MARK: Macros

    /// Write the macros to the keyboard, then read them back to be sure. A backup is made before the first change.
    func saveMacros(_ new: [[MacroAction]], completion: @escaping (String?) -> Void) {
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
                            macros: macroBytes.isEmpty ? nil : Data(macroBytes), encoders: encoderBackup)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; encoder.outputFormatting = [.prettyPrinted]
        try encoder.encode(backup).write(to: target, options: .atomic)
        return target
    }

    func exportBackup(to url: URL) throws { if let map = keymap { try writeBackup(map, to: url) } }

    /// Put a saved keymap back, writing only the keys that differ.
    func restore(from url: URL) throws -> Int {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let backup = try decoder.decode(Backup.self, from: Data(contentsOf: url))
        guard let current = keymap, backup.layers == current.layers, backup.rows == current.rows, backup.cols == current.cols else {
            throw NSError(domain: "perch", code: 1, userInfo: [NSLocalizedDescriptionKey: "That backup is for a different keyboard layout."])
        }
        let target = VIAKeymap(layers: backup.layers, rows: backup.rows, cols: backup.cols, codes: backup.codes)
        var changes = target.differences(from: current).count
        for c in target.differences(from: current) { setKey(layer: c.layer, row: c.row, col: c.col, code: c.code) }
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
        guard protocolVersion >= 12 else { throw VIALayoutFile.Failure.olderProtocol(protocolVersion) }
        let layers = map.layers
        let knobs: VIALayoutFile.EncoderMap = (0..<definition.encoderCount).map { i in
            (0..<layers).map { l in (encoderCodes[EncoderSlot(layer: l, index: i, clockwise: false)] ?? 0,
                                     encoderCodes[EncoderSlot(layer: l, index: i, clockwise: true)] ?? 0) }
        }
        let file = try VIALayoutFile(name: definition.name, vendorID: vendorID, productID: productID, keymap: map,
                                     macros: includeMacros ? macros : nil, encoders: knobs, protocolVersion: protocolVersion,
                                     customNames: layoutCustomNames)
        return file.text(columns: definition.matrix.cols)
    }

    /// Put a VIA saved layout on the keyboard. Everything is checked first, so a file that does not fit changes nothing.
    /// A backup of the keyboard as it was is made before the first change. Returns a sentence saying what was done.
    func applyLayout(_ data: Data, includeMacros: Bool, completion: @escaping (Result<String, Error>) -> Void) {
        do {
            guard let current = keymap else { throw VIALayoutFile.Failure.notALayout }
            guard protocolVersion >= 12 else { throw VIALayoutFile.Failure.olderProtocol(protocolVersion) }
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

    func stop() {
        guard let mgr = manager else { return }
        IOHIDManagerUnscheduleFromRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = nil
        boards.forEach { $0.transport.close() }
        boards = []
    }

    func board(for kind: DeviceKind) -> KeyboardBoard? { boards.first { $0.kind == kind } }

    private func added(_ device: IOHIDDevice) {
        func prop<T>(_ key: String) -> T? { IOHIDDeviceGetProperty(device, key as CFString) as? T }
        let vendor: Int = prop(kIOHIDVendorIDKey) ?? 0, product: Int = prop(kIOHIDProductIDKey) ?? 0
        let name: String = (prop(kIOHIDProductKey) ?? "Keyboard")
        let maker: String = (prop(kIOHIDManufacturerKey) ?? "").trimmingCharacters(in: .whitespaces)
        let kind = DeviceKind.keyboard(vendorID: vendor, productID: product)
        viaIDs.insert(KeyboardDefinitions.key(vendor, product))
        guard let definition = KeyboardDefinitions.load(vendorID: vendor, productID: product) else {
            Log.info("VIA keyboard \(name) (\(KeyboardDefinitions.key(vendor, product))) has no definition")
            if !unknown.contains(where: { $0.vendorID == vendor && $0.productID == product }) {
                unknown.append(UnknownBoard(name: name, maker: maker, vendorID: vendor, productID: product, device: device))
            }
            devices[Unmanaged.passUnretained(device).toOpaque()] = kind.rawValue
            onBoardsChanged?()
            return
        }
        guard !boards.contains(where: { $0.kind == kind }) else { return }
        let board = KeyboardBoard(kind: kind, vendorID: vendor, productID: product, definition: definition, transport: VIATransport(device: device))
        devices[Unmanaged.passUnretained(device).toOpaque()] = kind.rawValue
        boards.append(board)
        var traits = DeviceTraits(name: VIADefinition.displayName(vendorID: vendor, productID: product, definitionName: definition.name),
                                  maker: maker, vendorID: vendor, productID: product, family: .keyboard,
                                  buttonCount: 0, hasScrollWheel: false, source: "VIA definition")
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
