import Foundation

// What the Apple Shortcuts actions need from the automation code, kept free of AppIntents so it can be tested: turning the words typed into a
// "Run a Perch command" action into an invocation, deciding whether an action may run, and putting the state into a sentence.

extension Automation {
    /// Split text into words, keeping "double quoted" and 'single quoted' phrases together (the way a shell would, without the rest of its rules).
    public static func words(_ text: String) -> [String] {
        var out: [String] = [], current = "", quote: Character?, started = false
        for ch in text {
            if let q = quote {
                if ch == q { quote = nil } else { current.append(ch) }
            } else if ch == "\"" || ch == "'" {
                quote = ch; started = true
            } else if ch.isWhitespace {
                if started || !current.isEmpty { out.append(current); current = ""; started = false }
            } else {
                current.append(ch)
            }
        }
        if started || !current.isEmpty { out.append(current) }
        return out
    }

    /// The text of a "Run a Perch command" action as an invocation. `command` is a command id (`keep-awake.on`) or the same words you would give
    /// the `perch` tool (`keep-awake on --minutes 30`, `set scroll.direction natural`); a leading "perch" is ignored. `arguments` are extra
    /// `name=value` pairs, one per line (or separated by `&` or `;`), for the id form: `minutes=30`.
    public static func fromShortcutText(command: String, arguments: String = "") -> AutomationInvocation? {
        var parts = words(command)
        if parts.first?.lowercased() == "perch" { parts.removeFirst() }
        guard let first = parts.first else { return nil }
        var extra: [String: JSONValue] = [:]
        for item in arguments.split(whereSeparator: { "\n&;".contains($0) }) {
            let text = item.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            if let eq = text.firstIndex(of: "=") {
                let key = text[..<eq].trimmingCharacters(in: .whitespaces)
                let value = text[text.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                if !key.isEmpty { extra[key] = coerce(String(value)) }
            } else {
                extra[text] = .bool(true)
            }
        }
        // A command id on its own: `keep-awake.on`, with its arguments as `--minutes 30` words after it and the `arguments` lines.
        if info(first.lowercased()) != nil {
            var args: [String: JSONValue] = [:]
            var i = 1
            while i < parts.count {
                let w = parts[i]
                if w.hasPrefix("--"), w.count > 2 {
                    let body = String(w.dropFirst(2))
                    if let eq = body.firstIndex(of: "=") { args[String(body[..<eq])] = coerce(String(body[body.index(after: eq)...])) }
                    else if i + 1 < parts.count, !parts[i + 1].hasPrefix("--") { args[body] = coerce(parts[i + 1]); i += 1 }
                    else { args[body] = .bool(true) }
                } else if let eq = w.firstIndex(of: "=") {
                    args[String(w[..<eq])] = coerce(String(w[w.index(after: eq)...]))
                }
                i += 1
            }
            return AutomationInvocation(command: first.lowercased(), args: args.merging(extra) { _, new in new })
        }
        guard var invocation = fromArguments(parts) else { return nil }
        for (k, v) in extra { invocation.args[k] = v }
        return invocation
    }

    /// Why a Shortcuts action may not run this, or nil when it may. Shortcuts is the user's own automation, so it is held to the control server's
    /// rules rather than the links': the master "Allow automation" switch must be on. A guarded command also needs a yes: the switch that lets links
    /// run any command, or the per-action confirmation (`confirmed`).
    public enum ShortcutDecision: Equatable, Sendable {
        case allowed
        /// Guarded, and the switch is off: ask the user (the action shows a confirmation), then run with `confirmed: true`.
        case needsConfirmation
        case refused(String)
    }

    public static func shortcutDecision(for invocation: AutomationInvocation, automationEnabled: Bool, linksMayRunAnything: Bool, confirmed: Bool = false) -> ShortcutDecision {
        guard automationEnabled else { return .refused("Automation is switched off in Perch's settings (Automation, Allow automation).") }
        guard let safety = safety(of: invocation.command) else { return .refused("Perch does not know the command \"\(invocation.command)\".") }
        if let problem = problem(with: invocation) { return .refused(problem) }
        let switches = AutomationSwitches(enabled: automationEnabled, links: true, linksAny: linksMayRunAnything)
        switch TierPolicy.decide(tier: safety, channel: .shortcut, switches: switches, confirm: confirmed) {
        case .allowed: return .allowed
        case .needsConfirmation: return .needsConfirmation
        case .denied(let failure): return .refused(failure.message)
        }
    }

    /// The state as a short paragraph, for the "Get Perch state" action.
    public static func stateSummary(_ s: AutomationState) -> String {
        func line(_ name: String, _ f: AutomationState.Feature) -> String {
            guard f.on else { return "\(name): off" }
            if let d = f.detail, !d.isEmpty { return "\(name): on (\(d))" }
            return "\(name): on"
        }
        let f = s.features
        var lines = ["Perch \(s.version)" + (s.paused ? " (paused)" : "")]
        lines.append(line("Keep Awake", f.keepAwake))
        lines.append(line("Focus Dim", f.focusDim))
        lines.append(line("Hide Desktop", f.hideDesktop))
        lines.append(line("Mirror", f.mirror))
        lines.append(line("Keystrokes", f.keystrokes))
        lines.append(line("Cursor ring", f.cursorRing))
        lines.append(line("Cursor Wrap", f.cursorWrap))
        lines.append(line("Auto Hide Cursor", f.autoHideCursor))
        lines.append(line("Find my pointer", f.spotlight))
        lines.append(line("Always On Top", f.alwaysOnTop))
        return lines.joined(separator: "\n")
    }
}
