import RemapperCore
import SwiftUI

/// A Vial keyboard's status, as the first section of its pages: which firmware it runs, whether it is locked, and the one button that unlocks it, cancels
/// an unlock or locks it again (ONE control whose words follow the lock, `VialLockButton`, so keyboard focus stays on it as the lock changes). While an
/// unlock is under way it says which keys to hold, and the keyboard's picture shows them. A half's battery and the firmware's extras sit under it.
struct VialStatusCard: View {
    @ObservedObject var board: KeyboardBoard

    var body: some View {
        if let vial = board.vial {
            let lock = VialLockButton.make(lockRead: vial.lockRead, unlocked: vial.isUnlocked, busy: vial.unlock.isBusy)
            let failure: String? = { if case .failed(let why) = vial.unlock.phase { return why } else { return nil } }()
            let tone = VialLockTone.tone(lockRead: vial.lockRead, unlocked: vial.isUnlocked, busy: vial.unlock.isBusy, failed: failure != nil)
            MaterialSettingsSection("Lock", footer: vial.isUnlocked || vial.unlock.isBusy ? nil
                                    : "Vial keeps a keyboard from being changed until you hold two keys on it. Nothing is changed by unlocking.") {
                MaterialListItem(headline: title(vial), leading: { MaterialListIcon(systemImage: "bolt.horizontal") }, trailing: {
                    HStack(spacing: 10) {
                        SystemChip(text: VialLockTone.words(lockRead: vial.lockRead, unlocked: vial.isUnlocked),
                                   systemImage: VialLockTone.symbol(lockRead: vial.lockRead, unlocked: vial.isUnlocked), tone: tone)
                        MaterialButton(title: lock.title, style: .tonal, size: .small) { run(lock.action) }
                            .disabled(!lock.isEnabled)
                            .help(lock.action == .unlock ? "Vial keeps a keyboard from being changed until you hold two keys on it. Nothing is changed by unlocking." : "")
                    }
                })
                if board.hasBattery || board.ergohavenCapabilities != nil { extras }
                if vial.unlock.isBusy { holdInstructions(vial) }
                if let failure { MaterialNoteItem(text: failure, warning: true) }
                if let notice = board.lockNotice { MaterialNoteItem(text: notice, warning: true) }
            }
            // Ask again every few seconds while this page is open, so the state follows the keyboard. This only reads.
            .task {
                board.refreshLockState()
                board.refreshBattery()
                var ticks = 0
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                    guard !Task.isCancelled else { break }
                    board.refreshLockState()
                    ticks += 1
                    if ticks % 12 == 0 { board.refreshBattery() }          // the battery once a minute
                }
            }
        }
    }

    private func run(_ action: VialLockButton.Action) {
        switch action {
        case .unlock: board.unlock()
        case .cancel: board.cancelUnlock()
        case .lock: board.lock()
        }
    }

    private func title(_ vial: KeyboardBoard.VialState) -> String {
        "Vial \(vial.protocolVersion)" + (vial.extras.firmwareText.map { " · \($0)" } ?? "")
    }

    /// The charge of each half, and what the firmware says it can do beyond Vial (Ergohaven boards).
    private var extras: some View {
        MaterialListBlock(spacing: 8) {
            if board.hasBattery {
                if let battery = board.battery, battery.isKnown {
                    ChipFlow(spacing: 8, lineSpacing: 8) {
                        if let left = battery.left { BatteryChip(name: "Left", percent: left) }
                        if let right = battery.right { BatteryChip(name: "Right", percent: right) }
                    }
                } else {
                    MaterialRowNote(text: "Battery: not reported")
                }
            }
            if let caps = board.ergohavenCapabilities, !caps.names.isEmpty {
                MaterialRowNote(text: "Firmware extras: " + caps.names.joined(separator: ", "))
            }
        }
    }

    private func holdInstructions(_ vial: KeyboardBoard.VialState) -> some View {
        MaterialListBlock(spacing: 10) {
            Text("Hold these keys on the keyboard until it unlocks: " + KeyboardBoard.holdText(vial.unlock.keysToHold) + ". They are marked on the picture below.")
                .fixedSize(horizontal: false, vertical: true)
            MaterialLinearProgress(value: vial.unlock.progress, label: "Unlocking").frame(maxWidth: 260)
        }
    }
}

/// A small battery picture and the percentage for one half: a quiet chip, the attention tone when it is low.
struct BatteryChip: View {
    let name: String
    let percent: Int

    var body: some View {
        SystemChip(text: "\(name) \(percent)%", systemImage: KeyboardBatteryTone.symbol(percent: percent), tone: KeyboardBatteryTone.tone(percent: percent))
            .monospacedDigit()
            .accessibilityLabel("\(name) half battery \(percent) percent")
    }
}
