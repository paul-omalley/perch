import RemapperCore
import SwiftUI

/// Choose which quick actions Home shows and in what order. Everything saves as it changes; Done just closes it. Shown by `materialNativeSheet` (title
/// "Quick actions", the Close button and Escape come from the Material sheet around it).
struct QuickActionsEditSheet: View {
    @ObservedObject var store: SettingsStore
    let done: () -> Void
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont

    private var workspaces: [Workspace] { store.config.workspaces }
    private var scenes: [PerchScene] { store.config.scenes }
    private var deskKvmPresets: [DeskKvmPreset] { store.config.deskKvm.presets }
    private var chosen: [HomeAction] { HomeCatalog.tiles(store.config.home, workspaces: workspaces, scenes: scenes, deskKvmPresets: deskKvmPresets) }
    private var chosenIDs: Set<String> { Set(chosen.map(\.id)) }
    private var available: [HomeAction] { HomeCatalog.candidates(workspaces: workspaces, scenes: scenes, deskKvmPresets: deskKvmPresets).filter { !chosenIDs.contains($0.id) } }

    var body: some View {
        VStack(spacing: 0) {
            Text("Tick what you want on Home. Drag the handle on a ticked one to put them in order.")
                .font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(material.color(.onSurfaceVariant)).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24).padding(.bottom, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    sectionHeader("On Home")
                    if chosen.isEmpty {
                        Text("Nothing yet. Tick an action below.").font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(material.color(.onSurfaceVariant)).padding(.horizontal, 20).padding(.vertical, 6)
                    } else {
                        // Drag the handle to put them in order. The settings move once, when the row is let go.
                        ReorderableColumn(items: chosen, spacing: 0, dividers: true, label: "quick", name: { $0.title },
                                          move: { from, to in
                                              var home = store.config.home
                                              home.move(shown: chosen.map(\.id), from: from, toIndex: to)
                                              store.config.home = home
                                          }) { action in row(action, on: true) }
                            .perchCardSurface(radius: 12)
                            .padding(.horizontal, 16)
                    }
                    sectionHeader("More actions").padding(.top, 10)
                    VStack(spacing: 0) {
                        ForEach(Array(available.enumerated()), id: \.element.id) { index, action in
                            row(action, on: false)
                                .overlay(alignment: .bottom) { if index < available.count - 1 { Divider().opacity(0.7) } }
                                .perchInsertRemove()
                        }
                    }
                    .perchCardSurface(radius: 12)
                    .padding(.horizontal, 16)
                }
                .padding(.bottom, 12)
            }
            // Ticking one on or off moves it between the groups; putting them in order is not animated here (the drag settles it).
            .perchAnimation(PerchMotion.state, value: Set(store.config.home.quickActions))

            Divider()
            HStack {
                MaterialButton(title: "Reset to the usual set", style: .text) { store.undoable("Quick actions put back to the usual set", symbol: "arrow.counterclockwise") { ConfigEdits.resetQuickActions(in: &$0) } }
                    .disabled(store.config.home == HomeSettings())
                Spacer()
                MaterialButton(title: "Done", style: .filled, action: done).keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .frame(minWidth: 400, idealWidth: 440, minHeight: 360, idealHeight: 500)       // the sheet around it adds the 64 point title row
        .toastHost()                 // the sheet covers the window's own, so Undo has to be reachable here
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title).font(interfaceFont.materialFont(MaterialListMetrics.sectionTitleRole)).foregroundStyle(material.color(.onSurfaceVariant))
            .padding(.horizontal, 20).padding(.top, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ action: HomeAction, on: Bool) -> some View {
        HStack(spacing: 10) {
            if on { ReorderGrip() }
            // The Material checkbox (a native check box underneath for VoiceOver); the drag handle and the order stay native.
            MaterialCheckbox(isOn: Binding(get: { on }, set: { store.config.home.set(action.id, on: $0) }), label: action.title)
            Image(systemName: action.symbol).font(.system(size: 18)).frame(width: 24).foregroundStyle(material.color(on ? .primary : .onSurfaceVariant))
            VStack(alignment: .leading, spacing: 1) {
                Text(action.title).font(interfaceFont.materialFont(.bodyLarge)).foregroundStyle(material.color(.onSurface)).lineLimit(1)
                Text(action.summary).font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(material.color(.onSurfaceVariant)).lineLimit(1)
            }
            Spacer(minLength: 0)
            if action.kind == .act {
                Label("Runs", systemImage: "play.fill").labelStyle(.titleAndIcon).font(interfaceFont.materialFont(.labelMedium))
                    .foregroundStyle(material.color(.onSurfaceVariant))
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(action.title), \(on ? "on Home" : "not on Home")")
    }
}
