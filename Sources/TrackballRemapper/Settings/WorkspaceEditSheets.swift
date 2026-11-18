import AppKit
import RemapperCore
import ScreenCaptureKit
import SwiftUI
import UniformTypeIdentifiers

// The sheets that change an existing workspace: add apps from the open windows, redesign it from them, and add an app that is not open.
// The merge rules are in RemapperCore (`WorkspaceEdit`, unit tested); these only show the choices and apply the result on Save.

/// Which sheet to open for which workspace.
struct WorkspaceEditRequest: Identifiable {
    enum Kind: String { case add, redesign, addApp }
    let workspaceID: String
    let kind: Kind
    var id: String { "\(workspaceID)-\(kind.rawValue)" }

    /// The sheet's heading (the Material sheet's title): what it does and to which workspace.
    func sheetTitle(in config: AppConfig) -> String {
        let name = config.workspaces.first { $0.id == workspaceID }?.name ?? "this workspace"
        switch kind {
        case .add: return "Add apps to \(name)"
        case .redesign: return "Redesign \(name)"
        case .addApp: return "Add an app that is not open"
        }
    }
}

/// Test hooks for looking at the sheets without touching real windows: `--workspace-sheet add|redesign|addapp` opens one on the first workspace,
/// `--workspace-sheet-sample` lists made-up windows instead of the real ones, and `--workspace-sheet-png <path>` saves a picture of the sheet.
enum WorkspaceSheetTest {
    private static func value(after flag: String) -> String? {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: flag), i + 1 < a.count else { return nil }
        return a[i + 1]
    }
    static var kind: WorkspaceEditRequest.Kind? { value(after: "--workspace-sheet").flatMap { $0 == "addapp" ? .addApp : WorkspaceEditRequest.Kind(rawValue: $0) } }
    static var sample: Bool { CommandLine.arguments.contains("--workspace-sheet-sample") }
    static var picturePath: String? { value(after: "--workspace-sheet-png") }

    /// Windows that fit the fake workspace used for the pictures: two in it, one new, and the display they are on.
    static let sampleWindows: [OpenWindow] = [
        OpenWindow(id: 9001, pid: 1, appName: "Safari", bundleID: "com.apple.Safari", title: "Perch docs", frame: CGRect(x: 0, y: 40, width: 720, height: 800)),
        OpenWindow(id: 9002, pid: 2, appName: "Notes", bundleID: "com.apple.Notes", title: "Shopping list", frame: CGRect(x: 720, y: 40, width: 720, height: 400)),
        OpenWindow(id: 9003, pid: 3, appName: "Terminal", bundleID: "com.apple.Terminal", title: "zsh", frame: CGRect(x: 720, y: 440, width: 720, height: 400)),
        OpenWindow(id: 9004, pid: 4, appName: "Calendar", bundleID: "com.apple.iCal", title: "Calendar", frame: CGRect(x: 200, y: 120, width: 900, height: 600)),
    ]

    /// Saves a picture of the sheet (the sheet is its own window, so the settings snapshot does not include it).
    static func snapshotSheet() {
        guard let path = picturePath else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            guard let sheet = NSApp.windows.first(where: { $0.isSheet }) else { Log.info("workspace sheet snapshot: no sheet is open"); return }
            let number = CGWindowID(sheet.windowNumber)
            Task {
                do {
                    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                    guard let window = content.windows.first(where: { $0.windowID == number }) else { Log.info("workspace sheet snapshot: the sheet is not on screen"); return }
                    let config = SCStreamConfiguration()
                    let scale = NSScreen.main?.backingScaleFactor ?? 2
                    config.width = Int((window.frame.width * scale).rounded()); config.height = Int((window.frame.height * scale).rounded())
                    config.showsCursor = false
                    let image = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: config)
                    if let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
                        try png.write(to: URL(fileURLWithPath: path))
                        Log.info("workspace sheet snapshot written to \(path)")
                    }
                } catch { Log.info("workspace sheet snapshot failed: \(error.localizedDescription)") }
            }
        }
    }
}

/// The windows the sheets offer: the real ones, or the made-up ones for a picture.
@MainActor private func openWindowsForSheet() -> [OpenWindow] {
    WorkspaceSheetTest.sample || PresentingPictures.sampleWindows ? WorkspaceSheetTest.sampleWindows : WorkspaceService.shared.captureCandidates()
}

// MARK: Add apps / Redesign

/// Add apps to a workspace (only the open windows it does not have, nothing ticked) or redesign it (every open window, and the items it has that are
/// closed; ticked ones are kept). Nothing changes until Save; Cancel changes nothing.
struct EditWorkspaceSheet: View {
    enum Mode { case add, redesign }
    @ObservedObject var store: SettingsStore
    let workspaceID: String
    let mode: Mode
    let onClose: (String?) -> Void
    @State private var rows: [WorkspaceEditRow] = []
    @State private var ticked: Set<String> = []
    @State private var known: Set<String> = []
    @State private var name = ""
    private let displays = WindowList.displays()

    private var workspace: Workspace? { store.config.workspaces.first { $0.id == workspaceID } }
    private var preview: WorkspaceEdit.Redesign? {
        workspace.map { WorkspaceEdit.redesign($0, rows: rows, ticked: ticked, name: mode == .redesign ? name : nil, all: store.config.workspaces, displays: displays) }
    }
    private var removing: [WorkspaceItem] { workspace.map { WorkspaceEdit.removals(rows: rows, ticked: ticked, workspace: $0) } ?? [] }

    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(mode == .add
                 ? "These windows are open now and not in the workspace. Tick the ones to add; each is saved with its display and where it is now. What is already in the workspace is not touched."
                 : "Every open window is listed. Tick what the workspace should have. A ticked window already in the workspace keeps its settings and takes the window's display and place now; an unticked one is removed. Apps that are not open are listed too and stay unless you untick them.")
                .font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(material.color(.onSurfaceVariant)).fixedSize(horizontal: false, vertical: true)
            if !PresentingPictures.hasScreenRecording {
                Label("Without Screen Recording permission macOS hides window titles. An app set to look for a window title cannot be matched, so it shows as not open.", systemImage: "info.circle")
                    .font(interfaceFont.materialFont(.bodySmall)).foregroundStyle(material.color(.onSurfaceVariant)).fixedSize(horizontal: false, vertical: true)
            }
            if mode == .redesign {
                MaterialTextField(text: $name, label: "Name")
            }
            if rows.isEmpty {
                Text(mode == .add ? "Every open window is already in this workspace. Open something else, then choose Refresh." : "No windows are open and the workspace has no apps.")
                    .font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(material.color(.onSurfaceVariant)).frame(maxWidth: .infinity, minHeight: 80)
            } else {
                ScrollView {
                    MaterialListSection { ForEach(rows) { row in line(row) } }
                }
                .frame(minHeight: 160, maxHeight: 340)
            }
            if let preview, mode == .redesign { Text(preview.summary).font(interfaceFont.materialFont(.bodySmall)).foregroundStyle(material.color(.onSurfaceVariant)) }
            HStack {
                MaterialButton(title: "Refresh", style: .text) { load(keepChoices: true) }
                Spacer()
                MaterialButton(title: "Cancel", style: .text) { onClose(nil) }.keyboardShortcut(.cancelAction)
                MaterialButton(title: mode == .add ? addTitle : "Save changes", style: .filled) { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(mode == .add ? ticked.isEmpty : (preview?.summary == "Nothing changed"))
            }
        }
        .padding(.horizontal, 24).padding(.bottom, 20)
        .frame(width: 560)
        .onAppear { name = workspace?.name ?? ""; load(keepChoices: false); WorkspaceSheetTest.snapshotSheet() }
    }

    private var addTitle: String { ticked.isEmpty ? "Add" : "Add \(ticked.count) app\(ticked.count == 1 ? "" : "s")" }

    private func line(_ row: WorkspaceEditRow) -> some View {
        let on = ticked.contains(row.id)
        let setOn = { (value: Bool) in if value { ticked.insert(row.id) } else { ticked.remove(row.id) } }
        let tag = WorkspaceEditTag.tag(for: row.state)
        let spoken = ([row.appName, row.detail] + (mode == .redesign ? [tag.text] : [])).filter { !$0.isEmpty }.joined(separator: ", ")
        return MaterialListItem(headline: row.appName, supporting: row.detail.isEmpty ? nil : row.detail, leading: {
            MaterialCheckbox(isOn: Binding(get: { on }, set: setOn), label: spoken)
        }, trailing: {
            HStack(spacing: 8) {
                if let w = row.window { Text(WorkspaceCapture.displayName(for: w, displays: displays)).font(interfaceFont.materialFont(.bodySmall)).foregroundStyle(material.color(.onSurfaceVariant)) }
                if mode == .redesign { SystemChip(text: tag.text, tone: tag.tone) }
            }
        })
        .contentShape(Rectangle())
        .onTapGesture { setOn(!on) }
    }

    /// Reads the open windows. On Refresh the choices already made stay; rows that appear are ticked or not by their kind.
    private func load(keepChoices: Bool) {
        guard let w = workspace else { return }
        var list = WorkspaceEdit.rows(for: w, windows: openWindowsForSheet())
        if mode == .add { list = list.filter { $0.state == .newWindow } }
        rows = list
        let ids = Set(list.map(\.id))
        let fresh = ids.subtracting(keepChoices ? known : [])
        var next = keepChoices ? ticked.intersection(ids) : []
        if mode == .redesign { next.formUnion(list.filter { fresh.contains($0.id) && $0.startsTicked }.map(\.id)) }
        ticked = next
        known = ids
    }

    private func save() {
        apply()
    }

    private func apply() {
        guard let i = store.config.workspaces.firstIndex(where: { $0.id == workspaceID }), let result = preview else { onClose(nil); return }
        // Apps the new layout drops are taken out at once; the toast offers Undo for the whole change.
        let dropped = mode == .redesign ? removing.count : 0
        let undo = ConfigUndo.capture([.workspaces], from: store.config)
        store.config.workspaces[i] = result.workspace
        if dropped > 0 {
            ToastCenter.shared.offerUndo("Removed \(dropped) app\(dropped == 1 ? "" : "s") from \(result.workspace.name)") { [store] in
                var c = store.config; undo.restore(into: &c); store.config = c
            }
        }
        let label = result.workspace.name
        onClose(mode == .add ? "Added \(result.added) to \(label)" : "\(label): \(result.summary)")
    }
}

// MARK: An app that is not open

/// Chooses an app from /Applications (its bundle id read from its Info.plist), then a display and a place for it, or "just open it".
struct AddAppSheet: View {
    @ObservedObject var store: SettingsStore
    let workspaceID: String
    let onClose: (String?) -> Void
    @State private var appName = ""
    @State private var bundleID = ""
    @State private var problem: String?
    @State private var displayIndex = 0
    @State private var placeID = WorkspacePreset.leftHalf.rawValue
    private let displays = WindowList.displays()
    private static let justOpen = "none"

    private var workspace: Workspace? { store.config.workspaces.first { $0.id == workspaceID } }
    private var alreadyThere: Bool { workspace?.items.contains { $0.mac?.bundleID.lowercased() == bundleID.lowercased() } ?? false }

    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont

    /// The layouts as one list (the menu has no dividers): just opening it first, then every preset in the groups' order.
    private var layoutOptions: [MaterialMenuItem<String>] {
        [MaterialMenuItem(id: Self.justOpen, title: "Just open it, do not place it")] + WorkspacePreset.groups.flatMap { $0 }.map { MaterialMenuItem(id: $0.rawValue, title: $0.title) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Choose the app, then where its window goes. Perch opens it when it runs the workspace if it is closed.")
                .font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(material.color(.onSurfaceVariant)).fixedSize(horizontal: false, vertical: true)
            MaterialListSection {
                MaterialListItem(headline: bundleID.isEmpty ? "No app chosen" : appName, supporting: bundleID.isEmpty ? nil : bundleID,
                                 leading: { MaterialListIcon(systemImage: "app.dashed") }, trailing: {
                    MaterialButton(title: "Choose app…", style: .tonal, size: .small) { choose() }
                })
                MaterialListItem(headline: "Layout", trailing: {
                    MaterialMenu(label: "Layout", items: layoutOptions, selection: $placeID)
                })
                if placeID != Self.justOpen, displays.count > 1 {
                    MaterialListItem(headline: "Display", trailing: {
                        MaterialMenu(label: "Display", items: displays.map { MaterialMenuItem(id: $0.index, title: $0.name.isEmpty ? "Display \($0.index + 1)" : $0.name) }, selection: $displayIndex)
                    })
                }
            }
            if let problem { Text(problem).font(interfaceFont.materialFont(.bodySmall)).foregroundStyle(material.color(DeviceMaterialMetrics.warningText)) }
            if alreadyThere {
                Label("This workspace already has \(appName). Adding it again makes a second item; give each a window title to look for so they do not fight over one window.", systemImage: "info.circle")
                    .font(interfaceFont.materialFont(.bodySmall)).foregroundStyle(material.color(.onSurfaceVariant)).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                MaterialButton(title: "Cancel", style: .text) { onClose(nil) }.keyboardShortcut(.cancelAction)
                MaterialButton(title: "Add", style: .filled) { add() }.keyboardShortcut(.defaultAction).disabled(bundleID.isEmpty)
            }
        }
        .padding(.horizontal, 24).padding(.bottom, 20)
        .frame(width: 480)
        .onAppear {
            displayIndex = displays.first(where: \.isMain)?.index ?? 0
            if WorkspaceSheetTest.sample || PresentingPictures.sampleWindows { appName = "Calendar"; bundleID = "com.apple.iCal"; placeID = WorkspacePreset.rightHalf.rawValue }
            WorkspaceSheetTest.snapshotSheet()
        }
    }

    private func choose() {
        if PresentingPictures.active { PresentingPictures.recorded.append("workspace.chooseApp"); return }
        let panel = NSOpenPanel()
        panel.title = "Choose an app"
        panel.prompt = "Choose"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier, !id.isEmpty else {
            problem = "That is not an app Perch can open (it has no bundle identifier)."
            return
        }
        problem = nil
        bundleID = id
        let info = bundle.infoDictionary ?? [:]
        appName = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? url.deletingPathExtension().lastPathComponent
    }

    private func add() {
        guard let i = store.config.workspaces.firstIndex(where: { $0.id == workspaceID }), !bundleID.isEmpty else { onClose(nil); return }
        let preset = WorkspacePreset(rawValue: placeID)
        let item = WorkspaceEdit.item(appName: appName, bundleID: bundleID, display: displays.first { $0.index == displayIndex } ?? displays.first, preset: preset)
        store.config.workspaces[i].items.append(item)
        onClose("Added \(appName) to \(store.config.workspaces[i].name)")
    }
}
