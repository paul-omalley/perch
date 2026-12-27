import AppKit
import RemapperCore
import SwiftUI

/// Scenes: reversible bundles of presenting tools, audio devices and an optional workspace. Turning a scene off restores every setting it changed;
/// apps opened by a workspace are left running.
struct ScenesPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var service = SceneService.shared
    @State private var notice: String?
    @State private var ordering = false
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont

    @ViewBuilder private var orderList: some View {
        MaterialDisclosureItem(title: "Change the order", supporting: "Drag the handle to put them in order. It is the order in the menu bar and on Home.", isExpanded: $ordering)
        if ordering {
            MaterialListBlock {
                ReorderableColumn(items: store.config.scenes, spacing: 0, dividers: true, label: "scenes", name: { $0.name },
                                  move: { from, to in store.config.scenes = ReorderMath.moved(store.config.scenes, from: from, to: to) }) { s in
                    HStack(spacing: 10) {
                        ReorderGrip()
                        Image(systemName: s.safeIcon).foregroundStyle(material.color(.onSurfaceVariant)).frame(width: 22).accessibilityHidden(true)
                        Text(s.name).font(interfaceFont.materialFont(.bodyLarge)).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(s.summary).font(interfaceFont.materialFont(.bodySmall)).foregroundStyle(material.color(.onSurfaceVariant)).lineLimit(1)
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
            }
        }
    }

    var body: some View {
        let active = service.status
        let audioRows = AudioRuntime.controller?.deviceRows() ?? []

        MaterialSettingsPage {
            if active.active, let name = active.name {
                MaterialSettingsSection(nil) {
                    MaterialButtonItem(
                        headline: "Active scene: \(name)",
                        supporting: active.activatedBy == "auto"
                            ? "Started automatically by a running app. Exiting restores your previous settings."
                            : "Exiting restores every setting this scene changed. Workspace apps stay open."
                    ) {
                        MaterialButton(title: "Exit & restore", systemImage: "arrow.counterclockwise", style: .filled, size: .small) {
                            service.deactivate(manual: true)
                        }
                    }
                }
            }

            if let notice {
                MaterialSettingsSection(nil) {
                    MaterialNoteItem(text: notice)
                }
            }

            MaterialSettingsSection("Scenes") {
                MaterialListBlock(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Create or add a starter preset")
                        Text("Run a scene here, from the menu bar panel, from a Home quick action, or with perch scene toggle --name \"Name\". Scenes sync across Macs and PCs.")
                            .font(interfaceFont.materialFont(MaterialListMetrics.supportingRole)).foregroundStyle(material.color(.onSurfaceVariant))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                MaterialActionsBlock {
                    MaterialButton(title: "New scene", systemImage: "plus", style: .filled, size: .small) {
                        let fresh = PerchScene(name: SceneNames.unique("New Scene", existing: store.config.scenes))
                        store.config.scenes.append(fresh)
                        notice = "Created \(fresh.name). Choose what it should switch below."
                    }
                    MaterialButton(title: "Add Live Demo", systemImage: "play.rectangle", style: .tonal, size: .small) {
                        addPreset(ScenePresets.liveDemo(existing: store.config.scenes))
                    }
                    MaterialButton(title: "Add Recording", systemImage: "video", style: .tonal, size: .small) {
                        addPreset(ScenePresets.recording(existing: store.config.scenes))
                    }
                    MaterialButton(title: "Add Focus", systemImage: "moon", style: .tonal, size: .small) {
                        addPreset(ScenePresets.focus(existing: store.config.scenes))
                    }
                }
                if store.config.scenes.count > 1 { orderList }
            }

            if store.config.scenes.isEmpty {
                MaterialSettingsSection(nil) {
                    MaterialNoteItem(text: "You have no scenes yet. Create one or add a starter preset above.")
                }
            }

            ForEach(store.config.scenes) { scene in
                SceneSectionView(
                    store: store,
                    sceneID: scene.id,
                    active: active,
                    audioRows: audioRows,
                    service: service,
                    onNotice: { notice = $0 }
                )
                .perchInsertRemove()
            }
        }
        .perchAnimation(PerchMotion.state, value: store.config.scenes.map(\.id))
        .pageHeader("Scenes", detail: "Group presenting tools, audio devices and a workspace into one reversible switch. Exiting a scene restores every setting it changed.", nav: nav)
    }

    private func addPreset(_ preset: PerchScene) {
        store.config.scenes.append(preset)
        notice = "Added \(preset.name). Adjust any setting or audio device below."
    }
}

private struct SceneSectionView: View {
    @ObservedObject var store: SettingsStore
    let sceneID: String
    let active: SceneStatus
    let audioRows: [AudioPageRow]
    @ObservedObject var service: SceneService
    let onNotice: (String?) -> Void
    @State private var nameText = ""
    @State private var nameFocused = false
    @State private var triggerText = ""
    @State private var triggerFocused = false

    private var index: Int? { store.config.scenes.firstIndex { $0.id == sceneID } }

    private static func parseTriggerApps(_ text: String) -> [String] {
        var dedup: [String] = []
        for part in text.split(separator: ",") {
            let t = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty && !dedup.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) {
                dedup.append(t)
            }
        }
        return dedup
    }

    private func triBinding(_ keyPath: WritableKeyPath<PerchScene, Bool?>) -> Binding<Int> {
        Binding(
            get: {
                guard let i = index else { return 0 }
                switch store.config.scenes[i][keyPath: keyPath] {
                case true?: return 1
                case false?: return 2
                default: return 0
                }
            },
            set: { code in
                guard let i = index else { return }
                store.config.scenes[i][keyPath: keyPath] = code == 1 ? true : (code == 2 ? false : nil)
            }
        )
    }

    var body: some View {
        if let i = index {
            let scene = store.config.scenes[i]
            let isActive = active.active && (active.id?.caseInsensitiveCompare(scene.id) == .orderedSame)

            let outOptions: [(value: String, title: String)] = {
                var list: [(String, String)] = [("", "Leave as is")]
                for r in audioRows where r.connected && r.hasOutput { list.append((r.name, r.name)) }
                if let cur = scene.audioOutput, !cur.isEmpty, !list.contains(where: { $0.0.caseInsensitiveCompare(cur) == .orderedSame }) {
                    list.append((cur, "\(cur) (not connected)"))
                }
                return list
            }()

            let inOptions: [(value: String, title: String)] = {
                var list: [(String, String)] = [("", "Leave as is")]
                for r in audioRows where r.connected && r.hasInput { list.append((r.name, r.name)) }
                if let cur = scene.audioInput, !cur.isEmpty, !list.contains(where: { $0.0.caseInsensitiveCompare(cur) == .orderedSame }) {
                    list.append((cur, "\(cur) (not connected)"))
                }
                return list
            }()

            let wsOptions: [(value: String, title: String)] = {
                var list: [(String, String)] = [("", "None")]
                for w in store.config.workspaces { list.append((w.id, w.name)) }
                if let cur = scene.workspaceId, !cur.isEmpty, !list.contains(where: { $0.0.caseInsensitiveCompare(cur) == .orderedSame }) {
                    list.append((cur, "Missing workspace"))
                }
                return list
            }()

            let durationOptions: [(value: Int, title: String)] = Self.keepAwakeDurations.map { m in
                (m, m == 0 ? "Use default time" : KeepAwakeSettings.title(minutes: m))
            }

            let runningAppNames = Array(Set(
                KeepAwakeService.openApps().compactMap(\.localizedName)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { n in !n.isEmpty && !scene.triggerApps.contains(where: { $0.caseInsensitiveCompare(n) == .orderedSame }) }
            )).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }

            MaterialSettingsSection(scene.name) {
                MaterialListItem(
                    headline: isActive ? "Active now" : scene.name,
                    supporting: scene.summary,
                    leading: { MaterialListIcon(systemImage: scene.safeIcon) },
                    trailing: {
                        HStack(spacing: 6) {
                            if isActive {
                                MaterialButton(title: "Exit & restore", systemImage: "arrow.counterclockwise", style: .filled, size: .small) {
                                    service.deactivate(manual: true)
                                }
                            } else {
                                MaterialButton(title: "Activate", systemImage: "play.fill", style: .tonal, size: .small) {
                                    if case .failure(let err) = service.activate(scene.id, by: "manual") {
                                        onNotice(err.message)
                                    } else {
                                        onNotice(nil)
                                    }
                                }
                            }
                            MaterialButton(title: "Duplicate", systemImage: "plus.square.on.square", style: .text, size: .small) {
                                var copy = scene
                                copy.id = UUID().uuidString.lowercased()
                                copy.name = SceneNames.unique("\(scene.name) Copy", existing: store.config.scenes)
                                store.config.scenes.append(copy)
                            }
                            MaterialButton(title: "Delete", systemImage: "trash", style: .text, size: .small) {
                                let name = scene.name
                                store.undoable("Deleted \(name)") { ConfigEdits.deleteScene(scene.id, in: &$0) }
                            }
                        }
                    }
                )
                .searchAnchor("scene:\(scene.id)")

                MaterialListBlock {
                    MaterialTextField(text: $nameText, label: "Name", style: .outlined)
                        .onFocusChange { focused in
                            nameFocused = focused
                            if !focused, let i = index {
                                nameText = store.config.scenes[i].name
                            }
                        }
                        .onChange(of: nameText) { _, val in
                            guard nameFocused, let i = index else { return }
                            let trimmed = val.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmed.isEmpty { store.config.scenes[i].name = trimmed }
                        }
                }

                MaterialPickItem(
                    title: "Icon",
                    supporting: "Shown on Home and in the menu bar panel.",
                    options: Self.iconChoices,
                    selection: Binding(
                        get: { index.map { store.config.scenes[$0].safeIcon } ?? PerchScene.defaultIcon },
                        set: { val in if let i = index { store.config.scenes[i].icon = val } }
                    )
                )

                MaterialPickItem(title: "Keep Awake", options: Self.triChoices, selection: triBinding(\.keepAwake))
                if scene.keepAwake == true {
                    MaterialPickItem(
                        title: "Keep Awake duration",
                        options: durationOptions,
                        selection: Binding(
                            get: { index.flatMap { store.config.scenes[$0].keepAwakeMinutes } ?? 0 },
                            set: { val in if let i = index { store.config.scenes[i].keepAwakeMinutes = val == 0 ? nil : val } }
                        )
                    )
                }
                MaterialPickItem(title: "Hide Desktop", options: Self.triChoices, selection: triBinding(\.hideDesktop))
                MaterialPickItem(title: "Focus Dim", options: Self.triChoices, selection: triBinding(\.focusDim))
                MaterialPickItem(title: "Mirror", options: Self.triChoices, selection: triBinding(\.mirror))
                MaterialPickItem(title: "Cursor ring", options: Self.triChoices, selection: triBinding(\.cursorRing))
                MaterialPickItem(title: "Keystrokes", options: Self.triChoices, selection: triBinding(\.keystrokes))
                MaterialPickItem(title: "Cursor Wrap", options: Self.triChoices, selection: triBinding(\.cursorWrap))
                MaterialPickItem(title: "Auto Hide Cursor", options: Self.triChoices, selection: triBinding(\.autoHideCursor))
                MaterialPickItem(title: "Find my pointer", options: Self.triChoices, selection: triBinding(\.spotlight))
                MaterialPickItem(title: "Teleprompter", options: Self.triChoices, selection: triBinding(\.teleprompter))
                MaterialPickItem(title: "Cover boxes", options: Self.triChoices, selection: triBinding(\.coverBoxes))

                MaterialPickItem(
                    title: "Audio output",
                    supporting: "Stored by device name so scenes work across Mac and PC.",
                    options: outOptions,
                    selection: Binding(
                        get: { index.flatMap { store.config.scenes[$0].audioOutput } ?? "" },
                        set: { val in if let i = index { store.config.scenes[i].audioOutput = val.isEmpty ? nil : val } }
                    )
                )
                MaterialPickItem(
                    title: "Audio input",
                    supporting: "Stored by device name so scenes work across Mac and PC.",
                    options: inOptions,
                    selection: Binding(
                        get: { index.flatMap { store.config.scenes[$0].audioInput } ?? "" },
                        set: { val in if let i = index { store.config.scenes[i].audioInput = val.isEmpty ? nil : val } }
                    )
                )
                MaterialPickItem(title: "Microphone mute", options: Self.muteChoices, selection: triBinding(\.audioInputMute))

                MaterialPickItem(
                    title: "Workspace",
                    supporting: "Apps opened by a workspace are never closed when exiting the scene.",
                    options: wsOptions,
                    selection: Binding(
                        get: { index.flatMap { store.config.scenes[$0].workspaceId } ?? "" },
                        set: { val in if let i = index { store.config.scenes[i].workspaceId = val.isEmpty ? nil : val } }
                    )
                )

                MaterialSwitchItem(
                    "Activate automatically for apps",
                    supporting: "Never overrides a scene you turned on by hand.",
                    isOn: Binding(
                        get: { index.map { store.config.scenes[$0].autoActivate } ?? false },
                        set: { val in if let i = index { store.config.scenes[i].autoActivate = val } }
                    )
                )
                if scene.autoActivate {
                    MaterialListBlock {
                        MaterialTextField(
                            text: $triggerText,
                            label: "Trigger apps",
                            supporting: "Comma-separated app names (for example: Zoom, Teams, OBS).",
                            style: .outlined,
                            placeholder: "Zoom, Teams, OBS"
                        )
                        .onFocusChange { focused in
                            triggerFocused = focused
                            if !focused, let i = index {
                                let parsed = Self.parseTriggerApps(triggerText)
                                store.config.scenes[i].triggerApps = parsed
                                triggerText = parsed.joined(separator: ", ")
                            }
                        }
                        .onChange(of: triggerText) { _, val in
                            guard triggerFocused, let i = index else { return }
                            store.config.scenes[i].triggerApps = Self.parseTriggerApps(val)
                        }
                    }
                    if !runningAppNames.isEmpty {
                        let quickOptions = [("", "Add a running app...")] + runningAppNames.map { ($0, $0) }
                        MaterialPickItem(
                            title: "Quick add app",
                            options: quickOptions,
                            selection: Binding(
                                get: { "" },
                                set: { name in
                                    guard !name.isEmpty, let i = index else { return }
                                    if !store.config.scenes[i].triggerApps.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                                        store.config.scenes[i].triggerApps.append(name)
                                    }
                                }
                            )
                        )
                    }
                }
            }
            .onAppear {
                nameText = scene.name
                triggerText = scene.triggerApps.joined(separator: ", ")
            }
            .onChange(of: scene.name) { _, newValue in
                if !nameFocused && nameText != newValue { nameText = newValue }
            }
            .onChange(of: scene.triggerApps) { _, newValue in
                let joined = newValue.joined(separator: ", ")
                if !triggerFocused && triggerText != joined { triggerText = joined }
            }
        }
    }

    private static let iconChoices: [(value: String, title: String)] = [
        ("sparkles", "Sparkles"),
        ("video", "Camera"),
        ("mic", "Microphone"),
        ("moon", "Moon"),
        ("cup.and.saucer", "Coffee"),
        ("play.rectangle", "Presentation"),
        ("bolt", "Bolt"),
        ("headphones", "Headphones"),
    ]
    private static let triChoices: [(value: Int, title: String)] = [(0, "Leave as is"), (1, "On"), (2, "Off")]
    private static let muteChoices: [(value: Int, title: String)] = [(0, "Leave as is"), (1, "Mute"), (2, "Unmute")]
    private static let keepAwakeDurations: [Int] = [0, 30, 60, 90, 120, 240, 480]
}
