import AppKit
import IOKit.ps
import RemapperCore

/// Keep Awake: stops the Mac sleeping (and, unless told otherwise, the screen saver starting) by running Apple's own `/usr/bin/caffeinate`
/// tool. It can run for a set time, until a clock time, while another app is open, until it is turned off, or by weekly schedule.
/// It ends when Perch quits (`caffeinate -w`), so a crash never leaves the Mac held awake. Whether it is on is not saved.
final class KeepAwakeService: ObservableObject {
    static let shared = KeepAwakeService()

    @Published private(set) var isOn = false
    /// When the timer ends, or nil for until it is turned off (or the app closes).
    @Published private(set) var endsAt: Date?
    /// What is keeping it on, in words ("while Keynote is open", "weekday schedule"), or nil for a plain start.
    @Published private(set) var reason: String?

    private enum Why { case manual, app(String), schedule }

    /// `manual`, `app` or `schedule`, for the automation API.
    var modeWord: String { switch why { case .manual: return "manual"; case .app: return "app"; case .schedule: return "schedule" } }

    private var settings = KeepAwakeSettings()
    private var process: Process?
    private var batteryTimer: Timer?
    private var scheduleTimer: Timer?
    private var why = Why.manual
    /// A schedule window the user turned off by hand stays off until that window ends.
    private var suppressedUntil: Date?
    private var didStartOnLaunch = false

    private init() {}

    // MARK: Settings

    func apply(_ s: KeepAwakeSettings) {
        settings = s.clamped
        GlobalHotKey.keepAwake.register(keyCode: settings.toggleKeyCode, modifiers: settings.toggleModifiers)
        if scheduleTimer == nil {
            scheduleTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.checkSchedules() }
        }
        if !didStartOnLaunch {
            didStartOnLaunch = true
            if restoreAfterRestart() { return }
            if settings.startOnLaunch { turnOn(); return }
        }
        if isOn, case .schedule = why, KeepAwakeSchedules.activeWindowEnd(settings.schedules) == nil { turnOff() }
        else if isOn { restartForSettingsChange() }     // the screen saver rule changed: the running tool has the old flags
        checkSchedules()
    }

    // MARK: Turning it on and off

    /// Turn it on for a number of minutes, or for the usual time when `minutes` is nil and there is one, or until turned off.
    func turnOn(minutes: Int? = nil) {
        let length = minutes ?? settings.defaultMinutes
        start(seconds: length.map { $0 * 60 }, waitFor: nil, why: .manual, reason: nil)
        Log.info("keep awake on (\(length.map { "\($0) min" } ?? "until turned off"))")
    }

    /// Turn it on until a clock time. Returns false if that time has already passed.
    @discardableResult
    func turnOn(until date: Date) -> Bool {
        let seconds = Int(date.timeIntervalSinceNow.rounded(.up))
        guard seconds > 0 else { return false }
        start(seconds: seconds, waitFor: nil, why: .manual, reason: nil)
        Log.info("keep awake on until \(date)")
        return true
    }

    /// Turn it on for as long as another app is open.
    func turnOn(whileOpen app: NSRunningApplication) {
        let name = app.localizedName ?? "that app"
        start(seconds: nil, waitFor: app.processIdentifier, why: .app(name), reason: "while \(name) is open")
        Log.info("keep awake on while \(name) is open")
    }

    func turnOff() {
        guard isOn else { return }
        // Turning it off by hand in the middle of a schedule window leaves that window off.
        if let end = KeepAwakeSchedules.activeWindowEnd(settings.schedules) { suppressedUntil = end }
        stop()
        clearRecord()
        Log.info("keep awake off")
    }

    func toggle() { isOn ? turnOff() : turnOn() }

    // MARK: Scenes

    /// How it is on now, for a scene to put back later; nil when it is off.
    var sceneSession: SceneKeepAwakeSession? {
        guard isOn else { return nil }
        switch why {
        case .schedule: return .schedule
        case .app(let name): return .whileOpen(name)
        case .manual: return endsAt.map(SceneKeepAwakeSession.until) ?? .untilOff
        }
    }

    /// A scene putting Keep Awake back to off. Not turnOff(): that would hold a running schedule window off.
    func endForScene(startSchedules: Bool = true) {
        if isOn { stop(); clearRecord() }
        if startSchedules { checkSchedules() }
    }

    /// Put back a session a scene replaced. A time that has passed, or an app that has closed, leaves it off.
    func restore(_ session: SceneKeepAwakeSession) {
        switch session {
        case .untilOff:
            start(seconds: nil, waitFor: nil, why: .manual, reason: nil)     // not turnOn(): that would use the default length
            return
        case .until(let date):
            if turnOn(until: date) { return }
        case .whileOpen(let name):
            if let app = Self.openApps().first(where: { $0.localizedName == name }) { turnOn(whileOpen: app); return }
        case .schedule:
            suppressedUntil = nil
        }
        endForScene()
    }

    /// Called as Perch quits.
    func shutdown() { touchRecord(); stop() }

    // MARK: The caffeinate tool

    private func start(seconds: Int?, waitFor pid: Int32?, why: Why, reason: String?) {
        stopTool()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        p.arguments = CaffeinateCommand.arguments(allowScreenSaver: settings.allowScreenSaver, seconds: seconds, waitForPID: pid ?? ProcessInfo.processInfo.processIdentifier)
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self, weak p] _ in
            DispatchQueue.main.async { if let self, let p, self.process === p { self.finished() } }     // timer ran out, the app closed, or it was killed
        }
        do { try p.run() } catch {
            Log.info("keep awake could not run caffeinate: \(error.localizedDescription)")
            return
        }
        process = p
        self.why = why
        self.reason = reason
        endsAt = seconds.map { Date().addingTimeInterval(Double($0)) }
        isOn = true
        writeRecord()
        batteryTimer?.invalidate()
        batteryTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.checkBattery() }
        checkBattery()
    }

    /// Stop the tool Perch started, and nothing else (another `caffeinate` someone started is left alone).
    private func stopTool() {
        guard let p = process else { return }
        process = nil
        if p.isRunning { p.terminate() }
    }

    private func stop() {
        stopTool()
        resetState()
    }

    private func finished() {
        process = nil
        resetState()
        clearRecord()
        Log.info("keep awake finished")
    }

    private func resetState() {
        isOn = false; endsAt = nil; reason = nil; why = .manual
        batteryTimer?.invalidate(); batteryTimer = nil
    }

    private func restartForSettingsChange() {
        guard isOn else { return }
        let seconds = endsAt.map { max(Int($0.timeIntervalSinceNow.rounded(.up)), 1) }
        let wait = process.flatMap { _ in appPID }
        start(seconds: seconds, waitFor: wait, why: why, reason: reason)
    }

    /// The app being waited for, when that is what it is on for.
    private var appPID: Int32? {
        guard case .app(let name) = why else { return nil }
        return NSWorkspace.shared.runningApplications.first { $0.localizedName == name && $0.activationPolicy == .regular }?.processIdentifier
    }

    // MARK: Surviving a restart

    private static let recordKey = "keepAwakeRecord"
    private var record: KeepAwakeRecord?

    /// Write down that Keep Awake is on, so a quick restart (an update, a crash) can put it back. A schedule is not written down.
    private func writeRecord() {
        if case .schedule = why { clearRecord(); return }
        var app: String?
        if case .app(let name) = why { app = name }
        record = KeepAwakeRecord(app: app, endsAt: endsAt, lastSeen: Date())
        saveRecord()
    }

    /// Say Perch is still here with it on (called every few seconds, and as Perch quits).
    private func touchRecord() {
        guard isOn, var r = record else { return }
        r.lastSeen = Date()
        record = r
        saveRecord()
    }

    private func saveRecord() {
        if let record, let data = try? JSONEncoder().encode(record) { UserDefaults.standard.set(data, forKey: Self.recordKey) }
    }

    private func clearRecord() {
        record = nil
        UserDefaults.standard.removeObject(forKey: Self.recordKey)
    }

    /// At launch: put Keep Awake back if Perch was running with it on a few minutes ago. Returns whether it did.
    private func restoreAfterRestart() -> Bool {
        let saved = UserDefaults.standard.data(forKey: Self.recordKey).flatMap { try? JSONDecoder().decode(KeepAwakeRecord.self, from: $0) }
        guard let plan = KeepAwakeRestore.plan(saved) else { clearRecord(); return false }
        switch plan {
        case .manual(let seconds):
            start(seconds: seconds, waitFor: nil, why: .manual, reason: nil)
        case .app(let name):
            guard let app = Self.openApps().first(where: { $0.localizedName == name }) else { clearRecord(); return false }
            start(seconds: nil, waitFor: app.processIdentifier, why: .app(name), reason: "while \(name) is open")
        }
        guard isOn else { return false }
        Log.info("keep awake restored after a restart (\(statusText()))")
        let how = statusText()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { NotificationCenter.default.post(name: .perchKeepAwakeRestored, object: how) }     // once the app is up to show it
        return true
    }

    // MARK: Schedules and the battery

    private func checkSchedules() {
        let now = Date()
        if let until = suppressedUntil, now >= until { suppressedUntil = nil }
        guard !isOn, suppressedUntil == nil, let end = KeepAwakeSchedules.activeWindowEnd(settings.schedules, now: now) else { return }
        let battery = Self.battery()
        if KeepAwakeRules.shouldStopForBattery(settings: settings, batteryPercent: battery.percent, charging: battery.charging) { return }
        let seconds = Int(end.timeIntervalSince(now).rounded(.up))
        guard seconds > 0 else { return }
        start(seconds: seconds, waitFor: nil, why: .schedule, reason: "by schedule")
        Log.info("keep awake on by schedule until \(end)")
    }

    private func checkBattery() {
        guard isOn else { return }
        touchRecord()
        let battery = Self.battery()
        guard KeepAwakeRules.shouldStopForBattery(settings: settings, batteryPercent: battery.percent, charging: battery.charging) else { return }
        turnOff()
        NotificationCenter.default.post(name: .perchKeepAwakeStopped, object: "the battery is low")
    }

    /// The battery level and whether the Mac is on the charger; a nil level for a Mac with no battery.
    static func battery() -> (percent: Int?, charging: Bool) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return (nil, true) }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            let capacity = d[kIOPSCurrentCapacityKey] as? Int
            let onCharger = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            return (capacity, onCharger)
        }
        return (nil, true)
    }

    // MARK: Words for the menu and the page

    /// "Until 5:00 pm" style status: why it is on and how long is left.
    func statusText(now: Date = Date()) -> String {
        var parts: [String] = []
        if let reason { parts.append(reason) }
        if let end = endsAt {
            let left = max(Int(end.timeIntervalSince(now).rounded(.up)), 0)
            let time = end.formatted(date: .omitted, time: .shortened)
            let day = Calendar.current.isDateInToday(end) ? "" : (Calendar.current.isDateInTomorrow(end) ? "tomorrow " : end.formatted(.dateTime.weekday(.abbreviated)) + " ")
            parts.append("until \(day)\(time), \(KeepAwakeSettings.countdown(seconds: left)) left")
        } else if reason == nil {
            parts.append("until you turn it off")
        }
        return parts.joined(separator: ", ")
    }

    /// Apps that can be waited for: the ones with a Dock icon, except Perch.
    static func openApps() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && $0.localizedName != nil }
            .sorted { ($0.localizedName ?? "").localizedCaseInsensitiveCompare($1.localizedName ?? "") == .orderedAscending }
    }
}

extension Notification.Name {
    /// Keep Awake turned itself off (the object is the reason, in words), so the app can say so.
    static let perchKeepAwakeStopped = Notification.Name("PerchKeepAwakeStopped")
    /// Keep Awake came back after a quick restart of Perch (the object is how it is on, in words).
    static let perchKeepAwakeRestored = Notification.Name("PerchKeepAwakeRestored")
}

/// Asking for a clock time, shared by the menu and the settings page.
enum KeepAwakePrompt {
    /// Ask "until when?" and turn Keep Awake on until then. Returns a message to show, or nil if cancelled.
    @MainActor static func askUntil() -> String? {
        // A Material dialog in its own panel (`MaterialAlert`), with the time field focused. Asked again, with the field's own error, until it is a time or cancelled.
        let field = MaterialAlertField(label: "Until", placeholder: "5pm")
        let question = MaterialDialogSpec.confirmation("Keep the Mac awake until when?",
                                                       message: "Type a time such as 5pm, 5:30 pm or 17:30. If it has already passed today it means tomorrow.",
                                                       confirmTitle: "Keep Awake") {}
        while MaterialAlert.run(question, field: field) {
            if let date = KeepAwakeSchedules.parseTime(field.text), KeepAwakeService.shared.turnOn(until: date) {
                return "Keep Awake on until \(date.formatted(date: .omitted, time: .shortened))"
            }
            field.error = "That is not a time Perch understands. Try 5pm, 5:30 pm or 17:30."
        }
        return nil
    }
}
