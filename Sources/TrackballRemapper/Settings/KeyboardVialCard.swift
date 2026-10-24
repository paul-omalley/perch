import RemapperCore
import SwiftUI

/// A Vial keyboard's status row: which firmware it runs, whether it is locked, and the buttons to unlock and lock it. While an unlock is under
/// way it says which keys to hold, and the keyboard's picture below shows them.
struct VialStatusCard: View {
    @ObservedObject var board: KeyboardBoard

    var body: some View {
        if let vial = board.vial {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Label(title(vial), systemImage: "bolt.horizontal")
                    Spacer()
                    stateLabel(vial)
                    buttons(vial)
                }
                if board.hasBattery || board.ergohavenCapabilities != nil { extrasRow }
                if vial.unlock.isBusy { holdInstructions(vial) }
                if case .failed(let why) = vial.unlock.phase {
                    Label(why, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                if let notice = board.lockNotice {
                    Label(notice, systemImage: "lock").foregroundStyle(.orange)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .perchCardSurface()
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

    private func title(_ vial: KeyboardBoard.VialState) -> String {
        "Vial \(vial.protocolVersion)" + (vial.extras.firmwareText.map { " · \($0)" } ?? "")
    }

    @ViewBuilder private func stateLabel(_ vial: KeyboardBoard.VialState) -> some View {
        if !vial.lockRead {
            Label("Checking…", systemImage: "questionmark.circle").foregroundStyle(.perchSecondary)
        } else if vial.isUnlocked {
            Label("Unlocked", systemImage: "lock.open").foregroundStyle(.green)
        } else {
            Label("Locked", systemImage: "lock").foregroundStyle(.perchSecondary)
        }
    }

    @ViewBuilder private func buttons(_ vial: KeyboardBoard.VialState) -> some View {
        if vial.unlock.isBusy {
            Button("Cancel") { board.cancelUnlock() }
        } else if vial.isUnlocked {
            Button("Lock") { board.lock() }
        } else {
            Button("Unlock") { board.unlock() }.disabled(!vial.lockRead)
                .help("Vial keeps a keyboard from being changed until you hold two keys on it. Nothing is changed by unlocking.")
        }
    }

    /// The charge of each half, and what the firmware says it can do beyond Vial (Ergohaven boards).
    private var extrasRow: some View {
        HStack(spacing: 16) {
            if board.hasBattery {
                if let battery = board.battery, battery.isKnown {
                    if let left = battery.left { BatteryChip(name: "Left", percent: left) }
                    if let right = battery.right { BatteryChip(name: "Right", percent: right) }
                } else {
                    Label("Battery: not reported", systemImage: "battery.0percent").foregroundStyle(.perchSecondary)
                }
            }
            if let caps = board.ergohavenCapabilities, !caps.names.isEmpty {
                Text("Firmware extras: " + caps.names.joined(separator: ", ")).perchFont(.caption).foregroundStyle(.perchSecondary).lineLimit(2)
            }
            Spacer()
        }
        .perchFont(.callout)
    }

    private func holdInstructions(_ vial: KeyboardBoard.VialState) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Hold these keys on the keyboard until it unlocks: " + KeyboardBoard.holdText(vial.unlock.keysToHold)
                 + ". They are marked on the picture below.")
            if let progress = vial.unlock.progress { ProgressView(value: progress).frame(maxWidth: 260) }
            else { ProgressView().controlSize(.small) }
        }
        .perchFont(.callout)
    }
}

/// A small battery picture and the percentage for one half.
struct BatteryChip: View {
    let name: String
    let percent: Int

    private var symbol: String {
        switch percent {
        case 88...: return "battery.100percent"
        case 63...: return "battery.75percent"
        case 38...: return "battery.50percent"
        case 13...: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    var body: some View {
        Label("\(name) \(percent)%", systemImage: symbol)
            .foregroundStyle(percent <= 15 ? Color.red : Color.primary)
            .monospacedDigit()
            .accessibilityLabel("\(name) half battery \(percent) percent")
    }
}
