import Foundation

// Perch automation: the commands that the `perch` tool, perch:// links, Apple Shortcuts, Power Automate Desktop and the Stream Deck plugin can
// run, and how they are written down. No system calls here, so all of it is tested. The protocol is in docs/perch-automation.md.

public enum AutomationSafety: String, Codable, Sendable {
    /// Harmless toggles: allowed from perch:// links as well as from the control server.
    case safe
    /// Can send keystrokes, launch things or change settings that matter: the control server only (with the token), unless links are allowed to run any command.
    case guarded
    /// Deletes, resets, forgets, restores and overwriting imports (API v2): the control server only, never a link or a shortcut, and only with `confirm: true`.
    case destructive
}

public struct AutomationCommandInfo: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var safety: AutomationSafety
    public var args: [String]
    public var summary: String
    public init(id: String, title: String, safety: AutomationSafety, args: [String] = [], summary: String) {
        self.id = id; self.title = title; self.safety = safety; self.args = args; self.summary = summary
    }
}

/// One thing to run: a command id and its arguments.
public struct AutomationInvocation: Equatable, Sendable {
    public var command: String
    public var args: [String: JSONValue]
    public init(command: String, args: [String: JSONValue] = [:]) { self.command = command; self.args = args }

    public func has(_ key: String) -> Bool { args[key] != nil }
    public func string(_ key: String) -> String? {
        switch args[key] { case .string(let s)?: return s; case .number(let n)?: return n == n.rounded() ? String(Int(n)) : String(n); case .bool(let b)?: return b ? "true" : "false"; default: return nil }
    }
    public func number(_ key: String) -> Double? {
        switch args[key] { case .number(let n)?: return n; case .string(let s)?: return Double(s); default: return nil }
    }
}

/// What the control server says about Perch right now. Clients poll it.
public struct AutomationState: Codable, Equatable, Sendable {
    public struct Feature: Codable, Equatable, Sendable {
        public var on: Bool
        public var detail: String?
        public var endsAt: String?
        public init(on: Bool, detail: String? = nil, endsAt: String? = nil) { self.on = on; self.detail = detail; self.endsAt = endsAt }
    }
    public struct Features: Codable, Equatable, Sendable {
        public var keepAwake: Feature, focusDim: Feature, hideDesktop: Feature, mirror: Feature, keystrokes: Feature, cursorRing: Feature
        public var cursorWrap: Feature, autoHideCursor: Feature, spotlight: Feature, alwaysOnTop: Feature
        public init(keepAwake: Feature, focusDim: Feature, hideDesktop: Feature, mirror: Feature, keystrokes: Feature, cursorRing: Feature,
                    cursorWrap: Feature = Feature(on: false), autoHideCursor: Feature = Feature(on: false), spotlight: Feature = Feature(on: false), alwaysOnTop: Feature = Feature(on: false)) {
            self.keepAwake = keepAwake; self.focusDim = focusDim; self.hideDesktop = hideDesktop; self.mirror = mirror; self.keystrokes = keystrokes; self.cursorRing = cursorRing
            self.cursorWrap = cursorWrap; self.autoHideCursor = autoHideCursor; self.spotlight = spotlight; self.alwaysOnTop = alwaysOnTop
        }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            keepAwake = try c.decode(Feature.self, forKey: .keepAwake); focusDim = try c.decode(Feature.self, forKey: .focusDim)
            hideDesktop = try c.decode(Feature.self, forKey: .hideDesktop); mirror = try c.decode(Feature.self, forKey: .mirror)
            keystrokes = try c.decode(Feature.self, forKey: .keystrokes); cursorRing = try c.decode(Feature.self, forKey: .cursorRing)
            cursorWrap = try c.decodeIfPresent(Feature.self, forKey: .cursorWrap) ?? Feature(on: false)
            autoHideCursor = try c.decodeIfPresent(Feature.self, forKey: .autoHideCursor) ?? Feature(on: false)
            spotlight = try c.decodeIfPresent(Feature.self, forKey: .spotlight) ?? Feature(on: false)
            alwaysOnTop = try c.decodeIfPresent(Feature.self, forKey: .alwaysOnTop) ?? Feature(on: false)
        }
    }
    public var app: String
    public var version: String
    public var platform: String
    public var paused: Bool
    public var features: Features
    public var scene: SceneStatus?
    public var talkTimer: TalkTimerStatus?
    public var deskKvm: DeskKvmStatus?
    public var settings: [String: JSONValue]
    public init(app: String = "Perch", version: String, platform: String, paused: Bool, features: Features, scene: SceneStatus? = nil, talkTimer: TalkTimerStatus? = nil, deskKvm: DeskKvmStatus? = nil, settings: [String: JSONValue]) {
        self.app = app; self.version = version; self.platform = platform; self.paused = paused; self.features = features; self.scene = scene; self.talkTimer = talkTimer; self.deskKvm = deskKvm; self.settings = settings
    }
}

public enum Automation {
    public static let defaultPort = 47615

    /// The features with on, off and toggle, by their name in a command.
    public static let toggles = ["keep-awake", "focus-dim", "hide-desktop", "mirror", "keystrokes", "cursor-ring", "key-caps", "key-sound", "cursor-wrap", "auto-hide-cursor", "spotlight", "always-on-top"]
    private static let toggleTitles = ["keep-awake": "Keep Awake", "focus-dim": "Focus Dim", "hide-desktop": "Hide Desktop", "mirror": "Mirror", "keystrokes": "Keystrokes", "cursor-ring": "Cursor ring", "key-caps": "Key Caps", "key-sound": "Keyboard Sound", "cursor-wrap": "Cursor Wrap", "auto-hide-cursor": "Auto Hide Cursor", "spotlight": "Find my pointer", "always-on-top": "Always On Top"]

    public static let commands: [AutomationCommandInfo] = {
        var list: [AutomationCommandInfo] = []
        for feature in toggles {
            let name = toggleTitles[feature] ?? feature
            if feature == "always-on-top" {
                list.append(AutomationCommandInfo(id: "always-on-top.on", title: "Pin the front window", safety: .safe, summary: "Pin the front window on top (a live copy on the Mac)"))
                list.append(AutomationCommandInfo(id: "always-on-top.off", title: "Unpin every window", safety: .safe, summary: "Unpin every pinned window"))
                list.append(AutomationCommandInfo(id: "always-on-top.toggle", title: "Pin or unpin the front window", safety: .safe, summary: "Pin the front window, or unpin it if it is already pinned"))
                continue
            }
            list.append(AutomationCommandInfo(id: "\(feature).on", title: "\(name) on", safety: .safe,
                                              args: feature == "keep-awake" ? ["minutes", "until", "app"] : [], summary: "Turn \(name) on"))
            list.append(AutomationCommandInfo(id: "\(feature).off", title: "\(name) off", safety: .safe, summary: "Turn \(name) off"))
            list.append(AutomationCommandInfo(id: "\(feature).toggle", title: "\(name) on or off", safety: .safe, summary: "Switch \(name) on or off"))
        }
        list.append(AutomationCommandInfo(id: "spotlight.show", title: "Find my pointer now", safety: .safe, summary: "Shine the spotlight (Find my pointer) on the pointer now"))
        list.append(AutomationCommandInfo(id: "mouse-jump.show", title: "Show Mouse Jump", safety: .safe, summary: "Show the map of your displays to jump the pointer"))
        list.append(AutomationCommandInfo(id: "zoom.show", title: "Zoom the screen", safety: .safe, summary: "Freeze the display under the pointer and zoom in on it (or leave, if it is showing)"))
        list.append(AutomationCommandInfo(id: "draw.show", title: "Draw on the screen", safety: .safe, summary: "Freeze the display under the pointer and draw on it (or leave, if it is showing)"))
        list.append(AutomationCommandInfo(id: "cover.toggle", title: "Cover boxes", safety: .guarded, summary: "Show or hide the screen share cover boxes"))
        list.append(AutomationCommandInfo(id: "cover.edit", title: "Edit cover boxes", safety: .guarded, summary: "Draw and move the cover boxes on the pointer's display (or finish)"))
        list.append(AutomationCommandInfo(id: "cover.curtain", title: "Privacy curtain", safety: .guarded, summary: "Cover the pointer's display with the curtain (or take it down)"))
        list.append(AutomationCommandInfo(id: "draw.live", title: "Live draw", safety: .safe, summary: "Draw over the running apps on the pointer's display (or end it)"))
        list.append(AutomationCommandInfo(id: "draw.through", title: "Live draw: draw or click through", safety: .safe, summary: "Switch live draw between drawing and clicking through (starts it when it is off)"))
        list.append(AutomationCommandInfo(id: "break.start", title: "Start a break timer", safety: .safe, args: ["minutes"], summary: "Show a full-screen countdown on the pointer's display (minutes is 1 to 180; the setting is used without it)"))
        list.append(AutomationCommandInfo(id: "break.stop", title: "End the break timer", safety: .safe, summary: "End the break timer"))
        // The teleprompter (docs/teleprompter.md). Loading reads a file or takes text, so it is guarded; the rest only move what is open.
        list.append(AutomationCommandInfo(id: "teleprompter.show", title: "Show the teleprompter", safety: .safe, summary: "Show the teleprompter on the pointer's display, with the last script"))
        list.append(AutomationCommandInfo(id: "teleprompter.hide", title: "Hide the teleprompter", safety: .safe, summary: "Hide the teleprompter (it stops moving and keeps its place)"))
        list.append(AutomationCommandInfo(id: "teleprompter.toggle", title: "Show or hide the teleprompter", safety: .safe, summary: "Show the teleprompter, or hide it if it is showing"))
        list.append(AutomationCommandInfo(id: "teleprompter.play", title: "Play the teleprompter", safety: .safe, summary: "Start the open script (Pace scrolls, Voice listens, Manual only changes the badge)"))
        list.append(AutomationCommandInfo(id: "teleprompter.pause", title: "Pause the teleprompter", safety: .safe, summary: "Pause the open script"))
        list.append(AutomationCommandInfo(id: "teleprompter.toggle-play", title: "Play or pause the teleprompter", safety: .safe, summary: "Play the open script, or pause it if it is running"))
        list.append(AutomationCommandInfo(id: "teleprompter.speed", title: "Set the teleprompter's pace", safety: .safe, args: ["wpm"], summary: "Set the Pace mode speed in words a minute (wpm is held to 60 to 300)"))
        list.append(AutomationCommandInfo(id: "teleprompter.jump", title: "Move the teleprompter's script", safety: .safe, args: ["sentences", "sections"], summary: "Move by whole sentences or sections (one of them; negative goes back)"))
        list.append(AutomationCommandInfo(id: "teleprompter.open", title: "Open a teleprompter script", safety: .safe, args: ["name", "id"], summary: "Open a script from the teleprompter's library by its name or id"))
        list.append(AutomationCommandInfo(id: "teleprompter.load", title: "Load a teleprompter script", safety: .guarded, args: ["file", "text", "title"], summary: "Read a file (its full path) or take text as a new teleprompter script and show it"))
        list.append(AutomationCommandInfo(id: "scene.on", title: "Activate a scene", safety: .guarded, args: ["id", "name"], summary: "Activate a scene and snapshot the current settings so they can be restored"))
        list.append(AutomationCommandInfo(id: "scene.off", title: "Exit the active scene", safety: .safe, summary: "Exit the active scene and restore the settings it changed"))
        list.append(AutomationCommandInfo(id: "scene.toggle", title: "Toggle a scene", safety: .guarded, args: ["id", "name"], summary: "Activate a scene, or exit it and restore settings if it is already active"))
        list.append(AutomationCommandInfo(id: "talk-timer.start", title: "Start the talk timer", safety: .safe, args: ["minutes"], summary: "Start a countdown talk timer with haptic pacing cues (optional minutes, 1 to 240)"))
        list.append(AutomationCommandInfo(id: "talk-timer.stop", title: "Stop the talk timer", safety: .safe, summary: "Stop the talk timer and hide its floating pill"))
        list.append(AutomationCommandInfo(id: "talk-timer.pause", title: "Pause the talk timer", safety: .safe, summary: "Pause the running talk timer"))
        list.append(AutomationCommandInfo(id: "talk-timer.resume", title: "Resume the talk timer", safety: .safe, summary: "Resume the paused talk timer"))
        list.append(AutomationCommandInfo(id: "talk-timer.toggle", title: "Toggle the talk timer", safety: .safe, args: ["minutes"], summary: "Start the talk timer, or stop it if it is already running"))
        list.append(AutomationCommandInfo(id: "talk-timer.adjust", title: "Adjust the talk timer", safety: .safe, args: ["minutes"], summary: "Add or subtract minutes on the active talk timer (-60 to 60, non-zero)"))
        list.append(AutomationCommandInfo(id: "desk-kvm.brightness", title: "Set monitor brightness", safety: .safe, args: ["value", "display"], summary: "Set external monitor brightness over DDC/CI (0 to 100)"))
        list.append(AutomationCommandInfo(id: "desk-kvm.contrast", title: "Set monitor contrast", safety: .safe, args: ["value", "display"], summary: "Set external monitor contrast over DDC/CI (0 to 100)"))
        list.append(AutomationCommandInfo(id: "desk-kvm.input", title: "Switch monitor input", safety: .guarded, args: ["source", "display"], summary: "Switch an external monitor input source over DDC/CI (for example hdmi1, dp1, usbc, or 0x11)"))
        list.append(AutomationCommandInfo(id: "desk-kvm.host", title: "Switch Easy-Switch host", safety: .guarded, args: ["channel", "device"], summary: "Switch a paired Logitech Easy-Switch mouse channel (requires opt-in in Desk KVM settings)"))
        list.append(AutomationCommandInfo(id: "desk-kvm.preset", title: "Run a Desk KVM preset", safety: .guarded, args: ["id", "name"], summary: "Run a saved Desk KVM preset (applies monitor settings first, then optional Easy-Switch)"))
        list.append(AutomationCommandInfo(id: "desk-kvm.read", title: "Read Desk KVM monitors", safety: .safe, summary: "Read external monitors and DDC/CI brightness, contrast and input status"))
        list.append(AutomationCommandInfo(id: "perch.pause", title: "Pause Perch", safety: .safe, summary: "Pause every remap and effect"))
        list.append(AutomationCommandInfo(id: "perch.resume", title: "Resume Perch", safety: .safe, summary: "Resume after a pause"))
        list.append(AutomationCommandInfo(id: "perch.toggle", title: "Pause or resume Perch", safety: .safe, summary: "Switch the pause on or off"))
        list.append(AutomationCommandInfo(id: "setting.get", title: "Read a setting", safety: .safe, args: ["key"], summary: "Read one of the settings Perch lets automation use"))
        list.append(AutomationCommandInfo(id: "setting.set", title: "Change a setting", safety: .safe, args: ["key", "value"], summary: "Change one of the settings Perch lets automation use"))
        list.append(AutomationCommandInfo(id: "action.run", title: "Run a button action", safety: .guarded, args: ["id"], summary: "Run any action from the catalogue, for example snapLeft"))
        list.append(AutomationCommandInfo(id: "audio.list", title: "List the audio devices", safety: .safe, summary: "Every audio device, which are the defaults and which are muted"))
        list.append(AutomationCommandInfo(id: "audio.mute", title: "Mute a microphone or output", safety: .guarded, args: ["scope", "device"], summary: "Mute the default microphone, or the device and scope given (scope is input or output)"))
        list.append(AutomationCommandInfo(id: "audio.unmute", title: "Unmute a microphone or output", safety: .guarded, args: ["scope", "device"], summary: "Unmute the default microphone, or the device and scope given"))
        list.append(AutomationCommandInfo(id: "audio.toggle-mute", title: "Mute or unmute", safety: .guarded, args: ["scope", "device"], summary: "Toggle the mute of the default microphone, or of the device and scope given"))
        list.append(AutomationCommandInfo(id: "audio.output", title: "Choose the output", safety: .guarded, args: ["device"], summary: "Make a device the default output, by name or id"))
        list.append(AutomationCommandInfo(id: "audio.input", title: "Choose the microphone", safety: .guarded, args: ["device"], summary: "Make a device the default microphone, by name or id"))
        list.append(AutomationCommandInfo(id: "workspace.run", title: "Run a workspace", safety: .guarded, args: ["id", "name"], summary: "Open a workspace's apps and put their windows in place, by its id or name"))
        list.append(AutomationCommandInfo(id: "macro.run", title: "Run a macro", safety: .guarded, args: ["id"], summary: "Run a macro by its id or name"))
        return list
    }()

    public static func info(_ command: String) -> AutomationCommandInfo? { commands.first { $0.id == command } }

    /// The tier of a command: nil for a command that does not exist.
    public static func safety(of command: String) -> AutomationSafety? { info(command)?.safety }

    // MARK: Settings

    public enum SettingKind: Equatable, Sendable {
        case choice([String]), bool, number(ClosedRange<Double>)
    }

    /// The settings automation may read and change (all of them harmless).
    public static let settings: [(key: String, kind: SettingKind, summary: String)] = [
        ("scroll.direction", .choice(["natural", "traditional", "system"]), "The shared wheel direction mice start from"),
        ("scroll.smooth", .bool, "Shared smooth scrolling"),
        ("pointer.slowFactor", .number(0.1...1), "Slow pointer speed, as a fraction of normal"),
        ("keep-awake.allowScreenSaver", .bool, "Let the screen saver start while Keep Awake is on"),
        ("focus-dim.mode", .choice(["activeWindow", "allWindows"]), "What Focus Dim keeps bright"),
        ("focus-dim.strength", .number(0.1...0.95), "How dark Focus Dim is"),
        ("keystrokes.showKeys", .bool, "Show key caps on screen"),
        ("keystrokes.sound", .bool, "Keyboard sounds on or off"),
        ("keystrokes.volume", .number(0...1), "Keyboard sound volume"),
        ("keystrokes.returnBell", .bool, "Typewriter bell on the Return key"),
    ]

    public static func settingKind(_ key: String) -> SettingKind? { settings.first { $0.key == key }?.kind }

    /// `true` or `false` from the ways people write it.
    public static func parseBool(_ text: String) -> Bool? {
        switch text.lowercased() { case "true", "on", "yes", "1": return true; case "false", "off", "no", "0": return false; default: return nil }
    }

    /// A typed value as a JSON value: numbers, true and false (and on, off, yes, no) become numbers and booleans, anything else stays text.
    public static func coerce(_ text: String) -> JSONValue {
        if let n = Double(text) { return .number(n) }
        switch text.lowercased() { case "true", "on", "yes": return .bool(true); case "false", "off", "no": return .bool(false); default: return .string(text) }
    }

    /// The value of a setting checked and tidied, or an error in words.
    public static func checkedSetting(key: String, value: JSONValue) -> Result<JSONValue, AutomationError> {
        guard let kind = settingKind(key) else { return .failure(AutomationError("Unknown setting \"\(key)\".", kind: .notFound)) }
        let text: String
        switch value { case .string(let s): text = s; case .bool(let b): text = b ? "true" : "false"; case .number(let n): text = n == n.rounded() ? String(Int(n)) : String(n); default: text = "" }
        switch kind {
        case .bool:
            guard let b = parseBool(text) else { return .failure(AutomationError("\(key) is on or off.", kind: .validation)) }
            return .success(.bool(b))
        case .number(let range):
            guard let n = Double(text), range.contains(n) else { return .failure(AutomationError("\(key) is a number from \(range.lowerBound) to \(range.upperBound).", kind: .validation)) }
            return .success(.number(n))
        case .choice(let choices):
            guard let match = choices.first(where: { $0.lowercased() == text.lowercased() }) else { return .failure(AutomationError("\(key) is one of \(choices.joined(separator: ", ")).", kind: .validation)) }
            return .success(.string(match))
        }
    }

    // MARK: Checking a command

    /// Why an invocation cannot run, or nil when it is well formed.
    public static func problem(with invocation: AutomationInvocation) -> String? {
        guard let info = info(invocation.command) else { return "Unknown command \"\(invocation.command)\"." }
        switch invocation.command {
        case "keep-awake.on":
            let given = ["minutes", "until", "app"].filter { invocation.args[$0] != nil }
            if given.count > 1 { return "Give only one of minutes, until or app." }
            if let m = invocation.number("minutes"), !(1...10080).contains(m) { return "minutes is from 1 to 10080." }
            if invocation.args["minutes"] != nil, invocation.number("minutes") == nil { return "minutes is a number." }
            if let u = invocation.string("until"), KeepAwakeSchedules.parseTime(u) == nil { return "\"\(u)\" is not a time Perch understands. Try 5pm, 5:30 pm or 17:30." }
            if let a = invocation.string("app"), a.trimmingCharacters(in: .whitespaces).isEmpty { return "app needs the name of an open app." }
        case "setting.get":
            guard let key = invocation.string("key") else { return "setting.get needs a key." }
            if settingKind(key) == nil { return "Unknown setting \"\(key)\"." }
        case "setting.set":
            guard let key = invocation.string("key") else { return "setting.set needs a key." }
            guard let value = invocation.args["value"] else { return "setting.set needs a value." }
            if case .failure(let e) = checkedSetting(key: key, value: value) { return e.message }
        case "action.run", "macro.run":
            if (invocation.string("id") ?? "").isEmpty { return "\(info.id) needs an id." }
        case "break.start":
            if invocation.args["minutes"] != nil {
                guard let m = invocation.number("minutes") else { return "minutes is a number." }
                if !(Double(BreakTimer.minutesRange.lowerBound)...Double(BreakTimer.minutesRange.upperBound)).contains(m) { return "minutes is from 1 to 180." }
            }
        case "workspace.run":
            if (invocation.string("id") ?? invocation.string("name") ?? "").trimmingCharacters(in: .whitespaces).isEmpty { return "workspace.run needs an id or a name." }
        case "scene.on", "scene.toggle":
            if (invocation.string("id") ?? invocation.string("name") ?? "").trimmingCharacters(in: .whitespaces).isEmpty { return "\(info.id) needs an id or a name." }
        case "talk-timer.start", "talk-timer.toggle":
            if invocation.has("minutes") {
                guard let m = invocation.number("minutes") else { return "minutes is a number." }
                if m < Double(TalkTimerSettings.minDurationMinutes) || m > Double(TalkTimerSettings.maxDurationMinutes) {
                    return "minutes is from \(TalkTimerSettings.minDurationMinutes) to \(TalkTimerSettings.maxDurationMinutes)."
                }
            }
        case "talk-timer.adjust":
            guard invocation.has("minutes") else { return "talk-timer.adjust needs minutes." }
            guard let m = invocation.number("minutes") else { return "minutes is a number." }
            if m == 0 || m < -60 || m > 60 { return "minutes is from -60 to 60 (non-zero)." }
        case "desk-kvm.brightness", "desk-kvm.contrast":
            guard invocation.has("value") else { return "\(info.id) needs value." }
            guard let v = invocation.number("value") else { return "value is a number." }
            if v < 0 || v > 100 { return "value is from 0 to 100." }
        case "desk-kvm.input":
            guard let source = invocation.args["source"] else { return "desk-kvm.input needs source." }
            guard DdcInputs.parse(json: source) != nil else { return "source must be a valid DDC/CI input (for example hdmi1, dp1, usbc, or 0x11)." }
        case "desk-kvm.host":
            guard invocation.has("channel") else { return "desk-kvm.host needs channel." }
            guard let ch = invocation.number("channel"), ch == ch.rounded(), (1...3).contains(ch) else { return "channel is a whole number from 1 to 3." }
        case "desk-kvm.preset":
            if (invocation.string("id") ?? invocation.string("name") ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
                return "desk-kvm.preset needs an id or a name."
            }
        case let id where id.hasPrefix("teleprompter."):
            return TeleprompterAutomation.problem(with: invocation)
        default: break
        }
        return nil
    }

    /// Whether a link may run this: safe commands always (when links are allowed), guarded ones only when links may run any command.
    public static func linkMayRun(_ invocation: AutomationInvocation, allowAny: Bool) -> Bool {
        guard let safety = safety(of: invocation.command) else { return false }
        return safety == .safe || (allowAny && safety == .guarded)
    }

    // MARK: Writing a command down

    /// `perch://keep-awake/on?minutes=30` as a command, or nil when it is not a Perch link.
    public static func fromURL(_ url: URL) -> AutomationInvocation? {
        guard url.scheme?.lowercased() == "perch", let feature = url.host?.lowercased(), !feature.isEmpty else { return nil }
        let verbs = url.path.split(separator: "/").map(String.init)
        guard verbs.count == 1 else { return nil }
        var args: [String: JSONValue] = [:]
        for item in URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] {
            guard let value = item.value else { args[item.name] = .bool(true); continue }
            args[item.name] = coerce(value)
        }
        return AutomationInvocation(command: "\(feature).\(verbs[0].lowercased())", args: args)
    }

    /// The words typed after `perch`, as a command: `keep-awake on --minutes 30`, `set scroll.direction natural`, `get scroll.smooth`,
    /// `action snapLeft`, `macro "Morning setup"`. `--json` and `--launch` belong to the tool and are left out. Nil when there is no command in it.
    public static func fromArguments(_ arguments: [String]) -> AutomationInvocation? {
        // One argument holding several words ("focus-dim toggle", as Shortcuts passes text in) is split the way a shell would have split it.
        let given = arguments.count == 1 && arguments[0].contains(" ") ? words(arguments[0]) : arguments
        let words = given.filter { $0 != "--json" && $0 != "--launch" }
        // Split flags from the words in front of them.
        var positional: [String] = []
        var args: [String: JSONValue] = [:]
        var i = 0
        while i < words.count {
            let w = words[i]
            if w.hasPrefix("--"), w.count > 2 {
                let body = String(w.dropFirst(2))
                if let eq = body.firstIndex(of: "=") {
                    args[String(body[..<eq])] = coerce(String(body[body.index(after: eq)...]))
                } else if i + 1 < words.count, !words[i + 1].hasPrefix("--") {
                    args[body] = coerce(words[i + 1]); i += 1
                } else {
                    args[body] = .bool(true)
                }
            } else {
                positional.append(w)
            }
            i += 1
        }
        guard let first = positional.first?.lowercased() else { return nil }
        switch first {
        case "set":
            guard positional.count >= 3 else { return nil }
            return AutomationInvocation(command: "setting.set", args: ["key": .string(positional[1]), "value": coerce(positional[2])])
        case "get":
            guard positional.count >= 2 else { return nil }
            return AutomationInvocation(command: "setting.get", args: ["key": .string(positional[1])])
        case "action":
            guard positional.count >= 2 else { return nil }
            return AutomationInvocation(command: "action.run", args: ["id": .string(positional[1])])
        case "macro":
            guard positional.count >= 2 else { return nil }
            return AutomationInvocation(command: "macro.run", args: ["id": .string(positional[1...].joined(separator: " "))])
        case "workspace" where positional.count >= 3 && positional[1].lowercased() == "run":
            args["name"] = .string(positional[2...].joined(separator: " "))
            return AutomationInvocation(command: "workspace.run", args: args)
        case "audio" where positional.count >= 3:
            args["device"] = .string(positional.dropFirst(2).joined(separator: " "))
            return AutomationInvocation(command: "audio.\(positional[1].lowercased())", args: args)
        case "scene" where positional.count >= 3 && (positional[1].lowercased() == "on" || positional[1].lowercased() == "toggle"):
            args["name"] = .string(positional[2...].joined(separator: " "))
            return AutomationInvocation(command: "scene.\(positional[1].lowercased())", args: args)
        case "state", "commands", "ping":
            return nil
        default:
            guard positional.count >= 2 else { return nil }
            return AutomationInvocation(command: "\(first).\(positional[1].lowercased())", args: args)
        }
    }
}

public struct AutomationError: Error, Equatable, Sendable {
    /// What kind of failure: anything but `.failed` is a mistake by the caller (a 400 on /v1, a typed code on /v2).
    public enum Kind: String, Sendable { case failed, invalid, validation, notFound, ambiguous, permission, busy, unsupported }
    public var message: String
    public var kind: Kind
    public var details: JSONValue?
    public var hint: String?
    public init(_ message: String, kind: Kind = .failed, details: JSONValue? = nil, hint: String? = nil) {
        self.message = message; self.kind = kind; self.details = details; self.hint = hint
    }

    /// The API v2 failure for this error.
    public var failure: Failure {
        let code: ApiErrorCode
        switch kind {
        case .failed: code = .internal
        case .invalid: code = .invalidArgument
        case .validation: code = .validationFailed
        case .notFound: code = .notFound
        case .ambiguous: code = .ambiguous
        case .permission: code = .permissionDenied
        case .busy: code = .busy
        case .unsupported: code = .unsupportedOnPlatform
        }
        return Failure(code, message, details: details, hint: hint)
    }

    /// The status /v1 gives it: 400 for a caller's mistake, 409 when something is already running, 500 for a real failure.
    public var v1Status: Int {
        switch kind { case .failed: return 500; case .busy: return 409; default: return 400 }
    }
}

/// What a command did, in words, and the value it read (for `setting.get`).
public struct AutomationReply: Sendable {
    public var message: String
    public var value: JSONValue?
    public init(_ message: String, value: JSONValue? = nil) { self.message = message; self.value = value }
}
