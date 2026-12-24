import AppKit
import Foundation
import RemapperCore

/// Coordinates cached DDC/CI monitor state, opt-in Logitech Easy-Switch host switching, and Desk KVM presets on macOS.
@MainActor
final class DeskKvmService: ObservableObject {
    static let shared = DeskKvmService()

    @Published private(set) var monitors: [DeskKvmMonitorSnapshot] = []
    @Published private(set) var isRefreshing = false
    /// A display was attached, removed or rearranged since the list was read; its ids may no longer work.
    private var stale = false
    private var refreshTask: Task<Void, Never>?
    @Published private(set) var lastPresetID: String?
    @Published private(set) var lastPresetName: String?

    weak var store: SettingsStore?
    weak var logitech: LogitechService?

    private let bridge = DdcMonitorBridge()

    private init() {
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.displaysChanged() }
        }
    }

    private func displaysChanged() {
        stale = true
        guard !monitors.isEmpty || refreshTask != nil else { return }     // never read: the first command reads it
        Task { await refreshMonitors() }
    }

    private func refreshIfNeeded() async {
        if monitors.isEmpty || stale { await refreshMonitors() }
    }

    var status: DeskKvmStatus {
        let settings = store?.config.deskKvm ?? DeskKvmSettings()
        return DeskKvmStatus(
            monitors: monitors,
            allowHostSwitch: settings.allowHostSwitch,
            presetCount: settings.presets.count,
            lastPresetId: lastPresetID,
            lastPresetName: lastPresetName
        )
    }

    func easySwitchDevices() -> [DeskKvmEasySwitchDevice] {
        logitech?.easySwitchDevices() ?? []
    }

    func refreshMonitors() async {
        // Everyone who asks while a read is running waits for it, so no command sees a half-filled list.
        if let running = refreshTask { return await running.value }
        let task = Task { @MainActor in
            isRefreshing = true
            repeat {
                stale = false
                monitors = await bridge.readMonitors()
            } while stale      // the displays changed again while reading
            isRefreshing = false
            refreshTask = nil
        }
        refreshTask = task
        await task.value
    }

    func setBrightness(_ value: Int, display: String? = nil) async -> Result<String, AutomationError> {
        await refreshIfNeeded()
        let clamped = DdcInputs.clampPercent(value)
        let targets = DeskKvmPlanner.resolveMonitors(display, in: monitors).filter(\.ddcSupported)
        guard !targets.isEmpty else {
            return .failure(AutomationError("No matching DDC/CI monitor found.", kind: .notFound))
        }
        var applied = 0
        var updated = monitors
        for target in targets {
            if await bridge.setBrightness(displayID: target.id, percent: clamped) {
                applied += 1
                if let idx = updated.firstIndex(where: { $0.id == target.id }) {
                    let old = updated[idx]
                    updated[idx] = DeskKvmMonitorSnapshot(id: old.id, name: old.name, isPrimary: old.isPrimary, ddcSupported: old.ddcSupported,
                                                          brightness: clamped, contrast: old.contrast, inputCode: old.inputCode, inputName: old.inputName)
                }
            }
        }
        monitors = updated
        return applied > 0
            ? .success("Brightness set to \(clamped)% on \(applied) \(applied == 1 ? "monitor" : "monitors").")
            : .failure(AutomationError("No connected monitor accepted the brightness change over DDC/CI.", kind: .invalid))
    }

    func setContrast(_ value: Int, display: String? = nil) async -> Result<String, AutomationError> {
        await refreshIfNeeded()
        let clamped = DdcInputs.clampPercent(value)
        let targets = DeskKvmPlanner.resolveMonitors(display, in: monitors).filter(\.ddcSupported)
        guard !targets.isEmpty else {
            return .failure(AutomationError("No matching DDC/CI monitor found.", kind: .notFound))
        }
        var applied = 0
        var updated = monitors
        for target in targets {
            if await bridge.setContrast(displayID: target.id, percent: clamped) {
                applied += 1
                if let idx = updated.firstIndex(where: { $0.id == target.id }) {
                    let old = updated[idx]
                    updated[idx] = DeskKvmMonitorSnapshot(id: old.id, name: old.name, isPrimary: old.isPrimary, ddcSupported: old.ddcSupported,
                                                          brightness: old.brightness, contrast: clamped, inputCode: old.inputCode, inputName: old.inputName)
                }
            }
        }
        monitors = updated
        return applied > 0
            ? .success("Contrast set to \(clamped)% on \(applied) \(applied == 1 ? "monitor" : "monitors").")
            : .failure(AutomationError("No connected monitor accepted the contrast change over DDC/CI.", kind: .invalid))
    }

    func setInput(_ sourceText: String, display: String? = nil) async -> Result<String, AutomationError> {
        guard let code = DdcInputs.parse(sourceText) else {
            return .failure(AutomationError("source must be a valid DDC/CI input (for example hdmi1, dp1, usbc, or 0x11).", kind: .validation))
        }
        await refreshIfNeeded()
        let targets = DeskKvmPlanner.resolveMonitors(display, in: monitors).filter(\.ddcSupported)
        guard !targets.isEmpty else {
            return .failure(AutomationError("No matching DDC/CI monitor found.", kind: .notFound))
        }
        let label = DdcInputs.label(code)
        var applied = 0
        var updated = monitors
        for target in targets {
            if await bridge.setInput(displayID: target.id, code: code) {
                applied += 1
                if let idx = updated.firstIndex(where: { $0.id == target.id }) {
                    let old = updated[idx]
                    updated[idx] = DeskKvmMonitorSnapshot(id: old.id, name: old.name, isPrimary: old.isPrimary, ddcSupported: old.ddcSupported,
                                                          brightness: old.brightness, contrast: old.contrast, inputCode: code, inputName: label)
                }
            }
        }
        monitors = updated
        return applied > 0
            ? .success("Switched \(applied) \(applied == 1 ? "monitor" : "monitors") to \(label).")
            : .failure(AutomationError("No connected monitor accepted switching to \(label) over DDC/CI.", kind: .invalid))
    }

    func switchHost(channel: Int, deviceKind: String? = nil) async -> Result<String, AutomationError> {
        let allowed = store?.config.deskKvm.allowHostSwitch ?? false
        guard allowed else {
            return .failure(AutomationError("Easy-Switch host switching is turned off in Desk KVM settings.", kind: .validation))
        }
        guard let logitech else {
            return .failure(AutomationError("No Logitech Easy-Switch device is connected.", kind: .notFound))
        }
        return await logitech.switchEasySwitchHost(to: channel, deviceKind: deviceKind, allowed: allowed)
    }

    func runPreset(_ query: String) async -> Result<String, AutomationError> {
        let settings = store?.config.deskKvm ?? DeskKvmSettings()
        guard let preset = DeskKvmNames.find(query, in: settings.presets) else {
            return .failure(AutomationError("No Desk KVM preset matched \"\(query)\".", kind: .notFound))
        }
        if !preset.monitors.isEmpty { await refreshIfNeeded() }
        let plan = DeskKvmPlanner.plan(preset: preset, monitors: monitors, allowHostSwitch: settings.allowHostSwitch)
        var done = 0
        var notes = plan.warnings
        for step in plan.steps {
            switch step.kind {
            case .brightness:
                if let id = step.displayID, await bridge.setBrightness(displayID: id, percent: step.value) {
                    done += 1
                } else {
                    notes.append("Could not set brightness on \(step.displayName ?? "monitor").")
                }
            case .contrast:
                if let id = step.displayID, await bridge.setContrast(displayID: id, percent: step.value) {
                    done += 1
                } else {
                    notes.append("Could not set contrast on \(step.displayName ?? "monitor").")
                }
            case .input:
                if let id = step.displayID, await bridge.setInput(displayID: id, code: step.value) {
                    done += 1
                } else {
                    notes.append("Could not switch input on \(step.displayName ?? "monitor").")
                }
            case .easySwitch:
                switch await switchHost(channel: step.value, deviceKind: step.deviceKind) {
                case .success: done += 1
                case .failure(let err): notes.append(err.message)
                }
            }
        }
        guard done > 0 else {
            let msg = notes.isEmpty ? "No actions ran for this preset." : notes.joined(separator: " ")
            return .failure(AutomationError(msg, kind: .invalid))
        }
        lastPresetID = preset.id
        lastPresetName = preset.name
        let summary = notes.isEmpty ? "Ran \(preset.name)" : "Ran \(preset.name) (\(done) applied; \(notes.joined(separator: " ")))"
        return .success(summary)
    }
}
