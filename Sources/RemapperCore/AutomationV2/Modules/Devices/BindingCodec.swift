import Foundation

// Trigger ids, binding ids and the action spec of the API (docs/cli-api-v2.md sections 5.1 and 9). Pure: no app, no system calls. The shared file format stores a binding as
// `{trigger:{kind,value}, action:{kind,...}, note?}`; the API writes the same things in words a person can type. Mirrors BindingCodec.cs on Windows: same ids, same checks.

public struct TriggerRef: Equatable, Hashable, Sendable {
    public var kind: String
    public var value: Int
    public init(kind: String, value: Int) { self.kind = kind; self.value = value }
}

public enum BindingCodec {
    public static let triggerKinds = ["hidBit", "key", "wheel", "control", "gesture"]
    static let wheelNames = ["up", "down", "tiltLeft", "tiltRight"]

    // MARK: Trigger ids

    /// `hidBit-5`, `key-105`, `wheel-up`, `control-0x53`, `gesture-30`.
    public static func triggerId(_ t: TriggerRef) -> String {
        switch t.kind {
        case "wheel": return "wheel-" + (t.value >= 0 && t.value < wheelNames.count ? wheelNames[t.value] : String(t.value))
        case "control": return "control-0x" + String(t.value, radix: 16)
        default: return "\(t.kind)-\(t.value)"
        }
    }

    /// Reads a trigger id (`hidBit-5`, `hidBit:5`, `wheel-tiltLeft`, `control-0x53`, `control-83`). Words are matched by their exact spelling.
    public static func parseTrigger(_ text: String) -> TriggerRef? {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard let cut = t.firstIndex(where: { $0 == "-" || $0 == ":" }) else { return nil }
        let kind = String(t[t.startIndex..<cut]), rest = String(t[t.index(after: cut)...])
        guard triggerKinds.contains(kind), !rest.isEmpty else { return nil }
        if kind == "wheel", let i = wheelNames.firstIndex(of: rest) { return TriggerRef(kind: kind, value: i) }
        let value: Int?
        if rest.lowercased().hasPrefix("0x") { value = Int(rest.dropFirst(2), radix: 16) } else { value = Int(rest) }
        guard let v = value, v >= 0, v <= 0xFFFF_FFF else { return nil }
        if kind == "wheel", v >= wheelNames.count { return nil }
        return TriggerRef(kind: kind, value: v)
    }

    /// A stored trigger `{kind, value}`.
    public static func trigger(of stored: JSONValue?) -> TriggerRef? {
        guard let k = stored?["kind"]?.asString, let v = stored?["value"]?.asInt else { return nil }
        return TriggerRef(kind: k, value: v)
    }

    public static func storedTrigger(_ t: TriggerRef) -> JSONValue { ["kind": .string(t.kind), "value": .num(t.value)] }

    /// What the hardware calls the control, for `device show`.
    public static func hardwareId(_ t: TriggerRef) -> String {
        switch t.kind {
        case "hidBit": return "HID bit \(t.value) (button \(t.value + 1))"
        case "key": return "virtual key \(t.value)"
        case "wheel": return "wheel notch \(t.value)"
        case "control": return "Logitech CID 0x" + String(t.value, radix: 16)
        default: return "gesture \(t.value)"
        }
    }

    // MARK: Binding ids

    /// `<device>~<app>~<trigger id>`, with an empty device or app when the scope has none: `istPro~~hidBit-5`, `~com.apple.Safari~wheel-up`. Derived, never stored, so it
    /// cannot go out of step with the file; it changes only when the binding's scope or trigger does.
    public static func bindingId(device: String?, app: String?, trigger: TriggerRef) -> String { "\(device ?? "")~\(app ?? "")~\(triggerId(trigger))" }

    public static func parseBindingId(_ text: String) -> (device: String?, app: String?, trigger: TriggerRef)? {
        guard let first = text.firstIndex(of: "~"), let last = text.lastIndex(of: "~"), first < last else { return nil }
        let device = String(text[text.startIndex..<first]), app = String(text[text.index(after: first)..<last]), trig = String(text[text.index(after: last)...])
        guard let t = parseTrigger(trig) else { return nil }
        return (device.isEmpty ? nil : device, app.isEmpty ? nil : app, t)
    }

    /// `<device>~<app>`: a profile's id.
    public static func profileId(device: String?, app: String?) -> String { "\(device ?? "")~\(app ?? "")" }

    public static func parseProfileId(_ text: String) -> (device: String?, app: String?)? {
        guard let cut = text.firstIndex(of: "~") else { return nil }
        let device = String(text[text.startIndex..<cut]), app = String(text[text.index(after: cut)...])
        return (device.isEmpty ? nil : device, app.isEmpty ? nil : app)
    }

    // MARK: Catalogue facts (derived from the shared catalogue)

    static let noteSensitiveKinds: Set<String> = ["launch", "shell", "typeText"]
    static let modeKinds: Set<String> = ["effects", "pointerSpeed", "scrollMode"]

    struct CatalogueFacts {
        var entries: [String: (title: String, spec: JSONValue?)] = [:]
        var order: [String] = []
        var mediaKeys: Set<String> = []
        var systemActions: Set<String> = []
    }

    static let catalogue: CatalogueFacts = {
        var f = CatalogueFacts()
        for e in ActionCatalog.entries {
            let spec = e.spec.flatMap { try? JSONValue.of($0) }
            f.entries[e.id] = (e.title, spec)
            f.order.append(e.id)
            if let s = spec {
                if let m = s["mediaKey"]?.asString { f.mediaKeys.insert(m) }
                if let a = s["systemAction"]?.asString { f.systemActions.insert(a) }
            }
        }
        return f
    }()

    /// The members that decide whether a stored action is a catalogue entry (the rest is the preset's label).
    static let identityMembers = ["kind", "keyCode", "modifiers", "systemAction", "button", "clickCount", "mediaKey", "direction"]

    static func identity(_ spec: JSONValue) -> [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        for k in identityMembers {
            guard let v = spec[k], !v.isNull else { continue }
            if k == "modifiers" {
                let names = (v.asArray ?? []).compactMap { $0.asString }.sorted()
                if names.isEmpty { continue }
                out[k] = .array(names.map { .string($0) })
            } else if k == "clickCount", v.asInt == 1 { continue } else { out[k] = v }
        }
        return out
    }

    // MARK: Action context

    public struct ActionContext {
        public var macros: [(id: String, name: String)]
        public var parseShortcut: (String) -> [String: JSONValue]?
        public var describeShortcut: (JSONValue) -> String?
        public var support: (JSONValue) -> String?
        public init(macros: [(id: String, name: String)] = [], parseShortcut: @escaping (String) -> [String: JSONValue]? = { _ in nil },
                    describeShortcut: @escaping (JSONValue) -> String? = { _ in nil }, support: @escaping (JSONValue) -> String? = { _ in nil }) {
            self.macros = macros; self.parseShortcut = parseShortcut; self.describeShortcut = describeShortcut; self.support = support
        }
    }

    // MARK: Stored action to the API's view

    public static func actionView(_ stored: JSONValue, _ ctx: ActionContext, depth: Int = 0) -> JSONValue {
        var o: [String: JSONValue] = [:]
        let kind = stored["kind"]?.asString ?? "none"
        func finish(_ title: String) -> JSONValue { o["title"] = .string(title); return .object(o) }

        // A catalogue choice: by preset, else by what the action is.
        if let preset = stored["preset"]?.asString, let e = catalogue.entries[preset], e.spec != nil, kind != "shortcut" || stored["target"]?.asString == nil {
            o["kind"] = "catalogue"; o["id"] = .string(preset)
            return finish(e.title)
        }
        if ["shortcut", "system", "mouseClick", "media", "scrollStep"].contains(kind), stored["target"]?.asString == nil {
            let me = identity(stored)
            if let id = catalogue.order.first(where: { catalogue.entries[$0]?.spec.map { identity($0) == me } ?? false }), let e = catalogue.entries[id] {
                o["kind"] = "catalogue"; o["id"] = .string(id)
                return finish(e.title)
            }
        }
        o["kind"] = .string(kind)
        switch kind {
        case "shortcut":
            let text = ctx.describeShortcut(stored) ?? stored["target"]?.asString
            if let text { o["shortcut"] = .string(text) }
            if let k = stored["keyCode"], !k.isNull { o["keyCode"] = k }
            if let m = stored["modifiers"], !(m.asArray ?? []).isEmpty { o["modifiers"] = m }
            return finish(text.map { "Shortcut \($0)" } ?? "Keyboard shortcut")
        case "macro":
            let id = stored["target"]?.asString ?? ""
            let name = ctx.macros.first { $0.id.lowercased() == id.lowercased() }?.name
            o["target"] = .string(id); o["macro"] = .opt(name)
            return finish(name.map { "Run macro \($0)" } ?? "Run a macro (not found)")
        case "effects", "pointerSpeed", "scrollMode":
            let mode = stored["mode"]?.asString == "toggle" ? "toggle" : "hold"
            o["mode"] = .string(mode)
            if kind == "pointerSpeed", let f = stored["speedFactor"]?.asDouble { o["speedPercent"] = .number((f * 100).rounded()) }
            let name = kind == "effects" ? "Highlighter / magnifier" : (kind == "pointerSpeed" ? "Slow pointer" : "Scroll mode")
            return finish("\(name) (\(mode))")
        case "launch", "shell", "typeText":
            let target = stored["target"]?.asString ?? ""
            o["target"] = .string(target); o["sensitive"] = true
            return finish(kind == "launch" ? "Open \(target)" : (kind == "shell" ? "Run \(target)" : "Type text"))
        case "mouseClick":
            if let b = stored["button"] { o["button"] = b }
            if let c = stored["clickCount"] { o["clickCount"] = c }
            return finish("Mouse button \(stored["button"]?.asInt ?? 0)")
        case "media": if let m = stored["mediaKey"] { o["mediaKey"] = m }; return finish("Media key \(stored["mediaKey"]?.asString ?? "")")
        case "scrollStep": if let d = stored["direction"] { o["direction"] = d }; return finish("Scroll \(stored["direction"]?.asString ?? "")")
        case "system": if let a = stored["systemAction"] { o["systemAction"] = a }; return finish("System action \(stored["systemAction"]?.asString ?? "")")
        case "haptic": if let w = stored["waveform"] { o["waveform"] = w }; return finish("Haptic pulse")
        case "gesture":
            let g = stored["gesture"]
            o["threshold"] = g?["threshold"] ?? 100; o["freezePointer"] = g?["freezePointer"] ?? true; o["showFeedback"] = g?["showFeedback"] ?? true
            // Only a mouse gesture says so, as in the file: a ball gesture is shown as it always was.
            if g?["style"]?.asString == "mouse" { o["style"] = "mouse" }
            var actions: [String: JSONValue] = [:]
            for (k, v) in g?["actions"]?.asObject ?? [:] where depth < 2 { actions[k] = actionView(v, ctx, depth: depth + 1) }
            o["actions"] = .object(actions)
            return finish("Gesture button, \(actions.count) action\(actions.count == 1 ? "" : "s")")
        case "press":
            let p = stored["press"]
            o["longPressSeconds"] = p?["longPressSeconds"] ?? .number(0.45)
            var actions: [String: JSONValue] = [:]
            for (k, v) in p?["actions"]?.asObject ?? [:] where depth < 2 { actions[k] = actionView(v, ctx, depth: depth + 1) }
            o["actions"] = .object(actions)
            return finish("Short and long press, \(actions.count) action\(actions.count == 1 ? "" : "s")")
        case "ring":
            // A ring stored without its slots is the Options+ defaults, as the app reads it.
            let stored = stored["ring"]?["slots"]?.asArray ?? (try? JSONValue.of(ActionsRingSpec.optionsPlusDefaults))?["slots"]?.asArray ?? []
            let slots = Array(stored.prefix(ActionsRingSpec.maxSlots))
            o["slots"] = .array(depth < 2 ? slots.map { actionView($0, ctx, depth: depth + 1) } : [])
            return finish(ActionsRingSpec.summary(actions: slots.filter { $0["kind"]?.asString != "none" }.count))
        case "passthrough": return finish("Normal behaviour")
        case "none": return finish("Nothing (swallow)")
        default: return finish(kind)
        }
    }

    // MARK: The API's action to the stored one

    static func problem(_ path: String, _ code: String, _ message: String, allowed: [String]? = nil, min: Double? = nil, max: Double? = nil) -> JSONValue {
        Failure.problem(path: path, code: code, message: message, allowed: allowed, min: min, max: max)
    }

    static let actionMembers: [String: [String]] = [
        "catalogue": ["id"], "shortcut": ["shortcut", "keyCode", "modifiers"], "macro": ["target", "macro"], "effects": ["mode"], "pointerSpeed": ["mode", "speedPercent"], "scrollMode": ["mode"],
        "launch": ["target", "sensitive"], "shell": ["target", "sensitive"], "typeText": ["target", "sensitive"], "mouseClick": ["button", "clickCount"], "media": ["mediaKey"],
        "scrollStep": ["direction"], "system": ["systemAction"], "haptic": ["waveform"], "gesture": ["threshold", "freezePointer", "showFeedback", "style", "actions"],
        "press": ["longPressSeconds", "actions"], "ring": ["slots"], "none": [], "passthrough": [],
    ]
    public static var actionKinds: [String] { ["catalogue", "shortcut", "macro", "effects", "pointerSpeed", "scrollMode", "launch", "shell", "typeText", "mouseClick", "media", "scrollStep", "system", "haptic", "gesture", "press", "ring", "none", "passthrough"] }

    /// Builds the stored action from the API's. Problems name the member (`action.shortcut`). `inside` is true for the actions of a gesture, a short and long press or an Actions Ring slot,
    /// which cannot hold another gesture, press or ring. `inSlot` marks an Actions Ring slot, which may run a macro (the engine fires a slot with macros allowed); a gesture's or a
    /// press's action may not.
    public static func buildAction(_ input: JSONValue?, path: String = "action", inside: Bool = false, inSlot: Bool = false, lenient: Bool = false, _ ctx: ActionContext) -> Result<JSONValue, [JSONValue]> {
        if let text = input?.asString {
            guard let expanded = shorthand(text) else { return .failure([problem(path, "unreadable", "\"\(text)\" is not an action: give a catalogue id, kind:value (shortcut:ctrl+alt+t) or a JSON action.")]) }
            return buildAction(expanded, path: path, inside: inside, inSlot: inSlot, lenient: lenient, ctx)
        }
        guard let o = input?.asObject, let kind = o["kind"]?.asString else {
            return .failure([problem(path, "missing-kind", "An action needs a kind: one of \(actionKinds.joined(separator: ", ")).", allowed: actionKinds)])
        }
        guard let members = actionMembers[kind] else { return .failure([problem("\(path).kind", "not-allowed", "\"\(kind)\" is not an action kind.", allowed: actionKinds)]) }
        var problems: [JSONValue] = []
        for k in o.keys.sorted() where k != "kind" && k != "title" && !members.contains(k) { problems.append(problem("\(path).\(k)", "unknown-member", "\(kind) actions do not take \(k).")) }
        if !problems.isEmpty { return .failure(problems) }
        if inside, ["gesture", "press", "ring"].contains(kind) || (inside && !inSlot && kind == "macro") {
            return .failure([problem("\(path).kind", "not-allowed", "A gesture, short and long press or Actions Ring cannot hold a \(kind) action.")])
        }
        func str(_ k: String) -> String? { o[k]?.asString }
        func fail(_ member: String, _ code: String, _ message: String) -> Result<JSONValue, [JSONValue]> { .failure([problem("\(path).\(member)", code, message)]) }
        var out: [String: JSONValue] = ["kind": .string(kind)]
        switch kind {
        case "catalogue":
            guard let id = str("id") else { return fail("id", "missing", "Give the catalogue id (perch action list).") }
            guard let e = catalogue.entries[id] else { return fail("id", "not-found", "\"\(id)\" is not in the action catalogue.") }
            guard var spec = e.spec?.asObject else {
                return fail("id", "needs-details", "\"\(id)\" needs details: use its own kind (for example {\"kind\":\"effects\",\"mode\":\"hold\"}).")
            }
            if id != ActionCatalog.disable { spec["preset"] = .string(id) }        // "Nothing" stores no preset, as the Buttons page does
            out = spec
        case "shortcut":
            // A shown shortcut carries both the text and the stored key code: the key code wins (it is what every platform reads), so a shown action can be sent back.
            if let code = o["keyCode"]?.asInt {
                guard code >= 0, code <= 127 else { return fail("keyCode", "out-of-range", "keyCode is a macOS virtual key code, 0 to 127.") }
                out["keyCode"] = .num(code)
                let mods = (o["modifiers"]?.asArray ?? []).compactMap { $0.asString }
                for m in mods where !["command", "shift", "option", "control", "fn"].contains(m) { return fail("modifiers", "not-allowed", "\"\(m)\" is not a modifier: command, shift, option, control or fn.") }
                if !mods.isEmpty { out["modifiers"] = .array(mods.map { .string($0) }) }
            } else if let text = str("shortcut") {
                guard let parts = ctx.parseShortcut(text) else { return fail("shortcut", "unreadable", "\"\(text)\" is not a shortcut this computer can type, for example ctrl+alt+t.") }
                for (k, v) in parts { out[k] = v }
            } else { return fail("shortcut", "missing", "Give shortcut (text such as ctrl+alt+t).") }
            out["preset"] = "shortcut"
        case "macro":
            guard let ref = str("target"), !ref.isEmpty else { return fail("target", "missing", "Give the macro's id or name.") }
            switch Ref.resolve(kind: "macro", ref: ref, in: ctx.macros.map { RefCandidate(id: $0.id, name: $0.name) }) {
            case .failure(let f): return fail("target", f.code == .ambiguous ? "ambiguous" : "not-found", f.message)
            case .success(let (c, _)): out["target"] = .string(c.id.lowercased())
            }
        case "effects", "pointerSpeed", "scrollMode":
            let mode = str("mode") ?? "hold"
            guard mode == "hold" || mode == "toggle" else { return .failure([problem("\(path).mode", "not-allowed", "mode is hold or toggle.", allowed: ["hold", "toggle"])]) }
            out["mode"] = .string(mode)
            if kind == "pointerSpeed", let p = o["speedPercent"] {
                guard let n = p.asDouble, n >= 5, n <= 100 else { return .failure([problem("\(path).speedPercent", "out-of-range", "speedPercent is 5 to 100.", min: 5, max: 100)]) }
                out["speedFactor"] = .number((n.rounded()) / 100)
            }
        case "launch", "shell", "typeText":
            guard let t = str("target") ?? (lenient ? "" : nil), !t.isEmpty || lenient else { return fail("target", "missing", "Give the target: \(kind == "launch" ? "an app, file or URL" : (kind == "shell" ? "a command" : "the text to type")).") }
            out["target"] = .string(t)
        case "mouseClick":
            guard let b = o["button"]?.asInt, b >= 0, b <= 4 else { return .failure([problem("\(path).button", "out-of-range", "button is 0 (left) to 4 (forward).", min: 0, max: 4)]) }
            out["button"] = .num(b)
            if let c = o["clickCount"] { guard let n = c.asInt, n == 1 || n == 2 else { return .failure([problem("\(path).clickCount", "out-of-range", "clickCount is 1 or 2.", min: 1, max: 2)]) }; if n == 2 { out["clickCount"] = 2 } }
        case "media":
            guard let m = str("mediaKey"), catalogue.mediaKeys.contains(m) else { return .failure([problem("\(path).mediaKey", "not-allowed", "mediaKey is one of \(catalogue.mediaKeys.sorted().joined(separator: ", ")).", allowed: catalogue.mediaKeys.sorted())]) }
            out["mediaKey"] = .string(m)
        case "scrollStep":
            guard let d = str("direction"), ["up", "down", "left", "right"].contains(d) else { return .failure([problem("\(path).direction", "not-allowed", "direction is up, down, left or right.", allowed: ["up", "down", "left", "right"])]) }
            out["direction"] = .string(d)
        case "system":
            guard let a = str("systemAction"), catalogue.systemActions.contains(a) else { return .failure([problem("\(path).systemAction", "not-allowed", "systemAction is one of the catalogue's system actions (perch action list).", allowed: catalogue.systemActions.sorted())]) }
            out["systemAction"] = .string(a)
        case "haptic":
            guard let w = o["waveform"]?.asInt, w >= 0, w <= 255 else { return .failure([problem("\(path).waveform", "out-of-range", "waveform is a pattern number, 0 to 255.", min: 0, max: 255)]) }
            out["waveform"] = .num(w)
        case "gesture":
            var g: [String: JSONValue] = [:]
            let t = o["threshold"]?.asDouble ?? 100
            guard t >= 30, t <= 400 else { return .failure([problem("\(path).threshold", "out-of-range", "threshold is 30 to 400.", min: 30, max: 400)]) }
            g["threshold"] = .number(t)
            g["freezePointer"] = .bool(o["freezePointer"]?.asBool ?? true)
            g["showFeedback"] = .bool(o["showFeedback"]?.asBool ?? true)
            if let style = o["style"], !style.isNull {
                guard let name = style.asString, GestureStyle.allCases.map(\.rawValue).contains(name) else {
                    return .failure([problem("\(path).style", "not-allowed", "style is ball or mouse.", allowed: GestureStyle.allCases.map(\.rawValue))])
                }
                if name == GestureStyle.mouse.rawValue { g["style"] = .string(name) }      // a ball gesture is stored with no style, as before
            }
            var actions: [String: JSONValue] = [:]
            for (k, v) in (o["actions"]?.asObject ?? [:]).sorted(by: { $0.key < $1.key }) {
                guard ["tap", "up", "down", "left", "right"].contains(k) else { return .failure([problem("\(path).actions.\(k)", "not-allowed", "A gesture has tap, up, down, left and right.", allowed: ["tap", "up", "down", "left", "right"])]) }
                switch buildAction(v, path: "\(path).actions.\(k)", inside: true, lenient: lenient, ctx) {
                case .failure(let p): return .failure(p)
                case .success(let a): if !["none", "passthrough"].contains(a["kind"]?.asString ?? "") { actions[k] = a }
                }
            }
            g["actions"] = .object(actions)
            out["gesture"] = .object(g)
        case "press":
            var p: [String: JSONValue] = [:]
            let s = o["longPressSeconds"]?.asDouble ?? 0.45
            guard s >= 0.2, s <= 1.5 else { return .failure([problem("\(path).longPressSeconds", "out-of-range", "longPressSeconds is 0.2 to 1.5.", min: 0.2, max: 1.5)]) }
            p["longPressSeconds"] = .number(s)
            var actions: [String: JSONValue] = [:]
            for (k, v) in (o["actions"]?.asObject ?? [:]).sorted(by: { $0.key < $1.key }) {
                guard k == "short" || k == "long" else { return .failure([problem("\(path).actions.\(k)", "not-allowed", "A short and long press has short and long.", allowed: ["short", "long"])]) }
                switch buildAction(v, path: "\(path).actions.\(k)", inside: true, lenient: lenient, ctx) {
                case .failure(let pr): return .failure(pr)
                case .success(let a): if !["none", "passthrough"].contains(a["kind"]?.asString ?? "") { actions[k] = a }
                }
            }
            p["actions"] = .object(actions)
            out["press"] = .object(p)
        case "ring":
            guard let list = o["slots"] else { return fail("slots", "missing", "Give slots: 1 to \(ActionsRingSpec.maxSlots) actions, clockwise from the top.") }
            guard let items = list.asArray else { return fail("slots", "unreadable", "slots is a list of actions, clockwise from the top.") }
            guard items.count >= 1, items.count <= ActionsRingSpec.maxSlots else {
                return .failure([problem("\(path).slots", "out-of-range", "An Actions Ring has 1 to \(ActionsRingSpec.maxSlots) slots.", min: 1, max: Double(ActionsRingSpec.maxSlots))])
            }
            var slots: [JSONValue] = []
            for (i, item) in items.enumerated() {
                // An empty slot is `none` and stays in its place, unlike a gesture's or a press's, where nothing stores nothing.
                switch buildAction(item, path: "\(path).slots.\(i)", inside: true, inSlot: true, lenient: lenient, ctx) {
                case .failure(let p): return .failure(p)
                case .success(let a):
                    let slotKind = a["kind"]?.asString ?? ""
                    guard ActionSpec.Kind(rawValue: slotKind).map(ActionsRingSpec.allowedInSlot) == true else {
                        return .failure([problem("\(path).slots.\(i).kind", "not-allowed", "A \(slotKind) action cannot sit in an Actions Ring slot.")])
                    }
                    slots.append(a)
                }
            }
            out["ring"] = .object(["slots": .array(slots)])
        default: break      // none, passthrough
        }
        let stored = JSONValue.object(out)
        if let reason = ctx.support(stored) { return .failure([problem(path, "not-supported-here", reason)]) }
        return .success(stored)
    }

    /// An action written as one word for the command line: a catalogue id (`snapLeft`), `kind:value` (`shortcut:ctrl+alt+t`, `macro:Sign off`, `launch:/Applications/Safari.app`, `effects:toggle`,
    /// `system:missionControl`), `none`, `passthrough`, or JSON text.
    public static func shorthand(_ text: String) -> JSONValue? {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return nil }
        if t.hasPrefix("{") { return JSONValue.parse(t).flatMap { $0.asObject != nil ? $0 : nil } }
        if let cut = t.firstIndex(of: ":") {
            let kind = String(t[t.startIndex..<cut]), rest = String(t[t.index(after: cut)...])
            let member: [String: String] = ["shortcut": "shortcut", "macro": "target", "launch": "target", "shell": "target", "text": "target", "typeText": "target", "effects": "mode", "pointerSpeed": "mode",
                                            "scrollMode": "mode", "system": "systemAction", "media": "mediaKey", "scrollStep": "direction", "catalogue": "id"]
            guard let m = member[kind], !rest.isEmpty else { return nil }
            return .object(["kind": .string(kind == "text" ? "typeText" : kind), m: .string(rest)])
        }
        if t == "none" || t == "passthrough" { return .object(["kind": .string(t)]) }
        return .object(["kind": "catalogue", "id": .string(t)])
    }

    /// The note a binding gets when none is given: the action's title (not for the kinds that carry private text).
    public static func defaultNote(_ stored: JSONValue, _ ctx: ActionContext) -> String? {
        let kind = stored["kind"]?.asString ?? ""
        if noteSensitiveKinds.contains(kind) { return nil }
        return actionView(stored, ctx)["title"]?.asString
    }

    /// Whether a stored action holds text that can be private (a launch target, a shell command, typed text), here or inside a gesture, press or ring.
    public static func isSensitive(_ stored: JSONValue) -> Bool {
        if noteSensitiveKinds.contains(stored["kind"]?.asString ?? "") { return true }
        for key in ["gesture", "press"] {
            for (_, v) in stored[key]?["actions"]?.asObject ?? [:] where isSensitive(v) { return true }
        }
        for v in stored["ring"]?["slots"]?.asArray ?? [] where isSensitive(v) { return true }
        return false
    }
}

/// A list of validation problems can be the failure of a `Result`.
extension Array: @retroactive Error where Element == JSONValue {}
