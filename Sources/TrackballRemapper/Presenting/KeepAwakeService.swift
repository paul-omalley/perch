import AppKit
import IOKit.pwr_mgt
import IOKit.ps
import RemapperCore

/// Keep Awake: stops the Mac sleeping (and, unless told otherwise, the screen saver starting) for a set time or until turned off. It holds a power
/// assertion, the same thing `caffeinate` does, and lets go of it when the screen is locked or the battery runs low if those settings say so.
/// Whether it is on is not saved: Perch never starts with the Mac held awake.
final class KeepAwakeService: ObservableObject {
    static let shared = KeepAwakeService()

    @Published private(set) var isOn = false
    /// When the timer ends, or nil for until it is turned off.
    @Published private(set) var endsAt: Date?
    /// Why it is on but not holding the Mac awake right now ("the screen is locked", "the battery is low"), or nil.
    @Published private(set) var pausedFor: String?

    private var settings = KeepAwakeSettings()
    private var assertion: IOPMAssertionID = 0
    private var holding = false
    private var endTimer: Timer?
    private var batteryTimer: Timer?
    private var locked = false
    private var observers: [NSObjectProtocol] = []

    private init() {
        let center = DistributedNotificationCenter.default()
        observers.append(center.addObserver(forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in self?.locked = true; self?.update() })
        observers.append(center.addObserver(forName: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in self?.locked = false; self?.update() })
    }

    func apply(_ s: KeepAwakeSettings) {
        settings = s.clamped
        GlobalHotKey.keepAwake.register(keyCode: settings.toggleKeyCode, modifiers: settings.toggleModifiers)
        if isOn { update() }                         // a change to the screen saver rule takes effect now
    }

    // MARK: Turning it on and off

    /// Turn it on for a number of minutes, or for the usual time when `minutes` is nil and there is one, or until turned off.
    func turnOn(minutes: Int? = nil) {
        let length = minutes ?? settings.defaultMinutes
        endTimer?.invalidate()
        endsAt = length.map { Date().addingTimeInterval(Double($0) * 60) }
        if let endsAt {
            endTimer = Timer.scheduledTimer(withTimeInterval: max(endsAt.timeIntervalSinceNow, 1), repeats: false) { [weak self] _ in self?.turnOff() }
        }
        isOn = true
        batteryTimer?.invalidate()
        batteryTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.update() }
        update()
        Log.info("keep awake on (\(length.map { "\($0) min" } ?? "until turned off"))")
    }

    func turnOff() {
        guard isOn else { return }
        isOn = false; endsAt = nil; pausedFor = nil
        endTimer?.invalidate(); endTimer = nil
        batteryTimer?.invalidate(); batteryTimer = nil
        release()
        Log.info("keep awake off")
    }

    func toggle() { isOn ? turnOff() : turnOn() }

    // MARK: The assertion

    /// Hold or let go according to the rules: on a locked screen or a low battery it lets go.
    private func update() {
        guard isOn else { return }
        let battery = Self.battery()
        if KeepAwakeRules.shouldStopForBattery(settings: settings, batteryPercent: battery.percent, charging: battery.charging) {
            turnOff()
            NotificationCenter.default.post(name: .perchKeepAwakeStopped, object: "the battery is low")
            return
        }
        let hold = KeepAwakeRules.shouldHold(settings: settings, locked: locked, batteryPercent: battery.percent, charging: battery.charging)
        pausedFor = hold ? nil : (locked ? "the screen is locked" : "the battery is low")
        hold ? acquire() : release()
    }

    private func acquire() {
        // Letting the screen saver run still keeps the Mac itself awake; otherwise the display is kept awake too, which stops the saver.
        let type = settings.allowScreenSaver ? kIOPMAssertPreventUserIdleSystemSleep : kIOPMAssertionTypePreventUserIdleDisplaySleep as String
        if holding, currentType == type { return }
        release()
        var id: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Perch is keeping the Mac awake" as CFString, &id)
        if result == kIOReturnSuccess { assertion = id; holding = true; currentType = type }
        else { Log.info("keep awake could not hold the Mac awake (\(result))") }
    }

    private var currentType = ""

    private func release() {
        if holding { IOPMAssertionRelease(assertion) }
        holding = false; assertion = 0; currentType = ""
    }

    // MARK: The battery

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
}

extension Notification.Name {
    /// Keep Awake turned itself off (the object is the reason, in words), so the app can say so.
    static let perchKeepAwakeStopped = Notification.Name("PerchKeepAwakeStopped")
}
