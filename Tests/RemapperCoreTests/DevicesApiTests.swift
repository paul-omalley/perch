import Testing
import Foundation
@testable import RemapperCore

/// The devices area's pure parts: trigger and binding ids, the action spec both ways (against the app's own `ButtonRow` conversion), profile resolution (against `AppConfig.resolved`),
/// export and import with redaction, the chord text, and the device records.
@Suite("Devices API")
struct DevicesApiTests {
    static let macros = [(id: "5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11", name: "Sign off"), (id: "m", name: "M")]
    static var ctx: BindingCodec.ActionContext {
        BindingCodec.ActionContext(macros: macros, parseShortcut: { MacChord.stored($0) }, describeShortcut: { MacChord.describe(stored: $0) }, support: { _ in nil })
    }
    static func built(_ json: JSONValue) -> JSONValue? { if case .success(let a) = BindingCodec.buildAction(json, ctx) { return a }; return nil }

    // MARK: Ids

    @Test func triggerIdsRoundTrip() {
        let cases: [(TriggerRef, String)] = [(TriggerRef(kind: "hidBit", value: 5), "hidBit-5"), (TriggerRef(kind: "wheel", value: 0), "wheel-up"), (TriggerRef(kind: "wheel", value: 3), "wheel-tiltRight"),
                                              (TriggerRef(kind: "control", value: 0x53), "control-0x53"), (TriggerRef(kind: "gesture", value: 30), "gesture-30"), (TriggerRef(kind: "key", value: 105), "key-105")]
        for (t, text) in cases { #expect(BindingCodec.triggerId(t) == text); #expect(BindingCodec.parseTrigger(text) == t) }
        #expect(BindingCodec.parseTrigger("control-83") == TriggerRef(kind: "control", value: 83))
        #expect(BindingCodec.parseTrigger("hidBit:5") == TriggerRef(kind: "hidBit", value: 5))
        for bad in ["", "hidBit", "hidBit-", "hidBit-x", "wheel-9", "wheel-sideways", "mouse-1", "hidBit--1", "5"] { #expect(BindingCodec.parseTrigger(bad) == nil, "\(bad)") }
    }

    @Test func bindingIdsAreDerivedAndParse() {
        let t = TriggerRef(kind: "hidBit", value: 5)
        #expect(BindingCodec.bindingId(device: "istPro", app: nil, trigger: t) == "istPro~~hidBit-5")
        #expect(BindingCodec.bindingId(device: "istPro", app: "com.apple.Safari", trigger: t) == "istPro~com.apple.Safari~hidBit-5")
        let p = BindingCodec.parseBindingId("istPro~com.apple.Safari~hidBit-5")
        #expect(p?.device == "istPro"); #expect(p?.app == "com.apple.Safari"); #expect(p?.trigger == t)
        #expect(BindingCodec.parseBindingId("~~wheel-up")?.device == nil)
        #expect(BindingCodec.parseBindingId("a~hidBit-5") == nil)
        #expect(BindingCodec.parseBindingId("istPro~~nonsense") == nil)
        // An app name that holds the separator still parses: the device is before the first, the trigger after the last.
        #expect(BindingCodec.parseBindingId("istPro~odd~app.exe~hidBit-1")?.app == "odd~app.exe")
        #expect(BindingCodec.parseProfileId("istPro~com.apple.Safari")?.app == "com.apple.Safari")
        #expect(BindingCodec.parseProfileId("istPro~")?.app == nil)
    }

    @Test func idsSurviveALegacyConfigWithoutAnyId() throws {
        // A config written by an earlier version has no ids anywhere: ids come from scope and trigger, so nothing needs migrating and the file is never rewritten for them.
        var written = AppConfig(bindings: [])
        written.setOwnBindings([ButtonBinding(Trigger(.hidBit, 6), ActionSpec(.system, systemAction: "missionControl"))], in: BindingScope(device: .istPro))
        let config = try ConfigStore.decode(ConfigStore.encode(written))
        #expect(!String(decoding: try ConfigStore.encode(written), as: UTF8.self).contains("\"id\""))      // nothing in the file is an id
        let snap = BindingSnapshot(base: try config.bindings.map { try JSONValue.of($0) }, profiles: try config.profiles.map { try JSONValue.of($0) })
        #expect(BindingTable.records(snap).map(\.id) == ["istPro~~hidBit-6"])
        // The same ids after the config is saved and read back.
        let again = try ConfigStore.decode(ConfigStore.encode(config))
        #expect(BindingTable.records(BindingSnapshot(base: [], profiles: try again.profiles.map { try JSONValue.of($0) })).map(\.id) == ["istPro~~hidBit-6"])
    }

    // MARK: Actions

    @Test func everyCatalogueEntryBuildsWhatTheUiBuilds() throws {
        var checked = 0
        for e in ActionCatalog.entries {
            guard let ui = ButtonRow(actionID: e.id).makeBinding(trigger: Trigger(.hidBit, 9))?.action else {
                // Entries that need details are refused with a message that names the right kind.
                if e.spec == nil { if case .failure(let p) = BindingCodec.buildAction(["kind": "catalogue", "id": .string(e.id)], Self.ctx) { #expect(p.first?["code"]?.asString == "needs-details") } }
                continue
            }
            guard e.spec != nil else { continue }
            let mine = try #require(Self.built(["kind": "catalogue", "id": .string(e.id)]))
            #expect(mine == (try JSONValue.of(ui)), "\(e.id)")
            // And reads back as the same catalogue entry.
            let view = BindingCodec.actionView(mine, Self.ctx)
            if e.id == ActionCatalog.disable { #expect(view["kind"]?.asString == "none"); checked += 1; continue }      // "Nothing" is the none action
            #expect(view["kind"]?.asString == "catalogue" && view["id"]?.asString == e.id, "\(e.id) came back as \(view)")
            checked += 1
        }
        #expect(checked > 100)
    }

    @Test func actionsBuildAndReadBack() throws {
        let shortcut = try #require(Self.built(["kind": "shortcut", "shortcut": "ctrl+alt+t"]))
        #expect(shortcut["keyCode"]?.asInt == 17); #expect(shortcut["modifiers"] == ["control", "option"]); #expect(shortcut["preset"]?.asString == "shortcut")
        let view = BindingCodec.actionView(shortcut, Self.ctx)
        #expect(view["kind"]?.asString == "shortcut"); #expect(view["shortcut"]?.asString == "ctrl+alt+t")
        // The view can be sent back as it is: the key code wins over the text.
        #expect(Self.built(view) == shortcut)
        let macro = try #require(Self.built(["kind": "macro", "target": "sign"]))
        #expect(macro["target"]?.asString == "5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11")
        #expect(BindingCodec.actionView(macro, Self.ctx)["macro"]?.asString == "Sign off")
        let slow = try #require(Self.built(["kind": "pointerSpeed", "mode": "toggle", "speedPercent": 25]))
        #expect(slow["speedFactor"]?.asDouble == 0.25)
        #expect(BindingCodec.actionView(slow, Self.ctx)["speedPercent"]?.asDouble == 25)
        let press = try #require(Self.built(["kind": "press", "longPressSeconds": 0.6, "actions": ["short": ["kind": "catalogue", "id": "leftClick"], "long": ["kind": "catalogue", "id": "rightClick"]]]))
        #expect(press["press"]?["actions"]?.asObject?.count == 2)
        let typed = try JSONValue.of(ActionSpec(.press, press: PressSpec(longPressSeconds: 0.6, actions: ["short": ActionSpec(.mouseClick, button: 0, preset: "leftClick"), "long": ActionSpec(.mouseClick, button: 1, preset: "rightClick")])))
        #expect(press == typed)
        let g = try #require(Self.built(["kind": "gesture", "actions": ["tap": ["kind": "catalogue", "id": "leftClick"], "up": ["kind": "none"]]]))
        #expect(g["gesture"]?["actions"]?.asObject?.keys.sorted() == ["tap"])      // "nothing" stores nothing, as the picker does
        #expect(Self.built(["kind": "passthrough"]) == ["kind": "passthrough"])
        #expect(Self.built(["kind": "none"]) == ["kind": "none"])
    }

    // MARK: Actions Ring

    private static func ringProblems(_ json: JSONValue) -> [JSONValue] {
        if case .failure(let p) = BindingCodec.buildAction(json, ctx) { return p }
        return []
    }

    @Test func codecBuildsAndViewsARing() throws {
        // The CLI's JSON: three slots, one of them empty, one a shortcut.
        let json: JSONValue = ["kind": "ring", "slots": [["kind": "catalogue", "id": "copy"], ["kind": "none"], ["kind": "shortcut", "shortcut": "ctrl+alt+t"]]]
        let ring = try #require(Self.built(json))
        #expect(ring["kind"]?.asString == "ring")
        let slots = try #require(ring["ring"]?["slots"]?.asArray)
        #expect(slots.count == 3)
        #expect(slots[0]["preset"]?.asString == "copy" && slots[0]["kind"]?.asString == "shortcut")
        #expect(slots[1] == ["kind": "none"])      // an empty slot keeps its place
        #expect(slots[2]["keyCode"]?.asInt == 17)
        // It is what the app stores: the same JSON as an ActionSpec for those slots.
        let typed = try JSONValue.of(ActionSpec(.ring, ring: ActionsRingSpec(slots: [
            ActionSpec(.shortcut, keyCode: 8, modifiers: ["command"], preset: "copy"), ActionSpec(.none),
            ActionSpec(.shortcut, keyCode: 17, modifiers: ["control", "option"], preset: "shortcut")])))
        #expect(ring == typed)
        // The view reads back as the same ring, and can be sent back as it is.
        let view = BindingCodec.actionView(ring, Self.ctx)
        #expect(view["kind"]?.asString == "ring")
        #expect(view["title"]?.asString == "Actions Ring, 2 actions")
        let shown = try #require(view["slots"]?.asArray)
        #expect(shown.count == 3)
        #expect(shown[0]["kind"]?.asString == "catalogue" && shown[0]["id"]?.asString == "copy")
        #expect(shown[1]["kind"]?.asString == "none")
        #expect(Self.built(view) == ring)
        // A ring with its slots is a decodable action.
        #expect(try JSONDecoder().decode(ActionSpec.self, from: JSONEncoder().encode(ring)).ring?.slots.count == 3)
        // One slot is enough, and so are eight.
        #expect(Self.built(["kind": "ring", "slots": [["kind": "catalogue", "id": "copy"]]]) != nil)
        #expect(Self.built(["kind": "ring", "slots": .array(Array(repeating: ["kind": "catalogue", "id": "copy"], count: 8))]) != nil)
    }

    @Test func codecRejectsNineSlots() {
        let nine: JSONValue = ["kind": "ring", "slots": .array(Array(repeating: ["kind": "catalogue", "id": "copy"], count: 9))]
        let problems = Self.ringProblems(nine)
        #expect(problems.first?["code"]?.asString == "out-of-range")
        #expect(problems.first?["path"]?.asString == "action.slots")
        // No slots, and no slots member at all, are refused too: a ring with nothing to choose is no ring.
        #expect(Self.ringProblems(["kind": "ring", "slots": []]).first?["code"]?.asString == "out-of-range")
        #expect(Self.ringProblems(["kind": "ring"]).first?["code"]?.asString == "missing")
        #expect(Self.ringProblems(["kind": "ring", "slots": "copy"]).first?["code"]?.asString == "unreadable")
    }

    @Test func codecRejectsAGestureInASlot() {
        for kind in ["gesture", "press"] as [JSONValue] {
            let p = Self.ringProblems(["kind": "ring", "slots": [["kind": "catalogue", "id": "copy"], ["kind": kind]]])
            #expect(p.first?["code"]?.asString == "not-allowed", "\(kind)")
            #expect(p.first?["path"]?.asString == "action.slots.1.kind", "\(kind)")
        }
        // A ring cannot sit inside a ring, nor inside a gesture or a short and long press, and a slot cannot be left alone.
        #expect(Self.ringProblems(["kind": "ring", "slots": [["kind": "ring", "slots": [["kind": "none"]]]]]).first?["code"]?.asString == "not-allowed")
        #expect(Self.ringProblems(["kind": "gesture", "actions": ["tap": ["kind": "ring", "slots": [["kind": "none"]]]]]).first?["code"]?.asString == "not-allowed")
        #expect(Self.ringProblems(["kind": "press", "actions": ["long": ["kind": "ring", "slots": [["kind": "none"]]]]]).first?["code"]?.asString == "not-allowed")
        #expect(Self.ringProblems(["kind": "ring", "slots": [["kind": "passthrough"]]]).first?["code"]?.asString == "not-allowed")
        // A slot's own problems are named by slot.
        let bad = Self.ringProblems(["kind": "ring", "slots": [["kind": "catalogue", "id": "copy"], ["kind": "mouseClick", "button": 9]]])
        #expect(bad.first?["code"]?.asString == "out-of-range" && bad.first?["path"]?.asString == "action.slots.1.button")
        // Only the ring's own members.
        #expect(Self.ringProblems(["kind": "ring", "slots": [["kind": "none"]], "colour": "red"]).first?["code"]?.asString == "unknown-member")
    }

    /// A ring slot may run a macro (the engine fires a slot with `allowMacro: true`), so the API takes one there and shows it back by name. A macro inside
    /// a gesture or a short and long press is still refused. A macro is not private text: an export keeps its reference.
    @Test func codecTakesAMacroInARingSlot() throws {
        let ring = try #require(Self.built(["kind": "ring", "slots": [["kind": "catalogue", "id": "copy"], ["kind": "macro", "target": "sign"]]]))
        let slots = try #require(ring["ring"]?["slots"]?.asArray)
        #expect(slots[1]["kind"]?.asString == "macro" && slots[1]["target"]?.asString == "5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11")
        #expect(ring == (try JSONValue.of(ActionSpec(.ring, ring: ActionsRingSpec(slots: [
            ActionSpec(.shortcut, keyCode: 8, modifiers: ["command"], preset: "copy"), ActionSpec(.macro, target: "5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11")])))))
        let view = BindingCodec.actionView(ring, Self.ctx)
        let shown = try #require(view["slots"]?.asArray)
        #expect(shown[1]["kind"]?.asString == "macro" && shown[1]["macro"]?.asString == "Sign off")
        #expect(Self.built(view) == ring)
        #expect(!BindingCodec.isSensitive(ring))
        let (redacted, paths) = BindingPorts.redact(view)
        #expect(paths.isEmpty && redacted["slots"]?.asArray?[1]["macro"]?.asString == "Sign off")
        // Still refused where a macro must not nest.
        for outer in [["kind": "gesture", "actions": ["tap": ["kind": "macro", "target": "sign"]]], ["kind": "press", "actions": ["long": ["kind": "macro", "target": "sign"]]]] as [JSONValue] {
            #expect(Self.ringProblems(outer).first?["code"]?.asString == "not-allowed", "\(outer)")
        }
    }

    @Test func aRingWithTypedTextInASlotIsSensitive() throws {
        let ring = try #require(Self.built(["kind": "ring", "slots": [["kind": "typeText", "target": "hunter2"]]]))
        #expect(BindingCodec.isSensitive(ring))
        #expect(BindingCodec.defaultNote(ring, Self.ctx) == "Actions Ring, 1 action")
        #expect(!BindingCodec.isSensitive(try #require(Self.built(["kind": "ring", "slots": [["kind": "catalogue", "id": "copy"]]]))))
    }

    // MARK: Gesture style (Mac codec; the Windows codec has to accept and keep `style` too, see docs/parity-audit.md)

    @Test func codecTakesAndShowsAGestureStyle() throws {
        let mouse = try #require(Self.built(["kind": "gesture", "style": "mouse", "threshold": 120, "showFeedback": false,
                                             "actions": ["tap": ["kind": "catalogue", "id": "missionControl"]]]))
        #expect(mouse["gesture"]?["style"]?.asString == "mouse")
        let decoded = try JSONDecoder().decode(ActionSpec.self, from: JSONEncoder().encode(mouse))
        #expect(decoded.gesture?.style == .mouse && decoded.gesture?.threshold == 120)
        // The view says so, and sends back as it was shown.
        let view = BindingCodec.actionView(mouse, Self.ctx)
        #expect(view["style"]?.asString == "mouse")
        #expect(Self.built(view) == mouse)
        // A ball gesture is stored and shown exactly as before: no style member either way.
        for json in [["kind": "gesture", "threshold": 100], ["kind": "gesture", "style": "ball", "threshold": 100]] as [JSONValue] {
            let ball = try #require(Self.built(json))
            #expect(ball["gesture"]?["style"] == nil)
            #expect(BindingCodec.actionView(ball, Self.ctx)["style"] == nil)
        }
        #expect(try JSONDecoder().decode(ActionSpec.self, from: JSONEncoder().encode(try #require(Self.built(["kind": "gesture", "style": "ball"])))).gesture?.style == .ball)
    }

    @Test func codecRefusesAnUnknownGestureStyle() {
        for style in ["wibble", "Mouse", ""] as [JSONValue] {
            let p = Self.ringProblems(["kind": "gesture", "style": style])
            #expect(p.first?["code"]?.asString == "not-allowed" && p.first?["path"]?.asString == "action.style", "\(style)")
            #expect(p.first?["allowed"]?.asArray?.compactMap(\.asString) == ["ball", "mouse"])
        }
        #expect(Self.ringProblems(["kind": "gesture", "style": 3]).first?["code"]?.asString == "not-allowed")
        // Only a gesture takes it.
        #expect(Self.ringProblems(["kind": "press", "style": "mouse"]).first?["code"]?.asString == "unknown-member")
    }

    @Test func badActionsSayWhy() {
        func code(_ json: JSONValue) -> String? { if case .failure(let p) = BindingCodec.buildAction(json, Self.ctx) { return p.first?["code"]?.asString }; return nil }
        #expect(code(["kind": "fly"]) == "not-allowed")
        #expect(code(["foo": 1]) == "missing-kind")
        #expect(code(["kind": "catalogue", "id": "nope"]) == "not-found")
        #expect(code(["kind": "catalogue", "id": "highlighter"]) == "needs-details")
        #expect(code(["kind": "catalogue", "id": "snapLeft", "colour": "red"]) == "unknown-member")
        #expect(code(["kind": "shortcut", "shortcut": "ctrl+banana"]) == "unreadable")
        #expect(code(["kind": "shortcut"]) == "missing")
        #expect(code(["kind": "shortcut", "keyCode": 500]) == "out-of-range")
        #expect(code(["kind": "macro", "target": "nope"]) == "not-found")
        #expect(code(["kind": "effects", "mode": "wiggle"]) == "not-allowed")
        #expect(code(["kind": "pointerSpeed", "speedPercent": 2]) == "out-of-range")
        #expect(code(["kind": "launch"]) == "missing")
        #expect(code(["kind": "mouseClick", "button": 9]) == "out-of-range")
        #expect(code(["kind": "media", "mediaKey": "teleport"]) == "not-allowed")
        #expect(code(["kind": "gesture", "threshold": 5]) == "out-of-range")
        #expect(code(["kind": "gesture", "actions": ["sideways": ["kind": "none"]]]) == "not-allowed")
        #expect(code(["kind": "gesture", "actions": ["tap": ["kind": "gesture"]]]) == "not-allowed")
        #expect(code(["kind": "press", "actions": ["long": ["kind": "macro", "target": "Sign off"]]]) == "not-allowed")
        #expect(code(["kind": "press", "longPressSeconds": 5]) == "out-of-range")
    }

    @Test func anActionTheComputerCannotRunIsRefused() {
        let ctx = BindingCodec.ActionContext(macros: [], support: { $0["kind"]?.asString == "haptic" ? "No haptics here." : nil })
        if case .failure(let p) = BindingCodec.buildAction(["kind": "haptic", "waveform": 3], ctx) { #expect(p.first?["code"]?.asString == "not-supported-here") } else { Issue.record("accepted") }
    }

    // MARK: Chords

    @Test func chordTextReadsBothWays() {
        let p = MacChord.parse("cmd+shift+4")
        #expect(p?.keyCode == 21); #expect(p?.modifiers == ["shift", "command"])
        #expect(MacChord.describe(keyCode: 21, modifiers: ["command", "shift"]) == "shift+cmd+4")
        #expect(MacChord.parse("Ctrl+Alt+T")?.modifiers == ["control", "option"])
        #expect(MacChord.parse("ctrl++")?.keyCode == 24)
        #expect(MacChord.parse("win+left")?.modifiers == ["command"])
        #expect(MacChord.parse("ctrl") == nil)
        #expect(MacChord.parse("a+b") == nil)
        #expect(MacChord.parse("ctrl+banana") == nil)
        for code in MacChord.keys.map(\.code) { #expect(MacChord.parse(MacChord.describe(keyCode: code, modifiers: [])!)?.keyCode == code) }
    }

    // MARK: Profile resolution

    static func config() -> AppConfig {
        var c = AppConfig(bindings: [ButtonBinding(Trigger(.control, 0x53), ActionSpec(.mouseClick, button: 3))])
        c.setOwnBindings([ButtonBinding(Trigger(.hidBit, 5), ActionSpec(.system, systemAction: "missionControl")), ButtonBinding(Trigger(.hidBit, 6), ActionSpec(.none)), ButtonBinding(Trigger(.wheel, 0), ActionSpec(.macro, target: "m"))], in: BindingScope(device: .istPro))
        c.setOwnBindings([ButtonBinding(Trigger(.hidBit, 5), ActionSpec(.system, systemAction: "snapLeft")), ButtonBinding(Trigger(.hidBit, 6), ActionSpec(.passthrough))], in: BindingScope(device: .istPro, app: "com.apple.Safari"), appName: "Safari")
        c.setOwnBindings([ButtonBinding(Trigger(.hidBit, 7), ActionSpec(.system, systemAction: "maximise"))], in: BindingScope(app: "com.apple.Safari"), appName: "Safari")
        c.setOwnBindings([ButtonBinding(Trigger(.hidBit, 5), ActionSpec(.system, systemAction: "snapRight"))], in: BindingScope(device: .mxMaster3S))
        return c
    }

    static func snap(_ c: AppConfig) throws -> BindingSnapshot { BindingSnapshot(base: try c.bindings.map { try JSONValue.of($0) }, profiles: try c.profiles.map { try JSONValue.of($0) }) }

    @Test func effectiveBindingsMatchTheEngine() throws {
        let c = Self.config(), snap = try Self.snap(c)
        for (device, app) in [("istPro", nil), ("istPro", "com.apple.Safari"), ("istPro", "com.apple.Notes"), ("mxMaster3S", "com.apple.Safari"), ("mxMaster3S", nil), ("huge", nil)] as [(String, String?)] {
            let engine = c.resolved(device: DeviceKind(device), app: app)
            let mine = BindingTable.effective(snap, device: device, app: app)
            #expect(Set(mine.map { $0.record.trigger }) == Set(engine.byTrigger.keys.map { TriggerRef(kind: $0.kind.rawValue, value: $0.value) }), "\(device) in \(app ?? "any app")")
            for (r, _) in mine {
                let want = try JSONValue.of(try #require(engine.binding(for: Trigger(Trigger.Kind(rawValue: r.trigger.kind)!, r.trigger.value))))
                #expect(r.stored == want)
            }
        }
        let inSafari = BindingTable.effective(snap, device: "istPro", app: "com.apple.Safari")
        #expect(inSafari.first { $0.record.trigger.value == 5 && $0.record.trigger.kind == "hidBit" }?.source == "own")
        #expect(inSafari.first { $0.record.trigger.value == 7 }?.source == "inherited-app")
        #expect(inSafari.first { $0.record.trigger.kind == "wheel" }?.source == "inherited-device")
        #expect(inSafari.first { $0.record.trigger.kind == "control" }?.source == "inherited-global")
        #expect(!inSafari.contains { $0.record.trigger == TriggerRef(kind: "hidBit", value: 6) })          // a passthrough reads as none
    }

    @Test func settingOwnBindingsFollowsTheAppsRules() throws {
        var c = Self.config()
        var snap = try Self.snap(c)
        for scope in [BindingScope(device: .istPro), BindingScope(device: .istPro, app: "com.apple.Safari"), BindingScope(device: .huge), BindingScope(device: .huge, app: "x.y"), BindingScope(app: "q.r")] {
            let mine = BindingScope2(device: scope.device?.rawValue, app: scope.app)
            c.setOwnBindings([], in: scope)
            BindingTable.setOwn(&snap, mine, [])
            #expect(snap.profiles.count == c.profiles.count, "\(scope)")      // an empty device profile is dropped, an empty app profile stays
        }
    }

    @Test func movingKeepsEverythingElse() {
        let l: [JSONValue] = ["a", "b", "c", "d"]
        #expect(BindingTable.moved(l, from: 0, to: 2) == ["b", "c", "a", "d"])
        #expect(BindingTable.moved(l, from: 3, to: 0) == ["d", "a", "b", "c"])
        #expect(BindingTable.moved(l, from: 1, to: 1) == l)
    }

    // MARK: Export and import

    static func actx() -> BindingCodec.ActionContext { ctx }

    @Test func exportRedactsATypedTextSlotOfARingAndItImportsBack() throws {
        var c = Self.config()
        c.setOwnBindings([ButtonBinding(Trigger(.hidBit, 2), ActionSpec(.ring, ring: ActionsRingSpec(slots: [
            ActionSpec(.typeText, target: "ring-secret-1", preset: "text"), ActionSpec(.shell, target: "echo ring-secret-2"),
            ActionSpec(.shortcut, keyCode: 8, modifiers: ["command"], preset: "copy")])))], in: BindingScope(device: .huge))
        let records = BindingTable.records(try Self.snap(c)).filter { $0.scope.device != nil }
        let ring = try #require(records.first { $0.id == "huge~~hidBit-2" })
        // Without includeSensitive: the private text is gone, and named by slot.
        let item = BindingPorts.exportItem(ring, controls: [], ctx: Self.ctx, includeSensitive: false).item
        #expect(item["action"]?["slots"]?.asArray?[0]["target"]?.isNull == true)
        #expect(item["action"]?["slots"]?.asArray?[1]["target"]?.isNull == true)
        #expect(item["_redacted"] == ["action.slots.0.target", "action.slots.1.target"])
        #expect(!item.jsonText.contains("ring-secret"))
        // With it, the text is there and the file says so.
        let full = BindingPorts.exportItem(ring, controls: [], ctx: Self.ctx, includeSensitive: true)
        #expect(full.sensitive && full.item["action"]?["slots"]?.asArray?[0]["target"]?.asString == "ring-secret-1")
        #expect(full.item["_redacted"] == nil)
        // The redacted file imports with allowRedacted, the slots keeping their place with empty targets.
        let file = BindingPorts.exportFile(items: [item], sensitive: true, includeSensitive: false, app: "Perch", version: "x", platform: "mac", exportedAt: "2026-10-27T09:00:00+11:00")
        let out = try BindingPorts.plan(file: file, snap: BindingSnapshot(), knownDevices: ["huge"], onConflict: "skip", allowRedacted: true, ctx: Self.ctx,
                                        normaliseApp: { $0 }, appExample: "com.apple.Safari", controlsOf: { _ in [] }).get()
        #expect(out.created == 1, "\(out.plan)")
        let slots = try #require(BindingTable.records(out.newSnap).first?.stored["action"]?["ring"]?["slots"]?.asArray)
        #expect(slots.count == 3 && slots[0]["kind"]?.asString == "typeText" && slots[0]["target"]?.asString == "" && slots[2]["preset"]?.asString == "copy")
    }

    @Test func exportRedactsAndImportRoundTrips() throws {
        let snap = try Self.snap(Self.config())
        var c = Self.config()
        c.setOwnBindings([ButtonBinding(Trigger(.hidBit, 2), ActionSpec(.launch, target: "/Applications/Safari.app", preset: "launch")),
                          ButtonBinding(Trigger(.hidBit, 3), ActionSpec(.gesture, gesture: GestureSpec(actions: ["tap": ActionSpec(.typeText, target: "secret", preset: "text")])))], in: BindingScope(device: .huge))
        let withSecrets = try Self.snap(c)
        let records = BindingTable.records(withSecrets).filter { $0.scope.device != nil }
        let redacted = records.map { BindingPorts.exportItem($0, controls: [], ctx: Self.ctx, includeSensitive: false).item }
        let launch = try #require(redacted.first { $0["id"]?.asString == "huge~~hidBit-2" })
        #expect(launch["action"]?["target"]?.isNull == true); #expect(launch["_redacted"] == ["action.target"])
        let gesture = try #require(redacted.first { $0["id"]?.asString == "huge~~hidBit-3" })
        #expect(gesture["_redacted"] == ["action.actions.tap.target"])
        #expect(!gesture.jsonText.contains("secret")); #expect(!launch.jsonText.contains("Safari.app"))
        // A file with private text taken out is refused unless allowed.
        let file = BindingPorts.exportFile(items: redacted, sensitive: true, includeSensitive: false, app: "Perch", version: "x", platform: "mac", exportedAt: "2026-10-27T09:00:00+11:00")
        #expect(file["redacted"]?.asBool == true)
        let known: Set<String> = ["istPro", "mxMaster3S", "huge"]
        func plan(_ file: JSONValue, into s: BindingSnapshot, policy: String = "skip", allow: Bool = false) -> Result<BindingPorts.ImportOutcome, Failure> {
            BindingPorts.plan(file: file, snap: s, knownDevices: known, onConflict: policy, allowRedacted: allow, ctx: Self.ctx, normaliseApp: { $0.contains(".") && !$0.hasSuffix(".exe") ? $0 : nil }, appExample: "com.apple.Safari", controlsOf: { _ in [] })
        }
        if case .failure(let f) = plan(file, into: BindingSnapshot()) { #expect(f.code == .validationFailed) } else { Issue.record("a redacted file imported without allowRedacted") }
        // Into an empty config, the plain items come back exactly, and the redacted ones with an empty target.
        let out = try plan(file, into: BindingSnapshot(), allow: true).get()
        let bad = out.plan.filter { !($0["problems"]?.asArray ?? []).isEmpty }
        #expect(bad.isEmpty, "\(bad)")
        #expect(out.created == records.count)
        let back = BindingTable.records(out.newSnap)
        #expect(Set(back.map(\.id)) == Set(records.map(\.id)))
        for r in back where r.id != "huge~~hidBit-2" && r.id != "huge~~hidBit-3" { #expect(BindingCodec.actionView(r.stored["action"] ?? .null, Self.ctx) == BindingCodec.actionView(records.first { $0.id == r.id }?.stored["action"] ?? .null, Self.ctx), "\(r.id)") }
        #expect(back.first { $0.id == "huge~~hidBit-2" }?.stored["action"]?["target"]?.asString == "")
        // A full export round-trips exactly.
        let full = BindingPorts.exportFile(items: records.map { BindingPorts.exportItem($0, controls: [], ctx: Self.ctx, includeSensitive: true).item }, sensitive: true, includeSensitive: true, app: "Perch", version: "x", platform: "mac", exportedAt: "t")
        let round = try plan(full, into: BindingSnapshot()).get()
        for r in BindingTable.records(round.newSnap) { #expect(BindingCodec.actionView(r.stored["action"] ?? .null, Self.ctx) == BindingCodec.actionView(records.first { $0.id == r.id }?.stored["action"] ?? .null, Self.ctx), "\(r.id)") }
        #expect(round.created == records.count)
        // Skip leaves what is there; replace overwrites; redacted never overwrites.
        let skip = try plan(full, into: withSecrets).get()
        #expect(skip.created == 0 && skip.replaced == 0 && !skip.wouldChange)
        let replace = try plan(full, into: withSecrets, policy: "replace").get()
        #expect(replace.replaced == records.count)
        let guarded = try plan(file, into: withSecrets, policy: "replace", allow: true).get()
        #expect(guarded.replaced == records.count - 2)
        _ = snap
        if case .failure(let f) = plan(full, into: withSecrets, policy: "rename") { #expect(f.code == .validationFailed) } else { Issue.record("rename accepted") }
    }

    @Test func importReportsBadItemsAndKeepsTheRest() throws {
        let file: JSONValue = ["format": "perch.export", "version": 1, "kind": "bindings", "items": [
            ["scope": ["device": "istPro"], "trigger": "hidBit-2", "action": ["kind": "catalogue", "id": "leftClick"]],
            ["scope": ["device": "istPro", "app": "chrome.exe"], "trigger": "hidBit-2", "action": ["kind": "none"]],
            ["scope": [:], "trigger": "hidBit-2", "action": ["kind": "none"]],
            ["scope": ["device": "istPro"], "trigger": "wat", "action": ["kind": "none"]],
            ["scope": ["device": "ghost"], "trigger": "hidBit-2", "action": ["kind": "none"]],
            5]]
        let out = try BindingPorts.plan(file: file, snap: BindingSnapshot(), knownDevices: ["istPro"], onConflict: "skip", allowRedacted: false, ctx: Self.ctx,
                                        normaliseApp: { $0.hasSuffix(".exe") ? nil : $0 }, appExample: "x.y", controlsOf: { _ in [] }).get()
        #expect(out.summary["create"]?.asInt == 2); #expect(out.summary["invalid"]?.asInt == 4)
        #expect(out.plan.last?["problems"]?.asArray?.first?.asString == "This item is not an object.")
        #expect(out.plan[4]["noTargetHere"]?.asBool == true)          // a device this computer has never seen is still imported, and said so
    }

    @Test func changesAreDiffed() throws {
        let a = try Self.snap(Self.config())
        var c = Self.config()
        c.setOwnBindings([ButtonBinding(Trigger(.hidBit, 6), ActionSpec(.none)), ButtonBinding(Trigger(.hidBit, 5), ActionSpec(.system, systemAction: "missionControl"))], in: BindingScope(device: .istPro))   // swapped, and the wheel gone
        c.setOwnBindings([ButtonBinding(Trigger(.hidBit, 5), ActionSpec(.system, systemAction: "snapRight")), ButtonBinding(Trigger(.hidBit, 1), ActionSpec(.none))], in: BindingScope(device: .mxMaster3S))
        let changes = BindingPorts.diff(old: a, new: try Self.snap(c))
        #expect(changes.map { "\($0.action) \($0.id)" } == ["move istPro~~hidBit-5", "move istPro~~hidBit-6", "delete istPro~~wheel-up", "create mxMaster3S~~hidBit-1"])
        #expect(BindingPorts.diff(old: a, new: a).isEmpty)
    }

    // MARK: Devices

    @Test func deviceRecordsFromFacts() throws {
        let snap = try Self.snap(Self.config())
        let fact = DeviceFact(id: "istPro", name: "IST Pro", maker: "ELECOM", family: "trackball", connected: true, transport: "usb", builtIn: true, vendorId: 0x056e, productId: 0x1a9, batteryPercent: 80, charging: true,
                              firmware: "1.04", pages: ["buttons"], controls: [ControlFact(kind: "hidBit", value: 5, name: "Button 6")], hasOwnSettings: true)
        let entry = DeviceRecords.listEntry(fact, snap)
        #expect(entry["vendorId"]?.asString == "056e"); #expect(entry["productId"]?.asString == "01a9")
        #expect(entry["bindingCount"]?.asInt == 5); #expect(entry["appProfileCount"]?.asInt == 1)
        #expect(entry["battery"]?["percent"]?.asInt == 80); #expect(entry["state"]?.asString == "connected")
        let show = DeviceRecords.show(fact, snap, Self.ctx)
        let control = try #require(show["controls"]?.asArray?.first)
        #expect(control["bindingId"]?.asString == "istPro~~hidBit-5"); #expect(control["action"]?.asString == "Mission Control"); #expect(control["hardwareId"]?.asString == "HID bit 5 (button 6)")
        #expect(show["settings"]?["command"]?.asString == "perch setting list --device istPro")
        let none = DeviceRecords.listEntry(DeviceFact(id: "x", name: "X"), snap)
        #expect(none["battery"]?.isNull == true); #expect(none["hasOwnBindings"]?.asBool == false); #expect(none["firmware"]?.isNull == true)
        #expect(DeviceRecords.familyOf(id: "kbd-1-2") == "keyboard"); #expect(DeviceRecords.familyOf(id: "trackpad") == "trackpad"); #expect(DeviceRecords.familyOf(id: "istPro", isTrackball: true) == "trackball")
    }

    @Test func deviceNamesFollowTheOneLookupRule() {
        let list = [RefCandidate(id: "istPro", name: "IST Pro"), RefCandidate(id: "usb-1-2", name: "IST mouse"), RefCandidate(id: "mxMaster3S", name: "MX Master 3S")]
        func id(_ ref: String) -> String? { if case .success(let (c, _)) = Ref.resolve(kind: "device", ref: ref, in: list) { return c.id }; return nil }
        #expect(id("istPro") == "istPro"); #expect(id("ist pro") == "istPro"); #expect(id("mx") == "mxMaster3S"); #expect(id("ist") == nil)    // two start with "ist": ambiguous
        #expect(id("master") == nil)
    }
}
