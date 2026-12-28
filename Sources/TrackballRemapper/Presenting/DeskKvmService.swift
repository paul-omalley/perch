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
    private var hasRead = false
    private var refreshTask: Task<Void, Never>?
    private var settleTask: Task<Void, Never>?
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
        guard hasRead || refreshTask != nil else { return }     // never read: the first command reads it
        // A monitor that has just come back often does not answer DDC yet: read after a moment, and once more later.
        settleTask?.cancel()
        settleTask = Task {
            for seconds in [2, 6] {
                try? await Task.sleep(for: .seconds(seconds))
                if Task.isCancelled { return }
                await refreshMonitors()
            }
        }
    }

    private func refreshIfNeeded() async {
        if monitors.isEmpty || stale || refreshTask != nil { await refreshMonitors() }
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
                monitors = Self.withHDR(await bridge.readMonitors())
            } while stale      // the displays changed again while reading
            hasRead = true
            isRefreshing = false
            refreshTask = nil
        }
        refreshTask = task
        await task.value
    }

    /// The DDC service has no display id, so HDR is matched by name; left unknown when screens of one name disagree.
    /// An external display offers headroom above standard range only while HDR is on.
    private static func withHDR(_ monitors: [DeskKvmMonitorSnapshot]) -> [DeskKvmMonitorSnapshot] {
        monitors.map { monitor in
            let states = Set(NSScreen.screens.filter { $0.localizedName.replacingOccurrences(of: #" \(\d+\)$"#, with: "", options: .regularExpression) == monitor.name }.map { $0.maximumPotentialExtendedDynamicRangeColorComponentValue > 1 })
            var copy = monitor
            copy.hdr = states.count == 1 ? states.first : nil
            return copy
        }
    }

    /// Writes are awaited, so the list may have been re-read meanwhile: change only that monitor, in the list as it is now.
    private func update(_ id: String, _ change: (DeskKvmMonitorSnapshot) -> DeskKvmMonitorSnapshot) {
        if let idx = monitors.firstIndex(where: { $0.id == id }) { monitors[idx] = change(monitors[idx]) }
    }

    func setBrightness(_ value: Int, display: String? = nil) async -> Result<String, AutomationError> {
        await refreshIfNeeded()
        let clamped = DdcInputs.clampPercent(value)
        let targets = DeskKvmPlanner.resolveMonitors(display, in: monitors).filter(\.ddcSupported)
        guard !targets.isEmpty else {
            return .failure(AutomationError("No matching DDC/CI monitor found.", kind: .notFound))
        }
        var applied = 0
        var ignored: [String] = []
        for target in targets {
            let result = await bridge.setPercentChecked(displayID: target.id, vcp: DdcVcp.brightness, percent: clamped)
            guard result.sent else { continue }
            if result.took { applied += 1 } else { ignored.append(target.ignoredMessage("brightness")) }
            let now = result.actual
            update(target.id) { old in
                DeskKvmMonitorSnapshot(id: old.id, name: old.name, isPrimary: old.isPrimary, ddcSupported: old.ddcSupported,
                                       brightness: now, contrast: old.contrast, inputCode: old.inputCode, inputName: old.inputName, hdr: old.hdr)
            }
        }
        return applied > 0
            ? .success("Brightness set to \(clamped)% on \(applied) \(applied == 1 ? "monitor" : "monitors").\(ignored.map { " " + $0 }.joined())")
            : .failure(AutomationError(ignored.isEmpty ? "No connected monitor accepted the brightness change over DDC/CI." : ignored.joined(separator: " "), kind: .invalid))
    }

    func setContrast(_ value: Int, display: String? = nil) async -> Result<String, AutomationError> {
        await refreshIfNeeded()
        let clamped = DdcInputs.clampPercent(value)
        let targets = DeskKvmPlanner.resolveMonitors(display, in: monitors).filter(\.ddcSupported)
        guard !targets.isEmpty else {
            return .failure(AutomationError("No matching DDC/CI monitor found.", kind: .notFound))
        }
        var applied = 0
        var ignored: [String] = []
        for target in targets {
            let result = await bridge.setPercentChecked(displayID: target.id, vcp: DdcVcp.contrast, percent: clamped)
            guard result.sent else { continue }
            if result.took { applied += 1 } else { ignored.append(target.ignoredMessage("contrast")) }
            let now = result.actual
            update(target.id) { old in
                DeskKvmMonitorSnapshot(id: old.id, name: old.name, isPrimary: old.isPrimary, ddcSupported: old.ddcSupported,
                                       brightness: old.brightness, contrast: now, inputCode: old.inputCode, inputName: old.inputName, hdr: old.hdr)
            }
        }
        return applied > 0
            ? .success("Contrast set to \(clamped)% on \(applied) \(applied == 1 ? "monitor" : "monitors").\(ignored.map { " " + $0 }.joined())")
            : .failure(AutomationError(ignored.isEmpty ? "No connected monitor accepted the contrast change over DDC/CI." : ignored.joined(separator: " "), kind: .invalid))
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
        for target in targets {
            if await bridge.setInput(displayID: target.id, code: code) {
                applied += 1
                update(target.id) { old in
                    DeskKvmMonitorSnapshot(id: old.id, name: old.name, isPrimary: old.isPrimary, ddcSupported: old.ddcSupported,
                                           brightness: old.brightness, contrast: old.contrast, inputCode: code, inputName: label, hdr: old.hdr)
                }
            }
        }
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
                var ok = false
                if let id = step.displayID {
                    let result = await bridge.setPercentChecked(displayID: id, vcp: DdcVcp.brightness, percent: step.value)
                    ok = result.sent && result.took
                }
                if ok {
                    done += 1
                } else if let locked = monitors.first(where: { $0.id == step.displayID && $0.hdr == true }) {
                    notes.append(locked.ignoredMessage("brightness"))
                } else {
                    notes.append("Could not set brightness on \(step.displayName ?? "monitor").")
                }
            case .contrast:
                var ok = false
                if let id = step.displayID {
                    let result = await bridge.setPercentChecked(displayID: id, vcp: DdcVcp.contrast, percent: step.value)
                    ok = result.sent && result.took
                }
                if ok {
                    done += 1
                } else if let locked = monitors.first(where: { $0.id == step.displayID && $0.hdr == true }) {
                    notes.append(locked.ignoredMessage("contrast"))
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
