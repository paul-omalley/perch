import AppKit
import RemapperCore
import SwiftUI
import UniformTypeIdentifiers

/// What firmware a keyboard runs, and for Keychron boards a guarded way to update it. Every step says what it will do, a
/// check runs before anything is written, and the firmware is read back and compared before the keyboard is started on it.
struct FirmwarePage: View {
    let kind: DeviceKind
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var keyboards = KeyboardService.shared
    @ObservedObject private var fw = FirmwareService.shared
    @State private var understood = false
    @State private var isMine = false
    @State private var confirmEnter = false
    @State private var confirmFlash = false

    private var board: KeyboardBoard? { keyboards.board(for: kind) }
    /// PERCH_FAKE_KEYCHRON shows the Keychron update card on any keyboard, for a screenshot.
    private var isKeychron: Bool { (kind.traits?.vendorID ?? 0) == Keychron.vendorID || ProcessInfo.processInfo.environment["PERCH_FAKE_KEYCHRON"] != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Firmware").perchFont(.title2, .bold)
                installedCard
                    .searchAnchor("device.firmware")
                if isKeychron { updateCard } else { otherCard }
            }
            .padding(.horizontal, 28).padding(.vertical, 22)
            .frame(maxWidth: 900, alignment: .leading).frame(maxWidth: .infinity)
        }
        .onAppear { if let board { fw.refresh(board) } }
        .onChange(of: keyboards.boards.count) { if let board { fw.refresh(board) } }
        .onChange(of: fw.file?.sha256) { understood = false }
        .onChange(of: fw.updateMode?.serial) { isMine = false }
        .confirmationDialog("Put \(kind.title) into update mode?", isPresented: $confirmEnter, titleVisibility: .visible) {
            Button("Save a Snapshot and Enter Update Mode", role: .destructive) { if let board { fw.enterUpdateMode(board) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The keyboard stops working as a keyboard until it is updated or unplugged and plugged in again. Perch saves a snapshot of your keys and settings first.")
        }
        .confirmationDialog("Write this firmware to \(kind.title)?", isPresented: $confirmFlash, titleVisibility: .visible) {
            Button("Write the Firmware", role: .destructive) { fw.flash() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This replaces the firmware in the device in update mode (\(fw.updateMode.map { "\($0.flashBytes / 1024) KB flash, serial \($0.serial.isEmpty ? "none" : $0.serial)" } ?? "unknown")) with \(fw.file?.name ?? "the file"). Perch has saved a copy of the old firmware first. Do not unplug the keyboard until it finishes. If it goes wrong, put the keyboard back into update mode (hold Esc while plugging it in, or press the reset button under the space bar) and write again.")
        }
    }

    // MARK: Installed

    private var installedCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("On the keyboard now").perchFont(.headline)
            if let report = fw.installed, board != nil {
                if let build = report.keychron {
                    row("Firmware", build.version.map { "v\($0)" } ?? build.text)
                    if let date = build.date { row("Built", date.formatted(date: .abbreviated, time: .omitted)) }
                    if let chip = report.chip { row("Chip", chip + (report.bootloader == .stm32 ? " · STM32 bootloader" : report.bootloader == .wb32 ? " · WB32 bootloader" : "")) }
                }
                if let chips = report.alice { row("Firmware", QMKFirmwareVersions.describe(chips)) }
                if report.keychron == nil, report.alice == nil {
                    row("Firmware", report.standard.map { "v\($0)" } ?? "The keyboard does not report a version")
                }
            } else if board == nil {
                Text("Plug the keyboard in by cable to read its firmware.").foregroundStyle(.perchSecondary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .perchCardSurface()
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) { Text(title).foregroundStyle(.perchSecondary).frame(width: 90, alignment: .leading); Text(value) }
    }

    private static func atLeast(_ version: String, _ major: Int, _ minor: Int, _ patch: Int) -> Bool {
        let parts = version.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 3 else { return false }
        return (parts[0], parts[1], parts[2]) >= (major, minor, patch)
    }

    // MARK: A keyboard Perch does not flash

    private var otherCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Updating").perchFont(.headline)
            if (kind.traits?.vendorID ?? 0) == 0x4F57 {
                Text("Perch does not write firmware to this keyboard. QwertyKeys' updater sends four .uf2 files through its own web page using a transfer method that is not documented, and a wrong guess could leave your only keyboard unusable. Lighting & Settings has the Update Mode switch the updater needs.")
                    .foregroundStyle(.perchSecondary)
                if let host = fw.installed?.alice?.first, Self.atLeast(host, 1, 0, 5) {
                    Text("This keyboard is on v\(host). QwertyKeys' own updater refuses to run from a Mac below v1.0.5, so you are clear to use it from here.").foregroundStyle(.perchSecondary)
                }
                Link("QwertyKeys' firmware guide for the QK Alice Duo", destination: URL(string: "https://qwertykeys.notion.site/QK-Alice-Duo-Firmware-Upgrade-Guide-1ce3d0900942803fbdafd654f5b3aca0")!)
            } else {
                Text("Perch only writes firmware to Keychron keyboards, whose open firmware and standard bootloader it understands. Use the maker's own updater for this one.").foregroundStyle(.perchSecondary)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .perchCardSurface()
    }

    // MARK: Keychron update

    private var updateCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Update the firmware").perchFont(.headline)
            Text("Keychron's keyboards use a standard bootloader that lives in the chip's ROM, so a bad update can be undone as long as you can put the keyboard back into update mode (hold Esc while plugging it in, or press the reset button under the space bar). Perch saves a copy of the current firmware first, checks everything, will not install an older file by accident, and reads the firmware back before it starts the keyboard on it. The Bluetooth module's own firmware is separate and is not touched.")
                .perchFont(.caption).foregroundStyle(.perchSecondary)
            fileStep
            Divider()
            modeStep
            Divider()
            flashStep
            resultView
            Text("To get back to update mode if you ever need to: switch the keyboard to Cable, then plug it in while holding Esc, or press the reset button under the space bar while connecting the cable.")
                .perchFont(.caption).foregroundStyle(.perchSecondary)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .perchCardSurface()
    }

    private var fileStep: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("1. A firmware file").fontWeight(.semibold)
            if fw.lookingForPublished { HStack { ProgressView().controlSize(.small); Text("Looking at what Keychron publishes…").foregroundStyle(.perchSecondary) } }
            if let p = fw.published {
                Text("Keychron's GitHub has \(p.fileName), last changed \(p.date.formatted(date: .abbreviated, time: .omitted)).").foregroundStyle(.perchSecondary)
                Text("That repository is not their release channel, so it is often older than what ships on the keyboard. For the newest, download the .bin from Keychron's firmware page for your model and choose it below.").perchFont(.caption).foregroundStyle(.perchSecondary)
            } else if !fw.lookingForPublished {
                Text("Perch did not find a published file for this model. Download the .bin from Keychron's firmware page for your keyboard and choose it below.").foregroundStyle(.perchSecondary)
            }
            HStack {
                if fw.published != nil { Button("Download Keychron's File") { fw.downloadPublished() }.disabled(fw.isBusy) }
                Button("Choose a File…") { chooseFile() }.disabled(fw.isBusy)
                Link("Keychron's firmware pages", destination: URL(string: "https://www.keychron.com/pages/firmware-and-json-files-of-the-keychron-qmk-v-and-v-max-series-keyboards")!)
            }
            if let file = fw.file {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(file.name) · \(file.bytes.count.formatted()) bytes").fontWeight(.medium)
                    Text("SHA-256 \(file.sha256.prefix(16))…" + (file.builtAt.map { " · built \($0.formatted(date: .abbreviated, time: .shortened))" } ?? " · carries no build date")).font(.caption.monospaced()).foregroundStyle(.perchSecondary)
                    ageText
                    ForEach(fw.doubts(boardTitle: kind.title), id: \.self) { Label($0, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    if fw.needsOverride || !fw.doubts(boardTitle: kind.title).isEmpty {
                        Toggle("I know this file is the right one for \(kind.title) and I want to install it", isOn: $understood)
                    }
                }
            }
        }
    }

    @ViewBuilder private var ageText: some View {
        switch fw.age {
        case .newer: Label("Built after the firmware on the keyboard.", systemImage: "arrow.up.circle").foregroundStyle(.green)
        case .same: Label("The same build as the firmware on the keyboard.", systemImage: "equal.circle").foregroundStyle(.perchSecondary)
        case .older, .uncertain, .unknown: EmptyView()
        }
    }

    private var overrideSatisfied: Bool { !(fw.needsOverride || !fw.doubts(boardTitle: kind.title).isEmpty) || understood }

    private var modeStep: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("2. Update mode").fontWeight(.semibold)
            if let mode = fw.updateMode {
                Label("A keyboard is in update mode: \(mode.memoryText.replacingOccurrences(of: "@", with: "").trimmingCharacters(in: .whitespaces)), \(mode.flashBytes / 1024) KB, serial \(mode.serial.isEmpty ? "none" : mode.serial).", systemImage: "checkmark.circle").foregroundStyle(.green)
                if mode.manual {
                    Toggle("This is my \(kind.title), and it is the only thing in update mode", isOn: $isMine)
                }
                if fw.flashDirty {
                    Label("Erasing has started, so the keyboard has no complete firmware right now. Run Check, then write the firmware again; do not leave update mode.", systemImage: "exclamationmark.octagon").foregroundStyle(.red)
                } else {
                    Button("Leave Update Mode Without Changing Anything") { fw.leaveWithoutFlashing() }.disabled(fw.isBusy)
                }
            } else if let why = fw.updateBlocker(for: board), board != nil {
                Label(why, systemImage: "nosign").foregroundStyle(.orange)
            } else {
                Text("Perch saves a snapshot of your keys and settings, then restarts the keyboard into its bootloader. It stops typing until the update is done or you unplug it.").foregroundStyle(.perchSecondary)
                HStack {
                    Button("Enter Update Mode…") { confirmEnter = true }.disabled(board == nil || fw.file == nil || !overrideSatisfied || fw.isBusy)
                    Button("I Did It Myself: Look for It") { fw.lookForUpdateMode() }.disabled(fw.isBusy)
                }
                if fw.file == nil { Text("Choose a file first.").perchFont(.caption).foregroundStyle(.perchSecondary) }
            }
        }
    }

    private var flashStep: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("3. Check, then write").fontWeight(.semibold)
            HStack {
                Button { fw.check() } label: { HStack(spacing: 6) { if fw.isBusy { ProgressView().controlSize(.small).scaleEffect(0.8).frame(width: 14, height: 14) }; Text("Check Only") } }.disabled(fw.updateMode == nil || fw.file == nil || !overrideSatisfied || !targetConfirmed || fw.isBusy)
                Button("Write the Firmware…") { confirmFlash = true }
                    .disabled(!(fw.stage == .checked) || !overrideSatisfied || !targetConfirmed || fw.isBusy)
            }
            if let plan = fw.plan {
                Label("Checked: \(plan.bytes.formatted()) bytes, \(plan.erasePages) pages to erase, \(plan.chunks) writes. The keyboard's current firmware could be read. Nothing has been changed yet.", systemImage: "checkmark.seal").foregroundStyle(.green)
            }
        }
    }

    /// A keyboard the person put into update mode themselves must be confirmed as theirs before anything is checked or written.
    private var targetConfirmed: Bool { !(fw.updateMode?.manual ?? false) || isMine }

    @ViewBuilder private var resultView: some View {
        switch fw.stage {
        case .working(let text): HStack { ProgressView().controlSize(.small); Text(text) }
        case .flashing(let text, let fraction): VStack(alignment: .leading) { Text(text); ProgressView(value: fraction) }
        case .failed(let text): Label(text, systemImage: "exclamationmark.octagon").foregroundStyle(.red)
        case .finished(let text):
            VStack(alignment: .leading, spacing: 6) {
                Label(text, systemImage: "checkmark.seal").foregroundStyle(.green)
                if let backup = fw.backupOfOldFirmware {
                    HStack { Text("A copy of the old firmware is saved: \(backup.lastPathComponent)").perchFont(.caption).foregroundStyle(.perchSecondary)
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([backup]) }.buttonStyle(.link).perchFont(.caption) }
                }
                if let note = fw.afterUpdateNote { Text(note).foregroundStyle(.perchSecondary) }
                if let snapshot = fw.snapshotBeforeUpdate, fw.afterUpdateNote?.contains("changed") == true {
                    Button("Put My Keys and Settings Back") { Task { _ = await ConfigHistory.shared.restore(snapshot, kind: kind); fw.reset() } }
                }
            }
        default: EmptyView()
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "bin") ?? .data]
        panel.message = "Choose the Keychron firmware (.bin) file for your model"
        if panel.runModal() == .OK, let url = panel.url { fw.choose(url); understood = false }
    }
}
