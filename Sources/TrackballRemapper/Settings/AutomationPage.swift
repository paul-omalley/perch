import AppKit
import RemapperCore
import SwiftUI

// Automation: the local control server, perch:// links and the `perch` tool, for Stream Deck, Shortcuts and scripts (Task 15b: Material). The server,
// the links, the tool's link in ~/.local/bin and the token did not change; what changed is the look: segmented sections, the switches as Material items,
// each example a line of code with its own Copy button (named for the line), the page's one filled action (Make perch available in Terminal), and the
// commands as a quiet list where a guarded one says so in words. The page is a thin wrapper that turns the live service into plain values
// (`AutomationModel`) and a set of actions, so the pictures and the accessibility check hand it made-up values and actions that only write a line down.

/// What the Automation page shows, as plain values: from the live service in the app, made up in the pictures and the check.
struct AutomationModel: Equatable {
    var enabled: Bool
    var links: Bool
    var linksAny: Bool
    /// Where the `perch` tool is inside the app.
    var toolPath: String
    /// The port the server listens on (0: not running).
    var port: Int
    /// Whether this build is signed so that macOS lists Perch's own Shortcuts actions.
    var nativeActionsReady: Bool
}

/// What the page's buttons do. In the app they drive the service; in the pictures and the check they only write a line down.
@MainActor
struct AutomationActions {
    var setEnabled: (Bool) -> Void
    var setLinks: (Bool) -> Void
    var setLinksAny: (Bool) -> Void
    var copy: (String) -> Void
    var copyToken: () -> Void
    var makeToken: () -> Void
    /// Makes the link in ~/.local/bin and says how it went.
    var installTool: () -> String
    var openShortcuts: () -> Void
    /// The port the server listens on now (it starts and stops with Allow automation).
    var port: () -> Int = { 0 }

    static var recording: AutomationActions {
        AutomationActions(setEnabled: { AutomationPictures.record("automation.enabled \($0)") },
                          setLinks: { AutomationPictures.record("automation.links \($0)") },
                          setLinksAny: { AutomationPictures.record("automation.linksAny \($0)") },
                          copy: { AutomationPictures.record("automation.copy \($0)") },
                          copyToken: { AutomationPictures.record("automation.copyToken") },
                          makeToken: { AutomationPictures.record("automation.makeToken") },
                          installTool: { AutomationPictures.record("automation.installTool"); return "Done: type perch in Terminal." },
                          openShortcuts: { AutomationPictures.record("automation.openShortcuts") },
                          port: { AutomationPictures.automation?.port ?? 0 })
    }
}

/// Automation: the local control server, perch:// links and the `perch` tool, for Stream Deck, Shortcuts and scripts.
struct AutomationPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation

    var body: some View {
        Group {
            if let demo = AutomationPictures.automation {
                // Pictures and the accessibility check: made-up values; nothing reaches the server, the token or ~/.local/bin.
                AutomationContent(model: demo, actions: .recording)
            } else {
                AutomationContent(model: Self.liveModel, actions: Self.liveActions)
            }
        }
        .pageHeader("Automation", detail: "Control Perch from a Stream Deck, Shortcuts, scripts or links.", nav: nav)
    }

    private static var toolPath: String { Bundle.main.resourceURL?.appendingPathComponent("bin/perch").path ?? "perch" }

    private static var liveModel: AutomationModel {
        AutomationModel(enabled: AutomationService.enabled, links: AutomationService.linksAllowed, linksAny: AutomationService.linksMayRunAnything,
                        toolPath: toolPath, port: Int(AutomationService.shared.port), nativeActionsReady: nativeActionsReady)
    }

    private static var liveActions: AutomationActions {
        AutomationActions(setEnabled: { AutomationService.enabled = $0; AutomationService.shared.applyEnabled() },
                          setLinks: { AutomationService.linksAllowed = $0 },
                          setLinksAny: { AutomationService.linksMayRunAnything = $0 },
                          copy: { copy($0) },
                          copyToken: { copy(AutomationService.shared.token) },
                          makeToken: { AutomationService.shared.makeToken() },
                          installTool: { installTool() },
                          openShortcuts: { openShortcuts() },
                          port: { Int(AutomationService.shared.port) })
    }

    private static func openShortcuts() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.shortcuts") { NSWorkspace.shared.open(url) }
        else if let url = URL(string: "shortcuts://") { NSWorkspace.shared.open(url) }
    }

    /// Perch has native Shortcuts actions (App Intents), but macOS only lists them for an app signed with an Apple team identity (an Apple Development
    /// or Developer ID certificate): an ad-hoc signed build is "not trusted" by the system's App Intents service. So say which this build is.
    private static var nativeActionsReady: Bool {
        guard Bundle.main.resourceURL.map({ FileManager.default.fileExists(atPath: $0.appendingPathComponent("Metadata.appintents").path) }) == true else { return false }
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return false }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return false }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return false }
        return dict[kSecCodeInfoTeamIdentifier as String] != nil
    }

    private static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// A link to the tool in ~/.local/bin, which most shells already have on the path (or can add).
    private static func installTool() -> String {
        let bin = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin")
        let link = bin.appendingPathComponent("perch")
        do {
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: link)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: URL(fileURLWithPath: toolPath))
            let onPath = (ProcessInfo.processInfo.environment["PATH"] ?? "").contains(".local/bin")
            return onPath ? "Done: type perch in Terminal." : "Done. If Terminal does not find perch, add ~/.local/bin to your PATH."
        } catch { return "Could not make the link: \(error.localizedDescription)" }
    }
}

/// The page itself, drawn from the model. The switches keep their own state here (as the native page did) and hand each change to the actions.
struct AutomationContent: View {
    let actions: AutomationActions
    private let model: AutomationModel
    @State private var enabled: Bool
    @State private var links: Bool
    @State private var linksAny: Bool
    @State private var note: String?
    @State private var tokenNote: String?
    @State private var showCommands = false
    @State private var port: Int

    init(model: AutomationModel, actions: AutomationActions) {
        self.model = model; self.actions = actions
        _enabled = State(initialValue: model.enabled); _links = State(initialValue: model.links); _linksAny = State(initialValue: model.linksAny)
        _port = State(initialValue: model.port)
    }

    var body: some View {
        MaterialSettingsPage {
            MaterialSettingsSection(nil, footer: "Perch listens on this Mac only (127.0.0.1) and everything except a ping needs a secret token. It is on by default; switch it off and nothing can reach Perch from outside.") {
                MaterialSwitchItem("Allow automation", isOn: Binding(get: { enabled }, set: { on in
                    enabled = on; actions.setEnabled(on)
                    // The server starts or stops: read its port again once it has (it was read once when the page opened).
                    port = actions.port()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { port = actions.port() }
                }), anchor: "automation.allow")
            }
            if enabled {
                linksSection
                toolSection
                shortcutsSection
                connectionSection
                commandsSection
            } else {
                MaterialSettingsSection(nil) {
                    MaterialNoteItem(text: "Automation is off: links, the perch tool, Shortcuts and the Stream Deck plugin cannot reach Perch. Switch it on above to see how to use them.")
                }
            }
        }
    }

    private var linksSection: some View {
        MaterialSettingsSection("Links", footer: linksAny
            ? "A link can run any button action or macro too. Web pages and documents can open links, so leave this off unless you need it."
            : "Links can only run the harmless ones: Keep Awake, Focus Dim, Hide Desktop, Mirror, Keystrokes, the cursor ring, pause, and a few settings. Button actions and macros need the tool or a Stream Deck.") {
            MaterialSwitchItem("Allow perch:// links", isOn: Binding(get: { links }, set: { links = $0; actions.setLinks($0) }))
            MaterialSwitchItem("Let links run any command", isOn: Binding(get: { linksAny }, set: { linksAny = $0; actions.setLinksAny($0) }), anchor: "automation.links-any")
                .disabled(!links)
            MaterialCodeBlock(title: "Examples", lines: ["perch://keep-awake/on?minutes=30", "perch://focus-dim/toggle"], copy: actions.copy)
        }
    }

    private var toolSection: some View {
        MaterialSettingsSection("The perch tool", footer: "In Apple Shortcuts see the Apple Shortcuts section below. In Stream Deck, install the Perch plugin, or use System > Open with the tool or a link.") {
            MaterialListItem(headline: "Path", supporting: model.toolPath, trailing: {
                MaterialButton(title: "Copy", style: .tonal, size: .small) { actions.copy(model.toolPath) }
                    .accessibilityLabel("Copy the tool's path")
                    .fixedSize()
            })
            MaterialListBlock(spacing: 8) {
                MaterialButton(title: "Make perch available in Terminal", systemImage: "terminal", style: .filled, size: .small) { note = actions.installTool() }
                    .fixedSize()
                MaterialRowNote(text: note ?? "Puts a link to the tool in ~/.local/bin, which most shells already look in.")
            }
            .searchAnchor("automation.tool")
            MaterialCodeBlock(title: "Examples", lines: ["perch keep-awake on --minutes 30", "perch keep-awake on --until 5pm", "perch focus-dim toggle",
                                                         "perch set scroll.direction natural", "perch state"], copy: actions.copy)
        }
    }

    private var shortcutsSection: some View {
        let tool = model.toolPath
        return MaterialSettingsSection("Apple Shortcuts", footer: "The last line runs whatever words the Shortcut passes in (set Pass Input to as arguments), for example \"focus-dim toggle\". The state line returns text a later action can use.") {
            MaterialButtonItem(headline: "Open Shortcuts", supporting: "Add a Run Shell Script action (shell zsh, input none) and paste a line below, or an Open URLs action with a link. Both work in any Shortcut, on a schedule, from the menu bar or with Siri.") {
                MaterialButton(title: "Open Shortcuts", style: .tonal, size: .small) { actions.openShortcuts() }.fixedSize()
            }
            .searchAnchor("automation.shortcuts")
            MaterialCodeBlock(title: "Run Shell Script", lines: ["\"\(tool)\" keep-awake on --minutes 30", "\"\(tool)\" keep-awake off", "\"\(tool)\" break start --minutes 10",
                                                                 "\"\(tool)\" state", "\"\(tool)\" \"$@\""], copy: actions.copy)
            MaterialCodeBlock(title: "Open URLs", lines: ["perch://keep-awake/on?minutes=30", "perch://mirror/toggle", "perch://always-on-top/toggle"], context: "for Open URLs", copy: actions.copy)
            MaterialNoteItem(text: model.nativeActionsReady
                ? "Perch's own actions (Keep Awake, Run a Perch Command, Get Perch State and more) are in the Shortcuts action list under Perch."
                : "Perch's own Shortcuts actions need a build signed with an Apple developer certificate; this build is not, so macOS does not list them. The lines above work in any build.")
        }
    }

    private var connectionSection: some View {
        MaterialSettingsSection("Connection", footer: "The token and port are in automation.json beside Perch's settings. They are never synced or put in a backup.") {
            MaterialValueItem(title: "Port", value: port == 0 ? "Not running" : String(port))
            MaterialListBlock(spacing: 8) {
                ChipFlow(spacing: 8, lineSpacing: 8) {
                    MaterialButton(title: "Copy token", style: .tonal, size: .small) { actions.copyToken() }.fixedSize()
                    MaterialButton(title: "Make a new token", style: .text, size: .small) {
                        actions.makeToken()
                        tokenNote = "New token made. The Stream Deck plugin and the tool read it again on their own."
                    }
                    .fixedSize()
                }
                MaterialRowNote(text: tokenNote ?? "A new token stops anything that still has the old one (a script, the Stream Deck plugin) until it reads the new one.")
            }
            .searchAnchor("automation.token")
        }
    }

    private var commandsSection: some View {
        MaterialSettingsSection("Commands", footer: "Guarded commands run from the tool and the Stream Deck plugin, and from a link only when links may run any command.") {
            MaterialDisclosureItem(title: "Every command", supporting: "\(Automation.commands.count) commands, with what each does", isExpanded: $showCommands)
            if showCommands {
                MaterialListBlock(spacing: 10) {
                    ForEach(Automation.commands, id: \.id) { CommandRow(command: $0) }
                }
            }
        }
    }
}

/// One command of the list: its name in the monospaced face, a "Guarded" tag in words when a link cannot run it, and what it does.
private struct CommandRow: View {
    let command: AutomationCommandInfo
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(command.id).font(.system(size: 13, design: .monospaced)).foregroundStyle(material.color(.onSurface)).textSelection(.enabled)
                if command.safety == .guarded { SystemChip(text: "Guarded", tone: AutomationPagesMetrics.guardedTone) }
            }
            Text(command.summary).font(interfaceFont.materialFont(.bodySmall)).foregroundStyle(material.color(.onSurfaceVariant))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
