import Foundation

// Keep Awake: status and the schedule list (docs/cli-api-v2.md section 9.1). The rules are the app's own (`KeepAwakeSchedule`, `KeepAwakeSchedules`).

public enum KeepAwakeApi {
    static let undoText = "Perch shows an Undo button for ten seconds."

    /// `days` as an API value: an array or comma text of day names (`monday`, `mon`), `weekdays`, `weekends`, `every-day`. Returns the days in week order.
    public static func parseDays(_ value: JSONValue) -> Result<[String], Failure> {
        var words: [String] = []
        if let s = value.asString { words = s.split(separator: ",").map { String($0) } }
        else if let a = value.asArray {
            for item in a {
                guard let s = item.asString else { return .failure(.invalid("days must be day names.", reason: "wrong-type", member: "days")) }
                words.append(s)
            }
        } else { return .failure(.invalid("days must be a list of day names or a comma separated text.", reason: "wrong-type", member: "days")) }
        var chosen = Set<String>()
        var problems: [JSONValue] = []
        let names = KeepAwakeSchedules.dayNames
        for (i, raw) in words.enumerated() {
            let w = raw.trimmingCharacters(in: .whitespaces).lowercased()
            if w.isEmpty { continue }
            if let full = names.first(where: { $0 == w || ($0.count > 3 && $0.hasPrefix(w) && w.count >= 3) }) { chosen.insert(full) }
            else if w == "weekdays" || w == "weekday" { chosen.formUnion(names[0..<5]) }
            else if w == "weekends" || w == "weekend" { chosen.formUnion(["saturday", "sunday"]) }
            else if ["every-day", "everyday", "every day", "daily", "all"].contains(w) { chosen.formUnion(names) }
            else { problems.append(Failure.problem(path: "days[\(i)]", code: "not-allowed", message: "\"\(raw)\" is not a day. Use monday to sunday, weekdays, weekends or every-day.", allowed: names + ["weekdays", "weekends", "every-day"])) }
        }
        if !problems.isEmpty { return .failure(.validation("Some days are not days.", problems: problems)) }
        if chosen.isEmpty { return .success(names) }                    // none means every day, as the typed form does
        return .success(names.filter { chosen.contains($0) })
    }

    /// "HH:mm" from "H:mm" or "HH:mm".
    public static func clockTime(_ text: String) -> String? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count <= 2, parts[1].count == 2, let h = Int(parts[0]), let m = Int(parts[1]), (0...23).contains(h), (0...59).contains(m) else { return nil }
        return String(format: "%02d:%02d", h, m)
    }

    public static func json(_ s: KeepAwakeSchedule, index: Int, now: Date, calendar: Calendar) -> JSONValue {
        ["id": .string(String(index)), "index": .num(index), "days": .array(s.days.map { .string($0) }), "from": .string(s.from), "to": .string(s.to), "enabled": .bool(s.enabled),
         "summary": .string(s.summary), "activeNow": .bool(KeepAwakeSchedules.activeWindowEnd([s], now: now, calendar: calendar) != nil)]
    }
}

extension ExtrasRoutes {
    private func guardFeature(_ ctx: RouteContext) -> Failure? { unavailable("keepAwake", ctx) }

    func keepAwakeStatus(_ ctx: RouteContext) -> HandlerResult {
        if let f = guardFeature(ctx) { return .failure(f) }
        let s = host.keepAwakeStatus()
        let list = host.keepAwakeSchedules()
        let now = ctx.clock.now(), cal = calendar(ctx)
        var o: [String: JSONValue] = ["on": .bool(s.on), "defaultMinutes": s.defaultMinutes.map { .num($0) } ?? .null,
                                      "schedules": ["count": .num(list.count), "enabled": .num(list.filter(\.enabled).count),
                                                    "activeNow": .bool(KeepAwakeSchedules.activeWindowEnd(list, now: now, calendar: cal) != nil)]]
        if s.on {
            if let m = s.mode { o["mode"] = .string(m) }
            if let r = s.reason { o["reason"] = .string(r) }
            if let end = s.endsAt { o["endsAt"] = .string(ctx.clock.iso(end)); o["secondsLeft"] = .num(max(Int(end.timeIntervalSince(now).rounded(.up)), 0)) }
        }
        return .ok(.object(o))
    }

    func scheduleList(_ ctx: RouteContext) -> HandlerResult {
        if let f = guardFeature(ctx) { return .failure(f) }
        let now = ctx.clock.now(), cal = calendar(ctx)
        let rows = host.keepAwakeSchedules().enumerated().map { KeepAwakeApi.json($0.element, index: $0.offset + 1, now: now, calendar: cal) }
        return page(ctx, rows)
    }

    /// `{id}` as an index into the list now, or the failure.
    private func index(_ ctx: RouteContext, in list: [KeepAwakeSchedule]) -> Result<Int, Failure> {
        let ref = ctx.params["id"] ?? ""
        guard let n = Int(ref), n >= 1, n <= list.count else {
            return .failure(Failure.notFound(kind: "schedule", ref: ref, message: list.isEmpty ? "There are no Keep Awake schedules." : "There is no schedule \"\(ref)\". There are \(list.count): 1 to \(list.count).",
                                             hint: "perch keep-awake schedule list shows the numbers."))
        }
        return .success(n - 1)
    }

    private func edit(_ ctx: RouteContext, undo: String? = nil, _ change: @escaping ([KeepAwakeSchedule]) -> [KeepAwakeSchedule]?) -> Failure? {
        switch host.editKeepAwakeSchedules(source: source(ctx), undo: undo, change) {
        case .applied: return nil
        case .declined: return Failure(.conflict, "The schedules changed while they were being edited. Nothing was changed.", details: ["reason": "changed"], hint: "Read them again and repeat the change.")
        case .timedOut: return timeBusy()
        }
    }

    func scheduleAdd(_ ctx: RouteContext) -> HandlerResult {
        if let f = guardFeature(ctx) { return .failure(f) }
        let body = ctx.body
        var new: KeepAwakeSchedule
        if let t = body["text"] {
            guard let text = t.asString else { return .failure(.invalid("text must be text.", reason: "wrong-type", member: "text")) }
            if let other = ["days", "from", "to", "enabled"].first(where: { body[$0] != nil }) {
                return .failure(.invalid("Give either text or \(other), not both.", reason: "exclusive", member: "text", hint: "text is the typed form: weekdays 09:00 to 17:00"))
            }
            guard let parsed = KeepAwakeSchedules.parse(text) else {
                return .failure(.validation("Perch could not read that schedule.", problems: [Failure.problem(path: "text", code: "unreadable",
                    message: "Include a start and end time like 09:00 to 17:00, and optionally days (Monday to Friday, weekdays, weekends).")]))
            }
            new = parsed
        } else {
            var problems: [JSONValue] = []
            func time(_ member: String) -> String? {
                guard let v = body[member] else { problems.append(Failure.problem(path: member, code: "required", message: "\(member) is required (HH:mm).")); return nil }
                guard let s = v.asString, let t = KeepAwakeApi.clockTime(s) else { problems.append(Failure.problem(path: member, code: "bad-time", message: "\(member) must be a time like 09:00.")); return nil }
                return t
            }
            let from = time("from"), to = time("to")
            var days = KeepAwakeSchedules.dayNames
            if let d = body["days"] {
                switch KeepAwakeApi.parseDays(d) {
                case .success(let list): days = list
                case .failure(let f): if f.code == .validationFailed { problems += f.details?["problems"]?.asArray ?? [] } else { return .failure(f) }
                }
            }
            var enabled = true
            if let e = body["enabled"] { guard let b = e.asBool else { return .failure(.invalid("enabled must be true or false.", reason: "wrong-type", member: "enabled")) }; enabled = b }
            if let from, let to, let a = KeepAwakeSchedule.minutes(from), let b = KeepAwakeSchedule.minutes(to), a >= b {
                problems.append(Failure.problem(path: "to", code: "out-of-range", message: "to must be after from: a schedule stays within one day."))
            }
            if !problems.isEmpty { return .failure(.validation("That is not a schedule Keep Awake can use.", problems: problems)) }
            new = KeepAwakeSchedule(days: days, from: from ?? "", to: to ?? "", enabled: enabled)
        }
        let list = host.keepAwakeSchedules()
        let now = ctx.clock.now(), cal = calendar(ctx)
        var data: [String: JSONValue] = ["schedule": KeepAwakeApi.json(new, index: list.count + 1, now: now, calendar: cal), "count": .num(list.count + 1), "message": .string("Added \(new.summary)")]
        if ctx.dryRun { data["dryRun"] = true; return .ok(.object(data)) }
        let made = new
        if let f = edit(ctx, { live in live + [made] }) { return .failure(f) }
        var reply = Reply(.object(data), status: 201)
        reply.matched = nil
        return .reply(reply)
    }

    func scheduleSet(_ ctx: RouteContext) -> HandlerResult {
        if let f = guardFeature(ctx) { return .failure(f) }
        let list = host.keepAwakeSchedules()
        let at: Int
        switch index(ctx, in: list) { case .failure(let f): return .failure(f); case .success(let n): at = n }
        let before = list[at]
        var after = before
        if !["days", "from", "to", "enabled"].contains(where: { ctx.body[$0] != nil }) {
            return .failure(.invalid("Give at least one of days, from, to or enabled.", reason: "missing-member", member: "enabled"))
        }
        var problems: [JSONValue] = []
        if let v = ctx.body["days"] {
            switch KeepAwakeApi.parseDays(v) {
            case .success(let d): after.days = d
            case .failure(let f): if f.code == .validationFailed { problems += f.details?["problems"]?.asArray ?? [] } else { return .failure(f) }
            }
        }
        for (member, set) in [("from", { (s: inout KeepAwakeSchedule, t: String) in s.from = t }), ("to", { (s: inout KeepAwakeSchedule, t: String) in s.to = t })] {
            guard let v = ctx.body[member] else { continue }
            guard let s = v.asString, let t = KeepAwakeApi.clockTime(s) else { problems.append(Failure.problem(path: member, code: "bad-time", message: "\(member) must be a time like 09:00.")); continue }
            set(&after, t)
        }
        if let e = ctx.body["enabled"] { guard let b = e.asBool else { return .failure(.invalid("enabled must be true or false.", reason: "wrong-type", member: "enabled")) }; after.enabled = b }
        if problems.isEmpty, let a = KeepAwakeSchedule.minutes(after.from), let b = KeepAwakeSchedule.minutes(after.to), a >= b {
            problems.append(Failure.problem(path: "to", code: "out-of-range", message: "to must be after from: a schedule stays within one day."))
        }
        if !problems.isEmpty { return .failure(.validation("That is not a schedule Keep Awake can use.", problems: problems)) }
        let now = ctx.clock.now(), cal = calendar(ctx)
        let changed = after != before
        var data: [String: JSONValue] = ["schedule": KeepAwakeApi.json(after, index: at + 1, now: now, calendar: cal), "previous": KeepAwakeApi.json(before, index: at + 1, now: now, calendar: cal),
                                         "changed": .bool(changed), "message": .string(changed ? "Updated \(after.summary)" : "Nothing to change.")]
        if ctx.dryRun { data["dryRun"] = true; return .ok(.object(data)) }
        if changed {
            let (original, updated, position) = (before, after, at)
            if let f = edit(ctx, { live in
                guard live.indices.contains(position), live[position] == original else { return nil }
                var l = live; l[position] = updated; return l
            }) { return .failure(f) }
        }
        return .ok(.object(data))
    }

    func scheduleRemove(_ ctx: RouteContext) -> HandlerResult {
        if let f = guardFeature(ctx) { return .failure(f) }
        let list = host.keepAwakeSchedules()
        let at: Int
        switch index(ctx, in: list) { case .failure(let f): return .failure(f); case .success(let n): at = n }
        let gone = list[at]
        let now = ctx.clock.now(), cal = calendar(ctx)
        var data: [String: JSONValue] = ["removed": KeepAwakeApi.json(gone, index: at + 1, now: now, calendar: cal), "count": .num(list.count - 1), "undo": .string(KeepAwakeApi.undoText),
                                         "message": .string("Removed \(gone.summary)")]
        if ctx.dryRun { data["dryRun"] = true; return .ok(.object(data)) }
        if let f = edit(ctx, undo: "Deleted the schedule", { live in
            guard live.indices.contains(at), live[at] == gone else { return nil }
            var l = live; l.remove(at: at); return l
        }) { return .failure(f) }
        return .ok(.object(data))
    }
}
