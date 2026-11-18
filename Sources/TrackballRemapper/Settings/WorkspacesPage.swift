import AppKit
import RemapperCore
import SwiftUI

/// Workspaces: named sets of apps and where their windows go, launched with one click.
struct WorkspacesPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var service = WorkspaceService.shared
    @State private var capturing = false
    @State private var notice: String?
    @State private var editRequest: WorkspaceEditRequest?
    @State private var openedTestSheet = false

    private func index(of id: String) -> Int? { store.config.workspaces.firstIndex { $0.id == id } }
    @State private var ordering = HomeDemo.dragDemo(for: "workspaces") != nil

    /// The order of the workspaces (the menu bar and Home's list follow it): a short list to drag, folded away until it is wanted.
    private var orderList: some View {
        DisclosureGroup(isExpanded: $ordering) {
            ReorderableColumn(items: store.config.workspaces, spacing: 0, dividers: true, label: "workspaces", name: { $0.name },
                              move: { from, to in store.config.workspaces = ReorderMath.moved(store.config.workspaces, from: from, to: to) }) { w in
                HStack(spacing: 8) {
                    ReorderGrip()
                    Image(systemName: "rectangle.3.group").foregroundStyle(Color.perchSecondary).frame(width: 20)
                    Text(w.name).perchFont(.callout).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(w.summary).perchFont(.caption).foregroundStyle(Color.perchSecondary).lineLimit(1)
                }
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .padding(.top, 4)
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text("Change the order").perchFont(.callout, .medium)
                Text("Drag the handle to put them in order. It is the order in the menu bar and on Home.").perchFont(.caption).foregroundStyle(Color.perchSecondary)
            }
        }
    }

    var body: some View {
        Form {
            Section {
                if !Permissions.accessibility {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Accessibility permission is off", systemImage: "exclamationmark.triangle").foregroundStyle(.orange).perchFont(.callout)
                        Text("Perch moves windows through macOS's Accessibility feature, so it needs that permission to run a workspace.").perchFont(.caption).foregroundStyle(.perchSecondary)
                        Button("Open Accessibility settings") { Permissions.openSettings(.accessibility) }
                    }
                }
                HStack {
                    Text("Arrange your windows the way you like, then capture them. Positions are saved as fractions of each display, so a workspace still fits if the resolution changes.")
                        .perchFont(.caption).foregroundStyle(.perchSecondary)
                    Spacer()
                    Button("Capture open windows…") { capturing = true }
                }
                if let progress = service.progress { Label(progress, systemImage: "hourglass").perchFont(.callout) }
                else if let result = service.lastResult ?? notice { Text(result).perchFont(.callout).foregroundStyle(.perchSecondary) }
            }

            if store.config.workspaces.count > 1 { Section { orderList } }
            if store.config.workspaces.isEmpty {
                Section { Text("No workspaces yet. Open the apps you want, put their windows where you like, and choose Capture open windows.").perchFont(.caption).foregroundStyle(.perchSecondary) }
            }
            ForEach(store.config.workspaces) { workspace in
                WorkspaceSection(store: store, workspaceID: workspace.id, isFirst: workspace.id == store.config.workspaces.first?.id, service: service, onDelete: { w in store.undoable("Deleted \(w.name)") { ConfigEdits.deleteWorkspace(w.id, in: &$0) } }, onNotice: { notice = $0 },
                                 onEdit: { editRequest = WorkspaceEditRequest(workspaceID: workspace.id, kind: $0) })
                    .perchInsertRemove()
            }
        }
        .formStyle(.grouped)
        // Workspaces moving, arriving and leaving animate; the order of the apps inside one does not (a drag settles them itself).
        .perchAnimation(PerchMotion.state, value: store.config.workspaces.map { [$0.id] + $0.items.map(\.id).sorted() })
        .searchScroll()
        .pageHeader("Workspaces", detail: "A named set of apps and where their windows go. Running one never closes or quits anything.", nav: nav)
        .materialNativeSheet(isPresented: $capturing, title: "Capture open windows") { CaptureSheet(store: store, isPresented: $capturing) }
        .materialNativeSheet(item: $editRequest, title: { $0.sheetTitle(in: store.config) }) { request in
            switch request.kind {
            case .add, .redesign:
                EditWorkspaceSheet(store: store, workspaceID: request.workspaceID, mode: request.kind == .add ? .add : .redesign) { done in notice = done ?? notice; editRequest = nil }
            case .addApp:
                AddAppSheet(store: store, workspaceID: request.workspaceID) { done in notice = done ?? notice; editRequest = nil }
            }
        }
        .onAppear {
            // A test hook for pictures of the sheets (see WorkspaceSheetTest).
            guard !openedTestSheet, let kind = WorkspaceSheetTest.kind, let first = store.config.workspaces.first else { return }
            openedTestSheet = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { editRequest = WorkspaceEditRequest(workspaceID: first.id, kind: kind) }
        }
    }
}

/// One workspace: its name, Run, and its items.
private struct WorkspaceSection: View {
    @ObservedObject var store: SettingsStore
    let workspaceID: String
    /// The first workspace carries the search anchor for the options in an app's More menu (an anchor can only sit on one row).
    let isFirst: Bool
    @ObservedObject var service: WorkspaceService
    let onDelete: (Workspace) -> Void
    let onNotice: (String?) -> Void
    let onEdit: (WorkspaceEditRequest.Kind) -> Void
    @State private var updating = false
    @State private var renaming = false

    private var index: Int? { store.config.workspaces.firstIndex { $0.id == workspaceID } }

    var body: some View {
        if let i = index {
            let workspace = store.config.workspaces[i]
            Section {
                HStack {
                    RenameField(store: store, workspaceID: workspaceID, name: workspace.name, editing: $renaming)
                        .searchAnchor("workspace:\(workspaceID)")
                    Text(workspace.summary).perchFont(.caption).foregroundStyle(.perchSecondary)
                    Spacer()
                    Menu {
                        Button("Add apps to this workspace…") { onEdit(.add) }
                        Button("Add an app that is not open…") { onEdit(.addApp) }
                        Button("Redesign from open windows…") { onEdit(.redesign) }
                        Button("Update positions from open windows") { update(workspace) }
                        Divider()
                        Button("Rename") { renaming = true }
                        Button("Duplicate") { duplicate(workspace) }
                        Divider()
                        Button("Delete", role: .destructive) { onDelete(workspace) }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize()
                    .accessibilityLabel("More for \(workspace.name)")
                    Button { service.run(workspace) } label: {
                        HStack(spacing: 6) {
                            if service.runningID == workspace.id { ProgressView().controlSize(.small).scaleEffect(0.8).frame(width: 14, height: 14) }
                            Text(service.runningID == workspace.id ? "Running…" : "Run")
                        }
                    }
                        .buttonStyle(.borderedProminent)
                        .disabled(service.isRunning || workspace.items.isEmpty)
                }
                ReorderableColumn(items: workspace.items, spacing: 0, dividers: true, label: workspace.id == "demo-1" ? "items" : "", name: { $0.appName.isEmpty ? "App" : $0.appName },
                                  move: { from, to in
                                      guard let i = index else { return }
                                      store.config.workspaces[i].items = ReorderMath.moved(store.config.workspaces[i].items, from: from, to: to)
                                  }) { item in
                    if isFirst && item.id == workspace.items.first?.id {
                        ItemRow(store: store, workspaceID: workspaceID, itemID: item.id).searchAnchor("workspace.window-title")
                    } else {
                        ItemRow(store: store, workspaceID: workspaceID, itemID: item.id)
                    }
                }
                if workspace.items.isEmpty { Text("This workspace has no apps. Use its menu to add some, or delete it.").perchFont(.caption).foregroundStyle(.perchSecondary) }
            }
        }
    }

    private func duplicate(_ workspace: Workspace) {
        guard let i = index else { return }
        let copy = WorkspaceEdit.duplicate(workspace, existing: store.config.workspaces)
        store.config.workspaces.insert(copy, at: i + 1)
        onNotice("Duplicated as \(copy.name)")
    }

    private func update(_ workspace: Workspace) {
        guard !updating else { return }
        updating = true
        Task { @MainActor in
            let result = await service.updatedFromOpenWindows(workspace)
            updating = false
            if let i = index, result.updated > 0 { store.config.workspaces[i] = result.workspace }
            var text = "Updated \(result.updated) of \(workspace.items.count) from the open windows"
            if !result.missing.isEmpty { text += ". Not open: \(result.missing.prefix(3).joined(separator: ", "))" + (result.missing.count > 3 ? " and \(result.missing.count - 3) more" : "") }
            if !Permissions.accessibility { text = "Updating needs Accessibility permission" }
            onNotice(text)
        }
    }
}

/// One app in a workspace.
private struct ItemRow: View {
    @ObservedObject var store: SettingsStore
    let workspaceID: String
    let itemID: String
    @State private var titleEditing = false
    @State private var showNumbers = CommandLine.arguments.contains("--workspace-numbers")   // also a picture hook
    @FocusState private var titleFocused: Bool

    private var wIndex: Int? { store.config.workspaces.firstIndex { $0.id == workspaceID } }
    private var iIndex: Int? { wIndex.flatMap { store.config.workspaces[$0].items.firstIndex { $0.id == itemID } } }

    private func binding<T>(_ keyPath: WritableKeyPath<WorkspaceItem, T>, fallback: T) -> Binding<T> {
        Binding(get: { if let w = wIndex, let i = iIndex { return store.config.workspaces[w].items[i][keyPath: keyPath] }; return fallback },
                set: { if let w = wIndex, let i = iIndex { store.config.workspaces[w].items[i][keyPath: keyPath] = $0 } })
    }

    var body: some View {
        if let w = wIndex, let i = iIndex {
            let item = store.config.workspaces[w].items[i]
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    ReorderGrip()
                    Image(systemName: item.mac == nil ? "exclamationmark.triangle" : "macwindow").foregroundStyle(item.mac == nil ? Color.orange : Color.perchSecondary).frame(width: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.appName.isEmpty ? "App" : item.appName).perchFont(.callout, .semibold)
                        placeMenu(item)
                    }
                    Spacer()
                    Toggle("Open it if closed", isOn: binding(\.launchIfClosed, fallback: true)).toggleStyle(.checkbox).perchFont(.caption)
                    Menu {
                        Button(item.titleContains == nil ? "Only a window with a title…" : "Change the title it looks for") { titleEditing = true }
                        if item.titleContains != nil { Button("Any window of the app") { binding(\.titleContains, fallback: nil).wrappedValue = nil; titleEditing = false } }
                        Toggle("Minimise it after placing", isOn: binding(\.minimised, fallback: false))
                        Toggle("Exact position (numbers)", isOn: $showNumbers)
                    } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize()
                    .accessibilityLabel("More for \(item.appName)")
                    Button(role: .destructive) { store.undoable("Removed \(item.appName.isEmpty ? "the app" : item.appName) from \(store.config.workspaces[w].name)") { ConfigEdits.removeWorkspaceItems([item.id], from: workspaceID, in: &$0) } } label: { Image(systemName: "trash") }.buttonStyle(.borderless).accessibilityLabel("Remove \(item.appName)")
                }
                if item.mac == nil {
                    Text("This item has no Mac app, so it is skipped here. It comes from another platform's workspace.").perchFont(.caption).foregroundStyle(.orange)
                }
                if showNumbers { numbersRow(item) }
                if titleEditing {
                    TextField("Only a window whose title contains", text: Binding(
                        get: { item.titleContains ?? "" },
                        set: { if let w = wIndex, let i = iIndex { store.config.workspaces[w].items[i].titleContains = $0.isEmpty ? nil : $0 } }))
                        .textFieldStyle(.roundedBorder).perchFont(.caption)
                        .focused($titleFocused)
                        .onSubmit { titleEditing = false }
                        .onChange(of: titleFocused) { _, now in if !now { titleEditing = false } }
                        .onAppear { titleFocused = true }
                } else if let title = item.titleContains {
                    Label("Only a window whose title contains \u{201C}\(title)\u{201D}", systemImage: "text.magnifyingglass").perchFont(.caption).foregroundStyle(.perchSecondary)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func place(_ item: WorkspaceItem) -> String {
        guard let frame = item.frame else { return "Opened only, no place saved" }
        let display = item.display.map { $0.name.isEmpty ? "display \($0.index + 1)" : $0.name }
        return frame.words + (display.map { " on \($0)" } ?? "")
    }

    private func update(_ change: (WorkspaceItem) -> WorkspaceItem) {
        guard let w = wIndex, let i = iIndex else { return }
        store.config.workspaces[w].items[i] = change(store.config.workspaces[w].items[i])
    }

    /// Where the window goes, in words, as a small menu: a layout (or "only open it") and the display.
    private func placeMenu(_ item: WorkspaceItem) -> some View {
        let displays = WindowList.displays()
        let current = WorkspaceLayout.display(for: item.display, in: displays)
        let preset = WorkspacePreset.matching(item.frame)
        return Menu {
            ForEach(Array(WorkspacePreset.groups.enumerated()), id: \.offset) { n, group in
                if n > 0 { Divider() }
                ForEach(group) { p in
                    Button { update { WorkspaceEdit.placing($0, preset: p, display: $0.display == nil ? current?.display : nil) } } label: {
                        if preset == p { Label(p.title, systemImage: "checkmark") } else { Text(p.title) }
                    }
                }
            }
            Divider()
            Button { update { WorkspaceEdit.notPlacing($0) } } label: {
                if item.frame == nil { Label("Only open it, do not place it", systemImage: "checkmark") } else { Text("Only open it, do not place it") }
            }
            if displays.count > 1 || item.display != nil {
                Divider()
                ForEach(displays, id: \.index) { d in
                    Button { update { WorkspaceEdit.moving($0, to: d) } } label: {
                        let name = d.name.isEmpty ? "Display \(d.index + 1)" : d.name
                        if current?.display.index == d.index, current?.fallback == false { Label("On \(name)", systemImage: "checkmark") } else { Text("On \(name)") }
                    }
                }
            }
        } label: {
            Text(place(item) + (item.minimised ? ", then minimised" : ""))
        }
        .menuStyle(.borderlessButton).fixedSize().perchFont(.caption)
        .accessibilityLabel("Where \(item.appName) goes: \(place(item))")
    }

    /// The four numbers, as percent of the display: for a place no preset gives.
    private func numbersRow(_ item: WorkspaceItem) -> some View {
        let f = item.frame ?? WorkspacePreset.wholeDisplay.frame
        let now = WorkspaceEdit.percents(f)
        func field(_ label: String, _ value: Int, _ set: @escaping (Double) -> (Double, Double, Double, Double)) -> some View {
            HStack(spacing: 4) {
                Text(label).perchFont(.caption).foregroundStyle(.perchSecondary)
                TextField(label, value: Binding(get: { Double(value) }, set: { v in
                    let t = set(v)
                    update { WorkspaceEdit.placing($0, percentX: t.0, y: t.1, width: t.2, height: t.3) }
                }), format: .number.precision(.fractionLength(0)))
                    .textFieldStyle(.roundedBorder).frame(width: 54).multilineTextAlignment(.trailing).labelsHidden()
                Text("%").perchFont(.caption).foregroundStyle(.perchSecondary)
            }
        }
        let x = Double(now.x), y = Double(now.y), w = Double(now.w), h = Double(now.h)
        return HStack(spacing: 12) {
            field("Left", now.x) { ($0, y, w, h) }
            field("Top", now.y) { (x, $0, w, h) }
            field("Width", now.w) { (x, y, $0, h) }
            field("Height", now.h) { (x, y, w, $0) }
            Spacer()
            Text("of the display, from its top left").perchFont(.caption).foregroundStyle(.perchSecondary)
        }
        .padding(.leading, 30)
    }
}

/// The capture sheet: the windows that are open, a checkbox each, a name, and Save.
private struct CaptureSheet: View {
    @ObservedObject var store: SettingsStore
    @Binding var isPresented: Bool
    @State private var windows: [OpenWindow] = []
    @State private var chosen: Set<Int> = []
    @State private var name = ""
    private let displays = WindowList.displays()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Choose the windows to keep. Perch saves each app and where its window is now.").perchFont(.callout).foregroundStyle(.perchSecondary)
            if !Permissions.screenRecording {
                Label("Without Screen Recording permission macOS hides window titles, so windows are listed by app only.", systemImage: "info.circle").perchFont(.caption).foregroundStyle(.perchSecondary)
            }
            TextField("Name", text: $name).textFieldStyle(.roundedBorder)
            if windows.isEmpty {
                Text("No windows to capture. Open some apps first, then choose Refresh.").perchFont(.callout).foregroundStyle(.perchSecondary).frame(maxWidth: .infinity, minHeight: 80)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(windows, id: \.id) { w in
                            Toggle(isOn: Binding(get: { chosen.contains(w.id) }, set: { on in if on { chosen.insert(w.id) } else { chosen.remove(w.id) } })) {
                                HStack {
                                    Text(w.appName).perchFont(.callout, .semibold)
                                    if !w.title.isEmpty, w.title != w.appName { Text(w.title).perchFont(.callout).foregroundStyle(.perchSecondary).lineLimit(1) }
                                    Spacer()
                                    Text(WorkspaceCapture.displayName(for: w, displays: displays)).perchFont(.caption).foregroundStyle(.perchSecondary)
                                }
                            }
                            .toggleStyle(.checkbox)
                        }
                    }
                    .padding(8)
                }
                .frame(minHeight: 160, maxHeight: 320)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
            }
            HStack {
                MaterialButton(title: "Refresh", style: .text) { load() }
                Spacer()
                MaterialButton(title: "Cancel", style: .text) { isPresented = false }.keyboardShortcut(.cancelAction)
                MaterialButton(title: "Save workspace", style: .filled) { save() }.keyboardShortcut(.defaultAction).disabled(chosen.isEmpty)
            }
        }
        .padding(.horizontal, 24).padding(.bottom, 20)
        .frame(width: 520)
        .onAppear {
            name = WorkspaceNames.suggested(existing: store.config.workspaces)
            load()
        }
    }

    private func load() {
        windows = WorkspaceService.shared.captureCandidates()
        chosen = Set(windows.map(\.id))
    }

    private func save() {
        let picked = windows.filter { chosen.contains($0.id) }
        let items = WorkspaceCapture.makeItems(from: picked, displays: displays)
        guard !items.isEmpty else { return }
        store.config.workspaces.append(Workspace(name: WorkspaceNames.unique(name, existing: store.config.workspaces), items: items))
        isPresented = false
    }
}

/// The workspace's name. It reads as text; Rename turns it into a field, edited freely and kept (made unique) on Return or when you click away.
private struct RenameField: View {
    @ObservedObject var store: SettingsStore
    let workspaceID: String
    let name: String
    @Binding var editing: Bool
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        if editing {
            TextField("Name", text: $draft)
                .labelsHidden()
                .textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                .focused($focused)
                .onAppear { draft = name; focused = true }
                .onSubmit { commit() }
                .onChange(of: focused) { _, now in if !now { commit() } }
        } else {
            Text(name).perchFont(.headline).lineLimit(1)
        }
    }

    private func commit() {
        guard editing else { return }
        editing = false
        guard let i = store.config.workspaces.firstIndex(where: { $0.id == workspaceID }) else { return }
        let unique = WorkspaceNames.unique(draft, existing: store.config.workspaces, except: workspaceID)
        if store.config.workspaces[i].name != unique { store.config.workspaces[i].name = unique }
    }
}
