import AppKit
import IOKit.hid
import RemapperCore
import SwiftUI

// MARK: - Matrix tester (a Vial or VIA keyboard's own switches)

struct MatrixTesterPage: View {
    let kind: DeviceKind
    @ObservedObject private var service = KeyboardService.shared

    var body: some View {
        if let board = service.board(for: kind) {
            BoardMatrixTester(board: board, kind: kind)
        } else {
            Form {
                Section {
                    Label("The keyboard isn't connected over USB. Plug it in by cable (Bluetooth and the 2.4 GHz receiver don't carry its switch matrix) and its switches can be tested here. To test any keyboard, including this Mac's own, use Key Tester under Shared settings.",
                          systemImage: "cable.connector").foregroundStyle(.perchSecondary)
                } header: { Text(kind.title) }
            }
            .formStyle(.grouped)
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

    private func tint(_ row: Int, _ col: Int) -> Color? {
        let key = MatrixKey(row: row, col: col)
        if board.matrix.down.contains(key) { return .orange }
        if board.matrix.seen.contains(key) { return .green }
        return nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Key Tester").perchFont(.title2, .bold)
                    Spacer()
                    Button("Reset") { board.resetMatrix() }
                }
                Text("Press each key on the keyboard. A key shows orange while it is down and stays green once it has been pressed, so you can see which switches you have not tried. Perch only asks the keyboard which switches are down, about thirty times a second while this page is open; it changes nothing on the keyboard.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
                HStack(spacing: 22) {
                    Label("\(board.matrix.downCount) down", systemImage: "hand.tap").monospacedDigit()
                    Label("\(seenKeys) of \(totalKeys) keys tried", systemImage: "checkmark.circle").monospacedDigit()
                    Label("most at once: \(board.matrix.mostDown)", systemImage: "square.stack.3d.up").monospacedDigit()
                }
                if let note = board.matrixNote { Label(note, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                else if board.writesAreLocked && board.matrix.answered && board.matrix.seen.isEmpty {
                    Label("If nothing lights up while you press keys: Vial hides the switches while the keyboard is locked. Unlock it from the Keys page and try again.", systemImage: "lock").foregroundStyle(.perchSecondary)
                }
                KeyboardCanvas(definition: board.definition, options: board.layoutOptions,
                               label: { key in board.keyLabel(layer: 0, row: key.row, col: key.col) },
                               ghosts: hidden, tint: { tint($0.row, $0.col) }, help: { board.keyHelp(layer: 0, row: $0.row, col: $0.col) })
                    .frame(maxWidth: .infinity).padding(14).perchCardSurface()
                if !hidden.filter({ !$0.isTrackball }).isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Not drawn with this layout").perchFont(.caption).foregroundStyle(.perchSecondary)
                        HStack {
                            ForEach(Array(hidden.filter { !$0.isTrackball }.enumerated()), id: \.offset) { _, h in
                                Text("r\(h.row) c\(h.col)").monospacedDigit().padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(tint(h.row, h.col)?.opacity(0.6) ?? Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 28).padding(.vertical, 22)
            .frame(maxWidth: ShellLayout.contentMaxWidth(for: .wide), alignment: .leading).frame(maxWidth: .infinity)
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

    var hasPermission: Bool { Permissions.inputMonitoring == kIOHIDAccessTypeGranted }

    private static let modifierKeys: [Int: (name: String, flag: NSEvent.ModifierFlags)] = [
        54: ("Right ⌘", .command), 55: ("Left ⌘", .command), 56: ("Left ⇧", .shift), 60: ("Right ⇧", .shift), 58: ("Left ⌥", .option), 61: ("Right ⌥", .option),
        59: ("Left ⌃", .control), 62: ("Right ⌃", .control), 57: ("Caps Lock", .capsLock), 63: ("fn", .function),
    ]

    func start() {
        guard !listening else { return }
        listening = true
        let mask: NSEvent.EventTypeMask = [.keyDown, .keyUp, .flagsChanged]
        // Keys typed in Perch's own window; they are swallowed (unless a Command shortcut) so the window does not beep at them.
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handle(event)
            return event.type != .flagsChanged && !event.modifierFlags.contains(.command) ? nil : event
        }
        // Keys typed anywhere else need Input Monitoring.
        if hasPermission { globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in self?.handle(event) } }
    }

    func stop() {
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        localMonitor = nil; globalMonitor = nil
        listening = false
        clear()
    }

    func clear() { session.clear(); origin = nil }

    private func handle(_ event: NSEvent) {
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
    @StateObject private var monitor = KeyTestMonitor()
    @State private var permissionShown = false

    private func ms(_ seconds: TimeInterval?) -> String { seconds.map { String(format: "%.0f ms", $0 * 1000) } ?? "not measured yet" }

    var body: some View {
        let s = monitor.session
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Key Tester").perchFont(.title2, .bold)
                    Spacer()
                    Button("Clear") { monitor.clear() }
                }
                Text("Press keys on any keyboard, including this Mac's own. Perch shows them here while this page is open: which key, when it went down and up, how many are held at once, the keyboard's repeat speed, and any key that bounces. It is shown on screen only, never saved or logged, and cleared when you leave.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
                if !monitor.hasPermission {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Keys pressed in other apps need Input Monitoring. Until it is granted, only keys pressed while this window is in front are shown.", systemImage: "lock.shield").foregroundStyle(.orange)
                        HStack {
                            Button("Ask for Input Monitoring") { Permissions.requestInputMonitoring() }
                            Button("Open System Settings") { Permissions.openSettings(.inputMonitoring) }
                        }
                    }
                }
                HStack(spacing: 24) {
                    stat("Held now", s.held.isEmpty ? "none" : s.held.values.sorted().joined(separator: "  "))
                    stat("Most at once", "\(s.mostHeld)")
                    stat("Presses", "\(s.presses)")
                    stat("Repeat delay", ms(s.repeatDelay))
                    stat("Repeat rate", s.repeatRate.map { String(format: "%.1f a second", $0) } ?? "not measured yet")
                    stat("Bounces", "\(s.chatter.count)")
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading).perchCardSurface()
                if !s.chatter.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Chatter: a key going down again within \(Int(KeyTestSession.chatterLimit * 1000)) ms of coming up").perchFont(.headline)
                        ForEach(s.chatter.suffix(12).reversed()) { c in
                            Text("\(c.name): down again \(String(format: "%.1f", c.gapMilliseconds)) ms after it came up").foregroundStyle(.orange).monospacedDigit()
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Key").frame(width: 120, alignment: .leading); Text("Code").frame(width: 50, alignment: .trailing)
                        Text("Modifiers").frame(width: 90, alignment: .leading); Text("Down at").frame(width: 90, alignment: .trailing)
                        Text("Held").frame(width: 80, alignment: .trailing); Text("Repeats").frame(width: 60, alignment: .trailing)
                    }
                    .perchFont(.caption).foregroundStyle(.perchSecondary).padding(.bottom, 4)
                    if s.log.isEmpty { Text(monitor.listening ? "Waiting for a key…" : "Not listening").foregroundStyle(.perchSecondary).padding(.vertical, 8) }
                    ForEach(s.log.suffix(60).reversed()) { p in
                        HStack {
                            Text(p.name).frame(width: 120, alignment: .leading); Text("\(p.keyCode)").frame(width: 50, alignment: .trailing)
                            Text(p.modifiers).frame(width: 90, alignment: .leading)
                            Text(String(format: "%.3f s", p.downAt)).frame(width: 90, alignment: .trailing)
                            Text(p.heldFor.map { String(format: "%.0f ms", $0 * 1000) } ?? "down").frame(width: 80, alignment: .trailing)
                            Text(p.repeats > 0 ? "\(p.repeats)" : "").frame(width: 60, alignment: .trailing)
                        }
                        .monospacedDigit().padding(.vertical, 2)
                    }
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading).perchCardSurface()
            }
            .padding(.horizontal, 28).padding(.vertical, 22)
            .frame(maxWidth: 900, alignment: .leading).frame(maxWidth: .infinity)
        }
        .onAppear { monitor.start() }
        .onDisappear { monitor.stop() }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).perchFont(.caption).foregroundStyle(.perchSecondary)
            Text(value).font(.system(size: 15, weight: .semibold)).monospacedDigit().lineLimit(1)
        }
    }
}
