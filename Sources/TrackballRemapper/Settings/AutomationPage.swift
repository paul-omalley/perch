import AppKit
import RemapperCore
import SwiftUI

/// Automation: the local control server, perch:// links and the `perch` tool, for Stream Deck, Shortcuts and scripts.
struct AutomationPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @State private var enabled = AutomationService.enabled
    @State private var links = AutomationService.linksAllowed
    @State private var linksAny = AutomationService.linksMayRunAnything
    @State private var note: String?

    private var toolPath: String { Bundle.main.resourceURL?.appendingPathComponent("bin/perch").path ?? "perch" }

    var body: some View {
        Form {
            Section {
                Toggle("Allow automation", isOn: Binding(get: { enabled }, set: { enabled = $0; AutomationService.enabled = $0; AutomationService.shared.applyEnabled() }))
                    .searchAnchor("automation.allow")
                Text("Perch listens on this Mac only (127.0.0.1) and everything except a ping needs a secret token. It is on by default; switch it off and nothing can reach Perch from outside.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
            }

            if enabled {
                Section("Links") {
                    Toggle("Allow perch:// links", isOn: Binding(get: { links }, set: { links = $0; AutomationService.linksAllowed = $0 }))
                    Toggle("Let links run any command", isOn: Binding(get: { linksAny }, set: { linksAny = $0; AutomationService.linksMayRunAnything = $0 }))
                        .disabled(!links)
                        .searchAnchor("automation.links-any")
                    Text(linksAny ? "A link can run any button action or macro too. Web pages and documents can open links, so leave this off unless you need it."
                                  : "Links can only run the harmless ones: Keep Awake, Focus Dim, Hide Desktop, Mirror, Keystrokes, the cursor ring, pause, and a few settings. Button actions and macros need the tool or a Stream Deck.")
                        .perchFont(.caption).foregroundStyle(.perchSecondary)
                    example("perch://keep-awake/on?minutes=30")
                    example("perch://focus-dim/toggle")
                }

                Section("The perch tool") {
                    LabeledContent("Path") {
                        HStack { Text(toolPath).textSelection(.enabled).lineLimit(1).truncationMode(.middle); Button("Copy") { copy(toolPath) } }
                    }
                    Button("Make perch available in Terminal (~/.local/bin)") { note = installTool() }
                        .searchAnchor("automation.tool")
                    if let note { Text(note).perchFont(.caption).foregroundStyle(.perchSecondary) }
                    example("perch keep-awake on --minutes 30")
                    example("perch keep-awake on --until 5pm")
                    example("perch focus-dim toggle")
                    example("perch set scroll.direction natural")
                    example("perch state")
                    Text("In Apple Shortcuts see the Apple Shortcuts section below. In Stream Deck, install the Perch plugin, or use System > Open with the tool or a link.")
                        .perchFont(.caption).foregroundStyle(.perchSecondary)
                }

                Section("Apple Shortcuts") {
                    Button("Open Shortcuts") { openShortcuts() }
                        .searchAnchor("automation.shortcuts")
                    Text("Add a Run Shell Script action (shell zsh, input none) and paste a line below, or an Open URLs action with a link. Both work in any Shortcut, on a schedule, from the menu bar or with Siri.")
                        .perchFont(.caption).foregroundStyle(.perchSecondary)
                    example("\"\(toolPath)\" keep-awake on --minutes 30")
                    example("\"\(toolPath)\" keep-awake off")
                    example("\"\(toolPath)\" break start --minutes 10")
                    example("\"\(toolPath)\" state")
                    example("\"\(toolPath)\" \"$@\"")
                    Text("The last line runs whatever words the Shortcut passes in (set Pass Input to as arguments), for example \"focus-dim toggle\". The state line returns text a later action can use.")
                        .perchFont(.caption).foregroundStyle(.perchSecondary)
                    example("perch://keep-awake/on?minutes=30")
                    example("perch://mirror/toggle")
                    example("perch://always-on-top/toggle")
                    Label(Self.nativeActionsNote, systemImage: Self.nativeActionsReady ? "checkmark.circle" : "info.circle")
                        .perchFont(.caption).foregroundStyle(.perchSecondary)
                }

                Section("Connection") {
                    LabeledContent("Port") { Text(AutomationService.shared.port == 0 ? "Not running" : String(AutomationService.shared.port)).textSelection(.enabled) }
                    HStack {
                        Button("Copy token") { copy(AutomationService.shared.token) }
                        Button("Make a new token") { AutomationService.shared.makeToken(); note = "New token made. The Stream Deck plugin and the tool read it again on their own." }
                    }
                    .searchAnchor("automation.token")
                    Text("The token and port are in automation.json beside Perch's settings. They are never synced or put in a backup.").perchFont(.caption).foregroundStyle(.perchSecondary)
                }

                Section("Commands") {
                    ForEach(Automation.commands, id: \.id) { c in
                        HStack(alignment: .firstTextBaseline) {
                            Text(c.id).font(.system(.callout, design: .monospaced))
                            if c.safety == .guarded { Text("guarded").perchFont(.caption).foregroundStyle(.orange) }
                            Spacer()
                            Text(c.summary).perchFont(.caption).foregroundStyle(.perchSecondary)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .searchScroll()
        .pageHeader("Automation", detail: "Control Perch from a Stream Deck, Shortcuts, scripts or links.", nav: nav)
    }

    private func example(_ text: String) -> some View {
        HStack {
            Text(text).font(.system(.callout, design: .monospaced)).textSelection(.enabled).foregroundStyle(.perchSecondary)
            Spacer()
            Button { copy(text) } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless).accessibilityLabel("Copy this example")
        }
    }

    private func openShortcuts() {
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
    private static var nativeActionsNote: String {
        nativeActionsReady
            ? "Perch's own actions (Keep Awake, Run a Perch Command, Get Perch State and more) are in the Shortcuts action list under Perch."
            : "Perch's own Shortcuts actions need a build signed with an Apple developer certificate; this build is not, so macOS does not list them. The lines above work in any build."
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// A link to the tool in ~/.local/bin, which most shells already have on the path (or can add).
    private func installTool() -> String {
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
