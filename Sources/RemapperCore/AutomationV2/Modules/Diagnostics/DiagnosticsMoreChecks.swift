import Foundation

/// The doctor checks that read facts from the app (docs/cli-api-v2.md section 9.1), after the checks of `DiagnosticsChecks`: `token.file`, `engine.eventTap`,
/// `device.access`, `display.layout`, `sync.reachable`, `backup.folder`, `disk.logs`. The wording is the same on both platforms (the conformance cases pin it).
public enum DiagnosticsMoreChecks {
    public static func all() -> [DoctorCheck] { [tokenFile, eventTap, deviceAccess, displayLayout, syncReachable, backupFolder, diskLogs] }

    private static func facts(_ s: AutomationServices) -> DiagnosticsFacts? { s.host as? DiagnosticsFacts }
    private static func couldNot(_ id: String, _ title: String) -> DoctorResult { DoctorResult(id, .skip, title, message: "Could not tell.") }

    static let tokenFile = DoctorCheck("token.file") { s in
        let id = "token.file", title = "Token file"
        guard let t = facts(s)?.tokenFileFacts() else { return couldNot(id, title) }
        let path = t.path ?? "automation.token"
        if !t.exists { return DoctorResult(id, .fail, title, message: "\(path) is missing.", hint: "Restart Perch: it writes the file when it starts.", openPane: "perch:Automation") }
        if t.matchesRunning == false {
            return DoctorResult(id, .fail, title, message: "\(path) does not hold the token this Perch is using (another Perch may have replaced it).", hint: "Quit the other Perch, then restart this one.")
        }
        if t.ownerOnly == false {
            return DoctorResult(id, .warn, title, message: "Other users on this computer can read \(path).", hint: "Make it readable by you only.", command: s.host.platform == "mac" ? "chmod 600 \"\(path)\"" : nil)
        }
        return DoctorResult(id, .pass, title, message: t.ownerOnly == true ? "Present, readable only by you, and it holds the token in use." : "Present, and it holds the token in use.")
    }

    static let eventTap = DoctorCheck("engine.eventTap") { s in
        let id = "engine.eventTap", title = "Input engine"
        guard let running = facts(s)?.inputEngineRunning() else { return couldNot(id, title) }
        if running { return DoctorResult(id, .pass, title, message: "The input engine is running.") }
        return DoctorResult(id, .fail, title, message: "The input engine is not running, so buttons and the wheel are not being remapped.",
                            hint: s.host.platform == "mac" ? "Check the permissions above, then restart Perch." : "Restart Perch.", openPane: s.host.platform == "mac" ? "macos:Privacy_ListenEvent" : nil)
    }

    static let deviceAccess = DoctorCheck("device.access") { s in
        let id = "device.access", title = "Device access"
        guard let list = facts(s)?.deviceAccessProblems() else { return couldNot(id, title) }
        if list.isEmpty { return DoctorResult(id, .pass, title, message: "No device reported that it could not be opened.") }
        let names = list.map(\.name).joined(separator: ", ")
        let devices: [JSONValue] = list.map { p in
            var o: [String: JSONValue] = ["name": .string(p.name)]
            if let i = p.id { o["id"] = .string(i) }
            if let c = p.cause { o["cause"] = .string(c) }
            return .object(o)
        }
        return DoctorResult(id, .warn, title, message: "\(list.count == 1 ? "1 device" : "\(list.count) devices") could not be opened: \(names).", details: ["devices": .array(devices)],
                            hint: list.first?.hint ?? "Unplug and replug the device.")
    }

    static let displayLayout = DoctorCheck("display.layout") { s in
        let id = "display.layout", title = "Display layout"
        guard let list = facts(s)?.displayFacts() else { return couldNot(id, title) }
        if list.isEmpty { return DoctorResult(id, .skip, title, message: "No display found.") }
        let rows: [JSONValue] = list.map { ["index": .num($0.index), "name": .string($0.name), "x": .num($0.x), "y": .num($0.y), "width": .num($0.width), "height": .num($0.height)] }
        for (i, a) in list.enumerated() {
            for b in list[(i + 1)...] where a.x == b.x && a.y == b.y && a.width == b.width && a.height == b.height {
                return DoctorResult(id, .warn, title, message: "Displays \(a.index) and \(b.index) have the same frame (mirrored), so a workspace cannot tell them apart.", details: ["displays": .array(rows)],
                                    hint: s.host.platform == "mac" ? "Turn off mirroring in System Settings, Displays." : "Choose Extend these displays in Settings, System, Display.")
            }
        }
        return DoctorResult(id, .pass, title, message: "\(list.count) \(list.count == 1 ? "display" : "displays"), none mirrored.", details: ["displays": .array(rows)])
    }

    static let syncReachable = DoctorCheck("sync.reachable") { s in
        let id = "sync.reachable", title = "Sync server"
        guard let f = facts(s)?.syncReachability() else { return couldNot(id, title) }
        let host = f.host.map(SecretFilter.hostOnly) ?? "the sync server"
        switch f.state {
        case "off": return DoctorResult(id, .skip, title, message: "Sync is off.")
        case "not-configured": return DoctorResult(id, .warn, title, message: "Sync is on but not set up.", hint: "Set up the server in Backup and Sync.", openPane: "perch:Backup")
        case "reachable": return DoctorResult(id, .pass, title, message: "\(host) answered.")
        default:
            let why = f.reason.map { " (\(SecretFilter.redact($0).text))" } ?? ""
            return DoctorResult(id, .warn, title, message: "\(host) did not answer\(why).", hint: "Check the network and the address in Backup and Sync.", openPane: "perch:Backup")
        }
    }

    static let backupFolder = DoctorCheck("backup.folder") { s in
        let id = "backup.folder", title = "Backup folder"
        guard let f = facts(s)?.backupFolderFacts() else { return couldNot(id, title) }
        if !f.automatic { return DoctorResult(id, .skip, title, message: "Automatic backups are off.") }
        if f.exists && f.writable { return DoctorResult(id, .pass, title, message: f.path) }
        return DoctorResult(id, .warn, title, message: "The backup folder is missing or cannot be written: \(f.path)", hint: "Choose a folder in Backup and Sync, or create this one.", openPane: "perch:Backup")
    }

    /// 50 MB of log or under 1 GB free is a warning.
    static let logLimitBytes = 50 * 1_000_000
    static let freeLimitBytes = 1_000_000_000

    static func gigabytes(_ bytes: Int) -> String { let tenths = bytes / 100_000_000; return "\(tenths / 10).\(tenths % 10)" }

    static let diskLogs = DoctorCheck("disk.logs") { s in
        let id = "disk.logs", title = "Disk and logs"
        guard let d = facts(s)?.diskFacts(), d.logBytes != nil || d.freeBytes != nil else { return couldNot(id, title) }
        var details: [String: JSONValue] = [:]
        if let p = d.logPath { details["logPath"] = .string(p) }
        if let l = d.logBytes { details["logBytes"] = .num(l) }
        if let f = d.freeBytes { details["freeBytes"] = .num(f) }
        var problems: [String] = []
        if let l = d.logBytes, l > logLimitBytes { problems.append("The log is \(l / 1_000_000) MB.") }
        if let f = d.freeBytes, f < freeLimitBytes { problems.append("Only \(gigabytes(f)) GB is free on the disk that holds Perch's settings.") }
        if !problems.isEmpty {
            return DoctorResult(id, .warn, title, message: problems.joined(separator: " "), details: .object(details), hint: "Free some space; Perch starts a fresh log when the old one passes 10 MB.")
        }
        var parts: [String] = []
        if let l = d.logBytes { parts.append("Log \(l / 1_000_000) MB") }
        if let f = d.freeBytes { parts.append("\(gigabytes(f)) GB free") }
        return DoctorResult(id, .pass, title, message: parts.joined(separator: ", ") + ".", details: .object(details))
    }
}
