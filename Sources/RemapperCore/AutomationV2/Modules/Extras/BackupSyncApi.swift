import Foundation

// Backups and sync (docs/cli-api-v2.md section 9.1). A request never names a path: a backup is one of the files the backup folder holds, found by the one lookup rule.
// Nothing here takes or returns a password, passphrase, header or token.

extension ExtrasRoutes {
    private func backupFile(_ f: BackupFileInfo, _ ctx: RouteContext) -> JSONValue {
        ["id": .string(f.name), "name": .string(f.name), "date": .string(ctx.clock.iso(f.date)), "size": .num(f.size), "automatic": .bool(f.automatic)]
    }

    /// Newest first, then by name.
    private func sortedFiles() -> [BackupFileInfo] { host.backupFiles().sorted { $0.date != $1.date ? $0.date > $1.date : $0.name < $1.name } }

    private func lookup(_ ctx: RouteContext) -> Result<(BackupFileInfo, RefMatch), Failure> {
        let files = sortedFiles()
        switch ctx.resolve(kind: "backup", ref: ctx.params["ref"] ?? "", in: files.map { RefCandidate(id: $0.name, name: $0.name) }) {
        case .failure(let f): return .failure(f)
        case .success(let (c, m)): return files.first { $0.name == c.id }.map { .success(($0, m)) } ?? .failure(.internalError())
        }
    }

    func backupList(_ ctx: RouteContext) -> HandlerResult {
        if let f = unavailable("backup", ctx) { return .failure(f) }
        let s = host.backupSettings()
        let files = sortedFiles()
        var extra: [String: JSONValue] = ["folder": ["path": .string(s.path), "isDefault": .bool(s.isDefault), "exists": .bool(s.exists)], "automatic": .bool(s.automatic), "keep": .num(s.keep),
                                          "includeMacros": .bool(s.includeMacros), "hasSavedPassphrase": .bool(s.hasSavedPassphrase)]
        if let newest = files.first { extra["lastBackup"] = .string(ctx.clock.iso(newest.date)) }
        return page(ctx, files.map { backupFile($0, ctx) }, extra: extra)
    }

    func backupShow(_ ctx: RouteContext) -> HandlerResult {
        if let f = unavailable("backup", ctx) { return .failure(f) }
        switch lookup(ctx) {
        case .failure(let f): return .failure(f)
        case .success(let (file, how)):
            switch host.backupInspect(name: file.name) {
            case .failure(let f): return .failure(f)
            case .success(let info): return .ok(inspectJSON(file, info, ctx), matched: how)
            }
        }
    }

    private func inspectJSON(_ file: BackupFileInfo, _ info: BackupInspectInfo, _ ctx: RouteContext) -> JSONValue {
        var o = backupFile(file, ctx).asObject ?? [:]
        o["createdAt"] = .string(ctx.clock.iso(info.createdAt))
        if let h = info.host { o["host"] = .string(h) }
        if let v = info.appVersion { o["appVersion"] = .string(v) }
        o["itemCount"] = .num(info.itemCount)
        o["macros"] = .string(info.macros)
        o["changes"] = .array(info.changes.map { ["item": .string($0.item), "kind": .string($0.kind), "details": .array($0.details.map { .string($0) })] })
        o["wouldChange"] = .num(info.changes.count)
        return .object(o)
    }

    func backupCreate(_ ctx: RouteContext) -> HandlerResult {
        if let f = unavailable("backup", ctx) { return .failure(f) }
        let handle: JobHandle
        switch ctx.jobs.begin(kind: "backup.create", target: JobTarget(kind: "backup", id: "new", name: "New backup"), singleton: true) { case .failure(let f): return .failure(f); case .success(let h): handle = h }
        handle.start()
        let clock = ctx.clock
        host.backupCreate { result in
            switch result {
            case .failure(let f): handle.fail(f)
            case .success(let made):
                handle.finish(["status": "ok", "backup": ["id": .string(made.file.name), "name": .string(made.file.name), "size": .num(made.file.size), "automatic": .bool(made.file.automatic),
                                                          "date": .string(clock.iso(made.file.date))],
                               "notes": .array(made.notes.map { .string($0) })])
            }
        }
        return ctx.jobReply(handle)
    }

    private func macrosWords(_ macros: String) -> String? {
        switch macros {
        case "sealed-openable": return "Sealed macros are opened with the passphrase saved on this computer."
        case "sealed-needs-passphrase": return "Sealed macros stay out: they need a passphrase, which the API never takes."
        default: return nil
        }
    }

    func backupRestoreConfirmation(_ ctx: RouteContext) -> ConfirmationPlan {
        let undo = "A safety copy of your settings is saved first, and each mouse's history gets a snapshot. Keyboards are not touched."
        guard case .success(let (file, _)) = lookup(ctx) else { return ConfirmationPlan(effects: ["Replaces this computer's settings with a backup."], plan: [:], undo: undo) }
        var effects = ["Replaces this computer's shared settings, names and profiles with the backup made on \(ctx.clock.iso(file.date).prefix(10)).",
                       "Saves a safety copy of your settings and a history snapshot of each mouse first.",
                       "Keyboards in the backup are set aside for you to decide on in the app: nothing is written to a keyboard."]
        var changes = 0
        if case .success(let info) = host.backupInspect(name: file.name) {
            changes = info.changes.count
            if let w = macrosWords(info.macros) { effects.append(w) }
        }
        return ConfirmationPlan(effects: effects, plan: ["backup": .string(file.name), "wouldChange": .num(changes)], undo: undo)
    }

    func backupRestore(_ ctx: RouteContext) -> HandlerResult {
        if let f = unavailable("backup", ctx) { return .failure(f) }
        switch lookup(ctx) {
        case .failure(let f): return .failure(f)
        case .success(let (file, how)):
            if ctx.dryRun {
                switch host.backupInspect(name: file.name) {
                case .failure(let f): return .failure(f)
                case .success(let info): return .ok(inspectJSON(file, info, ctx).merging(["dryRun": true]), matched: how)
                }
            }
            let handle: JobHandle
            switch ctx.jobs.begin(kind: "backup.restore", target: JobTarget(kind: "backup", id: file.name, name: file.name), singleton: true) { case .failure(let f): return .failure(f); case .success(let h): handle = h }
            handle.start()
            host.backupRestore(name: file.name) { result in
                switch result {
                case .failure(let f): handle.fail(f)
                case .success(let r):
                    var o: [String: JSONValue] = ["status": "ok", "settingsChanged": .bool(r.settingsChanged), "names": .num(r.names), "keyboardsWaiting": .array(r.keyboardsWaiting.map { .string($0) }),
                                                  "macros": .string(r.macros), "notes": .array(r.notes.map { .string($0) })]
                    if let c = r.safetyCopy { o["safetyCopy"] = .string(c) }
                    if r.macros == "left-out" { o["status"] = "partial" }
                    handle.finish(.object(o))
                }
            }
            return ctx.jobReply(handle, matched: how)
        }
    }

    // MARK: Sync

    func syncJSON(_ s: SyncStatusInfo, _ ctx: RouteContext) -> JSONValue {
        var o: [String: JSONValue] = ["enabled": .bool(s.enabled), "configured": .bool(s.configured), "state": .string(s.state), "conflicts": .num(s.conflicts),
                                      "settings": ["enabled": "computer.sync.enabled", "folder": "computer.sync.folder"]]
        if let d = s.lastSynced { o["lastSynced"] = .string(ctx.clock.iso(d)) }
        if let d = s.detail, !d.isEmpty { o["detail"] = .string(SecretFilter.redact(d).text) }
        if let e = s.error, !e.isEmpty { o["error"] = .string(SecretFilter.redact(e).text) }
        if let h = s.host, !h.isEmpty { o["host"] = .string(SecretFilter.hostOnly(h)) }
        return .object(o)
    }

    func syncStatus(_ ctx: RouteContext) -> HandlerResult {
        if let f = unavailable("sync", ctx) { return .failure(f) }
        return .ok(syncJSON(host.syncStatus(), ctx))
    }

    func syncNow(_ ctx: RouteContext) -> HandlerResult {
        if let f = unavailable("sync", ctx) { return .failure(f) }
        let s = host.syncStatus()
        if !s.enabled { return .failure(.validation("Sync is off.", problems: [Failure.problem(path: "sync", code: "off", message: "Sync is off.")], hint: "Turn it on in Backup and Sync (computer.sync.enabled).")) }
        if !s.configured { return .failure(.validation("Sync is not set up.", problems: [Failure.problem(path: "sync", code: "not-configured", message: "Sync is not set up.")], hint: "Set up the server in Backup and Sync.")) }
        let handle: JobHandle
        switch ctx.jobs.begin(kind: "sync.now", target: JobTarget(kind: "sync", id: "sync", name: "Sync"), singleton: true) { case .failure(let f): return .failure(f); case .success(let h): handle = h }
        handle.start()
        let clock = ctx.clock
        host.syncNow { result in
            switch result {
            case .failure(let f): handle.fail(Failure(f.code, SecretFilter.redact(f.message).text, details: f.details, hint: f.hint))
            case .success(let after):
                switch after.state {
                case "error": handle.fail(Failure(.internal, SecretFilter.redact(after.error ?? "Sync failed.").text), result: ["status": "failed", "state": "error"])
                case "conflicts", "needs-choice":
                    var o: [String: JSONValue] = ["status": "partial", "state": .string(after.state), "conflicts": .num(after.conflicts), "message": "Sync needs you to choose in the app."]
                    if let d = after.lastSynced { o["lastSynced"] = .string(clock.iso(d)) }
                    handle.finish(.object(o))
                default:
                    var o: [String: JSONValue] = ["status": "ok", "state": .string(after.state)]
                    if let d = after.lastSynced { o["lastSynced"] = .string(clock.iso(d)) }
                    if let d = after.detail, !d.isEmpty { o["detail"] = .string(SecretFilter.redact(d).text) }
                    handle.finish(.object(o))
                }
            }
        }
        return ctx.jobReply(handle)
    }
}
