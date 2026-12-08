import AppIntents
import Foundation
import RemapperCore

// The actions. Each one builds an AutomationInvocation and hands it to PerchIntentBridge, which applies the tiers and runs it in the app.

struct RunPerchCommandIntent: AppIntent {
    static let title: LocalizedStringResource = "Run a Perch Command"
    static let description = IntentDescription("Runs any Perch command, for example keep-awake.on with minutes=30, or the words you would give the perch tool. Commands that can run actions or macros ask you to confirm unless Perch's \"Let links run any command\" switch is on.", categoryName: "Perch")
    static let openAppWhenRun = false

    @Parameter(title: "Command", description: "A command such as keep-awake.on, or the words you would give the perch tool (keep-awake on --minutes 30).")
    var command: String
    @Parameter(title: "Arguments", description: "Extra name=value pairs, one per line, for example minutes=30.", default: "")
    var arguments: String

    static var parameterSummary: some ParameterSummary { Summary("Run Perch command \(\.$command) \(\.$arguments)") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard let invocation = Automation.fromShortcutText(command: command, arguments: arguments) else {
            throw PerchIntentError.failed("Perch could not read \"\(command)\" as a command. Try keep-awake.on, or open Perch's Automation settings for the list.")
        }
        let text = try await PerchIntentBridge.run(invocation) { try await requestConfirmation(actionName: .run, dialog: IntentDialog(stringLiteral: $0)) }
        return .result(value: text, dialog: "\(text)")
    }
}

struct KeepAwakeOnIntent: AppIntent {
    static let title: LocalizedStringResource = "Turn Keep Awake On"
    static let description = IntentDescription("Keeps the Mac awake: for a number of minutes, until a time of day, or until you turn it off.", categoryName: "Perch")
    static let openAppWhenRun = false

    @Parameter(title: "Minutes", description: "How long to keep it awake. Leave empty for until you turn it off.", inclusiveRange: (1, 10080))
    var minutes: Int?
    @Parameter(title: "Until", description: "A time of day to keep it awake until, for example 5pm. Use either minutes or until.")
    var until: Date?

    static var parameterSummary: some ParameterSummary { Summary("Turn Keep Awake on for \(\.$minutes) minutes until \(\.$until)") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        var args: [String: JSONValue] = [:]
        if let minutes { args["minutes"] = .number(Double(minutes)) }
        if let until { args["until"] = .string(Self.clock.string(from: until)) }
        let text = try await PerchIntentBridge.run(AutomationInvocation(command: "keep-awake.on", args: args)) { _ in }
        return .result(value: text, dialog: "\(text)")
    }

    private static let clock: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "HH:mm"; return f
    }()
}

struct KeepAwakeOffIntent: AppIntent {
    static let title: LocalizedStringResource = "Turn Keep Awake Off"
    static let description = IntentDescription("Lets the Mac sleep again.", categoryName: "Perch")
    static let openAppWhenRun = false

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = try await PerchIntentBridge.run(AutomationInvocation(command: "keep-awake.off")) { _ in }
        return .result(value: text, dialog: "\(text)")
    }
}

struct SetPerchToolIntent: AppIntent {
    static let title: LocalizedStringResource = "Turn a Perch Tool On or Off"
    static let description = IntentDescription("Switches one of Perch's presenting and pointer tools: Mirror, Focus Dim, Hide Desktop, Keystrokes, Key Caps, Keyboard Sound, the cursor ring, Cursor Wrap, Auto Hide Cursor, Find my pointer or Keep Awake.", categoryName: "Perch")
    static let openAppWhenRun = false

    @Parameter(title: "Tool") var tool: PerchFeature
    @Parameter(title: "State", default: .on) var state: PerchSwitch

    static var parameterSummary: some ParameterSummary { Summary("Turn \(\.$tool) \(\.$state)") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = try await PerchIntentBridge.run(AutomationInvocation(command: "\(tool.rawValue).\(state.rawValue)")) { _ in }
        return .result(value: text, dialog: "\(text)")
    }
}

struct RunPerchWorkspaceIntent: AppIntent {
    static let title: LocalizedStringResource = "Run a Perch Workspace"
    static let description = IntentDescription("Opens a workspace's apps and puts their windows in place. Perch asks you to confirm unless its \"Let links run any command\" switch is on.", categoryName: "Perch")
    static let openAppWhenRun = false

    @Parameter(title: "Workspace", optionsProvider: WorkspaceNameOptions()) var workspace: String

    static var parameterSummary: some ParameterSummary { Summary("Run the Perch workspace \(\.$workspace)") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let invocation = AutomationInvocation(command: "workspace.run", args: ["name": .string(workspace)])
        let text = try await PerchIntentBridge.run(invocation) { _ in try await requestConfirmation(actionName: .run, dialog: IntentDialog(stringLiteral: "Run the workspace \(workspace)? It opens apps and moves windows.")) }
        return .result(value: text, dialog: "\(text)")
    }
}

struct PinWindowIntent: AppIntent {
    static let title: LocalizedStringResource = "Pin the Front Window"
    static let description = IntentDescription("Pins the front window on top of everything (Always On Top), unpins every pinned window, or flips the front one.", categoryName: "Perch")
    static let openAppWhenRun = false

    @Parameter(title: "Action", default: .toggle) var choice: PinChoice

    static var parameterSummary: some ParameterSummary { Summary("\(\.$choice)") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = try await PerchIntentBridge.run(AutomationInvocation(command: "always-on-top.\(choice.rawValue)")) { _ in }
        return .result(value: text, dialog: "\(text)")
    }
}

struct ShowZoomIntent: AppIntent {
    static let title: LocalizedStringResource = "Zoom the Screen"
    static let description = IntentDescription("Freezes the display under the pointer and zooms in on it. Run it again to leave.", categoryName: "Perch")
    static let openAppWhenRun = false

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = try await PerchIntentBridge.run(AutomationInvocation(command: "zoom.show")) { _ in }
        return .result(value: text, dialog: "\(text)")
    }
}

struct ShowDrawIntent: AppIntent {
    static let title: LocalizedStringResource = "Draw on the Screen"
    static let description = IntentDescription("Freezes the display under the pointer so you can draw on it. Run it again to leave.", categoryName: "Perch")
    static let openAppWhenRun = false

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = try await PerchIntentBridge.run(AutomationInvocation(command: "draw.show")) { _ in }
        return .result(value: text, dialog: "\(text)")
    }
}

struct TeleprompterPlayPauseIntent: AppIntent {
    static let title: LocalizedStringResource = "Play or Pause the Teleprompter"
    static let description = IntentDescription("Plays the script open in Perch's teleprompter, or pauses it.", categoryName: "Perch")
    static let openAppWhenRun = false

    @Parameter(title: "Action", default: .togglePlay) var choice: TeleprompterPlayChoice

    static var parameterSummary: some ParameterSummary { Summary("\(\.$choice) the teleprompter") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = try await PerchIntentBridge.run(AutomationInvocation(command: "teleprompter.\(choice.rawValue)")) { _ in }
        return .result(value: text, dialog: "\(text)")
    }
}

struct TeleprompterShowHideIntent: AppIntent {
    static let title: LocalizedStringResource = "Show or Hide the Teleprompter"
    static let description = IntentDescription("Shows Perch's teleprompter on the pointer's display with the last script, or hides it.", categoryName: "Perch")
    static let openAppWhenRun = false

    @Parameter(title: "Action", default: .toggle) var choice: TeleprompterShowChoice

    static var parameterSummary: some ParameterSummary { Summary("\(\.$choice) the teleprompter") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = try await PerchIntentBridge.run(AutomationInvocation(command: "teleprompter.\(choice.rawValue)")) { _ in }
        return .result(value: text, dialog: "\(text)")
    }
}

struct OpenTeleprompterScriptIntent: AppIntent {
    static let title: LocalizedStringResource = "Open a Teleprompter Script"
    static let description = IntentDescription("Opens a script from Perch's teleprompter library by its name and shows it.", categoryName: "Perch")
    static let openAppWhenRun = false

    @Parameter(title: "Script", optionsProvider: TeleprompterScriptOptions()) var script: String

    static var parameterSummary: some ParameterSummary { Summary("Open the teleprompter script \(\.$script)") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = try await PerchIntentBridge.run(AutomationInvocation(command: "teleprompter.open", args: ["name": .string(script)])) { _ in }
        return .result(value: text, dialog: "\(text)")
    }
}

struct StartBreakTimerIntent: AppIntent {
    static let title: LocalizedStringResource = "Start a Break Timer"
    static let description = IntentDescription("Shows a full-screen countdown on the pointer's display. Without minutes it uses the length set in Perch.", categoryName: "Perch")
    static let openAppWhenRun = false

    @Parameter(title: "Minutes", inclusiveRange: (1, 180)) var minutes: Int?

    static var parameterSummary: some ParameterSummary { Summary("Start a break timer for \(\.$minutes) minutes") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        var args: [String: JSONValue] = [:]
        if let minutes { args["minutes"] = .number(Double(minutes)) }
        let text = try await PerchIntentBridge.run(AutomationInvocation(command: "break.start", args: args)) { _ in }
        return .result(value: text, dialog: "\(text)")
    }
}

struct EndBreakTimerIntent: AppIntent {
    static let title: LocalizedStringResource = "End the Break Timer"
    static let openAppWhenRun = false

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = try await PerchIntentBridge.run(AutomationInvocation(command: "break.stop")) { _ in }
        return .result(value: text, dialog: "\(text)")
    }
}

struct SetPerchSettingIntent: AppIntent {
    static let title: LocalizedStringResource = "Change a Perch Setting"
    static let description = IntentDescription("Changes one of the settings Perch lets automation use, for example keystrokes.volume to 0.5, scroll.smooth to on, or focus-dim.mode to allWindows.", categoryName: "Perch")
    static let openAppWhenRun = false

    @Parameter(title: "Setting", optionsProvider: SettingKeyOptions()) var setting: String
    @Parameter(title: "Value", description: "on or off, a number, or a choice such as natural.") var value: String

    static var parameterSummary: some ParameterSummary { Summary("Set the Perch setting \(\.$setting) to \(\.$value)") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let invocation = AutomationInvocation(command: "setting.set", args: ["key": .string(setting), "value": Automation.coerce(value)])
        let text = try await PerchIntentBridge.run(invocation) { _ in }
        return .result(value: text, dialog: "\(text)")
    }
}

struct GetPerchStateIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Perch State"
    static let description = IntentDescription("Returns what Perch is doing now as text: Keep Awake, Mirror, Focus Dim and the other tools, and whether Perch is paused.", categoryName: "Perch")
    static let openAppWhenRun = false

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try PerchIntentBridge.stateText())
    }
}

struct PerchShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: KeepAwakeOnIntent(), phrases: ["Keep my Mac awake with \(.applicationName)", "Turn on Keep Awake in \(.applicationName)"],
                    shortTitle: "Keep Awake On", systemImageName: "cup.and.saucer.fill")
        AppShortcut(intent: KeepAwakeOffIntent(), phrases: ["Turn off Keep Awake in \(.applicationName)", "Let my Mac sleep with \(.applicationName)"],
                    shortTitle: "Keep Awake Off", systemImageName: "moon.zzz.fill")
        AppShortcut(intent: GetPerchStateIntent(), phrases: ["What is \(.applicationName) doing", "Get \(.applicationName) state"],
                    shortTitle: "Get State", systemImageName: "info.circle")
        AppShortcut(intent: StartBreakTimerIntent(), phrases: ["Start a break with \(.applicationName)", "Start a break timer in \(.applicationName)"],
                    shortTitle: "Break Timer", systemImageName: "timer")
        AppShortcut(intent: RunPerchWorkspaceIntent(), phrases: ["Run a workspace in \(.applicationName)", "Set up my windows with \(.applicationName)"],
                    shortTitle: "Run Workspace", systemImageName: "macwindow.on.rectangle")
        AppShortcut(intent: PinWindowIntent(), phrases: ["Pin this window with \(.applicationName)", "Keep this window on top with \(.applicationName)"],
                    shortTitle: "Pin Window", systemImageName: "pin.fill")
        AppShortcut(intent: ShowZoomIntent(), phrases: ["Zoom the screen with \(.applicationName)"], shortTitle: "Zoom", systemImageName: "plus.magnifyingglass")
        AppShortcut(intent: ShowDrawIntent(), phrases: ["Draw on the screen with \(.applicationName)"], shortTitle: "Draw", systemImageName: "pencil.tip")
        AppShortcut(intent: SetPerchToolIntent(), phrases: ["Switch a tool in \(.applicationName)", "Turn a \(.applicationName) tool on or off"],
                    shortTitle: "Turn a Tool On or Off", systemImageName: "switch.2")
        AppShortcut(intent: RunPerchCommandIntent(), phrases: ["Run a \(.applicationName) command"], shortTitle: "Run a Command", systemImageName: "terminal")
    }
}
