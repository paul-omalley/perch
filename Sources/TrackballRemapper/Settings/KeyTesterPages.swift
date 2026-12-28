import AppKit
import IOKit.hid
import RemapperCore
import SwiftUI

// MARK: - Matrix tester (a Vial or VIA keyboard's own switches)

struct MatrixTesterPage: View {
    let kind: DeviceKind
    @ObservedObject private var service = KeyboardService.shared

    var body: some View {
        if let board = KeyboardPictures.board(for: kind, service) {
            BoardMatrixTester(board: board, kind: kind)
        } else {
            KeyboardStatusPage(title: "Not connected by cable",
                               message: "The keyboard isn't connected over USB. Plug it in by cable (Bluetooth and the 2.4 GHz receiver don't carry its switch matrix) and its switches can be tested here. To test any keyboard, including this Mac's own, use Key Tester under Mouse & keyboard.")
        }
    }
}

private struct BoardMatrixTester: View {
    @ObservedObject var board: KeyboardBoard
    let kind: DeviceKind

    private var hidden: [VIADefinition.HiddenKey] { board.hiddenKeys }
    private var totalKeys: Int { board.visibleKeys.filter { $0.d != true }.count + hidden.count }
    private var seenKeys: Int {
        let all = Set(board.visibleKeys.map { MatrixKey(row: $0.row, col: $0.col) } + hidden.map { MatrixKey(row: $0.row, col: $0.col) })
        return board.matrix.seen.intersection(all).count
    }

    /// The key cap's wash: orange while down, green once tried (the picture keeps its own look).
    private func tint(_ row: Int, _ col: Int) -> Color? {
        let key = MatrixKey(row: row, col: col)
        if board.matrix.down.contains(key) { return .orange }
        if board.matrix.seen.contains(key) { return .green }
        return nil
    }

    private func tone(_ row: Int, _ col: Int) -> SystemStatusTone {
        let key = MatrixKey(row: row, col: col)
        if board.matrix.down.contains(key) { return .attention }
        return board.matrix.seen.contains(key) ? .good : .quiet
    }

    var body: some View {
        MaterialSettingsPage(column: .wide) {
            if let note = board.matrixNote { PageNoticeCard(text: note) }
            else if board.writesAreLocked && board.matrix.answered && board.matrix.seen.isEmpty {
                SystemStatusCard(tone: .quiet, symbol: "lock", title: "Nothing lighting up?",
                                 message: "If nothing lights up while you press keys: Vial hides the switches while the keyboard is locked. Unlock it from the Keys page and try again.")
            }
            MaterialSettingsSection("Switches", footer: "Press each key on the keyboard. A key shows orange while it is down and stays green once it has been pressed, so you can see which switches you have not tried. Perch only asks the keyboard which switches are down, about thirty times a second while this page is open; it changes nothing on the keyboard.") {
                MaterialListBlock(spacing: 10) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { figures; Spacer(minLength: 8); reset }
                        VStack(alignment: .leading, spacing: 10) { figures; reset }
                    }
                }
                MaterialListBlock {
                    KeyboardCanvas(definition: board.definition, options: board.layoutOptions,
                                   label: { key in board.keyLabel(layer: 0, row: key.row, col: key.col) },
                                   ghosts: hidden, tint: { tint($0.row, $0.col) }, help: { board.keyHelp(layer: 0, row: $0.row, col: $0.col) })
                        .frame(maxWidth: .infinity)
                }
                if !hidden.filter({ !$0.isTrackball }).isEmpty {
                    MaterialListBlock(spacing: 8) {
                        Text("Not drawn with this layout").font(.system(size: 12)).foregroundStyle(.material(.onSurfaceVariant))
                        ChipFlow(spacing: 8, lineSpacing: 8) {
                            ForEach(Array(hidden.filter { !$0.isTrackball }.enumerated()), id: \.offset) { _, h in
                                SystemChip(text: "r\(h.row) c\(h.col)", tone: tone(h.row, h.col)).monospacedDigit()
                                    .accessibilityLabel("Row \(h.row), column \(h.col), \(tone(h.row, h.col) == .attention ? "down" : tone(h.row, h.col) == .good ? "tried" : "not tried yet")")
                            }
                        }
                    }
                }
            }
        }
        .task {
            // Ask only while this page is on screen; the task ends, and the asking with it, when the page goes.
            while !Task.isCancelled {
                board.pollMatrix()
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
        .onDisappear { board.resetMatrix() }
    }

    private var figures: some View {
        ChipFlow(spacing: 8, lineSpacing: 8) {
            SystemChip(text: "\(board.matrix.downCount) down", systemImage: "hand.tap").monospacedDigit()
            SystemChip(text: "\(seenKeys) of \(totalKeys) keys tried", systemImage: "checkmark.circle").monospacedDigit()
            SystemChip(text: "most at once: \(board.matrix.mostDown)", systemImage: "square.stack.3d.up").monospacedDigit()
        }
    }

    private var reset: some View {
        MaterialButton(title: "Reset", systemImage: "arrow.counterclockwise", style: .tonal, size: .small) { board.resetMatrix() }.fixedSize()
    }
}

// MARK: - Key tester for any keyboard (through macOS)

/// Watches key events while the tester page is open and nowhere else. What it sees goes to the screen only: not to a file, not to the log.
@MainActor
final class KeyTestMonitor: ObservableObject {
    @Published private(set) var session = KeyTestSession()
    @Published private(set) var listening = false
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var origin: TimeInterval?

    var hasPermission: Bool { KeyboardPictures.inputMonitoring ?? (Permissions.inputMonitoring == kIOHIDAccessTypeGranted) }

    private static let modifierKeys: [Int: (name: String, flag: NSEvent.ModifierFlags)] = [
        54: ("Right ⌘", .command), 55: ("Left ⌘", .command), 56: ("Left ⇧", .shift), 60: ("Right ⇧", .shift), 58: ("Left ⌥", .option), 61: ("Right ⌥", .option),
        59: ("Left ⌃", .control), 62: ("Right ⌃", .control), 57: ("Caps Lock", .capsLock), 63: ("fn", .function),
    ]

    func start() {
        guard !listening else { return }
        listening = true
        // The pictures and the check watch nothing: the check hands key events to `receive` itself.
        guard !KeyboardPictures.active else { return }
        let mask: NSEvent.EventTypeMask = [.keyDown, .keyUp, .flagsChanged]
        // Keys typed in Perch's own window; they are swallowed (unless a Command shortcut) so the window does not beep at them.
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.receive(event)
            return event.type != .flagsChanged && !event.modifierFlags.contains(.command) ? nil : event
        }
        // Keys typed anywhere else need Input Monitoring.
        if hasPermission { globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in self?.receive(event) } }
    }

    func stop() {
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        localMonitor = nil; globalMonitor = nil
        listening = false
        clear()
    }

    func clear() { session.clear(); origin = nil }

    /// One key event: what the watchers see (and, for the check, what it types).
    func receive(_ event: NSEvent) {
        let code = Int(event.keyCode)
        if origin == nil { origin = event.timestamp }
        let t = event.timestamp - (origin ?? 0)
        switch event.type {
        case .flagsChanged:
            guard let key = Self.modifierKeys[code] else { return }
            if event.modifierFlags.contains(key.flag) { session.down(keyCode: code, name: key.name, at: t) } else { session.up(keyCode: code, at: t) }
        case .keyDown:
            let mods = KeyNames.symbols(for: KeyNames.modifierNames(from: event.modifierFlags))
            session.down(keyCode: code, name: KeyNames.name(for: code), modifiers: mods, at: t, isRepeat: event.isARepeat)
        case .keyUp:
            session.up(keyCode: code, at: t)
        default: break
        }
    }
}

struct KeyTesterPage: View {
    @ObservedObject var nav: SettingsNavigation

    var body: some View {
        if let pictured = KeyboardPictures.keyTester { KeyTesterContent(nav: nav, monitor: pictured) } else { KeyTesterLive(nav: nav) }
    }
}

/// The Key Tester with its own watcher, for as long as the page is open.
private struct KeyTesterLive: View {
    @ObservedObject var nav: SettingsNavigation
    @StateObject private var monitor = KeyTestMonitor()
    var body: some View { KeyTesterContent(nav: nav, monitor: monitor) }
}

private struct KeyTesterContent: View {
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject var monitor: KeyTestMonitor
    @PerchTypeface private var interfaceFont

    private func ms(_ seconds: TimeInterval?) -> String { seconds.map { String(format: "%.0f ms", $0 * 1000) } ?? "not measured yet" }

    var body: some View {
        let s = monitor.session
        MaterialSettingsPage {
            if !monitor.hasPermission {
                VStack(alignment: .leading, spacing: 8) {
                    PagePermissionCard(text: "Keys pressed in other apps need Input Monitoring. Until it is granted, only keys pressed while this window is in front are shown.",
                                       actionTitle: "Ask for Input Monitoring") { KeyboardPictures.perform("tester.ask") { Permissions.requestInputMonitoring() } }
                    MaterialButton(title: "Open System Settings", systemImage: "arrow.up.right", style: .text, size: .small) {
                        KeyboardPictures.perform("tester.settings") { Permissions.openSettings(.inputMonitoring) }
                    }
                    .fixedSize()
                }
            }
            MaterialSettingsSection("Now", footer: "Press keys on any keyboard, including this Mac's own. Perch shows them here while this page is open: which key, when it went down and up, how many are held at once, the keyboard's repeat speed, and any key that bounces. It is shown on screen only, never saved or logged, and cleared when you leave.") {
                MaterialListBlock(spacing: 14) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16, alignment: .topLeading)], alignment: .leading, spacing: 14) {
                        stat("Held now", s.held.isEmpty ? "none" : s.held.values.sorted().joined(separator: "  "))
                        stat("Most at once", "\(s.mostHeld)")
                        stat("Presses", "\(s.presses)")
                        stat("Repeat delay", ms(s.repeatDelay))
                        stat("Repeat rate", s.repeatRate.map { String(format: "%.1f a second", $0) } ?? "not measured yet")
                        stat("Bounces", "\(s.chatter.count)")
                    }
                    MaterialButton(title: "Clear", systemImage: "trash", style: .tonal, size: .small) { monitor.clear() }
                        .accessibilityLabel("Clear the keys pressed")
                        .fixedSize()
                }
            }
            if !s.chatter.isEmpty {
                MaterialSettingsSection("Chatter: a key going down again within \(Int(KeyTestSession.chatterLimit * 1000)) ms of coming up") {
                    ForEach(s.chatter.suffix(12).reversed()) { c in
                        MaterialNoteItem(text: "\(c.name): down again \(String(format: "%.1f", c.gapMilliseconds)) ms after it came up", warning: true)
                    }
                }
            }
            MaterialSettingsSection("Keys pressed") {
                MaterialListBlock(spacing: 0) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 0) {
                            row("Key", "Code", "Modifiers", "Down at", "Held", "Repeats")
                                .font(interfaceFont.materialFont(.labelMedium)).foregroundStyle(.material(.onSurfaceVariant)).padding(.bottom, 6)
                                .accessibilityHidden(true)
                            if s.log.isEmpty {
                                Text(monitor.listening ? "Waiting for a key…" : "Not listening").foregroundStyle(.material(.onSurfaceVariant)).padding(.vertical, 8)
                            }
                            ForEach(s.log.suffix(60).reversed()) { p in
                                row(p.name, "\(p.keyCode)", p.modifiers, String(format: "%.3f s", p.downAt),
                                    p.heldFor.map { String(format: "%.0f ms", $0 * 1000) } ?? "down", p.repeats > 0 ? "\(p.repeats)" : "")
                                    .monospacedDigit().padding(.vertical, 3)
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel("\(p.name), code \(p.keyCode)\(p.modifiers.isEmpty ? "" : ", with \(p.modifiers)"), \(p.heldFor.map { String(format: "held %.0f ms", $0 * 1000) } ?? "down")\(p.repeats > 0 ? ", \(p.repeats) repeats" : "")")
                            }
                        }
                    }
                }
            }
        }
        .pageHeader("Key Tester", detail: "See what any keyboard sends: each key, how long it is held, its repeat speed and any bounce.", nav: nav)
        .onAppear { monitor.start() }
        .onDisappear { monitor.stop() }
    }

    private func row(_ key: String, _ code: String, _ mods: String, _ at: String, _ held: String, _ repeats: String) -> some View {
        HStack(spacing: 8) {
            Text(key).frame(width: 96, alignment: .leading); Text(code).frame(width: 40, alignment: .trailing)
            Text(mods).frame(width: 70, alignment: .leading); Text(at).frame(width: 76, alignment: .trailing)
            Text(held).frame(width: 66, alignment: .trailing); Text(repeats).frame(width: 56, alignment: .trailing)
        }
        .lineLimit(1)
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(interfaceFont.materialFont(.labelMedium)).foregroundStyle(.material(.onSurfaceVariant))
            Text(value).font(interfaceFont.materialFont(.titleMedium, emphasised: true)).monospacedDigit().lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
