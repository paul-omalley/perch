import Foundation
import Testing
@testable import RemapperCore

@Suite("Apple Shortcuts actions")
struct AutomationShortcutsTests {
    @Test func splitsWordsLikeAShell() {
        #expect(Automation.words("keep-awake on --minutes 30") == ["keep-awake", "on", "--minutes", "30"])
        #expect(Automation.words("macro \"Morning setup\"") == ["macro", "Morning setup"])
        #expect(Automation.words("  a   'b c'  ") == ["a", "b c"])
        #expect(Automation.words("").isEmpty)
        #expect(Automation.words("x \"\"") == ["x", ""])
    }

    @Test func aCommandIdWithArguments() {
        let a = Automation.fromShortcutText(command: "keep-awake.on", arguments: "minutes=30")
        #expect(a == AutomationInvocation(command: "keep-awake.on", args: ["minutes": .number(30)]))
        let b = Automation.fromShortcutText(command: "Keep-Awake.ON --until 5pm")
        #expect(b == AutomationInvocation(command: "keep-awake.on", args: ["until": .string("5pm")]))
        let c = Automation.fromShortcutText(command: "break.start", arguments: "minutes=10\n")
        #expect(c?.number("minutes") == 10)
        let d = Automation.fromShortcutText(command: "keep-awake.on", arguments: "minutes=30; app=Keynote")
        #expect(d?.string("app") == "Keynote" && d?.number("minutes") == 30)
    }

    @Test func theWordsYouWouldGiveThePerchTool() {
        #expect(Automation.fromShortcutText(command: "perch keep-awake on --minutes 30") == AutomationInvocation(command: "keep-awake.on", args: ["minutes": .number(30)]))
        #expect(Automation.fromShortcutText(command: "focus-dim toggle")?.command == "focus-dim.toggle")
        #expect(Automation.fromShortcutText(command: "set scroll.direction natural") == AutomationInvocation(command: "setting.set", args: ["key": .string("scroll.direction"), "value": .string("natural")]))
        #expect(Automation.fromShortcutText(command: "macro \"Morning setup\"")?.string("id") == "Morning setup")
        #expect(Automation.fromShortcutText(command: "") == nil)
        #expect(Automation.fromShortcutText(command: "perch") == nil)
        #expect(Automation.fromShortcutText(command: "state") == nil)
    }

    @Test func oneQuotedArgumentIsSplit() {
        // Shortcuts hands text over as a single argument.
        #expect(Automation.fromArguments(["focus-dim toggle"])?.command == "focus-dim.toggle")
        #expect(Automation.fromArguments(["keep-awake on --minutes 30"])?.number("minutes") == 30)
        #expect(Automation.fromArguments(["keep-awake", "on"])?.command == "keep-awake.on")
    }

    @Test func tiersHold() {
        let safe = AutomationInvocation(command: "keep-awake.on", args: ["minutes": .number(30)])
        let guarded = AutomationInvocation(command: "workspace.run", args: ["name": .string("Writing")])
        #expect(Automation.shortcutDecision(for: safe, automationEnabled: true, linksMayRunAnything: false) == .allowed)
        #expect(Automation.shortcutDecision(for: guarded, automationEnabled: true, linksMayRunAnything: false) == .needsConfirmation)
        #expect(Automation.shortcutDecision(for: guarded, automationEnabled: true, linksMayRunAnything: false, confirmed: true) == .allowed)
        #expect(Automation.shortcutDecision(for: guarded, automationEnabled: true, linksMayRunAnything: true) == .allowed)
        // The master switch stops everything, and a bad command or argument is refused before any question is asked.
        if case .refused = Automation.shortcutDecision(for: safe, automationEnabled: false, linksMayRunAnything: true, confirmed: true) {} else { Issue.record("expected a refusal") }
        if case .refused = Automation.shortcutDecision(for: AutomationInvocation(command: "nope.on"), automationEnabled: true, linksMayRunAnything: true) {} else { Issue.record("expected a refusal") }
        if case .refused(let why) = Automation.shortcutDecision(for: AutomationInvocation(command: "keep-awake.on", args: ["minutes": .number(0)]), automationEnabled: true, linksMayRunAnything: false) {
            #expect(why.contains("minutes"))
        } else { Issue.record("expected a refusal") }
        // Action and macro runs are the guarded ones.
        for id in ["action.run", "macro.run", "workspace.run"] { #expect(Automation.safety(of: id) == .guarded) }
    }

    @Test func stateReadsAsSentences() {
        let off = AutomationState.Feature(on: false)
        let f = AutomationState.Features(keepAwake: .init(on: true, detail: "for 29 min"), focusDim: off, hideDesktop: off, mirror: .init(on: true), keystrokes: off,
                                         cursorRing: off, cursorWrap: off, autoHideCursor: off, spotlight: off, alwaysOnTop: off)
        let text = Automation.stateSummary(AutomationState(version: "2.5.0", platform: "mac", paused: true, features: f, settings: [:]))
        #expect(text.hasPrefix("Perch 2.5.0 (paused)"))
        #expect(text.contains("Keep Awake: on (for 29 min)") && text.contains("Mirror: on") && text.contains("Focus Dim: off"))
    }
}
