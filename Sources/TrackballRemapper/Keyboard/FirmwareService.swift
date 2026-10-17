import CryptoKit
import Foundation
import RemapperCore

/// Keychron's published firmware file for a board, from their own firmware repository.
enum KeychronFirmwareSource {
    struct Published: Equatable {
        let fileName: String
        let url: URL
        /// When Keychron last changed this file.
        let date: Date
        let branch: String
    }

    /// The `.bin` Keychron keeps for a board: found through the same folder that holds the board's VIA definition.
    static func find(boardName: String, vendorID: Int, productID: Int) async -> Published? {
        let repo = KeyboardDefinitionFinder.keychronRepo
        for branch in KeyboardDefinitionFinder.keychronBranches {
            let directories = (try? await KeyboardDefinitionFinder.listing("keyboards/keychron", branch: branch).filter { $0.type == "dir" }.map(\.name)) ?? []
            for directory in VIARepository.rankDirectories(directories, names: [boardName, "Keychron"]) {
                let base = "keyboards/keychron/\(directory)"
                let jsons = ((try? await KeyboardDefinitionFinder.listing(base + "/via_json", branch: branch)) ?? []).filter { $0.name.hasSuffix(".json") }
                var variant: String?
                for json in jsons {
                    guard let url = URL(string: "https://raw.githubusercontent.com/\(repo)/\(branch)/\(base)/via_json/\(json.name)"),
                          let data = try? await KeyboardDefinitionFinder.get(url), let ids = VIADefinition.usbIDs(in: data),
                          ids.vendorID == vendorID, ids.productID == productID else { continue }
                    variant = String(json.name.dropLast(5))
                    break
                }
                guard let variant else { continue }
                let bins = ((try? await KeyboardDefinitionFinder.listing(base + "/firmware", branch: branch)) ?? []).filter { $0.name.hasSuffix(".bin") }.map(\.name)
                guard let file = bins.first(where: { $0.contains(variant) }) ?? (bins.count == 1 ? bins.first : nil),
                      let raw = URL(string: "https://raw.githubusercontent.com/\(repo)/\(branch)/\(base)/firmware/\(file)") else { continue }
                if let date = await lastChanged("\(base)/firmware/\(file)", branch: branch) { return Published(fileName: file, url: raw, date: date, branch: branch) }
            }
        }
        return nil
    }

    private static func lastChanged(_ path: String, branch: String) async -> Date? {
        guard let url = URL(string: "https://api.github.com/repos/\(KeyboardDefinitionFinder.keychronRepo)/commits?path=\(path)&sha=\(branch)&per_page=1"),
              let data = try? await KeyboardDefinitionFinder.get(url),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let commit = (list.first?["commit"] as? [String: Any])?["committer"] as? [String: Any], let text = commit["date"] as? String else { return nil }
        return ISO8601DateFormatter().date(from: text)
    }
}

/// A flag set from the flashing thread and read from the main one.
private final class DirtyFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.lock(); value = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

/// An update, one step at a time: read what the keyboard runs, get a file, put the keyboard in update mode, check, flash, and
/// confirm. Only one thing happens at a time; nothing is written until a check has passed for this file on this keyboard; the
/// keyboard's current firmware is saved to disk first; and a board is only started on new firmware after the firmware has been
/// read back and compared.
@MainActor
final class FirmwareService: ObservableObject {
    static let shared = FirmwareService()

    struct FileChoice {
        let name: String
        let bytes: [UInt8]
        let sha256: String
        /// When the file was built, from the date QMK puts inside it. Nil if it carries none.
        let builtAt: Date?
        /// When Keychron published it (for their file only): a rougher date than `builtAt`.
        let publishedAt: Date?
        let fromKeychron: Bool
    }

    struct UpdateMode { let memoryText: String; let flashBytes: Int; let transferSize: Int; let serial: String; let manual: Bool }

    enum Stage: Equatable {
        case idle
        case working(String)
        case inUpdateMode
        case checked
        case flashing(String, Double)
        case finished(String)
        case failed(String)
    }

    @Published private(set) var stage = Stage.idle
    @Published private(set) var installed: KeyboardBoard.FirmwareReport?
    @Published private(set) var lookingForPublished = false
    @Published private(set) var published: KeychronFirmwareSource.Published?
    @Published private(set) var file: FileChoice?
    @Published private(set) var updateMode: UpdateMode?
    @Published private(set) var plan: DfuSeFlasher.Plan?
    /// Erasing has started, so the keyboard has no complete firmware until a write succeeds.
    @Published private(set) var flashDirty = false
    /// A copy of the firmware that was on the keyboard, saved before anything was erased.
    @Published private(set) var backupOfOldFirmware: URL?
    /// The snapshot taken before the update, so keys can be put back if the update reset them.
    @Published private(set) var snapshotBeforeUpdate: DeviceSnapshot?
    @Published private(set) var afterUpdateNote: String?
    private(set) var kind: DeviceKind?
    private var dfu: USBDFUDevice?
    private var inFlight = false

    nonisolated private static let base: UInt32 = 0x0800_0000

    /// True while a step is running: nothing else may start.
    var isBusy: Bool { inFlight }

    // MARK: What the keyboard runs

    func refresh(_ board: KeyboardBoard) {
        if kind != board.kind { clearSession() }
        kind = board.kind
        Task {
            installed = await board.readFirmware()
            if board.vendorID == Keychron.vendorID, published == nil, !lookingForPublished {
                lookingForPublished = true
                published = await KeychronFirmwareSource.find(boardName: board.definition.name, vendorID: board.vendorID, productID: board.productID)
                lookingForPublished = false
            }
        }
    }

    private func clearSession() {
        guard !inFlight else { return }
        file = nil; plan = nil; updateMode = nil; dfu = nil; flashDirty = false; backupOfOldFirmware = nil
        snapshotBeforeUpdate = nil; afterUpdateNote = nil; installed = nil; published = nil; stage = .idle
    }

    /// Whether Perch will update this board: a Keychron whose bootloader is STM32's.
    func updateBlocker(for board: KeyboardBoard?) -> String? {
        guard let board else { return "Plug the keyboard in by cable first." }
        guard board.vendorID == Keychron.vendorID else { return "Perch only updates Keychron keyboards." }
        guard let boot = installed?.bootloader else { return "Perch could not confirm which bootloader this keyboard has, so it will not put it into update mode." }
        guard boot == .stm32 else { return "This keyboard has a bootloader other than STM32's, which Perch cannot talk to." }
        return nil
    }

    /// How the chosen file compares with the keyboard's firmware: exactly, from the date inside the file, where there is one.
    var age: FirmwareAge {
        guard let file, let build = installed?.keychron else { return .unknown }
        if file.builtAt != nil { return FirmwareAge.exact(fileBuilt: file.builtAt, installed: build) }
        return FirmwareAge.rough(fileDate: file.publishedAt, installed: build)
    }

    /// A file Perch cannot show to be newer needs the person to say they know what they are doing.
    var needsOverride: Bool { file != nil && age.needsOverride }

    /// Reasons to doubt a file, apart from its contents: older than what is installed, undatable, or the wrong name.
    func doubts(boardTitle: String) -> [String] {
        guard let file else { return [] }
        var out: [String] = []
        switch age {
        case .older: out.append("This file is older than the firmware on the keyboard. Flashing it would be a downgrade.")
        case .uncertain: out.append("This file was published within a day of the firmware on the keyboard and carries no exact build date, so Perch cannot tell whether it is older.")
        case .unknown: out.append("Perch cannot tell whether this file is newer or older than the firmware on the keyboard.")
        case .newer, .same: break
        }
        let tokens = VIARepository.tokensForTitle(boardTitle).filter { $0 != "keychron" && $0 != "max" }
        if !tokens.isEmpty, !tokens.contains(where: { file.name.lowercased().contains($0) }) {
            out.append("The file's name does not mention \(boardTitle). Make sure it is for this exact model.")
        }
        return out
    }

    // MARK: Running one step at a time

    /// Start a step unless one is already running. Everything that touches the keyboard or the chosen file goes through here.
    private func perform(_ first: Stage, _ body: @escaping @MainActor () async -> Void) {
        guard !inFlight else { return }
        inFlight = true
        stage = first
        Task { await body(); inFlight = false }
    }

    // MARK: Getting a file

    func downloadPublished() {
        guard let published else { return }
        perform(.working("Downloading \(published.fileName)…")) { [self] in
            do {
                let data = try await KeyboardDefinitionFinder.get(published.url)
                setFile(FileChoice(name: published.fileName, bytes: [UInt8](data), sha256: Self.hash(data), builtAt: FirmwareBuild.embeddedDate(in: [UInt8](data)),
                                   publishedAt: published.date, fromKeychron: true))
            } catch { stage = .failed("Could not download it: \(error.localizedDescription)") }
        }
    }

    func choose(_ url: URL) {
        guard !inFlight else { return }
        guard let data = try? Data(contentsOf: url) else { stage = .failed("Perch could not read that file."); return }
        setFile(FileChoice(name: url.lastPathComponent, bytes: [UInt8](data), sha256: Self.hash(data), builtAt: FirmwareBuild.embeddedDate(in: [UInt8](data)),
                           publishedAt: nil, fromKeychron: false))
    }

    private func setFile(_ choice: FileChoice) {
        file = choice; plan = nil
        stage = updateMode == nil ? .idle : .inUpdateMode
    }

    private static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    // MARK: Update mode

    /// Save the keyboard as it is, then restart it into its bootloader, and wait for a bootloader that was not there before.
    func enterUpdateMode(_ board: KeyboardBoard) {
        guard !inFlight else { return }
        if let why = updateBlocker(for: board) { stage = .failed(why); return }
        kind = board.kind
        snapshotBeforeUpdate = nil; afterUpdateNote = nil; backupOfOldFirmware = nil
        if let state = board.currentState() {
            let snapshot = DeviceSnapshot(deviceID: board.kind.rawValue, deviceName: board.kind.title, reason: .manual, note: "Before a firmware update", keyboard: state)
            ConfigHistory.shared.record(snapshot, force: true)
            snapshotBeforeUpdate = snapshot
        }
        let already = Set(USBDFUDevice.present())
        perform(.working("Restarting the keyboard into update mode…")) { [self] in
            board.jumpToBootloader()
            await waitForUpdateMode(seconds: 20, ignoring: already, manual: false,
                                    hint: "Perch did not see this keyboard appear in update mode.")
        }
    }

    /// For a keyboard the person put into update mode themselves. Exactly one device may be in that mode.
    func lookForUpdateMode() {
        guard !inFlight else { return }
        snapshotBeforeUpdate = nil
        afterUpdateNote = "Perch could not save a snapshot first, because the keyboard was already in update mode. Your earlier snapshots are in History."
        backupOfOldFirmware = nil
        perform(.working("Looking for a keyboard in update mode…")) { [self] in
            await waitForUpdateMode(seconds: 6, ignoring: [], manual: true, hint: "No keyboard in update mode was found.")
        }
    }

    private func waitForUpdateMode(seconds: Int, ignoring: Set<USBDFUDevice.Candidate>, manual: Bool, hint: String) async {
        for _ in 0..<(seconds * 4) {
            let fresh = USBDFUDevice.present().filter { !ignoring.contains($0) }
            if fresh.count > 1 { stage = .failed("More than one device is in update mode. Unplug the others so Perch cannot write to the wrong one."); return }
            if let one = fresh.first {
                do {
                    let device = try USBDFUDevice(candidate: one)
                    dfu = device
                    updateMode = UpdateMode(memoryText: device.memoryText, flashBytes: device.memory.totalBytes, transferSize: device.info.transferSize,
                                            serial: device.candidate.serial, manual: manual)
                    Log.info("firmware: bootloader found: \(device.memoryText), transfer \(device.info.transferSize)")
                    stage = .inUpdateMode
                } catch { stage = .failed(error.localizedDescription) }
                return
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        stage = .failed(hint + " If it does not come back by itself, unplug it, switch it to Cable, and plug it in again while holding Esc (or press the reset button under the space bar).")
    }

    // MARK: Check and flash

    /// Everything short of writing: the file against this keyboard's memory, and that its flash can be read.
    func check() {
        guard let file, let dfu, updateMode != nil else { return }
        let image = file.bytes
        perform(.working("Checking the file against the keyboard…")) { [self] in
            do {
                let result: (DfuSeFlasher.Plan, [UInt8]) = try await Task.detached {
                    try DfuSeFlasher(transport: dfu, transferSize: dfu.info.transferSize, memory: dfu.memory).check(image: image, base: Self.base)
                }.value
                plan = result.0
                Log.info("firmware: check passed: \(result.0.bytes) bytes, \(result.0.erasePages) pages to erase")
                stage = .checked
            } catch { plan = nil; stage = .failed(error.localizedDescription) }
        }
    }

    func flash() {
        guard let file, let dfu, case .checked = stage else { return }
        let image = file.bytes, name = file.name
        let dirty = DirtyFlag()
        perform(.flashing("Saving the keyboard's current firmware…", 0)) { [self] in
            Log.info("firmware: flashing \(name) (\(image.count) bytes)")
            do {
                // The old firmware first: if this cannot be read, nothing is erased.
                let old: [UInt8] = try await Task.detached {
                    let flasher = DfuSeFlasher(transport: dfu, transferSize: dfu.info.transferSize, memory: dfu.memory)
                    try flasher.prepare()
                    return try flasher.read(from: Self.base, count: dfu.memory.totalBytes)
                }.value
                backupOfOldFirmware = try saveOldFirmware(old)
                try await Task.detached {
                    try DfuSeFlasher(transport: dfu, transferSize: dfu.info.transferSize, memory: dfu.memory).flash(image: image, base: Self.base) { phase, fraction in
                        if phase == .erasing { dirty.set() }
                        let text: String
                        switch phase {
                        case .checking: text = "Checking…"
                        case .erasing: text = "Erasing…"
                        case .writing: text = "Writing…"
                        case .verifying: text = "Reading it back to check…"
                        case .starting: text = "Starting the keyboard…"
                        }
                        Task { @MainActor in if case .flashing = FirmwareService.shared.stage { FirmwareService.shared.stage = .flashing(text, fraction) } }
                    }
                }.value
                flashDirty = false
                await afterFlash(device: dfu)
            } catch {
                flashDirty = dirty.isSet
                Log.info("firmware: flash failed (erasing started: \(dirty.isSet)): \(error.localizedDescription)")
                stage = .failed(dirty.isSet
                    ? "\(error.localizedDescription) The keyboard has no complete firmware right now. It is still in update mode: run Check, then write again. If it stops answering, unplug it and put it into update mode (hold Esc while plugging it in) and write again. A copy of its old firmware is saved\(backupOfOldFirmware.map { " at \($0.path)" } ?? "")."
                    : error.localizedDescription + " Nothing was erased.")
            }
        }
    }

    /// The old firmware, saved without the blank space after it, in a folder of its own.
    private func saveOldFirmware(_ bytes: [UInt8]) throws -> URL {
        let folder = DeviceRegistryStore.folder.appendingPathComponent("firmware-backups", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var end = bytes.count
        while end > 4096, bytes[end - 1] == 0xFF { end -= 1 }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
        let url = folder.appendingPathComponent("\(kind?.rawValue ?? "keyboard")-\(stamp).bin")
        try Data(bytes[0..<end]).write(to: url, options: .atomic)
        return url
    }

    /// Leave update mode without writing anything: the keyboard starts the firmware it already has. Not offered once erasing has begun.
    func leaveWithoutFlashing() {
        guard let dfu, !flashDirty else { return }
        perform(.working("Starting the keyboard…")) { [self] in
            do {
                try await Task.detached { try DfuSeFlasher(transport: dfu, transferSize: dfu.info.transferSize, memory: dfu.memory).startExistingFirmware(at: Self.base) }.value
            } catch { Log.info("firmware: leaving update mode: \(error.localizedDescription)") }
            self.dfu = nil; updateMode = nil; plan = nil; stage = .idle
        }
    }

    private func afterFlash(device: USBDFUDevice) async {
        stage = .working("The keyboard is restarting on the new firmware…")
        // The bootloader should disappear as the keyboard starts. If it does not, the start request did not take.
        var left = false
        for _ in 0..<24 {
            try? await Task.sleep(for: .milliseconds(250))
            if !USBDFUDevice.present().contains(device.candidate) { left = true; break }
        }
        dfu = nil; updateMode = nil; plan = nil
        guard left else {
            stage = .finished("The firmware was written and read back correctly, but the keyboard did not leave update mode by itself. Unplug it and plug it back in.")
            return
        }
        guard let kind else { stage = .finished("Flashed and verified."); return }
        for _ in 0..<60 {
            try? await Task.sleep(for: .milliseconds(500))
            if let board = KeyboardService.shared.board(for: kind), !board.loading, board.keymap != nil {
                installed = await board.readFirmware()
                var note = "Flashed, read back and verified. The keyboard is running the new firmware"
                if let text = installed?.keychron?.text { note += " (\(text))" }
                note += "."
                if let before = snapshotBeforeUpdate?.keyboard, let now = board.currentState() {
                    let differences = SnapshotDiff.between(DeviceSnapshot(deviceID: kind.rawValue, deviceName: "", reason: .manual, keyboard: now),
                                                           DeviceSnapshot(deviceID: kind.rawValue, deviceName: "", reason: .manual, keyboard: before)).count
                    afterUpdateNote = differences == 0 ? "Your keys and settings are exactly as they were before the update."
                                                       : "The update changed \(differences) of your keys or settings (a new firmware sometimes resets them). The snapshot Perch took first can put them back."
                }
                stage = .finished(note)
                return
            }
        }
        stage = .finished("Flashed and verified. The keyboard has not reappeared yet: unplug it and plug it back in, and Perch will find it.")
    }

    func reset() { if !inFlight { stage = .idle } }
}
