import Foundation

/// The first server-side `doctor` checks (docs/cli-api-v2.md section 11.1). The diagnostics area adds more by listing them in its own module.
public enum DiagnosticsChecks {
    public static func all() -> [DoctorCheck] {
        [switches, permission("accessibility", id: "perm.accessibility", title: "Accessibility", message: "Perch cannot move windows or send keystrokes.", pane: "macos:Privacy_Accessibility", warnOnly: false),
         permission("inputMonitoring", id: "perm.inputMonitoring", title: "Input Monitoring", message: "Perch cannot see keyboard events.", pane: "macos:Privacy_ListenEvent", warnOnly: false),
         permission("screenRecording", id: "perm.screenRecording", title: "Screen Recording", message: "Window titles and Mouse Jump pictures are unavailable.", pane: "macos:Privacy_ScreenCapture", warnOnly: true),
         macOnly("win.elevation", "Elevation"), macOnly("win.logiOptions", "Logi Options+"), macOnly("win.mouseAssistant", "ELECOM Mouse Assistant"),
         config, count("display.count", "Displays", "displays") { $0.displayCount() }, count("device.connected", "Devices", "connected devices") { $0.connectedDeviceCount() },
         DoctorCheck("settings.registry") { _ in DoctorResult("settings.registry", .skip, "Settings registry", message: "The settings area is not built yet.") }]
    }

    static let switches = DoctorCheck("automation.switches") { s in
        let sw = s.host.switches
        if !sw.enabled { return DoctorResult("automation.switches", .warn, "Automation switches", message: "Allow automation is off (shortcuts and links are refused).", hint: "Turn it on in Settings, Automation.") }
        if sw.linksAny { return DoctorResult("automation.switches", .warn, "Automation switches", message: "Let links run any command is on: a web link can run guarded commands.", hint: "Turn it off in Settings, Automation unless you need it.") }
        return DoctorResult("automation.switches", .pass, "Automation switches", message: sw.links ? "Automation and safe links are on." : "Automation is on; links are off.")
    }

    static func permission(_ key: String, id: String, title: String, message: String, pane: String, warnOnly: Bool) -> DoctorCheck {
        DoctorCheck(id) { s in
            guard s.host.platform == "mac" else { return DoctorResult(id, .skip, title, message: "Not applicable on this platform.") }
            switch s.host.permissions()[key] {
            case .granted?: return DoctorResult(id, .pass, title)
            case .denied?: return DoctorResult(id, warnOnly ? .warn : .fail, title, message: message, hint: "Allow Perch in Privacy and Security, \(title).", openPane: pane)
            default: return DoctorResult(id, .skip, title, message: "The state is not known.")
            }
        }
    }

    static func macOnly(_ id: String, _ title: String) -> DoctorCheck {
        DoctorCheck(id) { s in DoctorResult(id, .skip, title, message: s.host.platform == "windows" ? "Checked by the Windows app." : "Windows only.") }
    }

    static let config = DoctorCheck("config.valid") { s in
        guard let problems = s.host.configProblems() else { return DoctorResult("config.valid", .skip, "Config file", message: "Not checked.") }
        if problems.isEmpty { return DoctorResult("config.valid", .pass, "Config file") }
        return DoctorResult("config.valid", .fail, "Config file", message: problems.first, details: ["problems": .array(problems.map { .string($0) })], hint: "Open Perch's settings, or restore a snapshot.")
    }

    static func count(_ id: String, _ title: String, _ what: String, _ get: @escaping (AutomationHost) -> Int?) -> DoctorCheck {
        DoctorCheck(id) { s in
            guard let n = get(s.host) else { return DoctorResult(id, .skip, title, message: "Not checked.") }
            return DoctorResult(id, n > 0 ? .pass : .warn, title, message: "\(n) \(what)", details: ["count": .num(n)])
        }
    }
}
