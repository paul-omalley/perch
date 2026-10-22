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
                PresentingHeader(title: "Automation", detail: "Control Perch from a Stream Deck, Apple Shortcuts, Power Automate, scripts or links: turn things on and off and change a few settings.", nav: nav)
                Toggle("Allow automation", isOn: Binding(get: { enabled }, set: { enabled = $0; AutomationService.enabled = $0; AutomationService.shared.applyEnabled() }))
                Text("Perch listens on this Mac only (127.0.0.1) and everything except a ping needs a secret token. It is on by default; switch it off and nothing can reach Perch from outside.")
                    .perchFont(.caption).foregroundStyle(.secondary)
            }

            if enabled {
                Section("Links") {
                    Toggle("Allow perch:// links", isOn: Binding(get: { links }, set: { links = $0; AutomationService.linksAllowed = $0 }))
                    Toggle("Let links run any command", isOn: Binding(get: { linksAny }, set: { linksAny = $0; AutomationService.linksMayRunAnything = $0 }))
                        .disabled(!links)
                    Text(linksAny ? "A link can run any button action or macro too. Web pages and documents can open links, so leave this off unless you need it."
                                  : "Links can only run the harmless ones: Keep Awake, Focus Dim, Hide Desktop, Mirror, Keystrokes, the cursor ring, pause, and a few settings. Button actions and macros need the tool or a Stream Deck.")
                        .perchFont(.caption).foregroundStyle(.secondary)
                    example("perch://keep-awake/on?minutes=30")
                    example("perch://focus-dim/toggle")
                }

                Section("The perch tool") {
                    LabeledContent("Path") {
                        HStack { Text(toolPath).textSelection(.enabled).lineLimit(1).truncationMode(.middle); Button("Copy") { copy(toolPath) } }
                    }
                    Button("Make perch available in Terminal (~/.local/bin)") { note = installTool() }
                    if let note { Text(note).perchFont(.caption).foregroundStyle(.secondary) }
                    example("perch keep-awake on --minutes 30")
                    example("perch keep-awake on --until 5pm")
                    example("perch focus-dim toggle")
                    example("perch set scroll.direction natural")
                    example("perch state")
                    Text("In Apple Shortcuts use Run Shell Script with the full path, or Open URLs with a link. In Stream Deck, install the Perch plugin, or use System > Open with the tool or a link.")
                        .perchFont(.caption).foregroundStyle(.secondary)
                }

                Section("Connection") {
                    LabeledContent("Port") { Text(AutomationService.shared.port == 0 ? "Not running" : String(AutomationService.shared.port)).textSelection(.enabled) }
                    HStack {
                        Button("Copy token") { copy(AutomationService.shared.token) }
                        Button("Make a new token") { AutomationService.shared.makeToken(); note = "New token made. The Stream Deck plugin and the tool read it again on their own." }
                    }
                    Text("The token and port are in automation.json beside Perch's settings. They are never synced or put in a backup.").perchFont(.caption).foregroundStyle(.secondary)
                }

                Section("Commands") {
                    ForEach(Automation.commands, id: \.id) { c in
                        HStack(alignment: .firstTextBaseline) {
                            Text(c.id).font(.system(.callout, design: .monospaced))
                            if c.safety == .guarded { Text("guarded").perchFont(.caption).foregroundStyle(.orange) }
                            Spacer()
                            Text(c.summary).perchFont(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func example(_ text: String) -> some View {
        HStack {
            Text(text).font(.system(.callout, design: .monospaced)).textSelection(.enabled).foregroundStyle(.secondary)
            Spacer()
            Button { copy(text) } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless).accessibilityLabel("Copy this example")
        }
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
