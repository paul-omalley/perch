import Foundation

/// Perch macros: a named list of steps that a button, wheel notch or gesture plays. The shapes here are the shared file format
/// (`docs/perch-macros-format.md`), read and written by Perch for Windows too, so nothing in this file may drift from it.

/// How long a macro plays, and how many may play, in every case. The same numbers as the format document.
public enum MacroLimits {
    public static let maxSteps = 500
    public static let maxRepeatCount = 1000
    public static let maxGapMilliseconds = 60_000
    public static let minWaitMilliseconds = 10
    public static let maxWaitMilliseconds = 60_000
    /// A loop never spins faster than once every 10 ms, whatever its gap says.
    public static let minLoopGapMilliseconds = 10
    /// One run, however many times it loops, ends after 10 minutes.
    public static let maxRunMilliseconds = 600_000
    public static let maxConcurrent = 8
    public static let maxClickCount = 3
    /// Text longer than this is typed in pieces of this many characters, so a stop is never kept waiting.
    public static let textChunk = 64
    /// Lines in one scroll step. Not in the format document: a sanity bound so one step cannot be absurd.
    public static let maxScrollLines = 1000
    /// What a macro's first key, mouse button or scroll must be to make sense: a USB keyboard usage.
    public static let usageRange = 0x04...0xE7
}

public enum MacroMode: String, Codable, CaseIterable, Sendable {
    /// The steps once per press.
    case once
    /// Loops while the control is held and finishes the current pass when it is let go. Controls with no "held" (a wheel notch, a gesture) play once.
    case repeatWhileHeld
    /// One press starts a loop, the next press stops it.
    case toggle
    /// `repeatCount` passes.
    case repeatCount

    public var title: String {
        switch self {
        case .once: return "Once per press"
        case .repeatWhileHeld: return "Repeat while held"
        case .toggle: return "Start and stop with each press"
        case .repeatCount: return "Repeat a set number of times"
        }
    }
}

/// What pressing the control again does while the macro is still playing. (A toggle macro always stops.)
public enum MacroIfRunning: String, Codable, CaseIterable, Sendable {
    case ignore, restart, stop

    public var title: String {
        switch self {
        case .ignore: return "Ignore the press"
        case .restart: return "Start again from the top"
        case .stop: return "Stop it"
        }
    }
}

public enum MacroKeyAction: String, Codable, CaseIterable, Sendable {
    case tap, down, up
    public var title: String {
        switch self { case .tap: return "Press"; case .down: return "Hold"; case .up: return "Release" }
    }
}

public enum MacroMouseButton: String, Codable, CaseIterable, Sendable {
    case left, right, middle, back, forward

    /// The number Perch's other mouse actions use: 0 left, 1 right, 2 middle, 3 back, 4 forward.
    public var number: Int {
        switch self { case .left: return 0; case .right: return 1; case .middle: return 2; case .back: return 3; case .forward: return 4 }
    }
    public var title: String { rawValue.capitalized }
}

public enum MacroMouseAction: String, Codable, CaseIterable, Sendable {
    case click, down, up
    public var title: String {
        switch self { case .click: return "Click"; case .down: return "Hold"; case .up: return "Release" }
    }
}

// MARK: - Steps

/// One step of a macro. The step's meaning is `content`; `extras` holds any members this version does not know, so a macro that
/// passes through Perch comes out with everything it came in with. A step whose type is unknown, or whose fields cannot be
/// understood, is kept exactly as it was (`.unknown`) and skipped when playing.
public struct MacroStep: Codable, Equatable, Sendable {
    public enum Content: Equatable, Sendable {
        /// A raw key, by USB keyboard usage.
        case key(usage: Int, action: MacroKeyAction)
        /// Typed as characters.
        case text(String)
        case wait(ms: Int)
        /// A mouse button at the current pointer position. `count` (1 to 3) is for a click.
        case mouse(button: MacroMouseButton, action: MacroMouseAction, count: Int)
        /// One burst of scrolling, in lines: positive y is up, positive x is right.
        case scroll(x: Int, y: Int)
        /// An ordinary Perch action: shortcut, system, media, launch, typeText, mouseClick or scrollStep.
        case action(ActionSpec)
        /// Something this version does not understand, as it was written.
        case unknown(JSONValue)
    }

    public var content: Content
    /// Members of the step object this version does not know.
    public var extras: [String: JSONValue]

    public init(_ content: Content, extras: [String: JSONValue] = [:]) { self.content = content; self.extras = extras }

    /// The action kinds a macro step may carry. Never `shell` (a macro cannot run commands) or `macro` (a macro cannot start a macro).
    public static let allowedActionKinds: Set<ActionSpec.Kind> = [.shortcut, .system, .media, .launch, .typeText, .mouseClick, .scrollStep]

    public static func key(_ usage: Int, _ action: MacroKeyAction = .tap) -> MacroStep { MacroStep(.key(usage: usage, action: action)) }
    public static func text(_ text: String) -> MacroStep { MacroStep(.text(text)) }
    public static func wait(_ ms: Int) -> MacroStep { MacroStep(.wait(ms: ms)) }
    public static func mouse(_ button: MacroMouseButton, _ action: MacroMouseAction = .click, count: Int = 1) -> MacroStep {
        MacroStep(.mouse(button: button, action: action, count: count))
    }
    public static func scroll(x: Int = 0, y: Int) -> MacroStep { MacroStep(.scroll(x: x, y: y)) }
    public static func action(_ spec: ActionSpec) -> MacroStep { MacroStep(.action(spec)) }

    /// Whether Perch understands this step (an unknown one is kept but never played).
    public var isKnown: Bool { if case .unknown = content { return false } else { return true } }

    // MARK: JSON

    public init(from decoder: Decoder) throws {
        self.init(json: try JSONValue(from: decoder))
    }

    public func encode(to encoder: Encoder) throws {
        try json.encode(to: encoder)
    }

    /// Whole numbers only, and nothing that could overflow: a number written as 4.0 reads as 4.
    static func whole(_ value: JSONValue?) -> Int? {
        guard case .number(let n)? = value, n.isFinite, abs(n) < 1e12, n == n.rounded() else { return nil }
        return Int(n)
    }

    init(json raw: JSONValue) {
        guard case .object(var o) = raw, case .string(let type)? = o["type"] else { self.init(.unknown(raw)); return }
        o["type"] = nil
        func take(_ key: String) -> JSONValue? { defer { o[key] = nil }; return o[key] }
        let content: Content?
        switch type {
        case "key":
            let usage = Self.whole(take("usage"))
            let actionValue = take("action")
            let action: MacroKeyAction? = actionValue == nil ? .tap : actionValue.flatMap { v in if case .string(let s) = v { return MacroKeyAction(rawValue: s) } else { return nil } }
            content = usage.flatMap { u in action.map { .key(usage: u, action: $0) } }
        case "text":
            if case .string(let s)? = take("text") { content = .text(s) } else { content = nil }
        case "wait":
            content = Self.whole(take("ms")).map { .wait(ms: $0) }
        case "mouse":
            let buttonValue = take("button"), actionValue = take("action"), countValue = take("count")
            var button: MacroMouseButton?
            if case .string(let s)? = buttonValue { button = MacroMouseButton(rawValue: s) }
            var action: MacroMouseAction? = .click
            if let actionValue { if case .string(let s) = actionValue { action = MacroMouseAction(rawValue: s) } else { action = nil } }
            var count: Int? = 1
            if let countValue { count = Self.whole(countValue) }
            if let button, let action, let count { content = .mouse(button: button, action: action, count: count) } else { content = nil }
        case "scroll":
            let x = o["x"] == nil ? 0 : Self.whole(take("x")), y = o["y"] == nil ? 0 : Self.whole(take("y"))
            if let x, let y { content = .scroll(x: x, y: y) } else { content = nil }
        case "action":
            // The action's own kind is a strict enum, so a kind this version does not have makes the whole step unknown.
            content = take("action").flatMap { try? $0.decoded(ActionSpec.self) }.map { .action($0) }
        default:
            content = nil
        }
        if let content { self.init(content, extras: o) } else { self.init(.unknown(raw)) }
    }

    var json: JSONValue {
        func number(_ n: Int) -> JSONValue { .number(Double(n)) }
        var o = extras
        switch content {
        case .unknown(let raw): return raw
        case .key(let usage, let action):
            o["type"] = .string("key"); o["usage"] = number(usage); o["action"] = .string(action.rawValue)
        case .text(let s):
            o["type"] = .string("text"); o["text"] = .string(s)
        case .wait(let ms):
            o["type"] = .string("wait"); o["ms"] = number(ms)
        case .mouse(let button, let action, let count):
            o["type"] = .string("mouse"); o["button"] = .string(button.rawValue); o["action"] = .string(action.rawValue)
            if action == .click { o["count"] = number(count) }
        case .scroll(let x, let y):
            o["type"] = .string("scroll"); o["x"] = number(x); o["y"] = number(y)
        case .action(let spec):
            o["type"] = .string("action"); o["action"] = (try? JSONValue.of(spec)) ?? .null
        }
        return .object(o)
    }
}

// MARK: - A macro

public struct PerchMacro: Codable, Equatable, Identifiable, Sendable {
    /// A lower-case UUID, never reused.
    public var id: String
    public var name: String
    public var mode: MacroMode
    /// Only for `repeatCount`: 1 to 1000.
    public var repeatCount: Int
    /// The pause between repeats, 0 to 60000 ms (never less than 10 in effect).
    public var gapMs: Int
    public var ifRunning: MacroIfRunning
    public var steps: [MacroStep]
    /// Members of the macro object this version does not know.
    public var extras: [String: JSONValue]

    public init(id: String = PerchMacro.newID(), name: String = "New macro", mode: MacroMode = .once, repeatCount: Int = 3, gapMs: Int = 0,
                ifRunning: MacroIfRunning = .ignore, steps: [MacroStep] = [], extras: [String: JSONValue] = [:]) {
        self.id = id; self.name = name; self.mode = mode; self.repeatCount = repeatCount; self.gapMs = gapMs
        self.ifRunning = ifRunning; self.steps = steps; self.extras = extras
    }

    public static func newID() -> String { UUID().uuidString.lowercased() }

    /// The first eight characters of the id: all a log ever says about a macro.
    public var shortID: String { String(id.prefix(8)) }

    // Every field is optional on decode, and a value this version does not know falls back to the default, so a file from another
    // version (or the Windows app) still loads; what Perch does not understand is kept in `extras` and the steps.
    private static let known: Set<String> = ["id", "name", "mode", "repeatCount", "gapMs", "ifRunning", "steps"]

    public init(from decoder: Decoder) throws {
        let raw = try JSONValue(from: decoder)
        guard case .object(let o) = raw else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "a macro is an object")) }
        func string(_ key: String) -> String? { if case .string(let s)? = o[key] { return s } else { return nil } }
        id = string("id").flatMap { $0.isEmpty ? nil : $0 } ?? PerchMacro.newID()
        name = string("name") ?? "Macro"
        mode = string("mode").flatMap(MacroMode.init(rawValue:)) ?? .once
        repeatCount = MacroStep.whole(o["repeatCount"]) ?? 3
        gapMs = MacroStep.whole(o["gapMs"]) ?? 0
        ifRunning = string("ifRunning").flatMap(MacroIfRunning.init(rawValue:)) ?? .ignore
        if case .array(let list)? = o["steps"] { steps = list.map { MacroStep(json: $0) } } else { steps = [] }
        extras = o.filter { !Self.known.contains($0.key) }
    }

    public func encode(to encoder: Encoder) throws {
        var o = extras
        o["id"] = .string(id); o["name"] = .string(name); o["mode"] = .string(mode.rawValue)
        o["gapMs"] = .number(Double(gapMs)); o["ifRunning"] = .string(ifRunning.rawValue)
        o["repeatCount"] = .number(Double(repeatCount))
        o["steps"] = .array(steps.map(\.json))
        try JSONValue.object(o).encode(to: encoder)
    }

    // MARK: Checking

    /// What is wrong with this macro, in plain words, for the editor. Never includes what a step types or presses.
    public var problems: [String] {
        var out: [String] = []
        if steps.isEmpty { out.append("This macro has no steps yet.") }
        if steps.count > MacroLimits.maxSteps { out.append("A macro can have at most \(MacroLimits.maxSteps) steps. Only the first \(MacroLimits.maxSteps) will play.") }
        let unknown = steps.filter { !$0.isKnown }.count
        if unknown > 0 { out.append("\(unknown) step\(unknown == 1 ? " is" : "s are") not understood by this version of Perch. \(unknown == 1 ? "It is" : "They are") kept, and skipped when the macro plays.") }
        let skipped = steps.filter { step in
            if case .action(let spec) = step.content { return !MacroStep.allowedActionKinds.contains(spec.kind) }
            return false
        }.count
        if skipped > 0 { out.append("\(skipped) action step\(skipped == 1 ? " uses" : "s use") an action a macro may not run (a shell command or another macro). \(skipped == 1 ? "It is" : "They are") skipped.") }
        if !steps.isEmpty, MacroPlanner.pass(self).isEmpty { out.append("None of the steps can play, so this macro does nothing.") }
        if mode == .repeatCount, !(1...MacroLimits.maxRepeatCount).contains(repeatCount) { out.append("The repeat count must be between 1 and \(MacroLimits.maxRepeatCount).") }
        if !(0...MacroLimits.maxGapMilliseconds).contains(gapMs) { out.append("The pause between repeats must be between 0 and \(MacroLimits.maxGapMilliseconds) ms.") }
        return out
    }

    /// The same macro with every number brought inside the format's limits and the steps cut to the most there may be.
    public func sanitised() -> PerchMacro {
        var m = self
        let trimmed = m.name.trimmingCharacters(in: .whitespacesAndNewlines)
        m.name = trimmed.isEmpty ? "Macro" : trimmed
        m.repeatCount = min(max(m.repeatCount, 1), MacroLimits.maxRepeatCount)
        m.gapMs = min(max(m.gapMs, 0), MacroLimits.maxGapMilliseconds)
        m.steps = m.steps.prefix(MacroLimits.maxSteps).map { step in
            var s = step
            switch s.content {
            case .wait(let ms): s.content = .wait(ms: min(max(ms, MacroLimits.minWaitMilliseconds), MacroLimits.maxWaitMilliseconds))
            case .mouse(let b, let a, let n): s.content = .mouse(button: b, action: a, count: min(max(n, 1), MacroLimits.maxClickCount))
            case .scroll(let x, let y):
                let limit = MacroLimits.maxScrollLines
                s.content = .scroll(x: min(max(x, -limit), limit), y: min(max(y, -limit), limit))
            default: break
            }
            return s
        }
        return m
    }

    /// A short description for lists. Never shows typed text, which may be a password.
    public var summary: String {
        let n = steps.count
        return n == 0 ? "No steps" : "\(n) step\(n == 1 ? "" : "s")"
    }
}

// MARK: - In the configuration

/// What a binding of kind `macro` points at.
public enum MacroLookup: Equatable, Sendable {
    case found(PerchMacro)
    /// The macro the binding names is not in this configuration (deleted, or not synced yet).
    case notFound(String)
    /// The binding is a macro binding with nothing chosen yet.
    case unset

    public static let notFoundTitle = "Macro not found"

    public var macro: PerchMacro? { if case .found(let m) = self { return m } else { return nil } }

    /// Words for a row or a notice.
    public var title: String {
        switch self {
        case .found(let m): return m.name
        case .notFound: return Self.notFoundTitle
        case .unset: return "No macro chosen"
        }
    }
}

public extension AppConfig {
    /// The macros, never nil.
    var macroList: [PerchMacro] {
        get { macros ?? [] }
        set { macros = newValue.isEmpty ? nil : newValue }
    }

    func macro(withID id: String) -> PerchMacro? {
        let wanted = id.lowercased()
        return macros?.first { $0.id.lowercased() == wanted }
    }

    /// The macro an action of kind `macro` plays. (`target` is the macro's id.)
    func resolveMacro(_ action: ActionSpec) -> MacroLookup {
        guard let id = action.target?.trimmingCharacters(in: .whitespaces), !id.isEmpty else { return .unset }
        return macro(withID: id).map(MacroLookup.found) ?? .notFound(id)
    }

    /// The macros that bindings point at, and the ids that point at nothing.
    var macrosInUse: Set<String> {
        Set(allBindingActions.flatMap(\.macroTargets))
    }

    /// How many bindings play this macro, in every scope, counting each place an action can hold one (a ring slot, a gesture
    /// direction, a short or long press), so deleting a macro only a ring slot plays still warns.
    func bindingCount(forMacro id: String) -> Int {
        let wanted = id.lowercased()
        return allBindingActions.reduce(0) { $0 + $1.macroTargets.filter { $0 == wanted }.count }
    }

    private var allBindingActions: [ActionSpec] {
        (bindings + profiles.flatMap(\.bindings)).map(\.action)
    }

    /// Delete a macro. Bindings that played it stay, and show "Macro not found" until another is chosen.
    mutating func removeMacro(withID id: String) {
        let wanted = id.lowercased()
        macroList.removeAll { $0.id.lowercased() == wanted }
    }
}

extension ActionSpec {
    /// The ids (lower case) of the macros this action plays: its own, and those in the actions nested inside it (ring slots, gesture
    /// directions, short and long press).
    var macroTargets: [String] {
        var out: [String] = []
        if kind == .macro, let t = target?.lowercased() { out.append(t) }
        for nested in (ring?.slots ?? []) + (gesture?.actions.values.map { $0 } ?? []) + (press?.actions.values.map { $0 } ?? []) {
            out += nested.macroTargets
        }
        return out
    }
}
