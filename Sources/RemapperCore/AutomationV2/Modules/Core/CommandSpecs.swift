import Foundation

// The typed descriptors of the legacy RPC commands for GET /v2/commands, and the strict argument check /v2/command applies
// (docs/cli-api-v2.md section 13). The ids, tiers and meaning are those of docs/perch-automation.md; nothing here changes them.

extension Automation {
    /// The arguments each command takes, typed.
    public static func argSpecs(for command: String) -> [CommandArg] {
        switch command {
        case "keep-awake.on":
            return [CommandArg("minutes", .number, min: 1, max: 10080, summary: "Keep awake for this many minutes"),
                    CommandArg("until", .string, summary: "Keep awake until a time (5pm, 5:30 pm, 17:30)"),
                    CommandArg("app", .string, summary: "Keep awake while this open app runs")]
        case "break.start":
            return [CommandArg("minutes", .number, min: Double(BreakTimer.minutesRange.lowerBound), max: Double(BreakTimer.minutesRange.upperBound), summary: "Length of the break (the setting is used without it)")]
        case "setting.get": return [CommandArg("key", .string, required: true, allowed: settings.map(\.key), summary: "The setting to read")]
        case "setting.set":
            return [CommandArg("key", .string, required: true, allowed: settings.map(\.key), summary: "The setting to change"), CommandArg("value", .any, required: true, summary: "The new value")]
        case "action.run": return [CommandArg("id", .string, required: true, summary: "An action id from the catalogue, for example snapLeft")]
        case "macro.run": return [CommandArg("id", .string, required: true, summary: "A macro id or name")]
        case "workspace.run": return [CommandArg("id", .string, summary: "A workspace id or name"), CommandArg("name", .string, summary: "A workspace name")]
        // No min or max on wpm: a pace outside 60 to 300 is held to the nearest end, not refused (TeleprompterAutomation.wpm).
        case "teleprompter.speed": return [CommandArg("wpm", .integer, required: true, summary: "Words a minute, 60 to 300 (held to the nearest end)")]
        case "teleprompter.jump":
            return [CommandArg("sentences", .integer, summary: "Whole sentences to move, negative to go back (one of sentences or sections)"),
                    CommandArg("sections", .integer, summary: "Sections (headings) to move, negative to go back")]
        case "teleprompter.open": return [CommandArg("name", .string, summary: "The script's name in the library"), CommandArg("id", .string, summary: "The script's id")]
        case "teleprompter.load":
            return [CommandArg("file", .string, summary: "The full path of a file to read (one of file or text)"), CommandArg("text", .string, summary: "The script's text (at most 1 MB)"),
                    CommandArg("title", .string, summary: "A title for the new script (the first heading or words are used without it)")]
        case "audio.mute", "audio.unmute", "audio.toggle-mute":
            return [CommandArg("scope", .string, allowed: ["input", "output"], summary: "input (the microphone, the default) or output"),
                    CommandArg("device", .string, summary: "A device name or id (the default device without it)")]
        case "audio.output", "audio.input": return [CommandArg("device", .string, required: true, summary: "A device name or id")]
        case "scene.on", "scene.toggle":
            return [CommandArg("id", .string, summary: "A scene id"), CommandArg("name", .string, summary: "A scene name")]
        case "talk-timer.start":
            return [CommandArg("minutes", .number, min: Double(TalkTimerSettings.minDurationMinutes), max: Double(TalkTimerSettings.maxDurationMinutes), summary: "Talk length in minutes (the setting is used without it)")]
        case "talk-timer.toggle":
            return [CommandArg("minutes", .number, min: Double(TalkTimerSettings.minDurationMinutes), max: Double(TalkTimerSettings.maxDurationMinutes), summary: "Talk length in minutes when starting (the setting is used without it)")]
        case "talk-timer.adjust":
            return [CommandArg("minutes", .number, required: true, min: -60, max: 60, summary: "Minutes to add or subtract (-60 to 60, non-zero)")]
        case "desk-kvm.brightness":
            return [CommandArg("value", .number, required: true, min: 0, max: 100, summary: "Brightness percentage, 0 to 100"),
                    CommandArg("display", .string, summary: "Target display id, name substring, index, or all")]
        case "desk-kvm.contrast":
            return [CommandArg("value", .number, required: true, min: 0, max: 100, summary: "Contrast percentage, 0 to 100"),
                    CommandArg("display", .string, summary: "Target display id, name substring, index, or all")]
        case "desk-kvm.input":
            return [CommandArg("source", .any, required: true, summary: "Input source id, alias, hex (0x11), or decimal code"),
                    CommandArg("display", .string, summary: "Target display id, name substring, index, or all")]
        case "desk-kvm.host":
            return [CommandArg("channel", .number, required: true, min: 1, max: 3, summary: "Paired Easy-Switch host channel, 1 to 3"),
                    CommandArg("device", .string, summary: "Optional Logitech device kind or name filter")]
        case "desk-kvm.preset":
            return [CommandArg("id", .string, summary: "A Desk KVM preset id"),
                    CommandArg("name", .string, summary: "A Desk KVM preset name")]
        default: return []
        }
    }

    public static func descriptors() -> [CommandDescriptor] {
        commands.map { CommandDescriptor(id: $0.id, title: $0.title, tier: $0.safety, summary: $0.summary, args: argSpecs(for: $0.id)) }
    }

    /// Check typed arguments strictly: unknown names, wrong types and missing required ones are `invalid-argument`; values out of range or not allowed
    /// are `validation-failed`. Returns the invocation to run.
    public static func strictInvocation(command: String, args: [String: JSONValue]) -> Result<AutomationInvocation, Failure> {
        let specs = argSpecs(for: command)
        for name in args.keys.sorted() {
            guard let spec = specs.first(where: { $0.name == name }) else {
                let known = specs.map(\.name)
                return .failure(.invalid("\(command) has no argument \"\(name)\".", reason: "unknown-argument", member: "args.\(name)",
                                         suggestion: V2Router.suggest(name, from: known), hint: known.isEmpty ? "It takes no arguments." : "It takes: \(known.joined(separator: ", "))."))
            }
            let v = args[name]!
            var ok = true
            switch spec.type {
            case .string: ok = v.asString != nil
            case .number, .integer: ok = v.asDouble != nil
            case .boolean: ok = v.asBool != nil
            case .any: ok = v.asString != nil || v.asDouble != nil || v.asBool != nil
            }
            if !ok { return .failure(.invalid("\(name) must be a \(spec.type == .any ? "text, number or true/false" : spec.type.rawValue).", reason: "wrong-type", member: "args.\(name)")) }
            if let n = v.asDouble, spec.type == .number || spec.type == .integer, let lo = spec.min, let hi = spec.max, !(lo...hi).contains(n) {
                return .failure(.validation("\(name) is from \(trim(lo)) to \(trim(hi)).", problems: [Failure.problem(path: "args.\(name)", code: "out-of-range", message: "\(name) is from \(trim(lo)) to \(trim(hi)).", min: lo, max: hi)]))
            }
        }
        for spec in specs where spec.required && args[spec.name] == nil {
            return .failure(.invalid("\(command) needs \"\(spec.name)\".", reason: "missing-argument", member: "args.\(spec.name)"))
        }
        let invocation = AutomationInvocation(command: command, args: args)
        if let problem = problem(with: invocation) {
            return .failure(.validation(problem, problems: [Failure.problem(path: "args", code: "invalid", message: problem)]))
        }
        return .success(invocation)
    }

    private static func trim(_ n: Double) -> String { n == n.rounded() ? String(Int(n)) : String(n) }
}
