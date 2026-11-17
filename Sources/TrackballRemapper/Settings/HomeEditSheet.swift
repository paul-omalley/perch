import RemapperCore
import SwiftUI

/// Choose which quick actions Home shows and in what order. Everything saves as it changes; Done just closes it.
struct QuickActionsEditSheet: View {
    @ObservedObject var store: SettingsStore
    let done: () -> Void

    private var workspaces: [Workspace] { store.config.workspaces }
    private var chosen: [HomeAction] { HomeCatalog.tiles(store.config.home, workspaces: workspaces) }
    private var chosenIDs: Set<String> { Set(chosen.map(\.id)) }
    private var available: [HomeAction] { HomeCatalog.candidates(workspaces: workspaces).filter { !chosenIDs.contains($0.id) } }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Quick actions").perchFont(.title3, .semibold)
                Text("Tick what you want on Home. Drag the handle on a ticked one to put them in order.")
                    .perchFont(.callout).foregroundStyle(.perchSecondary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    sectionHeader("On Home")
                    if chosen.isEmpty {
                        Text("Nothing yet. Tick an action below.").perchFont(.callout).foregroundStyle(.perchSecondary).padding(.horizontal, 20).padding(.vertical, 6)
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
                Button("Reset to the usual set") { store.undoable("Quick actions put back to the usual set", symbol: "arrow.counterclockwise") { ConfigEdits.resetQuickActions(in: &$0) } }
                    .disabled(store.config.home == HomeSettings())
                Spacer()
                Button("Done", action: done).keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .frame(minWidth: 400, idealWidth: 440, minHeight: 420, idealHeight: 560)
        .toastHost()                 // the sheet covers the window's own, so Undo has to be reachable here
        .perchSheetBackground()
        .onExitCommand(perform: done)       // Esc closes it
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title).perchFont(.caption, .semibold).foregroundStyle(Color.perchSecondary)
            .padding(.horizontal, 20).padding(.top, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ action: HomeAction, on: Bool) -> some View {
        HStack(spacing: 10) {
            if on { ReorderGrip() }
            Toggle(isOn: Binding(get: { on }, set: { store.config.home.set(action.id, on: $0) })) {
                EmptyView()
            }
            .toggleStyle(.checkbox).labelsHidden()
            Image(systemName: action.symbol).frame(width: 22).foregroundStyle(on ? Color.material(PerchRoles.accent) : .perchSecondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(action.title).perchFont(.callout, .semibold).lineLimit(1)
                Text(action.summary).perchFont(.caption).foregroundStyle(.perchSecondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if action.kind == .act { Text("Runs").perchFont(.caption).foregroundStyle(.perchTertiary) }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(action.title), \(on ? "on Home" : "not on Home")")
    }
}
