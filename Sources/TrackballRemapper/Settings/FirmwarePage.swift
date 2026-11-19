import AppKit
import RemapperCore
import SwiftUI
import UniformTypeIdentifiers

// What firmware a keyboard runs, and for Keychron boards a guarded way to update it (Task 13 part 3: Material). Every step says what it will do, a check
// runs before anything is written, and the firmware is read back and compared before the keyboard is started on it. None of that changed: the same
// service runs the same steps behind the same confirmations (Enter Update Mode and Write the Firmware each ask first, as before). What changed is how
// it looks and reads: one hero for what the keyboard runs now, three numbered steps that say where they stand, and a result card for what is
// happening or has happened. The page is calm; colour goes to the status (the hero's chips, a failed or finished update) and to the step you are on.

/// What the Firmware page shows, as plain values: from the live services in the app, made up in the pictures and the accessibility check.
struct FirmwareModel {
    struct Installed: Equatable {
        /// "v1.0.5", or what the keyboard calls its firmware; empty when it reports nothing.
        var headline: String
        var reported: Bool
        /// Short facts under it: "Built 9 Nov 2024", "Chip STM32F103", "STM32 bootloader".
        var facts: [String]
    }
    /// `newer` is nil when Perch cannot tell (the keyboard reports no build date, or the file was changed within a day of it).
    struct Published: Equatable { var fileName: String; var date: Date; var newer: Bool? }
    struct File: Equatable { var name: String; var byteCount: Int; var sha256: String; var builtAt: Date?; var age: FirmwareAge }
    struct Mode: Equatable { var memoryText: String; var flashKB: Int; var serial: String; var manual: Bool }
    struct Plan: Equatable { var bytes: Int; var erasePages: Int; var chunks: Int }

    var kindTitle: String
    var boardPresent: Bool
    var isKeychron: Bool
    var isQwertyKeys: Bool
    /// Nil while Perch is reading it from a keyboard that is plugged in.
    var installed: Installed?
    var lookingForPublished = false
    var published: Published?
    var file: File?
    var doubts: [String] = []
    var needsOverride = false
    var updateMode: Mode?
    var flashDirty = false
    var updateBlocker: String?
    var isBusy = false
    var stage: FirmwareService.Stage = .idle
    var plan: Plan?
    var backupName: String?
    var afterUpdateNote: String?
    var canPutKeysBack = false
    /// The Alice's host firmware version when QwertyKeys' updater will run from a Mac (1.0.5 and up).
    var aliceHost: String?

    static func installed(from report: KeyboardBoard.FirmwareReport) -> Installed {
        if let build = report.keychron {
            var facts: [String] = []
            if let date = build.date { facts.append("Built \(date.formatted(date: .abbreviated, time: .omitted))") }
            if let chip = report.chip { facts.append("Chip \(chip)") }
            if report.bootloader == .stm32 { facts.append("STM32 bootloader") } else if report.bootloader == .wb32 { facts.append("WB32 bootloader") }
            return Installed(headline: build.version.map { "v\($0)" } ?? build.text, reported: true, facts: facts)
        }
        if let chips = report.alice { return Installed(headline: QMKFirmwareVersions.describe(chips), reported: true, facts: []) }
        if let standard = report.standard { return Installed(headline: "v\(standard)", reported: true, facts: []) }
        return Installed(headline: "", reported: false, facts: [])
    }
}

/// What the page's buttons do. In the app they drive the firmware service; in the pictures and the check they only write a line down.
@MainActor
struct FirmwareActions {
    var downloadPublished: () -> Void
    var chooseFile: () -> Void
    var enterUpdateMode: () -> Void
    var lookForUpdateMode: () -> Void
    var leaveWithoutFlashing: () -> Void
    var check: () -> Void
    var flash: () -> Void
    var putKeysBack: () -> Void
    var showBackup: () -> Void
    var open: (URL) -> Void

    static var recording: FirmwareActions {
        func rec(_ what: String) -> () -> Void { { SystemPagesPictures.record("firmware.\(what)") } }
        return FirmwareActions(downloadPublished: rec("download"), chooseFile: rec("chooseFile"), enterUpdateMode: rec("enterUpdateMode"), lookForUpdateMode: rec("lookForUpdateMode"),
                               leaveWithoutFlashing: rec("leave"), check: rec("check"), flash: rec("flash"), putKeysBack: rec("putKeysBack"), showBackup: rec("showBackup"),
                               open: { SystemPagesPictures.record("firmware.open \($0.absoluteString)") })
    }
}

struct FirmwarePage: View {
    let kind: DeviceKind
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var keyboards = KeyboardService.shared
    @ObservedObject private var fw = FirmwareService.shared

    private var board: KeyboardBoard? { keyboards.board(for: kind) }
    /// PERCH_FAKE_KEYCHRON shows the Keychron update card on any keyboard, for a screenshot.
    private var isKeychron: Bool { (kind.traits?.vendorID ?? 0) == Keychron.vendorID || ProcessInfo.processInfo.environment["PERCH_FAKE_KEYCHRON"] != nil }

    var body: some View {
        if let demo = SystemPagesPictures.firmware {
            // Pictures and the accessibility check: made-up state, and no button reaches the keyboard.
            FirmwareContent(model: demo, actions: .recording)
        } else {
            FirmwareContent(model: model, actions: actions)
                .onAppear { if let board { fw.refresh(board) } }
                .onChange(of: keyboards.boards.count) { if let board { fw.refresh(board) } }
        }
    }

    private static func atLeast(_ version: String, _ major: Int, _ minor: Int, _ patch: Int) -> Bool {
        let parts = version.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 3 else { return false }
        return (parts[0], parts[1], parts[2]) >= (major, minor, patch)
    }

    private var model: FirmwareModel {
        var m = FirmwareModel(kindTitle: kind.title, boardPresent: board != nil, isKeychron: isKeychron, isQwertyKeys: (kind.traits?.vendorID ?? 0) == 0x4F57)
        if let report = fw.installed, board != nil { m.installed = FirmwareModel.installed(from: report) }
        m.lookingForPublished = fw.lookingForPublished
        if let p = fw.published {
            var newer: Bool?
            if let build = fw.installed?.keychron {
                switch FirmwareAge.rough(fileDate: p.date, installed: build) {
                case .newer: newer = true
                case .older, .same: newer = false
                case .uncertain, .unknown: newer = nil
                }
            }
            m.published = FirmwareModel.Published(fileName: p.fileName, date: p.date, newer: newer)
        }
        if let f = fw.file { m.file = FirmwareModel.File(name: f.name, byteCount: f.bytes.count, sha256: f.sha256, builtAt: f.builtAt, age: fw.age) }
        m.doubts = fw.doubts(boardTitle: kind.title)
        m.needsOverride = fw.needsOverride
        m.updateMode = fw.updateMode.map { FirmwareModel.Mode(memoryText: $0.memoryText, flashKB: $0.flashBytes / 1024, serial: $0.serial, manual: $0.manual) }
        m.flashDirty = fw.flashDirty
        m.updateBlocker = fw.updateBlocker(for: board)
        m.isBusy = fw.isBusy
        m.stage = fw.stage
        m.plan = fw.plan.map { FirmwareModel.Plan(bytes: $0.bytes, erasePages: $0.erasePages, chunks: $0.chunks) }
        m.backupName = fw.backupOfOldFirmware?.lastPathComponent
        m.afterUpdateNote = fw.afterUpdateNote
        m.canPutKeysBack = fw.snapshotBeforeUpdate != nil && fw.afterUpdateNote?.contains("changed") == true
        if let host = fw.installed?.alice?.first, Self.atLeast(host, 1, 0, 5) { m.aliceHost = host }
        return m
    }

    private var actions: FirmwareActions {
        FirmwareActions(
            downloadPublished: { fw.downloadPublished() },
            chooseFile: { chooseFile() },
            enterUpdateMode: { if let board { fw.enterUpdateMode(board) } },
            lookForUpdateMode: { fw.lookForUpdateMode() },
            leaveWithoutFlashing: { fw.leaveWithoutFlashing() },
            check: { fw.check() },
            flash: { fw.flash() },
            putKeysBack: { if let snapshot = fw.snapshotBeforeUpdate { Task { _ = await ConfigHistory.shared.restore(snapshot, kind: kind); fw.reset() } } },
            showBackup: { if let backup = fw.backupOfOldFirmware { NSWorkspace.shared.activateFileViewerSelecting([backup]) } },
            open: { $0.openInBrowser() })
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "bin") ?? .data]
        panel.message = "Choose the Keychron firmware (.bin) file for your model"
        if panel.runModal() == .OK, let url = panel.url { fw.choose(url) }
    }
}

// MARK: - The page

struct FirmwareContent: View {
    let model: FirmwareModel
    let actions: FirmwareActions
    @State private var understood = false
    @State private var isMine = false
    @State private var confirmEnter = false
    @State private var confirmFlash = false
    @PerchTypeface private var interfaceFont
    @Environment(\.material) private var material

    private static let guideURL = URL(string: "https://qwertykeys.notion.site/QK-Alice-Duo-Firmware-Upgrade-Guide-1ce3d0900942803fbdafd654f5b3aca0")!
    private static let keychronURL = URL(string: "https://www.keychron.com/pages/firmware-and-json-files-of-the-keychron-qmk-v-and-v-max-series-keyboards")!

    var body: some View {
        MaterialSettingsPage {
            installedCard
                .searchAnchor("device.firmware")
            if model.isKeychron { updateSteps } else { otherSection }
        }
        .onChange(of: model.file?.sha256) { understood = false }
        .onChange(of: model.updateMode?.serial) { isMine = false }
        .materialNativeDialog(isPresented: $confirmEnter, .confirmation(
            "Put \(model.kindTitle) into update mode?",
            message: "The keyboard stops working as a keyboard until it is updated or unplugged and plugged in again. Perch saves a snapshot of your keys and settings first.",
            confirmTitle: "Save a Snapshot and Enter Update Mode", isDestructive: true) { actions.enterUpdateMode() })
        .materialNativeDialog(isPresented: $confirmFlash, .confirmation(
            "Write this firmware to \(model.kindTitle)?",
            message: "This replaces the firmware in the device in update mode (\(model.updateMode.map { "\($0.flashKB) KB flash, serial \($0.serial.isEmpty ? "none" : $0.serial)" } ?? "unknown")) with \(model.file?.name ?? "the file"). Perch has saved a copy of the old firmware first. Do not unplug the keyboard until it finishes. If it goes wrong, put the keyboard back into update mode (hold Esc while plugging it in, or press the reset button under the space bar) and write again.",
            confirmTitle: "Write the Firmware", isDestructive: true) { actions.flash() })
    }

    // MARK: What the keyboard runs now

    /// One of four things: no keyboard on the cable (nothing to read), Perch reading it, what it reported, or that it reported nothing.
    @ViewBuilder private var installedCard: some View {
        if !model.boardPresent {
            SystemStatusCard(tone: .quiet, symbol: "cable.connector", title: "Firmware not available yet",
                             message: "Plug the keyboard in by cable to read its firmware.")
        } else if let installed = model.installed {
            SystemHero(symbol: "cpu") {
                VStack(alignment: .leading, spacing: 2) {
                    Text("On the keyboard now").font(interfaceFont.materialFont(.labelLarge)).foregroundStyle(material.color(.onSurfaceVariant))
                    if installed.reported {
                        Text(installed.headline)
                            .font(interfaceFont.materialFont(installed.headline.count <= 14 ? SystemPagesMetrics.bigNumberRole : .headlineSmall, emphasised: true))
                            .foregroundStyle(material.color(.onSurface))
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("No version reported").font(interfaceFont.materialFont(.headlineSmall, emphasised: true)).foregroundStyle(material.color(.onSurface))
                        Text("The keyboard does not report a version").font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(material.color(.onSurfaceVariant))
                    }
                }
                .accessibilityElement(children: .combine)
                if !installed.facts.isEmpty || publishedChip != nil {
                    ChipFlow(spacing: 8, lineSpacing: 8) {
                        ForEach(installed.facts, id: \.self) { SystemChip(text: $0, tone: .quiet) }
                        if let chip = publishedChip { chip }
                    }
                }
            }
        } else {
            SystemStatusCard(tone: .quiet, loading: true, loadingLabel: "Reading the firmware", title: "Reading the firmware",
                             message: "Asking \(model.kindTitle) over the cable what it runs.")
        }
    }

    /// Whether Keychron's repository has anything newer. That repository is not their release channel, so it never says "up to date": only what it holds.
    private var publishedChip: SystemChip? {
        guard model.isKeychron, let p = model.published else { return nil }
        guard let newer = p.newer else { return nil }          // Perch cannot tell: it says nothing rather than guess
        return newer ? SystemChip(text: "A newer file is on Keychron's GitHub", systemImage: "arrow.up.circle", tone: .highlight)
                     : SystemChip(text: "Nothing newer on Keychron's GitHub", systemImage: "checkmark.circle", tone: .quiet)
    }

    // MARK: A keyboard Perch does not flash

    private var otherSection: some View {
        MaterialSettingsSection("Updating") {
            if model.isQwertyKeys {
                MaterialNoteItem(text: "Perch does not write firmware to this keyboard. QwertyKeys' updater sends four .uf2 files through its own web page using a transfer method that is not documented, and a wrong guess could leave your only keyboard unusable. Lighting & Settings has the Update Mode switch the updater needs.")
                if let host = model.aliceHost {
                    MaterialListBlock { HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(material.color(.primary)).accessibilityHidden(true)
                        Text("This keyboard is on v\(host). QwertyKeys' own updater refuses to run from a Mac below v1.0.5, so you are clear to use it from here.").fixedSize(horizontal: false, vertical: true)
                    }.accessibilityElement(children: .combine) }
                }
                SystemActionsBlock {
                    MaterialButton(title: "QwertyKeys' firmware guide for the QK Alice Duo", systemImage: "arrow.up.right.square", style: .tonal) { actions.open(Self.guideURL) }
                }
            } else {
                MaterialNoteItem(text: "Perch only writes firmware to Keychron keyboards, whose open firmware and standard bootloader it understands. Use the maker's own updater for this one.")
            }
        }
    }

    // MARK: Keychron update

    private var overrideSatisfied: Bool { !(model.needsOverride || !model.doubts.isEmpty) || understood }
    /// A keyboard the person put into update mode themselves must be confirmed as theirs before anything is checked or written.
    private var targetConfirmed: Bool { !(model.updateMode?.manual ?? false) || isMine }

    private var stepTones: (file: SystemStepTone, mode: SystemStepTone, flash: SystemStepTone) {
        var finished = false
        if case .finished = model.stage { finished = true }
        let file: SystemStepTone = model.file != nil ? .done : .current
        let mode: SystemStepTone = model.updateMode != nil || finished ? .done : (!model.boardPresent || model.updateBlocker != nil ? .blocked : (model.file != nil ? .current : .upcoming))
        let flash: SystemStepTone = finished ? .done : (model.updateMode != nil && model.file != nil ? .current : .upcoming)
        return (file, mode, flash)
    }

    private var updateSteps: some View {
        let tones = stepTones
        return VStack(alignment: .leading, spacing: 28) {
            SystemStatusCard(tone: .quiet, symbol: "shield.lefthalf.filled", title: "A bad update can be undone",
                             message: "Keychron's keyboards use a standard bootloader that lives in the chip's ROM, so a bad update can be undone as long as you can put the keyboard back into update mode (hold Esc while plugging it in, or press the reset button under the space bar). Perch saves a copy of the current firmware first, checks everything, will not install an older file by accident, and reads the firmware back before it starts the keyboard on it. The Bluetooth module's own firmware is separate and is not touched.")
            fileStep(tones.file)
            modeStep(tones.mode)
            flashStep(tones.flash)
            resultView
            Text("To get back to update mode if you ever need to: switch the keyboard to Cable, then plug it in while holding Esc, or press the reset button under the space bar while connecting the cable.")
                .font(interfaceFont.materialFont(.bodySmall)).foregroundStyle(material.color(.onSurfaceVariant))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, MaterialListMetrics.leadingSpace)
        }
    }

    private func fileStep(_ tone: SystemStepTone) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SystemStepHeader(number: 1, title: "A firmware file", tone: tone, status: model.file.map { "Chosen: \($0.name)" } ?? "Choose the file to write")
            MaterialListSection {
                MaterialListBlock {
                    if model.lookingForPublished {
                        HStack(spacing: 10) { MaterialCircularProgress(label: "Looking at what Keychron publishes"); Text("Looking at what Keychron publishes…").foregroundStyle(material.color(.onSurfaceVariant)) }
                    }
                    if let p = model.published {
                        Text("Keychron's GitHub has \(p.fileName), last changed \(p.date.formatted(date: .abbreviated, time: .omitted)).").foregroundStyle(material.color(.onSurfaceVariant))
                        MaterialRowNote(text: "That repository is not their release channel, so it is often older than what ships on the keyboard. For the newest, download the .bin from Keychron's firmware page for your model and choose it below.")
                    } else if !model.lookingForPublished {
                        Text("Perch did not find a published file for this model. Download the .bin from Keychron's firmware page for your keyboard and choose it below.").foregroundStyle(material.color(.onSurfaceVariant))
                    }
                }
                SystemActionsBlock {
                    if model.published != nil { MaterialButton(title: "Download Keychron's File", systemImage: "arrow.down.circle", style: model.file == nil ? .filled : .tonal) { actions.downloadPublished() }.disabled(model.isBusy) }
                    MaterialButton(title: "Choose a File…", systemImage: "doc", style: model.published != nil || model.file != nil ? .tonal : .filled) { actions.chooseFile() }.disabled(model.isBusy)
                    MaterialButton(title: "Keychron's firmware pages", systemImage: "arrow.up.right.square", style: .text) { actions.open(Self.keychronURL) }
                }
                if let file = model.file { fileCard(file) }
                if model.file != nil, model.needsOverride || !model.doubts.isEmpty {
                    MaterialSwitchItem("I know this file is the right one for \(model.kindTitle) and I want to install it", isOn: $understood)
                }
            }
        }
    }

    private func fileCard(_ file: FirmwareModel.File) -> some View {
        MaterialListBlock(spacing: 6) {
            Text("\(file.name) · \(file.byteCount.formatted()) bytes").font(interfaceFont.materialFont(.titleSmall, emphasised: true))
            Text("SHA-256 \(file.sha256.prefix(16))…" + (file.builtAt.map { " · built \($0.formatted(date: .abbreviated, time: .shortened))" } ?? " · carries no build date"))
                .font(interfaceFont.materialFont(.bodySmall).monospaced()).foregroundStyle(material.color(.onSurfaceVariant))
            switch file.age {
            case .newer: SystemChip(text: "Built after the firmware on the keyboard.", systemImage: "arrow.up.circle", tone: .good)
            case .same: SystemChip(text: "The same build as the firmware on the keyboard.", systemImage: "equal.circle", tone: .quiet)
            case .older, .uncertain, .unknown: EmptyView()
            }
            ForEach(model.doubts, id: \.self) { MaterialRowNote(text: $0, warning: true) }
        }
    }

    private var finished: Bool { if case .finished = model.stage { return true }; return false }

    private func modeStep(_ tone: SystemStepTone) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SystemStepHeader(number: 2, title: "Update mode", tone: tone, status: modeStatus)
            MaterialListSection {
                if let mode = model.updateMode {
                    MaterialListBlock {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(material.color(.primary)).accessibilityHidden(true)
                            Text("A keyboard is in update mode: \(mode.memoryText.replacingOccurrences(of: "@", with: "").trimmingCharacters(in: .whitespaces)), \(mode.flashKB) KB, serial \(mode.serial.isEmpty ? "none" : mode.serial).")
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if mode.manual { MaterialSwitchItem("This is my \(model.kindTitle), and it is the only thing in update mode", isOn: $isMine) }
                    if model.flashDirty {
                        MaterialListBlock { MaterialRowNote(text: "Erasing has started, so the keyboard has no complete firmware right now. Run Check, then write the firmware again; do not leave update mode.", warning: true) }
                    } else {
                        SystemActionsBlock {
                            MaterialButton(title: "Leave Update Mode Without Changing Anything", systemImage: "arrow.uturn.backward", style: .tonal) { actions.leaveWithoutFlashing() }.disabled(model.isBusy)
                        }
                    }
                } else if let why = model.updateBlocker, model.boardPresent {
                    MaterialListBlock { MaterialRowNote(text: why, warning: true) }
                } else {
                    MaterialListBlock {
                        if finished {
                            Text("The update is done. To update again, choose a newer file, or enter update mode with this one.").foregroundStyle(material.color(.onSurfaceVariant))
                        } else {
                            Text("Perch saves a snapshot of your keys and settings, then restarts the keyboard into its bootloader. It stops typing until the update is done or you unplug it.")
                                .foregroundStyle(material.color(.onSurfaceVariant))
                        }
                        if model.file == nil { MaterialRowNote(text: "Choose a file first.") }
                    }
                    SystemActionsBlock {
                        // After an update the button is still here (same action, same confirmation) but is no longer the step to take, so it is tonal.
                        MaterialButton(title: "Enter Update Mode…", systemImage: "power", style: finished ? .tonal : .filled) { confirmEnter = true }
                            .disabled(!model.boardPresent || model.file == nil || !overrideSatisfied || model.isBusy)
                        MaterialButton(title: "I Did It Myself: Look for It", systemImage: "magnifyingglass", style: .text) { actions.lookForUpdateMode() }.disabled(model.isBusy)
                    }
                }
            }
        }
    }

    private var modeStatus: String {
        if case .finished = model.stage { return "The keyboard has been updated" }
        if model.updateMode != nil { return "The keyboard is in update mode" }
        if !model.boardPresent { return "Plug the keyboard in by cable first" }
        if model.updateBlocker != nil { return "Perch cannot update this keyboard" }
        return model.file == nil ? "Choose a file first" : "Ready to start"
    }

    private func flashStep(_ tone: SystemStepTone) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SystemStepHeader(number: 3, title: "Check, then write", tone: tone, status: flashStatus)
            MaterialListSection {
                SystemActionsBlock {
                    MaterialButton(title: "Check Only", systemImage: "checkmark.seal", style: .tonal) { actions.check() }
                        .disabled(model.updateMode == nil || model.file == nil || !overrideSatisfied || !targetConfirmed || model.isBusy)
                    MaterialButton(title: "Write the Firmware…", systemImage: "arrow.down.to.line", style: .filled, isDestructive: true) { confirmFlash = true }
                        .disabled(!(model.stage == .checked) || !overrideSatisfied || !targetConfirmed || model.isBusy)
                }
            }
            if let plan = model.plan {
                SystemStatusCard(tone: .good, symbol: "checkmark.seal", title: "Checked: \(plan.bytes.formatted()) bytes, \(plan.erasePages) pages to erase, \(plan.chunks) writes.",
                                 message: "The keyboard's current firmware could be read. Nothing has been changed yet.")
            }
        }
    }

    private var flashStatus: String {
        switch model.stage {
        case .finished: return "Written"
        case .checked: return "Checked: ready to write"
        default: return model.updateMode == nil ? "Needs the keyboard in update mode" : "Check first, then write"
        }
    }

    // MARK: What is happening, or has happened

    @ViewBuilder private var resultView: some View {
        switch model.stage {
        case .working(let text):
            SystemStatusCard(tone: .info, loading: true, loadingLabel: text, title: text)
        case .flashing(let text, let fraction):
            SystemHero(symbol: "bolt.fill") {
                Text(text).font(interfaceFont.materialFont(.titleMedium, emphasised: true)).foregroundStyle(material.color(.onSurface)).accessibilityAddTraits(.isHeader)
                MaterialLinearProgress(value: fraction, wavy: true, thickness: .thick, label: text)
            }
        case .failed(let text):
            SystemStatusCard(tone: .problem, symbol: "exclamationmark.octagon", title: "That did not work", message: text)
        case .finished(let text):
            let tone = SystemStatusTone.highlight
            SystemStatusCard(tone: tone, symbol: "checkmark.seal", title: text, detail: [model.afterUpdateNote].compactMap { $0 }) {
                HStack(spacing: 8) {
                    if model.backupName != nil { MaterialButton(title: "Show in Finder", systemImage: "folder", style: .tonal, size: .small) { actions.showBackup() } }
                    if model.canPutKeysBack { MaterialButton(title: "Put My Keys and Settings Back", systemImage: "arrow.uturn.backward", style: .filled, size: .small) { actions.putKeysBack() } }
                }
                if let backup = model.backupName {
                    Text("A copy of the old firmware is saved: \(backup)").font(interfaceFont.materialFont(.bodySmall))
                        .foregroundStyle(material.color(SystemPagesMetrics.finishedNote(on: tone))).fixedSize(horizontal: false, vertical: true)
                }
            }
        default: EmptyView()
        }
    }
}
