import AppKit
import RemapperCore
import SwiftUI

/// Made-up keyboards for the keyboard pages (Keys, Keyboard Settings, Advanced, Combos & More, Lighting & Settings, Macros and the two key testers), for the
/// pictures (`--material-snapshot-shell`) and the accessibility check only. The pages draw REAL `KeyboardBoard`s, each on a pretend keyboard
/// (`ErgohavenSimulator`) in memory, made with `isPicture`: nothing is sent to any hardware, and the boards write no history snapshot, safety copy, remembered
/// layout or preference. Buttons that would open a file panel or a modal question write a line in `KeyboardPictures.recorded`. Nothing in the app calls this.
///
/// Two keyboards: the demo Ergohaven Velvet (Vial, the fixtures in docs/fixtures/vial: native actions, a combo, a tap dance, its own settings, sixteen
/// layers) given macros, a few of Vial's standard settings and some keys down; and the QK Alice Duo (VIA, its bundled definition: the lighting and
/// config menus, the Windows and macOS switch) with Keychron's extras pretended. Run from the repository, which has both.
@MainActor
enum KeyboardPagesDemo {
    // Plain values, read from the scene enum below (which is not on the main actor), so they are not isolated to it.
    nonisolated static let velvet = DeviceKind.keyboard(vendorID: 0xE126, productID: 0x00BE)
    nonisolated static let alice = DeviceKind.keyboard(vendorID: 0x4F57, productID: 0x4110)
    /// The pretend keyboards behind the scene on show, so the check can read what was sent to them.
    static var simulators: [DeviceKind: ErgohavenSimulator] = [:]

    enum Scene: String, CaseIterable {
        case keys = "kb-keys", keysLocked = "kb-keys-locked", keysAlice = "kb-keys-alice", keysOffline = "kb-keys-offline", keysUnplugged = "kb-keys-unplugged",
             keysReading = "kb-keys-reading", picker = "kb-picker",
             settings = "kb-settings", advanced = "kb-advanced",
             combos = "kb-combos", comboEditor = "kb-combo-editor",
             lighting = "kb-lighting", lightingConfig = "kb-lighting-config", lightingKeychron = "kb-lighting-keychron",
             macros = "kb-macros", macrosNone = "kb-macros-none",
             tester = "kb-tester", keyTester = "key-tester", keyTesterPermission = "key-tester-permission"

        var page: DevicePage? {
            switch self {
            case .keys, .keysLocked, .keysAlice, .keysOffline, .keysUnplugged, .keysReading: return .keys
            case .settings: return .vialSettings
            case .advanced: return .vialAdvanced
            case .combos: return .dynamicEntries
            case .lighting, .lightingConfig, .lightingKeychron: return .menus
            case .macros, .macrosNone: return .macros
            case .tester: return .keyTester
            case .keyTester, .keyTesterPermission, .picker, .comboEditor: return nil
            }
        }
        var kind: DeviceKind {
            switch self {
            case .keysAlice, .keysOffline, .lighting, .lightingConfig, .lightingKeychron, .macrosNone: return KeyboardPagesDemo.alice
            default: return KeyboardPagesDemo.velvet
            }
        }
        var isSheet: Bool { self == .picker || self == .comboEditor }
    }

    // MARK: The pretend keyboards

    private static var root: URL { URL(fileURLWithPath: FileManager.default.currentDirectoryPath) }
    /// The pictures draw each scene many times (widths, looks): with this on, a pretend keyboard is made once and kept. The check makes fresh ones.
    static var reuse = false
    private static var made: [String: (board: KeyboardBoard, sim: ErgohavenSimulator)] = [:]

    /// The demo Velvet, read and ready: its keys, natives, combo and tap dance (the fixtures), sixteen macros, its settings and some of Vial's standard ones.
    static func makeVelvet(locked: Bool = false) -> (board: KeyboardBoard, sim: ErgohavenSimulator)? {
        if reuse, let kept = made["velvet-\(locked)"] { return kept }
        guard let demo = KeyboardService.makeDemoVelvet(root: root, locked: locked) else { return nil }
        let sim = demo.simulator
        sim.setMacros([[.text("paul@example.com")], [.down(0xE3), .tap(0x06), .up(0xE3)], [.tap(0x2C), .delay(50), .tap(0x2C)],
                       [.down(0xE0), .down(0xE2), .tap(0x4C), .up(0xE2), .up(0xE0)]] + Array(repeating: [], count: 12), bufferSize: 1024)
        // The definition's own settings (Trackball, Auto layer), then the standard ones it says it has (Tapping Term, Permissive Hold, Quick Tap Term, Combo).
        sim.settings = [334: 1, 135: 0, 131: 1, 121: 7, 128: 32, 127: 12, 129: 24, 138: 0, 328: 1, 148: 0, 330: 0, 139: 1, 141: 0,
                        143: 3, 142: 1, 144: 0, 145: 0, 146: 0, 324: 2, 7: 200, 8: 1, 25: 100, 2: 50]
        sim.advertisedSettings = [2, 7, 8, 25] + [334, 135, 131, 121, 128, 127, 129, 138, 328, 148, 330, 139, 141, 143, 142, 144, 145, 146, 324]
        sim.layoutOptions = 1
        let board = KeyboardBoard(kind: velvet, vendorID: 0xE126, productID: 0x00BE, definition: demo.definition.definition, transport: demo.transport,
                                  vial: demo.info, isPicture: true)
        ready(board)
        if reuse { made["velvet-\(locked)"] = (board, sim) }
        return (board, sim)
    }

    /// The QK Alice Duo on its bundled definition, four layers of keys, its menus' values, and Keychron's extras pretended.
    static func makeAlice() -> (board: KeyboardBoard, sim: ErgohavenSimulator)? {
        if reuse, let kept = made["alice"] { return kept }
        guard let data = try? Data(contentsOf: root.appendingPathComponent("Resources/KeyboardDefs/4f57-4110.json")),
              let definition = try? VIADefinition.decodeAny(data) else { return nil }
        let rows = definition.matrix.rows, cols = definition.matrix.cols
        // A plain layout: Esc and the numbers, then the letters, the modifiers and space; the other layers the function keys and arrows.
        let base: [UInt16] = [0x29, 0x1E, 0x1F, 0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x2D, 0x2E, 0x2A, 0x4C, 0x4A,
                              0x2B, 0x14, 0x1A, 0x08, 0x15, 0x17, 0x1C, 0x18, 0x0C, 0x12, 0x13, 0x2F, 0x30, 0x31, 0x4B, 0x4E,
                              0x39, 0x04, 0x16, 0x07, 0x09, 0x0A, 0x0B, 0x0D, 0x0E, 0x0F, 0x33, 0x34, 0x28, 0x28, 0x4D, 0x49,
                              0xE1, 0x1D, 0x1B, 0x06, 0x19, 0x05, 0x11, 0x10, 0x36, 0x37, 0x38, 0xE5, 0x52, 0x52, 0x50, 0x51,
                              0xE0, 0xE2, 0xE3, 0x2C, 0x2C, 0x2C, 0x2C, 0x2C, 0xE7, 0xE6, 0x5100, 0xE4, 0x50, 0x51, 0x4F, 0x4F]
        let fn: [UInt16] = (0..<(rows * cols)).map { i in i < 12 ? UInt16(0x3A + i) : (i % 7 == 0 ? 0x01 : 0) }
        var codes: [UInt16] = []
        for layer in 0..<4 { codes += (layer % 2 == 0 ? base : fn).prefix(rows * cols) + [UInt16](repeating: 0, count: max(0, rows * cols - (layer % 2 == 0 ? base : fn).count)) }
        let sim = ErgohavenSimulator(layers: 4, rows: rows, cols: cols, codes: codes, capabilities: [], locked: false)
        sim.acceptsKeychronSettings = true      // for the pretended Keychron extras
        sim.protocolVersion = 12          // QwertyKeys' current firmware speaks VIA 12 (so no "older protocol" note)
        sim.menuValues = [[21, 1]: [180], [21, 2]: [6], [21, 4]: [85, 200], [27, 1]: [120], [27, 5]: [10], [27, 2]: [1], [27, 4]: [150, 255],
                          [19, 1]: [1], [19, 3]: [1], [17, 6]: [3], [17, 7]: [5], [17, 8]: [0], [23, 4]: [1], [23, 5]: [0, 0x04], [23, 6]: [0, 0x07], [23, 1]: [0]]
        let board = KeyboardBoard(kind: alice, vendorID: 0x4F57, productID: 0x4110, definition: definition, transport: VIATransport(simulator: { sim.respond($0) }),
                                  isPicture: true)
        board.pictureKeychron = true
        ready(board)
        if reuse { made["alice"] = (board, sim) }
        return (board, sim)
    }

    /// Reads the board (as plugging it in does) and waits until it is done, the lock and the settings too, so a picture never shows it half read.
    private static func ready(_ board: KeyboardBoard) {
        board.load()
        wait { !board.loading && board.keymap != nil }
        if board.isVial {
            board.refreshLockState(); board.refreshBattery(); board.loadVialSettings()
            wait { board.vial?.lockRead == true && !board.settingsLoading }
            for kind in board.dynamicKinds { board.loadDynamicEntries(kind) }
            board.loadComboLayers()
            wait { board.dynamicKinds.allSatisfy { board.dynamicEntries[$0] != nil } }
        }
        wait(0.4) { false }
    }

    static func wait(_ seconds: Double = 6, _ done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
    }

    /// Switches held and let go on the pretend keyboard while the tester asks, so the picture has keys tried (green) and some down (orange).
    static func pressForTester(_ board: KeyboardBoard, _ sim: ErgohavenSimulator) {
        let tried: [MatrixKey] = (0..<sim.rows).flatMap { r in (0..<sim.cols).filter { ($0 + r) % 3 != 0 }.map { MatrixKey(row: r, col: $0) } }
        sim.pressed = Set(tried.prefix(14)); board.pollMatrix(); wait(0.3) { false }
        sim.pressed = Set(tried.dropFirst(14).prefix(12)); board.pollMatrix(); wait(0.3) { false }
        sim.pressed = [MatrixKey(row: 1, col: 1), MatrixKey(row: 1, col: 2)]; board.pollMatrix(); wait(0.3) { false }
    }

    // MARK: Scenes

    /// Fills the store, the navigation and `KeyboardPictures` for one scene (the caller draws the shell, or the sheet's stand-in).
    static func apply(_ scene: Scene, store: SettingsStore, nav: SettingsNavigation) {
        KeyboardPictures.reset()
        simulators = [:]
        KeyboardPictures.active = true
        PresentingPictures.active = true          // the menu buttons register their menus for the check
        HomeDemo.pictures = HomeDemo.Pictures(attention: false, paused: false)
        HomeDemo.apply(to: store)
        HomeDemo.pictures = nil
        switch scene {
        case .keys, .picker, .comboEditor, .settings, .advanced, .combos, .macros, .tester:
            guard let (board, sim) = makeVelvet() else { return }
            KeyboardPictures.boards[velvet] = board; simulators[velvet] = sim
            if scene == .keys || scene == .picker { KeyboardPictures.chosenKey = (0, 0, 0) }
            if scene == .combos { KeyboardPictures.dynamicKind = .tapDance }
            if scene == .macros { KeyboardPictures.macroSlot = 1 }
            if scene == .tester { pressForTester(board, sim) }
        case .keysLocked:
            guard let (board, sim) = makeVelvet(locked: true) else { return }
            KeyboardPictures.boards[velvet] = board; simulators[velvet] = sim
        case .keysAlice, .lighting, .lightingConfig, .lightingKeychron, .macrosNone:
            guard let (board, sim) = makeAlice() else { return }
            KeyboardPictures.boards[alice] = board; simulators[alice] = sim
            if scene == .keysAlice { KeyboardPictures.chosenKey = (0, 2, 1) }
            KeyboardPictures.menuTab = scene == .lightingConfig ? 1 : scene == .lightingKeychron ? 2 : 0
        case .keysOffline:
            guard let (board, _) = makeAlice(), let state = board.currentState() else { return }
            KeyboardPictures.lastKnown = (board.definition, state, Date(timeIntervalSince1970: 1_794_800_000))
        case .keysUnplugged: break
        case .keysReading: KeyboardPictures.reading[velvet] = 0.42
        case .keyTester, .keyTesterPermission:
            KeyboardPictures.inputMonitoring = scene == .keyTester
            let monitor = KeyTestMonitor()
            KeyboardPictures.keyTester = monitor
            typeDemo(into: monitor)
        }
        if let page = scene.page {
            nav.openHub(.devices)
            nav.open(scene.kind)
            nav.page = page
        } else if scene == .keyTester || scene == .keyTesterPermission {
            nav.openHub(.shared); nav.openKeyTester()
        }
    }

    /// A few keys pressed into the Key Tester: a word, a shortcut, a held key that repeats and a key that bounces.
    static func typeDemo(into monitor: KeyTestMonitor) {
        var t = 1.0
        func send(_ type: NSEvent.EventType, _ code: UInt16, _ chars: String, flags: NSEvent.ModifierFlags = [], repeating: Bool = false) {
            if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: t, windowNumber: 0, context: nil,
                                        characters: chars, charactersIgnoringModifiers: chars, isARepeat: repeating, keyCode: code) { monitor.receive(e) }
        }
        for (code, ch) in [(UInt16(4), "h"), (14, "e"), (37, "l"), (37, "l"), (31, "o")] {
            send(.keyDown, code, ch); t += 0.09; send(.keyUp, code, ch); t += 0.06
        }
        send(.keyDown, 1, "s", flags: .command); t += 0.12; send(.keyUp, 1, "s", flags: .command); t += 0.3
        send(.keyDown, 51, "\u{7F}"); t += 0.5
        for _ in 0..<8 { send(.keyDown, 51, "\u{7F}", repeating: true); t += 0.033 }
        send(.keyUp, 51, "\u{7F}"); t += 0.2
        send(.keyDown, 2, "d"); t += 0.05; send(.keyUp, 2, "d"); t += 0.012; send(.keyDown, 2, "d"); t += 0.04; send(.keyUp, 2, "d")
    }

    // MARK: Sheets

    /// The key picker and the key override editor, in a stand-in for their sheet, at their own size.
    static func sheetView(_ scene: Scene) -> (view: AnyView, width: CGFloat) {
        guard let board = KeyboardPictures.boards[velvet] else { return (AnyView(EmptyView()), 640) }
        if scene == .picker {
            let sheet = MaterialSheet(title: "Layer 0, row 0, column 0", kind: .centred, onClose: {}, takesFocus: false, inNativeWindow: true) {
                KeycodePicker(board: board, layer: 0, row: 0, col: 0, current: board.code(layer: 0, row: 0, col: 0) ?? 0) {}
            }.background(.material(MaterialSheetMetrics.container(kind: .centred)))
            return (AnyView(sheet.frame(width: 640)), 640)
        }
        let sheet = MaterialSheet(title: "Key overrides: slot 0", kind: .centred, onClose: {}, takesFocus: false, inNativeWindow: true) {
            DynamicEntryEditorPicture(board: board)
        }.background(.material(MaterialSheetMetrics.container(kind: .centred)))
        return (AnyView(sheet.frame(width: 600)), 600)
    }

    static func sheetVariant(_ scene: Scene, dark: Bool, contrast: MaterialContrast) -> MaterialSnapshot.Variant {
        scene == .picker ? MaterialSnapshot.Variant(dark: dark, contrast: contrast, width: 640, height: 640)
                         : MaterialSnapshot.Variant(dark: dark, contrast: contrast, width: 600, height: 720)
    }

    /// How tall a scene's picture is: the whole page.
    static func height(_ scene: Scene, width: CGFloat) -> CGFloat {
        let narrow = width < 900
        switch scene {
        case .keys: return narrow ? 1900 : 1550
        case .keysLocked: return narrow ? 1900 : 1550
        case .keysAlice: return narrow ? 1900 : 1500
        case .keysOffline: return narrow ? 1100 : 1000
        case .keysUnplugged, .keysReading, .macrosNone: return 800
        case .settings: return narrow ? 2200 : 1950
        case .advanced: return narrow ? 1500 : 1300
        case .combos: return narrow ? 1100 : 1000
        case .lighting: return narrow ? 900 : 800
        case .lightingConfig: return narrow ? 1700 : 1500
        case .lightingKeychron: return narrow ? 1400 : 1250
        case .macros: return narrow ? 3000 : 2200
        case .tester: return narrow ? 1100 : 1000
        case .keyTester, .keyTesterPermission: return narrow ? 1400 : 1200
        case .picker, .comboEditor: return 720
        }
    }
}
