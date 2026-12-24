import AppIntents
import Foundation
import RemapperCore

// Apple Shortcuts actions (App Intents). They run inside the Perch app and call the same executor the control server, the `perch` tool and
// perch:// links use, so there is one set of commands and one set of rules. See docs/perch-automation.md ("Apple Shortcuts").

/// What an action can do: run a command through the executor, read the state, list workspaces.
@MainActor
enum PerchIntentBridge {
    /// Run a command the way the control server does, after the tier check: safe commands always; guarded ones when "Let links run any command" is on,
    /// or when `confirm` (the action's own confirmation) says yes. The master "Allow automation" switch applies to all of it.
    static func run(_ invocation: AutomationInvocation, confirm: (String) async throws -> Void) async throws -> String {
        switch Automation.shortcutDecision(for: invocation, automationEnabled: AutomationService.enabled, linksMayRunAnything: AutomationService.linksMayRunAnything) {
        case .refused(let why): throw PerchIntentError.failed(why)
        case .needsConfirmation:
            let title = Automation.info(invocation.command)?.title ?? invocation.command
            try await confirm("Perch wants to \(title.lowercased()). Allow it?")
        case .allowed: break
        }
        // Opening a teleprompter script, reading a file or talking to a monitor is done in the background: wait for what happened rather than "started".
        if TeleprompterAutomation.runsInBackground(invocation) || invocation.command.hasPrefix("desk-kvm."), let later = AutomationService.shared.executeLater {
            let result: Result<AutomationReply, AutomationError> = await withCheckedContinuation { done in later(invocation) { done.resume(returning: $0) } }
            switch result {
            case .success(let reply): return reply.message
            case .failure(let error): throw PerchIntentError.failed(error.message)
            }
        }
        guard let execute = AutomationService.shared.execute else { throw PerchIntentError.failed("Perch is still starting. Try again in a moment.") }
        switch execute(invocation) {
        case .success(let reply): return reply.message
        case .failure(let error): throw PerchIntentError.failed(error.message)
        }
    }

    static func stateText() throws -> String {
        guard AutomationService.enabled else { throw PerchIntentError.failed("Automation is switched off in Perch's settings (Automation, Allow automation).") }
        guard let state = AutomationService.shared.snapshot?() else { throw PerchIntentError.failed("Perch is still starting. Try again in a moment.") }
        return Automation.stateSummary(state)
    }

    static func workspaceNames() -> [String] { AutomationService.shared.workspaceNames?() ?? [] }
}

enum PerchIntentError: Error, CustomLocalizedStringResourceConvertible {
    case failed(String)
    var localizedStringResource: LocalizedStringResource {
        switch self { case .failed(let text): return "\(text)" }
    }
}

struct WorkspaceNameOptions: DynamicOptionsProvider {
    @MainActor func results() async throws -> [String] { PerchIntentBridge.workspaceNames() }
}

/// The teleprompter library's script names, read off the main thread (the library can hold large scripts).
struct TeleprompterScriptOptions: DynamicOptionsProvider {
    func results() async throws -> [String] {
        let library = TeleprompterService.shared.library
        return await Task.detached(priority: .userInitiated) { library.list().map(\.title) }.value
    }
}

struct SettingKeyOptions: DynamicOptionsProvider {
    func results() async throws -> [String] { Automation.settings.map(\.key) }
}

// MARK: - Parameter types

enum PerchFeature: String, AppEnum {
    case keepAwake = "keep-awake", mirror, focusDim = "focus-dim", hideDesktop = "hide-desktop", keystrokes, keyCaps = "key-caps"
    case keySound = "key-sound", cursorRing = "cursor-ring", cursorWrap = "cursor-wrap", autoHideCursor = "auto-hide-cursor", spotlight

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Perch tool")
    static let caseDisplayRepresentations: [PerchFeature: DisplayRepresentation] = [
        .keepAwake: "Keep Awake", .mirror: "Mirror", .focusDim: "Focus Dim", .hideDesktop: "Hide Desktop", .keystrokes: "Keystrokes",
        .keyCaps: "Key Caps", .keySound: "Keyboard Sound", .cursorRing: "Cursor ring", .cursorWrap: "Cursor Wrap", .autoHideCursor: "Auto Hide Cursor",
        .spotlight: "Find my pointer",
    ]
}

enum PerchSwitch: String, AppEnum {
    case on, off, toggle
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "State")
    static let caseDisplayRepresentations: [PerchSwitch: DisplayRepresentation] = [.on: "On", .off: "Off", .toggle: "Toggle"]
}

enum TeleprompterPlayChoice: String, AppEnum {
    case play, pause, togglePlay = "toggle-play"
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Play or pause")
    static let caseDisplayRepresentations: [TeleprompterPlayChoice: DisplayRepresentation] = [.play: "Play", .pause: "Pause", .togglePlay: "Play or pause"]
}

enum TeleprompterShowChoice: String, AppEnum {
    case show, hide, toggle
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Show or hide")
    static let caseDisplayRepresentations: [TeleprompterShowChoice: DisplayRepresentation] = [.show: "Show", .hide: "Hide", .toggle: "Show or hide"]
}

enum PinChoice: String, AppEnum {
    case pin = "on", unpin = "off", toggle
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Pin")
    static let caseDisplayRepresentations: [PinChoice: DisplayRepresentation] = [
        .pin: "Pin the front window", .unpin: "Unpin every window", .toggle: "Pin or unpin the front window",
    ]
}
