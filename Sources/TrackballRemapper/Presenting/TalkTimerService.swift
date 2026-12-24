import AppKit
import Combine
import Foundation
import QuartzCore
import RemapperCore

/// Runs the Talk Timer countdown on the main thread, fires haptic pacing cues on compatible Logitech devices, manages the
/// optional screen-share-excluded floating pill, and handles opt-in bidirectional sync with the Teleprompter.
@MainActor
final class TalkTimerService: ObservableObject {
    static let shared = TalkTimerService()

    @Published private(set) var status: TalkTimerStatus = .idle

    private weak var store: SettingsStore?
    private var playHaptic: (Int, DeviceKind?) -> Void = { _, _ in }
    private var hasHapticsProvider: (DeviceKind?) -> Bool = { _ in false }
    private var flash: (String) -> Void = { _ in }

    private let engine = TalkTimerEngine()
    private var settings = TalkTimerSettings()
    private var timer: Timer?
    private var panel: TalkTimerPanel?
    private var syncingTeleprompter = false
    private var screenObserver: NSObjectProtocol?

    private init() {}

    private var now: Double { CACurrentMediaTime() }

    func attach(
        store: SettingsStore,
        playHaptic: @escaping (Int, DeviceKind?) -> Void,
        hasHaptics: @escaping (DeviceKind?) -> Bool,
        flash: @escaping (String) -> Void
    ) {
        self.store = store
        self.playHaptic = playHaptic
        self.hasHapticsProvider = hasHaptics
        self.flash = flash
        settings = store.config.talkTimer.normalized()
        TeleprompterService.shared.onRunningChanged = { [weak self] running, stopAsked in
            MainActor.assumeIsolated {
                self?.handleTeleprompterRunningChanged(running, stopAsked: stopAsked)
            }
        }
        if screenObserver == nil {
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.ensureOnScreen()
                }
            }
        }
    }

    func hasHapticHardware() -> Bool {
        guard settings.hapticTarget != .off else { return false }
        return hasHapticsProvider(TalkTimerEngine.deviceKind(for: settings.hapticTarget))
    }

    func testHaptic(_ waveform: Int) {
        guard settings.hapticTarget != .off else { return }
        let kind = TalkTimerEngine.deviceKind(for: settings.hapticTarget)
        let clamped = min(max(waveform, TalkTimerSettings.minWaveform), TalkTimerSettings.maxWaveform)
        playHaptic(clamped, kind)
    }

    func applySettings() {
        let next = (store?.config.talkTimer ?? settings).normalized()
        let posChanged = next.pillPosition != settings.pillPosition
        settings = next
        status = engine.status(settings: settings, now: now)
        if engine.isActive {
            if settings.showPill {
                ensurePanel()
                panel?.apply(settings, positionChanged: posChanged)
                panel?.update(status)
                panel?.present()
            } else {
                panel?.orderOut(nil)
            }
        } else {
            panel?.orderOut(nil)
        }
    }

    @discardableResult
    func start(minutes: Int? = nil) -> Result<String, AutomationError> {
        if let m = minutes, m < TalkTimerSettings.minDurationMinutes || m > TalkTimerSettings.maxDurationMinutes {
            return .failure(AutomationError("minutes is from \(TalkTimerSettings.minDurationMinutes) to \(TalkTimerSettings.maxDurationMinutes).", kind: .invalid))
        }
        let chosen = minutes ?? settings.durationMinutes
        engine.start(minutes: chosen, settings: settings, now: now)
        startTimerIfNeeded()
        status = engine.status(settings: settings, now: now)
        showPillIfEnabled(resetPosition: true)
        syncTeleprompter(running: true)
        return .success("Talk timer started for \(chosen) min")
    }

    @discardableResult
    func stop() -> String {
        guard engine.isActive else { return "Talk timer is already off" }
        engine.stop()
        timer?.invalidate()
        timer = nil
        status = .idle
        panel?.orderOut(nil)
        panel?.resetCustomPosition()
        syncTeleprompter(running: false)
        return "Talk timer stopped"
    }

    @discardableResult
    func pause() -> String {
        guard engine.phase == .running else {
            return engine.phase == .paused ? "Talk timer is already paused" : "Talk timer is not running"
        }
        _ = engine.pause(now: now)
        status = engine.status(settings: settings, now: now)
        panel?.update(status)
        syncTeleprompter(running: false)
        return "Talk timer paused"
    }

    @discardableResult
    func resume() -> String {
        guard engine.phase == .paused else {
            return engine.phase == .running ? "Talk timer is already running" : "Talk timer is not paused"
        }
        _ = engine.resume(now: now)
        startTimerIfNeeded()
        status = engine.status(settings: settings, now: now)
        showPillIfEnabled(resetPosition: false)
        syncTeleprompter(running: true)
        return "Talk timer resumed"
    }

    @discardableResult
    func toggle(minutes: Int? = nil) -> Result<String, AutomationError> {
        if engine.isActive {
            return .success(stop())
        }
        return start(minutes: minutes)
    }

    @discardableResult
    func adjust(minutes: Int) -> Result<String, AutomationError> {
        guard minutes != 0 && minutes >= -60 && minutes <= 60 else {
            return .failure(AutomationError("minutes is from -60 to 60 (non-zero).", kind: .invalid))
        }
        guard engine.isActive else {
            return .failure(AutomationError("Talk timer is not active.", kind: .invalid))
        }
        guard engine.adjust(minutes: minutes, settings: settings, now: now) else {
            return .failure(AutomationError("Cannot adjust the talk timer right now.", kind: .invalid))
        }
        if engine.phase == .running { startTimerIfNeeded() }
        status = engine.status(settings: settings, now: now)
        showPillIfEnabled(resetPosition: false)
        let sign = minutes > 0 ? "+" : ""
        return .success("Talk timer adjusted by \(sign)\(minutes) min")
    }

    func ensureOnScreen() {
        panel?.ensureOnScreen()
    }

    func shutdown() {
        timer?.invalidate()
        timer = nil
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        panel?.orderOut(nil)
        panel = nil
    }

    private func startTimerIfNeeded() {
        guard timer == nil else { return }
        let t = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tick()
            }
        }
        timer = t
    }

    private func tick() {
        guard engine.isActive else {
            timer?.invalidate()
            timer = nil
            return
        }
        let timestamp = now
        let cues = engine.tick(settings: settings, now: timestamp)
        for cue in cues {
            if settings.hapticTarget != .off {
                playHaptic(cue.waveform, cue.deviceKind)
            }
            if !settings.showPill {
                flash("Talk timer: \(cue.label)")
            }
        }
        status = engine.status(settings: settings, now: timestamp)
        if let panel, panel.isVisible {
            panel.update(status)
        }
    }

    private func handleTeleprompterRunningChanged(_ running: Bool, stopAsked: Bool) {
        guard settings.syncWithTeleprompter, !syncingTeleprompter else { return }
        syncingTeleprompter = true
        defer { syncingTeleprompter = false }
        if running {
            if engine.phase == .idle {
                engine.start(minutes: settings.durationMinutes, settings: settings, now: now)
                startTimerIfNeeded()
                status = engine.status(settings: settings, now: now)
                showPillIfEnabled(resetPosition: true)
            } else if engine.phase == .paused {
                _ = engine.resume(now: now)
                startTimerIfNeeded()
                status = engine.status(settings: settings, now: now)
                showPillIfEnabled(resetPosition: false)
            }
        } else if stopAsked && engine.phase == .running {
            _ = engine.pause(now: now)
            status = engine.status(settings: settings, now: now)
            panel?.update(status)
        }
    }

    private func syncTeleprompter(running: Bool) {
        guard settings.syncWithTeleprompter, !syncingTeleprompter else { return }
        syncingTeleprompter = true
        defer { syncingTeleprompter = false }
        let tp = TeleprompterService.shared
        if running {
            if tp.hasScript && !tp.isRunning { tp.play() }
        } else {
            if tp.isRunning { tp.pause() }
        }
    }

    private func ensurePanel() {
        if panel != nil { return }
        let p = TalkTimerPanel(settings: settings)
        p.onPauseResume = { [weak self] in
            guard let self else { return }
            if self.engine.phase == .running { _ = self.pause() }
            else if self.engine.phase == .paused { _ = self.resume() }
        }
        p.onPlusOne = { [weak self] in
            _ = self?.adjust(minutes: 1)
        }
        p.onStop = { [weak self] in
            _ = self?.stop()
        }
        panel = p
    }

    private func showPillIfEnabled(resetPosition: Bool) {
        guard settings.showPill else {
            panel?.orderOut(nil)
            return
        }
        ensurePanel()
        if resetPosition { panel?.resetCustomPosition() }
        panel?.apply(settings, positionChanged: resetPosition)
        panel?.update(status)
        panel?.present()
    }
}
