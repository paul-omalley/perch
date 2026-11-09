import Foundation

// History snapshots and device health (docs/cli-api-v2.md section 9.1).

extension ExtrasRoutes {
    // MARK: History

    private func deviceRef(_ d: HistoryDeviceInfo) -> JSONValue { ["id": .string(d.id), "name": .string(d.name)] }

    private func lookupDevice(_ ctx: RouteContext) -> Result<(HistoryDeviceInfo, RefMatch), Failure> {
        let devices = host.historyDevices()
        switch ctx.resolve(kind: "device", ref: ctx.params["device"] ?? "", in: devices.map { RefCandidate(id: $0.id, name: $0.name) }) {
        case .failure(let f): return .failure(f)
        case .success(let (c, m)): return devices.first { $0.id == c.id }.map { .success(($0, m)) } ?? .failure(.internalError())
        }
    }

    private func snapshotName(_ s: HistorySnapshotInfo, _ ctx: RouteContext) -> String { ctx.clock.iso(s.date) }

    private func snapshotList(_ device: HistoryDeviceInfo) -> [HistorySnapshotInfo] {
        host.historySnapshots(device: device.id).sorted { $0.date != $1.date ? $0.date > $1.date : $0.id < $1.id }
    }

    private func lookupSnapshot(_ ctx: RouteContext, _ device: HistoryDeviceInfo) -> Result<(HistorySnapshotInfo, RefMatch), Failure> {
        let list = snapshotList(device)
        switch ctx.resolve(kind: "snapshot", ref: ctx.params["snapshot"] ?? "", in: list.map { RefCandidate(id: $0.id, name: snapshotName($0, ctx)) }) {
        case .failure(let f): return .failure(f)
        case .success(let (c, m)): return list.first { $0.id == c.id }.map { .success(($0, m)) } ?? .failure(.internalError())
        }
    }

    private func snapshotJSON(_ s: HistorySnapshotInfo, _ ctx: RouteContext) -> JSONValue {
        var o: [String: JSONValue] = ["id": .string(s.id), "date": .string(ctx.clock.iso(s.date)), "reason": .string(s.reason)]
        if let n = s.note, !n.isEmpty { o["note"] = .string(n) }
        return .object(o)
    }

    func historyList(_ ctx: RouteContext) -> HandlerResult {
        if let f = unavailable("history", ctx) { return .failure(f) }
        let devices = host.historyDevices().sorted { Ref.order(RefCandidate(id: $0.id, name: $0.name), RefCandidate(id: $1.id, name: $1.name)) }
        return page(ctx, devices.map { d in
            var o: [String: JSONValue] = ["device": deviceRef(d), "kind": .string(d.kind), "count": .num(d.count)]
            if let l = d.latest { o["latest"] = .string(ctx.clock.iso(l)) }
            return .object(o)
        })
    }

    func historyDevice(_ ctx: RouteContext) -> HandlerResult {
        if let f = unavailable("history", ctx) { return .failure(f) }
        switch lookupDevice(ctx) {
        case .failure(let f): return .failure(f)
        case .success(let (d, how)):
            let rows = snapshotList(d).map { snapshotJSON($0, ctx) }
            var device = deviceRef(d).asObject ?? [:]
            device["kind"] = .string(d.kind)
            let result = page(ctx, rows, extra: ["device": .object(device)])
            if case .reply(var r) = result { r.matched = how.rawValue; return .reply(r) }
            return result
        }
    }

    func historyShow(_ ctx: RouteContext) -> HandlerResult {
        if let f = unavailable("history", ctx) { return .failure(f) }
        switch lookupDevice(ctx) {
        case .failure(let f): return .failure(f)
        case .success(let (d, _)):
            switch lookupSnapshot(ctx, d) {
            case .failure(let f): return .failure(f)
            case .success(let (s, how)):
                let cmp = host.historyCompare(device: d.id, snapshot: s.id) ?? HistoryComparison(changes: [], restorable: false, restoreNote: "The device cannot be read right now.")
                var o = snapshotJSON(s, ctx).asObject ?? [:]
                o["device"] = deviceRef(d)
                o["changes"] = .array(cmp.changes.map { .string($0) })
                o["wouldChange"] = .num(cmp.changes.count)
                o["restorable"] = .bool(cmp.restorable)
                if let n = cmp.restoreNote { o["restoreNote"] = .string(n) }
                return .ok(.object(o), matched: how)
            }
        }
    }

    func historySave(_ ctx: RouteContext) -> HandlerResult {
        if let f = unavailable("history", ctx) { return .failure(f) }
        var note: String?
        switch text(ctx.body, "note") { case .failure(let f): return .failure(f); case .success(let n): note = n?.trimmingCharacters(in: .whitespacesAndNewlines) }
        switch lookupDevice(ctx) {
        case .failure(let f): return .failure(f)
        case .success(let (d, how)):
            switch host.historySave(device: d.id, note: (note?.isEmpty ?? true) ? nil : note) {
            case .failure(let f): return .failure(f)
            case .success(let s):
                var reply = Reply(["snapshot": snapshotJSON(s, ctx), "device": deviceRef(d), "message": .string("Saved a snapshot of \(d.name)")], status: 201)
                reply.matched = how.rawValue
                return .reply(reply)
            }
        }
    }

    func historyRestoreConfirmation(_ ctx: RouteContext) -> ConfirmationPlan {
        let undo = "The current state is saved first as a \"Before a restore\" snapshot; restoring that one puts it back."
        guard case .success(let (d, _)) = lookupDevice(ctx), case .success(let (s, _)) = lookupSnapshot(ctx, d) else {
            return ConfirmationPlan(effects: ["Restores a device's settings from a snapshot."], plan: [:], undo: undo)
        }
        let cmp = host.historyCompare(device: d.id, snapshot: s.id)
        var effects = ["Puts \(d.name) back the way it was on \(ctx.clock.iso(s.date).prefix(10)): \(plural(cmp?.changes.count ?? 0, "change")).",
                       "Saves the current state first as a \"Before a restore\" snapshot."]
        if d.kind == "keyboard" { effects.append("Writes the keyboard's own memory: it must be plugged in by cable, and it can take a while.") }
        return ConfirmationPlan(effects: effects, plan: ["device": .string(d.id), "snapshot": .string(s.id), "wouldChange": .num(cmp?.changes.count ?? 0)], undo: undo)
    }

    func historyRestore(_ ctx: RouteContext) -> HandlerResult {
        if let f = unavailable("history", ctx) { return .failure(f) }
        switch lookupDevice(ctx) {
        case .failure(let f): return .failure(f)
        case .success(let (d, _)):
            switch lookupSnapshot(ctx, d) {
            case .failure(let f): return .failure(f)
            case .success(let (s, how)):
                let cmp = host.historyCompare(device: d.id, snapshot: s.id)
                if ctx.dryRun {
                    return .ok(["dryRun": true, "device": deviceRef(d), "snapshot": snapshotJSON(s, ctx), "changes": .array((cmp?.changes ?? []).map { .string($0) }), "wouldChange": .num(cmp?.changes.count ?? 0),
                                "restorable": .bool(cmp?.restorable ?? false)], matched: how)
                }
                if let c = cmp, !c.restorable { return .failure(.validation(c.restoreNote ?? "That device cannot be restored now.", problems: [Failure.problem(path: "device", code: "not-restorable", message: c.restoreNote ?? "That device cannot be restored now.")])) }
                let handle: JobHandle
                switch ctx.jobs.begin(kind: "history.restore", target: JobTarget(kind: "device", id: d.id, name: d.name), singleton: true) { case .failure(let f): return .failure(f); case .success(let h): handle = h }
                handle.start()
                host.historyRestore(device: d.id, snapshot: s.id) { result in
                    switch result {
                    case .failure(let f): handle.fail(f)
                    case .success(let r):
                        handle.finish(["status": .string(r.remaining.isEmpty ? "ok" : "partial"), "changed": .num(r.changed), "remaining": .array(r.remaining.map { .string($0) }),
                                       "notes": .array(r.notes.map { .string($0) }), "savedBefore": true])
                    }
                }
                return ctx.jobReply(handle, matched: how)
            }
        }
    }

    // MARK: Health

    private func healthJSON(_ h: HealthInfo, _ ctx: RouteContext) -> JSONValue {
        var o: [String: JSONValue] = ["device": ["id": .string(h.deviceId), "name": .string(h.name)], "connected": .bool(h.connected)]
        if let p = h.batteryPercent {
            var b: [String: JSONValue] = ["percent": .num(p), "charging": .bool(h.charging), "readings": .num(h.readings)]
            if let d = h.since { b["since"] = .string(ctx.clock.iso(d)) }
            if let d = h.lastReading { b["lastReading"] = .string(ctx.clock.iso(d)) }
            if let hours = h.hoursLeft {
                b["hoursLeft"] = .number((hours * 10).rounded() / 10)
                b["daysLeft"] = .number((hours / 24 * 10).rounded() / 10)
            }
            o["battery"] = .object(b)
        }
        if let k = h.keyUse {
            o["keyUse"] = k.counting ? ["counting": true, "days": .num(k.days), "presses": .num(k.presses), "suspectedDoubleTypes": .num(k.suspectedDoubleTypes)] : ["counting": false]
        }
        return .object(o)
    }

    private func healthItems() -> [HealthInfo] {
        host.health().filter { $0.batteryPercent != nil || $0.keyUse != nil }
            .sorted { Ref.order(RefCandidate(id: $0.deviceId, name: $0.name), RefCandidate(id: $1.deviceId, name: $1.name)) }
    }

    func healthList(_ ctx: RouteContext) -> HandlerResult {
        if let f = unavailable("health", ctx) { return .failure(f) }
        return page(ctx, healthItems().map { healthJSON($0, ctx) })
    }

    func healthShow(_ ctx: RouteContext) -> HandlerResult {
        if let f = unavailable("health", ctx) { return .failure(f) }
        let items = healthItems()
        switch ctx.resolve(kind: "device", ref: ctx.params["device"] ?? "", in: items.map { RefCandidate(id: $0.deviceId, name: $0.name) }) {
        case .failure(let f): return .failure(f)
        case .success(let (c, how)):
            guard let h = items.first(where: { $0.deviceId == c.id }) else { return .failure(.internalError()) }
            return .ok(healthJSON(h, ctx), matched: how)
        }
    }

    // MARK: Mirror cameras and the break timer

    func mirrorCameras(_ ctx: RouteContext) -> HandlerResult {
        if let f = unavailable("mirror", ctx) { return .failure(f) }
        let info = host.mirrorCameras()
        let rows = info.cameras.sorted { Ref.order(RefCandidate(id: $0.id, name: $0.name), RefCandidate(id: $1.id, name: $1.name)) }
            .map { c -> JSONValue in ["id": .string(c.id), "name": .string(c.name), "selected": .bool(c.id == info.selected)] }
        return page(ctx, rows, extra: ["selected": info.selected.map { .string($0) } ?? .null, "permission": .string(info.permission)])
    }

    func breakStatus(_ ctx: RouteContext) -> HandlerResult {
        if let f = unavailable("breakTimer", ctx) { return .failure(f) }
        let b = host.breakStatus()
        var o: [String: JSONValue] = ["on": .bool(b.phase != "idle"), "phase": .string(b.phase)]
        if b.phase == "running", let left = b.secondsLeft {
            o["secondsLeft"] = .num(left)
            o["endsAt"] = .string(ctx.clock.iso(ctx.clock.now().addingTimeInterval(Double(left))))
        }
        if b.phase == "expired", let over = b.overSeconds { o["overSeconds"] = .num(over) }
        return .ok(.object(o))
    }
}
