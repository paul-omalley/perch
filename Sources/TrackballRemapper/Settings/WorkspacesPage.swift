import AppKit
import RemapperCore
import SwiftUI

/// Workspaces: named sets of apps and where their windows go, launched with one click. Material 3 Expressive (Task 14): one segmented list for each
/// workspace (its name, how many apps, and Run, then its apps in a column you can drag to reorder), the page's one filled action is Capture. Run is an act
/// (a tonal button with a play glyph, never lit); every confirmation, rename, reorder and undo is the page's old one.
struct WorkspacesPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var service = WorkspaceService.shared
    @State private var capturing = false
    @State private var notice: String?
    @State private var editRequest: WorkspaceEditRequest?
    @State private var openedTestSheet = false
    @State private var ordering = HomeDemo.dragDemo(for: "workspaces") != nil || PresentingPictures.orderOpen
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont

    private var progress: String? { PresentingPictures.workspace != nil ? PresentingPictures.workspace?.progress : service.progress }
    private var lastResult: String? { PresentingPictures.workspace != nil ? PresentingPictures.workspace?.result : service.lastResult }

    /// The order of the workspaces (the menu bar and Home's list follow it): a short list to drag, folded away until it is wanted.
    @ViewBuilder private var orderList: some View {
        MaterialDisclosureItem(title: "Change the order", supporting: "Drag the handle to put them in order. It is the order in the menu bar and on Home.", isExpanded: $ordering)
        if ordering {
            MaterialListBlock {
                ReorderableColumn(items: store.config.workspaces, spacing: 0, dividers: true, label: "workspaces", name: { $0.name },
                                  move: { from, to in store.config.workspaces = ReorderMath.moved(store.config.workspaces, from: from, to: to) }) { w in
                    HStack(spacing: 10) {
                        ReorderGrip()
                        Image(systemName: "rectangle.3.group").foregroundStyle(material.color(.onSurfaceVariant)).frame(width: 22).accessibilityHidden(true)
                        Text(w.name).font(interfaceFont.materialFont(.bodyLarge)).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(w.summary).font(interfaceFont.materialFont(.bodySmall)).foregroundStyle(material.color(.onSurfaceVariant)).lineLimit(1)
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
            }
        }
    }

    var body: some View {
        MaterialSettingsPage {
            if !PresentingPictures.hasAccessibility {
                PagePermissionCard(text: "Accessibility permission is off. Perch moves windows through macOS's Accessibility feature, so it needs that permission to run a workspace.",
                                   actionTitle: "Open Accessibility settings") { PresentingPictures.perform("workspace.permission") { Permissions.openSettings(.accessibility) } }
            }

            MaterialSettingsSection(nil) {
                MaterialListBlock(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Capture the windows you have open")
                        Text("Arrange your windows the way you like, then capture them. Positions are saved as fractions of each display, so a workspace still fits if the resolution changes.")
                            .font(interfaceFont.materialFont(MaterialListMetrics.supportingRole)).foregroundStyle(material.color(.onSurfaceVariant))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    MaterialButton(title: "Capture open windows…", systemImage: "camera.viewfinder", style: .filled, size: .small) { capturing = true }
                }
                if let progress { MaterialListItem(headline: progress, leading: { MaterialListIcon(systemImage: "hourglass") }) }
                else if let result = lastResult ?? notice { MaterialNoteItem(text: result) }
                if store.config.workspaces.count > 1 { orderList }
            }

            if store.config.workspaces.isEmpty {
                MaterialSettingsSection(nil) {
                    MaterialNoteItem(text: "No workspaces yet. Open the apps you want, put their windows where you like, and choose Capture open windows.")
                }
            }
            ForEach(store.config.workspaces) { workspace in
                WorkspaceSection(store: store, workspaceID: workspace.id, isFirst: workspace.id == store.config.workspaces.first?.id, service: service,
                                 onDelete: { w in store.undoable("Deleted \(w.name)") { ConfigEdits.deleteWorkspace(w.id, in: &$0) } }, onNotice: { notice = $0 },
                                 onEdit: { editRequest = WorkspaceEditRequest(workspaceID: workspace.id, kind: $0) })
                    .perchInsertRemove()
            }
        }
        // Workspaces moving, arriving and leaving animate; the order of the apps inside one does not (a drag settles them itself).
        .perchAnimation(PerchMotion.state, value: store.config.workspaces.map { [$0.id] + $0.items.map(\.id).sorted() })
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
    private var runningID: String? { PresentingPictures.workspace != nil ? PresentingPictures.workspace?.runningID : service.runningID }

    var body: some View {
        if let i = index {
            let workspace = store.config.workspaces[i]
            let running = runningID == workspace.id
            MaterialSettingsSection(nil) {
                if renaming {
                    MaterialListBlock { RenameField(store: store, workspaceID: workspaceID, name: workspace.name, editing: $renaming) }
                        .searchAnchor("workspace:\(workspaceID)")
                } else {
                    MaterialListItem(headline: workspace.name, supporting: workspace.summary, leading: { MaterialListIcon(systemImage: "rectangle.3.group") }, trailing: {
                        HStack(spacing: 4) {
                            MaterialActionMenuButton(look: .icon(systemImage: "ellipsis"), label: "More for \(workspace.name)", entries: { WorkspaceMoreMenu.entries() }) { id in
                                choose(id, workspace)
                            }
                            MaterialButton(title: WorkspaceRunRule.title(running: running), systemImage: running ? nil : "play.fill", style: .tonal, size: .small) {
                                PresentingPictures.perform("workspace.run \(workspace.id)") { service.run(workspace) }
                            }
                            .accessibilityLabel("\(WorkspaceRunRule.title(running: running).replacingOccurrences(of: "…", with: "")) \(workspace.name)")
                            .disabled(!WorkspaceRunRule.canRun(isRunning: runningID != nil, itemCount: workspace.items.count))
                        }
                    })
                    .searchAnchor("workspace:\(workspaceID)")
                }
                if workspace.items.isEmpty {
                    MaterialNoteItem(text: "This workspace has no apps. Use its menu to add some, or delete it.")
                } else {
                    MaterialListBlock(spacing: 0) {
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
                    }
                }
            }
        }
    }

    private func choose(_ id: String, _ workspace: Workspace) {
        switch id {
        case "add": onEdit(.add)
        case "addApp": onEdit(.addApp)
        case "redesign": onEdit(.redesign)
        case "update": update(workspace)
        case "rename": renaming = true
        case "duplicate": duplicate(workspace)
        case "delete": onDelete(workspace)
        default: break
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
        if PresentingPictures.active { PresentingPictures.recorded.append("workspace.update \(workspace.id)"); return }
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

/// One app in a workspace: its grip, name and menu on one line, and under it where its window goes and whether it is opened when closed.
private struct ItemRow: View {
    @ObservedObject var store: SettingsStore
    let workspaceID: String
    let itemID: String
    @State private var titleEditing = false
    @State private var showNumbers = CommandLine.arguments.contains("--workspace-numbers")   // also a picture hook
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont

    private var wIndex: Int? { store.config.workspaces.firstIndex { $0.id == workspaceID } }
    private var iIndex: Int? { wIndex.flatMap { store.config.workspaces[$0].items.firstIndex { $0.id == itemID } } }

    private func binding<T>(_ keyPath: WritableKeyPath<WorkspaceItem, T>, fallback: T) -> Binding<T> {
        Binding(get: { if let w = wIndex, let i = iIndex { return store.config.workspaces[w].items[i][keyPath: keyPath] }; return fallback },
                set: { if let w = wIndex, let i = iIndex { store.config.workspaces[w].items[i][keyPath: keyPath] = $0 } })
    }

    var body: some View {
        if let w = wIndex, let i = iIndex {
            let item = store.config.workspaces[w].items[i]
            let name = item.appName.isEmpty ? "App" : item.appName
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    ReorderGrip()
                    Image(systemName: item.mac == nil ? "exclamationmark.triangle" : "macwindow")
                        .font(.system(size: 18))
                        .foregroundStyle(material.color(item.mac == nil ? DeviceMaterialMetrics.warningText : .onSurfaceVariant)).frame(width: 24)
                        .accessibilityHidden(true)
                    Text(name).font(interfaceFont.materialFont(.bodyLarge, emphasised: true)).foregroundStyle(material.color(.onSurface)).lineLimit(1)
                    Spacer(minLength: 8)
                    MaterialActionMenuButton(look: .icon(systemImage: "ellipsis"), label: "More for \(item.appName)",
                                             entries: { WorkspaceItemMenu.entries(hasTitleRule: item.titleContains != nil, minimised: item.minimised, showingNumbers: showNumbers) }) { id in
                        switch id {
                        case "title": titleEditing = true
                        case "anyWindow": binding(\.titleContains, fallback: nil).wrappedValue = nil; titleEditing = false
                        case "minimised": binding(\.minimised, fallback: false).wrappedValue.toggle()
                        case "numbers": showNumbers.toggle()
                        default: break
                        }
                    }
                    MaterialIconButton(systemImage: "trash", label: "Remove \(item.appName)") {
                        store.undoable("Removed \(item.appName.isEmpty ? "the app" : item.appName) from \(store.config.workspaces[w].name)") { ConfigEdits.removeWorkspaceItems([item.id], from: workspaceID, in: &$0) }
                    }
                }
                ChipFlow(spacing: 8, lineSpacing: 4) {
                    placeMenu(item)
                    HStack(spacing: 4) {
                        MaterialCheckbox(isOn: binding(\.launchIfClosed, fallback: true), label: "Open \(name) if it is closed")
                        Text("Open it if closed").font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(material.color(.onSurfaceVariant))
                            .onTapGesture { binding(\.launchIfClosed, fallback: true).wrappedValue.toggle() }
                            .accessibilityHidden(true)
                    }
                }
                .padding(.leading, 56)
                if item.mac == nil {
                    Text("This item has no Mac app, so it is skipped here. It comes from another platform's workspace.")
                        .font(interfaceFont.materialFont(.bodySmall)).foregroundStyle(material.color(DeviceMaterialMetrics.warningText))
                        .fixedSize(horizontal: false, vertical: true).padding(.leading, 56)
                }
                if showNumbers { numbersRow(item) }
                if titleEditing {
                    MaterialTextField(text: Binding(
                        get: { item.titleContains ?? "" },
                        set: { if let w = wIndex, let i = iIndex { store.config.workspaces[w].items[i].titleContains = $0.isEmpty ? nil : $0 } }),
                                      label: "Only a window whose title contains")
                        .autofocused()
                        .onFocusChange { if !$0 { titleEditing = false } }
                        .onSubmit { titleEditing = false }
                        .padding(.leading, 56).padding(.top, 4)
                } else if let title = item.titleContains {
                    Label("Only a window whose title contains \u{201C}\(title)\u{201D}", systemImage: "text.magnifyingglass")
                        .font(interfaceFont.materialFont(.bodySmall)).foregroundStyle(material.color(.onSurfaceVariant)).padding(.leading, 56)
                }
            }
            .padding(.vertical, 6)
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
        let words = place(item) + (item.minimised ? ", then minimised" : "")
        return MaterialActionMenuButton(look: .tonal(title: words, systemImage: nil), label: "Where \(item.appName) goes: \(place(item))", entries: {
            WorkspacePlaceMenu.entries(preset: WorkspacePreset.matching(item.frame), hasFrame: item.frame != nil, displays: displays, currentDisplayIndex: current?.display.index,
                                       currentIsFallback: current?.fallback ?? false, hasDisplayRef: item.display != nil)
        }) { id in
            if id == "none" { update { WorkspaceEdit.notPlacing($0) } }
            else if id.hasPrefix("preset:"), let p = WorkspacePreset(rawValue: String(id.dropFirst("preset:".count))) {
                update { WorkspaceEdit.placing($0, preset: p, display: $0.display == nil ? current?.display : nil) }
            } else if id.hasPrefix("display:"), let n = Int(id.dropFirst("display:".count)), let d = displays.first(where: { $0.index == n }) {
                update { WorkspaceEdit.moving($0, to: d) }
            }
        }
    }

    /// The four numbers, as percent of the display: for a place no preset gives.
    private func numbersRow(_ item: WorkspaceItem) -> some View {
        let f = item.frame ?? WorkspacePreset.wholeDisplay.frame
        let now = WorkspaceEdit.percents(f)
        let x = Double(now.x), y = Double(now.y), w = Double(now.w), h = Double(now.h)
        return VStack(alignment: .leading, spacing: 6) {
            ChipFlow(spacing: 8, lineSpacing: 8) {
                PercentField(label: "Left", value: now.x) { v in update { WorkspaceEdit.placing($0, percentX: Double(v), y: y, width: w, height: h) } }
                PercentField(label: "Top", value: now.y) { v in update { WorkspaceEdit.placing($0, percentX: x, y: Double(v), width: w, height: h) } }
                PercentField(label: "Width", value: now.w) { v in update { WorkspaceEdit.placing($0, percentX: x, y: y, width: Double(v), height: h) } }
                PercentField(label: "Height", value: now.h) { v in update { WorkspaceEdit.placing($0, percentX: x, y: y, width: w, height: Double(v)) } }
            }
            Text("Percent of the display, from its top left").font(interfaceFont.materialFont(.bodySmall)).foregroundStyle(material.color(.onSurfaceVariant))
        }
        .padding(.leading, 56)
    }
}

/// One of the four numbers of an exact place: a Material text field that keeps what is typed until Return or until you click away, then sets the place.
private struct PercentField: View {
    let label: String
    let value: Int
    let set: (Int) -> Void
    @State private var draft = ""
    @State private var editing = false

    var body: some View {
        MaterialTextField(text: $draft, label: "\(label) %")
            .onFocusChange { now in
                editing = now
                if !now { commit() }
            }
            .onSubmit { commit() }
            .frame(width: 110)
            .onAppear { draft = String(value) }
            .onChange(of: value) { _, v in if !editing { draft = String(v) } }
    }

    private func commit() {
        if let typed = Double(draft.trimmingCharacters(in: .whitespaces)) { if Int(typed.rounded()) != value { set(Int(typed.rounded())) } } else { draft = String(value) }
    }
}

/// The capture sheet: the windows that are open, a checkbox each, a name, and Save.
struct CaptureSheet: View {
    @ObservedObject var store: SettingsStore
    @Binding var isPresented: Bool
    @State private var windows: [OpenWindow] = []
    @State private var chosen: Set<Int> = []
    @State private var name = ""
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont
    private let displays = WindowList.displays()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Choose the windows to keep. Perch saves each app and where its window is now.")
                .font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(material.color(.onSurfaceVariant)).fixedSize(horizontal: false, vertical: true)
            if !PresentingPictures.hasScreenRecording {
                Label("Without Screen Recording permission macOS hides window titles, so windows are listed by app only.", systemImage: "info.circle")
                    .font(interfaceFont.materialFont(.bodySmall)).foregroundStyle(material.color(.onSurfaceVariant)).fixedSize(horizontal: false, vertical: true)
            }
            MaterialTextField(text: $name, label: "Name")
            if windows.isEmpty {
                Text("No windows to capture. Open some apps first, then choose Refresh.")
                    .font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(material.color(.onSurfaceVariant)).frame(maxWidth: .infinity, minHeight: 80)
            } else {
                ScrollView {
                    MaterialListSection {
                        ForEach(windows, id: \.id) { w in
                            let on = chosen.contains(w.id)
                            let setOn = { (value: Bool) in if value { chosen.insert(w.id) } else { chosen.remove(w.id) } }
                            MaterialListItem(headline: w.appName, supporting: !w.title.isEmpty && w.title != w.appName ? w.title : nil, leading: {
                                MaterialCheckbox(isOn: Binding(get: { on }, set: setOn), label: [w.appName, w.title == w.appName ? "" : w.title].filter { !$0.isEmpty }.joined(separator: ", "))
                            }, trailing: {
                                Text(WorkspaceCapture.displayName(for: w, displays: displays)).font(interfaceFont.materialFont(.bodySmall)).foregroundStyle(material.color(.onSurfaceVariant))
                            })
                            .contentShape(Rectangle())
                            .onTapGesture { setOn(!on) }
                        }
                    }
                }
                .frame(minHeight: 160, maxHeight: 320)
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
        windows = PresentingPictures.sampleWindows ? WorkspaceSheetTest.sampleWindows : WorkspaceService.shared.captureCandidates()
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

    var body: some View {
        MaterialTextField(text: $draft, label: "Name")
            .autofocused()
            .onFocusChange { now in if !now { commit() } }
            .onSubmit { commit() }
            .onAppear { draft = name }
    }

    private func commit() {
        guard editing else { return }
        editing = false
        guard let i = store.config.workspaces.firstIndex(where: { $0.id == workspaceID }) else { return }
        let unique = WorkspaceNames.unique(draft, existing: store.config.workspaces, except: workspaceID)
        if store.config.workspaces[i].name != unique { store.config.workspaces[i].name = unique }
    }
}
