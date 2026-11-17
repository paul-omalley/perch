import AppKit
import RemapperCore
import SwiftUI

// Drag to reorder. A row is picked up by its grip and follows the pointer with the offset it was grabbed at; the rows it passes slide out of
// its way, so a gap opens where it would land (all with the `state` spring); let go and it settles into the gap with the `momentum` spring, the
// one place that has a little overshoot because the hand threw it. The arithmetic is `ReorderMath` in RemapperCore (tested). Up and down are
// still there for VoiceOver (the actions "Move up" and "Move down") and from the grip's context menu, so nothing needs a drag.

// MARK: - What a row can reach

/// What the column gives each row so its grip can drive the drag.
struct ReorderRowContext {
    var change: (CGFloat) -> Void
    var end: () -> Void
    var moveUp: (() -> Void)?
    var moveDown: (() -> Void)?
    var moveToTop: (() -> Void)?
    var moveToBottom: (() -> Void)?
    var dragging: Bool
}

private struct ReorderRowKey: EnvironmentKey { static let defaultValue: ReorderRowContext? = nil }

extension EnvironmentValues {
    fileprivate var reorderRow: ReorderRowContext? {
        get { self[ReorderRowKey.self] }
        set { self[ReorderRowKey.self] = newValue }
    }
}

/// The handle a row is picked up by. Put it in the row (usually at the left). Without a column around it, it draws nothing.
struct ReorderGrip: View {
    @Environment(\.reorderRow) private var row

    var body: some View {
        if let row {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(row.dragging ? Color.material(PerchRoles.accent) : Color.perchTertiary)
                .frame(width: 22, height: 30)
                .contentShape(Rectangle())
                .pointerStyle(row.dragging ? .grabActive : .grabIdle)
                .gesture(
                    DragGesture(minimumDistance: 2, coordinateSpace: .named(ReorderSpace.name))
                        .onChanged { value in row.change(value.translation.height) }
                        .onEnded { _ in row.end() }
                )
                .contextMenu {
                    if let up = row.moveToTop { Button("Move to the top", action: up) }
                    if let up = row.moveUp { Button("Move up", action: up) }
                    if let down = row.moveDown { Button("Move down", action: down) }
                    if let bottom = row.moveToBottom { Button("Move to the bottom", action: bottom) }
                }
                .help("Drag to change the order")
                .accessibilityHidden(true)       // the row itself carries "Move up" and "Move down"
        }
    }
}

enum ReorderSpace { static let name = "perch.reorder" }

// MARK: - The column

/// A stack of rows that can be dragged into a new order. `move(from, to)` is called once, when a row is let go in a new place, with the
/// destination counted after the row is taken out (as `ReorderMath.moved` does), so the model changes in one step and Undo can capture it.
struct ReorderableColumn<Item: Identifiable, Row: View>: View where Item.ID: Hashable {
    let items: [Item]
    var spacing: CGFloat = 0
    /// Draw a hairline between rows.
    var dividers = false
    /// What the column is called, for the pictures (`PERCH_DEMO_DRAG`).
    var label = ""
    /// What VoiceOver calls a row ("Coding", "Step 3").
    var name: (Item) -> String
    let move: (Int, Int) -> Void
    @ViewBuilder let row: (Item) -> Row

    @State private var heights: [Item.ID: CGFloat] = [:]
    @State private var dragging: Item.ID?
    @State private var settling = false
    @State private var translation: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var ids: [Item.ID] { items.map(\.id) }
    private var measured: [Double] { ids.map { Double(heights[$0] ?? 40) } }

    /// The slot the dragged row is over now, or nil when nothing is being dragged.
    private var target: Int? {
        guard let dragging, !settling, let from = ids.firstIndex(of: dragging) else { return nil }
        return ReorderMath.targetIndex(from: from, translation: Double(translation), heights: measured, spacing: Double(spacing))
    }

    var body: some View {
        let from = dragging.flatMap { ids.firstIndex(of: $0) }
        let target = self.target
        VStack(spacing: spacing) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let isDragged = dragging == item.id
                let shift: CGFloat = {
                    guard let from, let target, !isDragged else { return 0 }
                    return CGFloat(ReorderMath.shift(of: index, from: from, target: target, heights: measured, spacing: Double(spacing)))
                }()
                row(item)
                    .environment(\.reorderRow, context(for: item, index: index))
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if heights[item.id] != $0 { heights[item.id] = $0 } }
                    .overlay(alignment: .bottom) { if dividers && index < items.count - 1 { Divider().opacity(isDragged ? 0 : 0.7) } }
                    // The dragged row follows the hand at once (no animation); the others slide out of its way with the state spring.
                    .scaleEffect(isDragged && !settling ? 1.015 : 1)
                    .shadow(color: .black.opacity(isDragged && !settling ? 0.22 : 0), radius: isDragged && !settling ? 10 : 0, y: isDragged && !settling ? 4 : 0)
                    .background { if isDragged && !settling { Rectangle().fill(Color(nsColor: .controlBackgroundColor)) } }
                    .offset(y: isDragged ? translation : shift)
                    .animation(isDragged ? nil : (reduceMotion ? nil : PerchMotion.state), value: shift)
                    .zIndex(isDragged ? 1 : 0)
                    .modifier(ReorderActions(index: index, count: items.count, name: name(item)) { to in commit(from: index, to: to, animated: true) })
            }
        }
        .coordinateSpace(name: ReorderSpace.name)
        .task {
            // A picture of a drag in progress (only with the demo variables set).
            guard !label.isEmpty, let demo = HomeDemo.dragDemo(for: label) else { return }
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard items.indices.contains(demo.row) else { return }
            dragging = items[demo.row].id
            translation = CGFloat(demo.points)
        }
    }

    // MARK: Driving it

    private func context(for item: Item, index: Int) -> ReorderRowContext {
        ReorderRowContext(
            change: { drag(item.id, by: $0) },
            end: { drop(item.id) },
            moveUp: index > 0 ? { commit(from: index, to: index - 1, animated: true) } : nil,
            moveDown: index < items.count - 1 ? { commit(from: index, to: index + 1, animated: true) } : nil,
            moveToTop: index > 0 ? { commit(from: index, to: 0, animated: true) } : nil,
            moveToBottom: index < items.count - 1 ? { commit(from: index, to: items.count - 1, animated: true) } : nil,
            dragging: dragging == item.id)
    }

    private func begin(_ id: Item.ID) {
        guard dragging != id || settling else { return }
        dragging = id
        settling = false
    }

    private func drag(_ id: Item.ID, by raw: CGFloat) {
        if dragging != id || settling { begin(id) }
        guard let from = ids.firstIndex(of: id) else { return }
        translation = CGFloat(ReorderMath.clamped(translation: Double(raw), from: from, heights: measured, spacing: Double(spacing)))
    }

    /// Let go: the list is rearranged at once, and the row, drawn where the hand left it, settles into its place with the momentum spring.
    private func drop(_ id: Item.ID) {
        guard dragging == id, let from = ids.firstIndex(of: id) else { dragging = nil; translation = 0; return }
        let to = ReorderMath.targetIndex(from: from, translation: Double(translation), heights: measured, spacing: Double(spacing))
        let settle = ReorderMath.settleOffset(from: from, target: to, heights: measured, spacing: Double(spacing))
        // Rearranged without animation: the other rows are already where they will be, and the dragged one is carried over so it does not jump.
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) {
            settling = true
            if to != from {
                move(from, to)
                translation = CGFloat(ReorderMath.carryOver(translation: Double(translation), settle: settle))
            }
        }
        // Then it eases to rest, with a little overshoot.
        DispatchQueue.main.async {
            if reduceMotion {
                translation = 0; dragging = nil; settling = false
            } else {
                withAnimation(PerchMotion.momentum, completionCriteria: .logicallyComplete) { translation = 0 } completion: {
                    if dragging == id { dragging = nil; settling = false }
                }
            }
        }
        if to != from, let item = items.first(where: { $0.id == id }) { announce(name(item), to: to) }
    }

    /// A move that did not come from a drag (VoiceOver, the context menu): the list changes with the state spring.
    private func commit(from: Int, to: Int, animated: Bool) {
        guard items.indices.contains(from), items.indices.contains(to), from != to else { return }
        let item = items[from]
        if animated { perchWithAnimation { move(from, to) } } else { move(from, to) }
        announce(name(item), to: to)
    }

    private func announce(_ name: String, to index: Int) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: ReorderMath.announcement(name: name, to: index, count: items.count)])
    }
}

/// "Move up" and "Move down" as VoiceOver actions on a row, offered only where the move is possible.
private struct ReorderActions: ViewModifier {
    let index: Int
    let count: Int
    let name: String
    let move: (Int) -> Void

    @ViewBuilder func body(content: Content) -> some View {
        switch (index > 0, index < count - 1) {
        case (true, true):
            content.accessibilityAction(named: "Move up") { move(index - 1) }.accessibilityAction(named: "Move down") { move(index + 1) }
        case (true, false):
            content.accessibilityAction(named: "Move up") { move(index - 1) }
        case (false, true):
            content.accessibilityAction(named: "Move down") { move(index + 1) }
        case (false, false):
            content
        }
    }
}
