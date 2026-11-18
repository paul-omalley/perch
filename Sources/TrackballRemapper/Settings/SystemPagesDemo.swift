import AppKit
import RemapperCore
import SwiftUI

/// Made-up state for the Firmware, Health and History pages, for the pictures (`--material-snapshot-shell`) and the accessibility check only. Every model
/// here is plain values built in memory: nothing is read from a keyboard or a mouse, nothing is counted, no snapshot file is opened, and a page that is
/// given one never reaches a device (its buttons write a line in `SystemPagesPictures.recorded`). Nothing in the app calls any of this.
@MainActor
enum SystemPagesDemo {
    // MARK: Firmware

    enum FirmwareScene: String, CaseIterable {
        /// A Keychron whose repository has a newer file, with that file chosen: the first step is done, the next is to enter update mode.
        case ready
        /// A file that is older than what is installed: the doubts and the "I know" switch, and Enter Update Mode held back.
        case doubt
        /// In update mode and checked: the way is clear to write.
        case write
        case flashing, failed, finished
        /// A QwertyKeys keyboard (the Alice Duo), which Perch does not flash.
        case other
        /// No keyboard on the cable.
        case unavailable
        /// Perch is reading the firmware.
        case checking
    }

    static func firmware(_ scene: FirmwareScene) -> FirmwareModel {
        let built = Date(timeIntervalSince1970: 1_731_110_400)          // 2024-11-09
        var m = FirmwareModel(kindTitle: scene == .other ? "QK Alice Duo" : "Keychron Q1 Pro", boardPresent: scene != .unavailable, isKeychron: scene != .other,
                              isQwertyKeys: scene == .other)
        m.installed = FirmwareModel.Installed(headline: "v1.0.5", reported: true, facts: ["Built 9 Nov 2024", "Chip STM32F103", "STM32 bootloader"])
        let published = FirmwareModel.Published(fileName: "q1_pro_ansi_encoder_v1.1.0.bin", date: built.addingTimeInterval(120 * 86_400), newer: true)
        let newFile = FirmwareModel.File(name: "q1_pro_ansi_encoder_v1.1.0.bin", byteCount: 98_304, sha256: "9f3a7c1be20d4a6f8855aa01c3d9e7b2f4106a8c5d3e9b7a2c1f0e4d6a8b3c5e",
                                         builtAt: built.addingTimeInterval(118 * 86_400), age: .newer)
        switch scene {
        case .unavailable: m.installed = nil
        case .checking: m.installed = nil
        case .other:
            m.installed = FirmwareModel.Installed(headline: "v1.0.6", reported: true, facts: [])
            m.aliceHost = "1.0.6"
        case .ready:
            m.published = published; m.file = newFile
            m.updateBlocker = nil
        case .doubt:
            m.published = FirmwareModel.Published(fileName: "q1_pro_ansi_encoder_v1.0.2.bin", date: built.addingTimeInterval(-60 * 86_400), newer: false)
            m.file = FirmwareModel.File(name: "q1_pro_ansi_encoder_v1.0.2.bin", byteCount: 97_280, sha256: "1c0e7d4b9a3f5826e0c1d7b4a9e3f5062d8c1b7a4e9f3052c6d8a1b7e4f90325",
                                        builtAt: built.addingTimeInterval(-61 * 86_400), age: .older)
            m.needsOverride = true
            m.doubts = ["This file is older than the firmware on the keyboard. Flashing it would be a downgrade."]
        case .write, .flashing, .failed, .finished:
            m.published = published; m.file = newFile
            m.updateMode = FirmwareModel.Mode(memoryText: "Internal Flash @0x08000000", flashKB: 128, serial: "0x1F3A", manual: false)
            m.plan = FirmwareModel.Plan(bytes: 98_304, erasePages: 48, chunks: 24)
            m.stage = .checked
            if scene == .flashing { m.stage = .flashing("Writing the firmware: 61 percent", 0.61); m.isBusy = true; m.flashDirty = true }
            if scene == .failed { m.plan = nil; m.stage = .failed("The keyboard stopped answering during the write (page 31 of 48). Do not unplug it: put it back into update mode and write again."); m.flashDirty = true }
            if scene == .finished {
                m.stage = .finished("The firmware was written and read back. The keyboard is running v1.1.0.")
                m.updateMode = nil; m.plan = nil
                m.published = FirmwareModel.Published(fileName: published.fileName, date: published.date, newer: false)
                m.installed = FirmwareModel.Installed(headline: "v1.1.0", reported: true, facts: ["Built 5 Mar 2025", "Chip STM32F103", "STM32 bootloader"])
                m.backupName = "Keychron-Q1-Pro-v1.0.5-2026-11-18.bin"
                m.afterUpdateNote = "Some of your keys changed back to the firmware's defaults."
                m.canPutKeysBack = true
            }
        }
        if scene == .checking { m.published = nil }
        return m
    }

    // MARK: Health

    enum HealthScene: String, CaseIterable {
        /// A mouse with a month of battery readings and a report rate result.
        case mouse
        /// A mouse at 14 percent and not charging, with a test that heard nothing.
        case low
        /// Nothing read yet, nothing tested.
        case empty
        /// A mouse part way through the report rate test.
        case testing
        /// A keyboard with key use counted: the heatmap, the ranked keys and a key that types twice.
        case keyboard
        /// A keyboard with key use switched on and nothing counted yet.
        case keyboardEmpty = "keyboard-empty"
        /// A keyboard with key use switched off.
        case keyboardOff = "keyboard-off"
    }

    private static func samples(from start: Int, to end: Int, hours: Int, charging: Bool = false) -> [BatterySample] {
        let now = Date()
        let count = 36
        return (0..<count).map { i in
            let t = Double(i) / Double(count - 1)
            let when = now.addingTimeInterval(-Double(hours) * 3600 * (1 - t))
            return BatterySample(date: when, percent: Int(Double(start) + (Double(end) - Double(start)) * t), charging: charging && i == count - 1)
        }
    }

    static func health(_ scene: HealthScene) -> HealthModel {
        let keyboard = scene == .keyboard || scene == .keyboardEmpty || scene == .keyboardOff
        var m = HealthModel(kindTitle: keyboard ? "Keychron Q1 Pro" : "MX Master 3S", isKeyboard: keyboard, samples: [])
        switch scene {
        case .mouse:
            m.samples = samples(from: 100, to: 82, hours: 24 * 5)
            m.probe = .done([
                PollingProbeResult(name: "MX Master 3S", transport: "Bolt", result: PollingResult(hertz: 1000, medianMilliseconds: 1.0, p99Milliseconds: 2.4, lateShare: 0.012, reports: 5_800), reports: 5_800),
            ])
        case .low:
            m.samples = samples(from: 62, to: 14, hours: 24 * 4)
            m.probe = .failed("Perch can see 2 mouse interfaces, but none sent anything. Move the mouse you want to test the whole time the test runs.")
        case .empty: break
        case .testing:
            m.samples = samples(from: 100, to: 82, hours: 24 * 5)
            m.probe = .listening(4)
        case .keyboard, .keyboardEmpty, .keyboardOff:
            m.samples = []
            m.keyUseEnabled = scene != .keyboardOff
            if scene == .keyboard { m.keyUse = { days in keyUse(days: days) } }
        }
        return m
    }

    /// A letter's share of typing, for the made-up heat.
    private static let frequency: [String: Double] = [
        "E": 1, "T": 0.8, "A": 0.75, "O": 0.7, "I": 0.68, "N": 0.66, "S": 0.6, "H": 0.55, "R": 0.55, "D": 0.4, "L": 0.38, "U": 0.3, "C": 0.28, "M": 0.26, "W": 0.24,
        "F": 0.22, "G": 0.2, "Y": 0.2, "P": 0.2, "B": 0.14, "V": 0.1, "K": 0.08, "J": 0.03, "X": 0.03, "Q": 0.02, "Z": 0.02, "␣": 0.95, "⌫": 0.5, "⏎": 0.4,
    ]

    private static func keyUse(days: Int) -> HealthModel.KeyUse {
        let scale = Double(days) / 30
        func n(_ v: Double) -> Int { Int((v * scale).rounded()) }
        let top: [(String, Int)] = [("Space", n(18_400)), ("E", n(9_700)), ("T", n(7_100)), ("A", n(6_800)), ("Backspace", n(6_300)), ("O", n(6_200)), ("I", n(5_900)), ("N", n(5_700))]
        var heatmap: HealthModel.Heatmap?
        if let data = try? Data(contentsOf: URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/KeyboardDefs/4f57-4110.json")),
           let definition = try? VIADefinition.decodeAny(data) {
            let keys = definition.visibleKeys(options: [])
            // Legends in reading order: the keys sorted into rows by their centre, then left to right.
            let legend = "`1234567890-=⌫⌫ ⇥QWERTYUIOP[]\\ ⇪ASDFGHJKL;'⏎ ⇧ZXCVBNM,./⇧ ⌃⌥⌘␣⌘⌥⌃".map(String.init)
            let ordered = keys.sorted { a, b in
                let ra = Int((a.center.y).rounded()), rb = Int((b.center.y).rounded())
                return ra == rb ? a.center.x < b.center.x : ra < rb
            }
            var names: [Int: String] = [:]
            for (i, key) in ordered.enumerated() where i < legend.count { names[key.row * 100 + key.col] = legend[i] }
            heatmap = HealthModel.Heatmap(
                definition: definition, options: [],
                label: { key in names[key.row * 100 + key.col].map { QMKKeycode.Label($0, kind: .basic) } },
                heat: { key in (names[key.row * 100 + key.col]).flatMap { frequency[$0] } ?? 0.04 })
        }
        return HealthModel.KeyUse(total: n(184_000), dayCount: 41, heatmap: heatmap, top: top,
                                  chatter: [("D", n(31), n(5_200)), ("K", n(9), n(1_900))], debounceMilliseconds: 5,
                                  unused: ["F9", "F10", "F11", "F12", "Insert", "Pause", "Scroll Lock", "Menu"])
    }

    // MARK: History

    enum HistoryScene: String, CaseIterable {
        /// A keyboard with snapshots, the newest chosen and what it would change.
        case entries
        /// The same, with keyboard focus on the third entry (the focus ring on a row of the section, drawn).
        case focus
        /// A mouse with snapshots, none chosen.
        case list
        /// Chosen, and a restore already done that read back clean.
        case restored
        /// Nothing saved yet.
        case empty
        /// A keyboard off its cable: snapshots, but nothing to compare with.
        case offline
    }

    static func history(_ scene: HistoryScene) -> HistoryModel {
        let now = Date(timeIntervalSince1970: 1795053120)          // fixed, so a picture and the check always name the same snapshots
        func changes(_ count: Int) -> [SnapshotChange] {
            let keys = (0..<count).map { SnapshotChange(area: "Keys", text: "Layer 0, row \($0 / 14), column \($0 % 14): \(["Esc", "Caps Lock", "Left Ctrl", "Fn", "Tab", "Enter"][$0 % 6]) → \(["Caps Lock", "Esc", "Fn", "Left Ctrl", "Q", "A"][$0 % 6])") }
            return keys + (count > 2 ? [SnapshotChange(area: "Lighting", text: "Brightness: 120 → 200"), SnapshotChange(area: "Lighting", text: "Effect: Solid Color → Breathing 1")] : [])
        }
        func entry(_ id: String, _ days: Double, _ reason: DeviceSnapshot.Reason, note: String? = nil, changes list: [SnapshotChange]?, symbol: String) -> HistoryModel.Entry {
            HistoryModel.Entry(id: id, date: now.addingTimeInterval(-days * 86_400), reasonTitle: reason.title, note: note, symbol: symbol, pinned: reason.isPinned, changes: list)
        }
        let online = scene != .offline
        let entries: [HistoryModel.Entry] = scene == .empty ? [] : [
            entry("a", 0.02, .afterChange, changes: online ? changes(0) : nil, symbol: "checkmark.circle"),
            entry("b", 0.4, .beforeRestore, note: "Before restoring 12 Nov 2026 at 9:40 am", changes: online ? changes(5) : nil, symbol: "arrow.counterclockwise.circle"),
            entry("c", 1.2, .manual, note: "Layout I like", changes: online ? changes(3) : nil, symbol: "bookmark.fill"),
            entry("d", 2.1, .beforeChange, changes: online ? changes(1) : nil, symbol: "arrow.uturn.backward.circle"),
            entry("e", 6.0, .connected, changes: online ? changes(7) : nil, symbol: "powerplug"),
        ]
        var m = HistoryModel(kindTitle: scene == .list ? "MX Master 3S" : "Keychron Q1 Pro", isKeyboard: scene != .list, canCompare: online, entries: entries)
        switch scene {
        case .entries: m.initiallySelected = "c"
        case .focus: m.initiallySelected = "c"; m.pictureFocus = "d"
        case .restored:
            m.initiallySelected = "b"
            m.initialReport = RestoreReport(changed: 5, remaining: [], notes: [])
        default: break
        }
        return m
    }
}
