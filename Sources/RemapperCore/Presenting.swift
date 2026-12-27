import Foundation

// The presenting tools: Keep Awake, Hide Desktop, Focus Dim and Mirror. Their look and behaviour are settings (synced); whether each one is
// ON right now is not saved, so Perch never starts with a hidden desktop or a dimmed screen you forgot about.

// MARK: - Keep Awake

public struct KeepAwakeSettings: Codable, Equatable, Sendable {
    /// How long Keep Awake stays on when it is turned on without a time: minutes, or nil for until it is turned off.
    public var defaultMinutes: Int?
    /// Let the display sleep and the screen saver start (the Mac itself stays awake). Off keeps the screen awake too.
    public var allowScreenSaver: Bool
    /// Let the Mac sleep while the screen is locked.
    public var lockScreenAllowsSleep: Bool
    /// Turn Keep Awake off when the battery gets low (and the Mac is not on the charger).
    public var stopOnLowBattery: Bool
    /// The battery percentage that counts as low.
    public var lowBatteryPercent: Int
    public var toggleKeyCode: Int?
    public var toggleModifiers: [String]
    /// Turn Keep Awake on (for the usual time) when Perch starts.
    public var startOnLaunch: Bool
    /// Weekly windows in which Keep Awake turns itself on and off. A manual turn-off pauses the window that is running.
    public var schedules: [KeepAwakeSchedule]

    public init(defaultMinutes: Int? = nil, allowScreenSaver: Bool = false, lockScreenAllowsSleep: Bool = true, stopOnLowBattery: Bool = true,
                lowBatteryPercent: Int = 20, toggleKeyCode: Int? = nil, toggleModifiers: [String] = [], startOnLaunch: Bool = false,
                schedules: [KeepAwakeSchedule] = []) {
        self.defaultMinutes = defaultMinutes; self.allowScreenSaver = allowScreenSaver; self.lockScreenAllowsSleep = lockScreenAllowsSleep
        self.stopOnLowBattery = stopOnLowBattery; self.lowBatteryPercent = lowBatteryPercent
        self.toggleKeyCode = toggleKeyCode; self.toggleModifiers = toggleModifiers
        self.startOnLaunch = startOnLaunch; self.schedules = schedules
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = KeepAwakeSettings()
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        defaultMinutes = (try? c.decodeIfPresent(Int.self, forKey: .defaultMinutes)) ?? nil
        allowScreenSaver = get(.allowScreenSaver, d.allowScreenSaver); lockScreenAllowsSleep = get(.lockScreenAllowsSleep, d.lockScreenAllowsSleep)
        stopOnLowBattery = get(.stopOnLowBattery, d.stopOnLowBattery); lowBatteryPercent = get(.lowBatteryPercent, d.lowBatteryPercent)
        toggleKeyCode = (try? c.decodeIfPresent(Int.self, forKey: .toggleKeyCode)) ?? nil; toggleModifiers = get(.toggleModifiers, d.toggleModifiers)
        startOnLaunch = get(.startOnLaunch, d.startOnLaunch); schedules = get(.schedules, d.schedules)
    }

    public var clamped: KeepAwakeSettings {
        var s = self
        s.lowBatteryPercent = min(max(lowBatteryPercent, 5), 90)
        if let m = defaultMinutes { s.defaultMinutes = min(max(m, 1), 7 * 24 * 60) }
        s.schedules = schedules.filter { $0.isValid }
        return s
    }

    /// The times the menu and the page offer, in minutes.
    public static let durationChoices: [Int] = [15, 30, 60, 120, 240, 480, 720]

    public static func title(minutes: Int?) -> String {
        guard let m = minutes else { return "Until turned off" }
        if m < 60 { return "\(m) minutes" }
        if m % 60 == 0 { return m == 60 ? "1 hour" : "\(m / 60) hours" }
        return "\(m / 60) h \(m % 60) min"
    }

    /// A countdown as the menu shows it: 1:05:09, or 4:30.
    public static func countdown(seconds: Int) -> String {
        let s = max(seconds, 0)
        let h = s / 3600, m = s % 3600 / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }
}

/// The rules for Keep Awake, with no system calls so they are tested.
public enum KeepAwakeRules {
    /// Whether it should keep holding the Mac awake now. `batteryPercent` is nil for a Mac with no battery; `charging` is whether it is on the charger.
    public static func shouldHold(settings: KeepAwakeSettings, locked: Bool, batteryPercent: Int?, charging: Bool) -> Bool {
        if locked && settings.lockScreenAllowsSleep { return false }
        if settings.stopOnLowBattery, let level = batteryPercent, !charging, level <= settings.lowBatteryPercent { return false }
        return true
    }

    /// Whether Keep Awake should switch itself off for good (not just pause): the battery is low and the Mac is not charging.
    public static func shouldStopForBattery(settings: KeepAwakeSettings, batteryPercent: Int?, charging: Bool) -> Bool {
        guard settings.stopOnLowBattery, let level = batteryPercent else { return false }
        return !charging && level <= settings.lowBatteryPercent
    }
}

/// One weekly window for Keep Awake: on these days, from this time to that time (each "HH:mm", 24 hour, the same day).
public struct KeepAwakeSchedule: Codable, Equatable, Sendable {
    /// Lower case day names, "monday" to "sunday".
    public var days: [String]
    public var from: String
    public var to: String
    public var enabled: Bool

    public init(days: [String], from: String, to: String, enabled: Bool = true) {
        self.days = days; self.from = from; self.to = to; self.enabled = enabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        days = (try? c.decodeIfPresent([String].self, forKey: .days)) ?? []
        from = (try? c.decodeIfPresent(String.self, forKey: .from)) ?? "09:00"
        to = (try? c.decodeIfPresent(String.self, forKey: .to)) ?? "17:00"
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
    }

    /// Minutes after midnight for "HH:mm", or nil.
    public static func minutes(_ text: String) -> Int? {
        let parts = text.split(separator: ":")
        guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]), (0...23).contains(h), (0...59).contains(m) else { return nil }
        return h * 60 + m
    }

    public var isValid: Bool {
        guard let a = Self.minutes(from), let b = Self.minutes(to), a < b else { return false }
        return !days.isEmpty && days.allSatisfy { KeepAwakeSchedules.dayNames.contains($0) }
    }

    /// In words: "Weekdays 09:00 to 17:00".
    public var summary: String { "\(KeepAwakeSchedules.describe(days: days)) \(from) to \(to)" }
}

/// Typed times, typed schedules, and the question "is a schedule on now?" for Keep Awake. No system calls, so all of it is tested.
public enum KeepAwakeSchedules {
    public static let dayNames = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]

    /// A typed time ("5pm", "5:30 pm", "17:30", "9") as the next moment that clock time comes round, or nil if it is not a time.
    /// With am or pm, or a 24 hour time ("17:30", "09"), it is the next time that exact time comes; a bare 12 hour time ("5", "9:15") is the next
    /// time either half of the day matches it.
    public static func parseTime(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard let regex = try? NSRegularExpression(pattern: #"^(\d{1,2})(?::(\d\d))? *(am|pm)?$"#),
              let m = regex.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) else { return nil }
        func group(_ i: Int) -> String? { Range(m.range(at: i), in: t).map { String(t[$0]) } }
        guard let hourText = group(1), let inputHour = Int(hourText) else { return nil }
        let ampm = group(3)
        var hour = inputHour
        if ampm == "pm" && inputHour < 12 { hour += 12 }
        if ampm == "am" && inputHour == 12 { hour = 0 }
        let minute = group(2).flatMap { Int($0) } ?? 0
        guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        if ampm != nil, !(1...12).contains(inputHour) { return nil }
        guard var target = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: now) else { return nil }
        let explicit = ampm != nil || hour > 12 || hourText.hasPrefix("0")
        while target <= now { target = calendar.date(byAdding: .hour, value: explicit ? 24 : 12, to: target) ?? target.addingTimeInterval(explicit ? 86400 : 43200) }
        return target
    }

    /// A typed schedule: "Monday to Friday from 09:00 to 17:00", "weekdays 9:00 to 17:30", "every day except Saturday and Sunday from 09:00 to 17:00".
    /// Needs a start and an end time ("H:mm" or "HH:mm"); no days means every day.
    public static func parse(_ text: String) -> KeepAwakeSchedule? {
        let lower = text.lowercased()
        guard let regex = try? NSRegularExpression(pattern: #"(\d{1,2}):(\d{2})"#) else { return nil }
        let times: [String] = regex.matches(in: lower, range: NSRange(lower.startIndex..., in: lower)).compactMap { m in
            guard let h = Range(m.range(at: 1), in: lower), let mi = Range(m.range(at: 2), in: lower) else { return nil }
            return String(format: "%02d:%@", Int(lower[h]) ?? 0, String(lower[mi]))
        }
        guard times.count >= 2 else { return nil }
        var mentioned = dayNames.filter { lower.contains($0) }
        if lower.contains("weekday") { mentioned = Array(dayNames[0..<5]) }
        if lower.contains("weekend") { mentioned = ["saturday", "sunday"] }
        if let a = lower.range(of: " to "), mentioned.count == 2, !lower.contains("except"), !lower.contains("weekend"),
           let first = dayNames.firstIndex(of: mentioned[0]), let second = dayNames.firstIndex(of: mentioned[1]),
           let at = lower.range(of: mentioned[0]), at.lowerBound < a.lowerBound, a.lowerBound < (lower.range(of: mentioned[1])?.lowerBound ?? lower.endIndex), first < second {
            mentioned = Array(dayNames[first...second])            // "monday to friday" is the days in between too
        }
        let days: [String]
        if lower.contains("except") {
            guard !mentioned.isEmpty else { return nil }
            days = dayNames.filter { !mentioned.contains($0) }
        } else {
            days = mentioned.isEmpty ? dayNames : mentioned
        }
        let schedule = KeepAwakeSchedule(days: days, from: times[0], to: times[1])
        return schedule.isValid ? schedule : nil
    }

    /// "Every day", "Weekdays", "Weekends", "Monday, Wednesday" and so on.
    public static func describe(days: [String]) -> String {
        let set = Set(days)
        if set == Set(dayNames) { return "Every day" }
        if set == Set(dayNames[0..<5]) { return "Weekdays" }
        if set == Set(["saturday", "sunday"]) { return "Weekends" }
        return dayNames.filter { set.contains($0) }.map { $0.prefix(1).uppercased() + $0.dropFirst().prefix(2) }.joined(separator: ", ")
    }

    /// The end of the schedule window that covers `now`, or nil when none does. The first matching window wins.
    public static func activeWindowEnd(_ schedules: [KeepAwakeSchedule], now: Date = Date(), calendar: Calendar = .current) -> Date? {
        let weekday = dayNames[(calendar.component(.weekday, from: now) + 5) % 7]
        let minuteNow = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        for s in schedules where s.enabled && s.isValid && s.days.contains(weekday) {
            guard let a = KeepAwakeSchedule.minutes(s.from), let b = KeepAwakeSchedule.minutes(s.to), a <= minuteNow, minuteNow < b else { continue }
            return calendar.date(bySettingHour: b / 60, minute: b % 60, second: 0, of: now)
        }
        return nil
    }
}

/// The command line for the `caffeinate` tool that holds the Mac awake.
public enum CaffeinateCommand {
    /// `-i` keeps the system awake and `-d` keeps the display awake too (so the screen saver does not start). `-t` is a timer in seconds.
    /// `-w` ends it when that process ends: the app being waited for, or Perch itself so a crash never leaves the Mac held awake.
    public static func arguments(allowScreenSaver: Bool, seconds: Int?, waitForPID: Int32?) -> [String] {
        var args = [allowScreenSaver ? "-i" : "-di"]
        if let seconds { args += ["-t", String(max(seconds, 1))] }
        if let waitForPID { args += ["-w", String(waitForPID)] }
        return args
    }
}

// MARK: - Hide Desktop and Focus Dim

/// What Focus Dim leaves bright.
public enum DimMode: String, Codable, Sendable, CaseIterable {
    case activeWindow
    case allWindowsOfActiveApp
    public var title: String { self == .activeWindow ? "The active window" : "All windows of the active app" }
}

/// How Focus Dim treats everything that is not the active window.
public enum DimStyle: String, Codable, Sendable, CaseIterable {
    case dim, blur, dimAndBlur
    public var title: String { switch self { case .dim: return "Dim"; case .blur: return "Blur"; case .dimAndBlur: return "Dim and blur" } }
}

public struct DesktopSettings: Codable, Equatable, Sendable {
    public var dimMode: DimMode
    public var dimStyle: DimStyle
    /// How long a window must have the focus before the dimming follows it, so something that grabs the focus for a split second (a password
    /// or security prompt, a launcher) does not make the screen flash. Seconds, 0 to 1.
    public var dimSettleSeconds: Double
    /// How long the dimming takes to move from one window to the next. Seconds.
    public var dimFadeSeconds: Double
    /// Never follow system prompts and background helpers (security and password prompts, notifications, launchers): the dimming stays where it is.
    public var dimIgnoreSystemPrompts: Bool
    /// How soft the blur is (the blur radius in points) when the style blurs. A small one leaves other windows readable at a glance.
    public var dimBlurRadius: Double
    /// How dark the dimming is, 0.1 to 0.95.
    public var dimStrength: Double
    public var dimColor: RGBA
    /// Fade the dimming in and out as you move between windows.
    public var dimAnimates: Bool
    /// Turn Hide Desktop and Focus Dim back on at the next start, if they were on.
    public var restoreSwitches = true
    public var hideDesktopKeyCode: Int?
    public var hideDesktopModifiers: [String]
    public var dimKeyCode: Int?
    public var dimModifiers: [String]

    public init(dimMode: DimMode = .activeWindow, dimStrength: Double = 0.55, dimColor: RGBA = RGBA(0, 0, 0), dimAnimates: Bool = true,
                hideDesktopKeyCode: Int? = nil, hideDesktopModifiers: [String] = [], dimKeyCode: Int? = nil, dimModifiers: [String] = [],
                dimStyle: DimStyle = .dim, dimSettleSeconds: Double = 0.15, dimFadeSeconds: Double = 0.3, dimIgnoreSystemPrompts: Bool = true, dimBlurRadius: Double = 4) {
        self.dimBlurRadius = dimBlurRadius
        self.dimStyle = dimStyle; self.dimSettleSeconds = dimSettleSeconds; self.dimFadeSeconds = dimFadeSeconds; self.dimIgnoreSystemPrompts = dimIgnoreSystemPrompts
        self.dimMode = dimMode; self.dimStrength = dimStrength; self.dimColor = dimColor; self.dimAnimates = dimAnimates
        self.hideDesktopKeyCode = hideDesktopKeyCode; self.hideDesktopModifiers = hideDesktopModifiers
        self.dimKeyCode = dimKeyCode; self.dimModifiers = dimModifiers
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = DesktopSettings()
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        dimMode = get(.dimMode, d.dimMode); dimStrength = get(.dimStrength, d.dimStrength); dimColor = get(.dimColor, d.dimColor)
        dimAnimates = get(.dimAnimates, d.dimAnimates)
        dimStyle = get(.dimStyle, d.dimStyle); dimSettleSeconds = get(.dimSettleSeconds, d.dimSettleSeconds)
        dimFadeSeconds = get(.dimFadeSeconds, d.dimFadeSeconds); dimIgnoreSystemPrompts = get(.dimIgnoreSystemPrompts, d.dimIgnoreSystemPrompts)
        dimBlurRadius = get(.dimBlurRadius, d.dimBlurRadius)
        restoreSwitches = get(.restoreSwitches, true)
        hideDesktopKeyCode = (try? c.decodeIfPresent(Int.self, forKey: .hideDesktopKeyCode)) ?? nil
        hideDesktopModifiers = get(.hideDesktopModifiers, d.hideDesktopModifiers)
        dimKeyCode = (try? c.decodeIfPresent(Int.self, forKey: .dimKeyCode)) ?? nil; dimModifiers = get(.dimModifiers, d.dimModifiers)
    }

    public var clamped: DesktopSettings {
        var s = self
        s.dimStrength = min(max(dimStrength, 0.1), 0.95)
        s.dimSettleSeconds = min(max(dimSettleSeconds, 0), 1)
        s.dimFadeSeconds = min(max(dimFadeSeconds, 0.05), 1.5)
        s.dimBlurRadius = min(max(dimBlurRadius, 1), 30)
        return s
    }
}

/// Which window or windows stay bright, from the windows on screen listed front to back. Pure, so it is tested.
public struct ScreenWindow: Equatable, Sendable {
    public var number: Int
    public var pid: Int
    public var layer: Int
    public init(number: Int, pid: Int, layer: Int) { self.number = number; self.pid = pid; self.layer = layer }
}

/// Decides when Focus Dim moves to a new window. A window has to hold the focus for the settle time before the dimming follows it, so a prompt that
/// steals the focus for a moment changes nothing. The first window is shown at once. Pure, so it is tested.
public struct DimFollower: Equatable, Sendable {
    public enum Action: Equatable, Sendable { case none, commit(Int?) }
    /// The window the dimming is behind now (nil: nothing is dimmed).
    public private(set) var current: Int?
    private var hasCommitted = false
    private var pending: Int?
    private var hasPending = false
    private var pendingSince: Double = 0

    public init() {}

    public mutating func reset() { self = DimFollower() }

    /// `candidate` is the window that has the focus now (nil when there is none to stand behind). Returns what to do.
    public mutating func update(candidate: Int?, now: Double, settle: Double) -> Action {
        if !hasCommitted { hasCommitted = true; current = candidate; hasPending = false; return .commit(candidate) }
        if candidate == current { hasPending = false; return .none }
        if settle <= 0 { current = candidate; hasPending = false; return .commit(candidate) }
        if !hasPending || pending != candidate { pending = candidate; hasPending = true; pendingSince = now; return .none }
        if now - pendingSince >= settle { current = candidate; hasPending = false; return .commit(candidate) }
        return .none
    }
}

public enum FocusDimRules {
    /// Apps that are not places you work: security and password prompts, notifications, the launchers and helpers that appear for a moment.
    /// An app with no Dock icon (`regular` false) never counts either. Used so Focus Dim does not flash when one of them takes the focus.
    public static func isTransientApp(bundleID: String?, regular: Bool) -> Bool {
        if !regular { return true }
        guard let id = bundleID else { return false }
        return transientBundleIDs.contains(id)
    }

    public static let transientBundleIDs: Set<String> = [
        "com.apple.SecurityAgent", "com.apple.coreservices.uiagent", "com.apple.UserNotificationCenter", "com.apple.notificationcenterui",
        "com.apple.LocalAuthenticationRemoteService", "com.apple.accessibility.universalAccessAuthWarn", "com.apple.systemuiserver",
        "com.apple.controlcenter", "com.apple.loginwindow", "com.apple.dock", "com.apple.Spotlight", "com.apple.PIPAgent",
        "com.apple.talagent", "com.apple.CoreLocationAgent", "com.apple.AuthenticationServicesCore.AuthenticationServicesAgent",
    ]

    /// The window the dimming sits just behind: the active window itself, or the back-most window of the active app that is still in front of
    /// everything that is not its own. Nil when the active app has no ordinary window on screen (then nothing is dimmed).
    public static func anchor(mode: DimMode, windows: [ScreenWindow], frontPid: Int) -> ScreenWindow? {
        let ordinary = windows.filter { $0.layer == 0 }
        guard let first = ordinary.first(where: { $0.pid == frontPid }) else { return nil }
        guard mode == .allWindowsOfActiveApp else { return first }
        // The active app's windows come forward together, so they are a run at the front: the dimming goes behind the last of the run.
        var anchor = first
        for w in ordinary.drop(while: { $0.number != first.number }) {
            if w.pid == frontPid { anchor = w } else { break }
        }
        return anchor
    }
}

// MARK: - Mirror

public enum MirrorAspect: String, Codable, Sendable, CaseIterable {
    case square, fourThree, sixteenNine
    public var ratio: Double { switch self { case .square: return 1; case .fourThree: return 4.0 / 3; case .sixteenNine: return 16.0 / 9 } }
    public var title: String { switch self { case .square: return "Square (1:1)"; case .fourThree: return "Standard (4:3)"; case .sixteenNine: return "Wide (16:9)" } }
}

public struct MirrorSettings: Codable, Equatable, Sendable {
    public var shape: RingShape
    public var aspect: MirrorAspect
    /// The width of the window in points.
    public var size: Double
    /// Show the picture the way a mirror does (left is left).
    public var flipped: Bool
    public var borderWidth: Double
    public var borderColor: RGBA
    public var shadow: Bool
    public var opacity: Double
    /// Fade out while the pointer is over it, so it never gets in the way.
    public var fadesOnHover: Bool
    public var hoverOpacity: Double
    public var position: ScreenPosition
    public var screens: KeystrokeScreens
    /// The camera's unique ID, or nil for the Mac's default.
    public var cameraID: String?
    public var brightness: Double
    public var contrast: Double
    public var saturation: Double
    public var toggleKeyCode: Int?
    public var toggleModifiers: [String]
    /// The picture size to record at: "auto" (Perch's own choice, about 720p), or 480p, 720p, 1080p, 2160p (4K) where the camera has it.
    public var quality: MirrorQuality
    /// Frames a second: 0 for the camera's own choice, or 24, 25, 30, 60 where the camera has it.
    public var frameRate: Int

    public init(shape: RingShape = .circle, aspect: MirrorAspect = .square, size: Double = 240, flipped: Bool = true, borderWidth: Double = 3,
                borderColor: RGBA = RGBA(1, 1, 1), shadow: Bool = true, opacity: Double = 1, fadesOnHover: Bool = true, hoverOpacity: Double = 0.2,
                position: ScreenPosition = .bottomRight, screens: KeystrokeScreens = .main, cameraID: String? = nil,
                brightness: Double = 0, contrast: Double = 1, saturation: Double = 1, toggleKeyCode: Int? = nil, toggleModifiers: [String] = [],
                quality: MirrorQuality = .auto, frameRate: Int = 0) {
        self.quality = quality; self.frameRate = frameRate
        self.shape = shape; self.aspect = aspect; self.size = size; self.flipped = flipped; self.borderWidth = borderWidth; self.borderColor = borderColor
        self.shadow = shadow; self.opacity = opacity; self.fadesOnHover = fadesOnHover; self.hoverOpacity = hoverOpacity
        self.position = position; self.screens = screens; self.cameraID = cameraID
        self.brightness = brightness; self.contrast = contrast; self.saturation = saturation
        self.toggleKeyCode = toggleKeyCode; self.toggleModifiers = toggleModifiers
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = MirrorSettings()
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        shape = get(.shape, d.shape); aspect = get(.aspect, d.aspect); size = get(.size, d.size); flipped = get(.flipped, d.flipped)
        borderWidth = get(.borderWidth, d.borderWidth); borderColor = get(.borderColor, d.borderColor); shadow = get(.shadow, d.shadow)
        opacity = get(.opacity, d.opacity); fadesOnHover = get(.fadesOnHover, d.fadesOnHover); hoverOpacity = get(.hoverOpacity, d.hoverOpacity)
        position = get(.position, d.position); screens = get(.screens, d.screens)
        cameraID = (try? c.decodeIfPresent(String.self, forKey: .cameraID)) ?? nil
        brightness = get(.brightness, d.brightness); contrast = get(.contrast, d.contrast); saturation = get(.saturation, d.saturation)
        toggleKeyCode = (try? c.decodeIfPresent(Int.self, forKey: .toggleKeyCode)) ?? nil; toggleModifiers = get(.toggleModifiers, d.toggleModifiers)
        quality = get(.quality, d.quality); frameRate = get(.frameRate, d.frameRate)
    }

    public var clamped: MirrorSettings {
        var s = self
        s.size = min(max(size, 100), 900)
        s.borderWidth = min(max(borderWidth, 0), 24)
        s.opacity = min(max(opacity, 0.2), 1)
        s.hoverOpacity = min(max(hoverOpacity, 0), 1)
        s.brightness = min(max(brightness, -0.5), 0.5)
        s.contrast = min(max(contrast, 0.5), 1.5)
        s.saturation = min(max(saturation, 0), 2)
        s.frameRate = MirrorQuality.snapFrameRate(frameRate)
        return s
    }

    /// The window's size in points: the width, and the height that goes with the shape of picture chosen.
    public var windowSize: (width: Double, height: Double) {
        let w = clamped.size
        return (w, w / aspect.ratio)
    }
}

// MARK: - Choosing a camera format

/// Which of a camera's capture formats Mirror should use. A session preset ("high", "1080p") lets macOS choose by pixel count, and a camera that offers portrait
/// formats too (the Insta360 Link with portrait resolution on) can be flipped into portrait by it. Mirror picks a landscape format itself. Pure, so it is tested.
public enum CameraFormatChoice {
    public struct Format: Equatable, Sendable {
        public var width: Int, height: Int, maxFrameRate: Double
        /// The frame rates the format can run at, as the camera reports them (a range such as 1...30, or several like 30...30 and 60...60). Empty means
        /// anything up to `maxFrameRate`.
        public var frameRateRanges: [ClosedRange<Double>]
        /// The format's pixel format code (a four-character code such as '420v'), or 0 when not known. Used only to prefer the camera's native one.
        public var pixelFormat: UInt32
        public init(width: Int, height: Int, maxFrameRate: Double, frameRateRanges: [ClosedRange<Double>] = [], pixelFormat: UInt32 = 0) {
            self.width = width; self.height = height; self.maxFrameRate = maxFrameRate
            self.frameRateRanges = frameRateRanges; self.pixelFormat = pixelFormat
        }
        public var isLandscape: Bool { width > height }
        public var area: Int { width * height }
        public var isSixteenNine: Bool { abs(Double(width) / Double(height) - 16.0 / 9.0) < 0.02 }
    }

    /// The index of the format to use, or nil when the camera has no landscape format (then the caller falls back to a preset).
    /// Landscape only; a picture of at least 1280 wide where there is one, smallest first (a mirror does not need more, and a small one is
    /// light on the camera, the USB bus and the Mac); wide (16:9) before 4:3; and one that can do at least 24 frames a second.
    public static func best(_ formats: [Format]) -> Int? {
        let landscape = formats.enumerated().filter { $0.element.isLandscape && $0.element.maxFrameRate >= 24 }
        guard !landscape.isEmpty else { return nil }
        let enough = landscape.filter { $0.element.width >= 1280 }
        let pool = enough.isEmpty ? landscape : enough
        let wide = pool.filter { $0.element.isSixteenNine }
        let chosen = wide.isEmpty ? pool : wide
        if enough.isEmpty { return chosen.max { $0.element.area < $1.element.area }?.offset }       // nothing big enough: the biggest there is
        return chosen.min { $0.element.area < $1.element.area }?.offset
    }
}

// MARK: - Keep Awake across a restart

/// What Perch writes down while Keep Awake is on, so a quick restart (an update, a crash, a quit and reopen) can put it back. Schedules are not written
/// down: they start themselves again.
public struct KeepAwakeRecord: Codable, Equatable, Sendable {
    /// The app it is on for, or nil for a plain start (a time, until a clock time, or until turned off).
    public var app: String?
    /// When it ends, or nil for until it is turned off.
    public var endsAt: Date?
    /// The last time Perch was running with it on (updated every few seconds), so a long gap does not count as a quick restart.
    public var lastSeen: Date
    public init(app: String? = nil, endsAt: Date? = nil, lastSeen: Date) { self.app = app; self.endsAt = endsAt; self.lastSeen = lastSeen }
}

public enum KeepAwakeRestore {
    /// How long Perch may have been away and still put Keep Awake back.
    public static let window: TimeInterval = 15 * 60

    public enum Plan: Equatable, Sendable {
        /// Back on for this many seconds, or until turned off when nil.
        case manual(seconds: Int?)
        /// Back on for as long as this app is open (if it still is).
        case app(String)
    }

    /// What to do at launch, or nil to start with Keep Awake off as usual: a record that is old, from the future, or already over is ignored.
    public static func plan(_ record: KeepAwakeRecord?, now: Date = Date()) -> Plan? {
        guard let r = record else { return nil }
        let away = now.timeIntervalSince(r.lastSeen)
        guard away >= -60, away <= window else { return nil }
        if let name = r.app { return .app(name) }
        guard let end = r.endsAt else { return .manual(seconds: nil) }
        let left = Int(end.timeIntervalSince(now).rounded(.up))
        return left > 1 ? .manual(seconds: left) : nil
    }
}
