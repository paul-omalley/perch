import Foundation

/// The first server-side `doctor` checks (docs/cli-api-v2.md section 11.1). The diagnostics area adds more by listing them in its own module.
public enum DiagnosticsChecks {
    /// The same ids, order and wording as the Windows app's server checks (the Windows ones that cannot apply here are `skip`, as these are there).
    public static func all() -> [DoctorCheck] {
        [switches, permission("accessibility", id: "perm.accessibility", title: "Accessibility", message: "Perch cannot move windows or send keystrokes.", pane: "macos:Privacy_Accessibility", warnOnly: false),
         permission("inputMonitoring", id: "perm.inputMonitoring", title: "Input Monitoring", message: "Perch cannot see keyboard events.", pane: "macos:Privacy_ListenEvent", warnOnly: false),
         permission("screenRecording", id: "perm.screenRecording", title: "Screen Recording", message: "Window titles and Mouse Jump pictures are unavailable.", pane: "macos:Privacy_ScreenCapture", warnOnly: true),
         macOnly("win.elevation", "Elevation"), macOnly("win.logiOptions", "Logi Options+"), macOnly("win.mouseAssistant", "ELECOM Mouse Assistant"),
         config, count("display.count", "Displays", one: "display", many: "displays", none: "No display found.") { $0.displayCount() },
         count("device.connected", "Devices", one: "device connected", many: "devices connected", none: "No device Perch knows is connected.") { $0.connectedDeviceCount() },
         DoctorCheck("settings.registry") { _ in DoctorResult("settings.registry", .skip, "Settings registry", message: "The settings area is not built yet.") },
         staleFile]
    }

    static let switches = DoctorCheck("automation.switches") { s in
        let sw = s.host.switches
        if !sw.enabled { return DoctorResult("automation.switches", .warn, "Automation switches", message: "Allow automation is off (shortcuts and links are refused).", hint: "Turn it on in Settings, Automation.", openPane: "perch:Automation") }
        if sw.linksAny { return DoctorResult("automation.switches", .warn, "Automation switches", message: "Let links run any command is on: a web link can run guarded commands.", hint: "Turn it off in Settings, Automation unless you need it.", openPane: "perch:Automation") }
        return DoctorResult("automation.switches", .pass, "Automation switches", message: sw.links ? "Automation and safe links are on." : "Automation is on; links are off.")
    }

    static func permission(_ key: String, id: String, title: String, message: String, pane: String, warnOnly: Bool) -> DoctorCheck {
        DoctorCheck(id) { s in
            guard s.host.platform == "mac" else { return DoctorResult(id, .skip, title, message: "Not applicable on this platform.") }
            switch s.host.permissions()[key] {
            case .granted?: return DoctorResult(id, .pass, title)
            case .denied?: return DoctorResult(id, warnOnly ? .warn : .fail, title, message: message, hint: "Allow Perch in Privacy and Security, \(title).", openPane: pane)
            default: return DoctorResult(id, .skip, title, message: "Could not tell.")
            }
        }
    }

    static func macOnly(_ id: String, _ title: String) -> DoctorCheck {
        DoctorCheck(id) { _ in DoctorResult(id, .skip, title, message: "Not applicable on this platform.") }
    }

    /// `config.valid`: the saved config reads, has a version this Perch knows and holds no value out of range (`ConfigHealth`). The message names the file.
    static let config = DoctorCheck("config.valid") { s in
        guard let problems = s.host.configProblems() else { return DoctorResult("config.valid", .skip, "Config file", message: "Could not check.") }
        let path = s.host.configPath()
        if problems.isEmpty { return DoctorResult("config.valid", .pass, "Config file", message: path) }
        var details: [String: JSONValue] = ["problems": .array(problems.map { .string($0) })]
        if let path { details["path"] = .string(path) }
        return DoctorResult("config.valid", .fail, "Config file", message: (problems.first ?? "The config could not be read.") + (path.map { " (\($0))" } ?? ""), details: .object(details),
                            hint: "Fix the file, or move it aside: Perch keeps a copy of a file it could not read and starts again from the defaults.")
    }

    /// `config.staleAutomationFile`: an automation.json from a Perch that has gone was found when the server started and replaced.
    static let staleFile = DoctorCheck("config.staleAutomationFile") { s in
        if let stale = s.host.staleDiscoveryFile() { return DoctorResult("config.staleAutomationFile", .warn, "automation.json", message: "An automation.json from a Perch that is gone was found and replaced: \(stale)") }
        return DoctorResult("config.staleAutomationFile", .pass, "automation.json", message: "No stale automation.json.")
    }

    static func count(_ id: String, _ title: String, one: String, many: String, none: String, _ get: @escaping (AutomationHost) -> Int?) -> DoctorCheck {
        DoctorCheck(id) { s in
            guard let n = get(s.host) else { return DoctorResult(id, .skip, title, message: "Could not tell.") }
            return n > 0 ? DoctorResult(id, .pass, title, message: "\(n) \(n == 1 ? one : many)", details: ["count": .num(n)]) : DoctorResult(id, .warn, title, message: none, details: ["count": .num(n)])
        }
    }
}
