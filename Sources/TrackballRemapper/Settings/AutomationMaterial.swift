import AppKit
import RemapperCore
import SwiftUI

// The pieces the app's own pages share (Task 15b: Automation, Backup & Sync, Perch Settings, Macros, Typing Test and the Welcome window): a line of
// code with its Copy button, a number field that is read only when it is committed, a set of choice cards that is ONE Tab stop with roving focus (the
// menu bar pictures, the fonts, the colours), a permission item, and `AutomationPictures`: the made-up state and the recorder the pictures and the
// accessibility check use instead of the services. Colours come only from `AutomationMaterial` (RemapperCore), so every pairing is in the contrast tests.

// MARK: - Made-up state, for the pictures and the accessibility check only

/// For the pictures (`--material-snapshot-shell`) and the accessibility check only: the state a page shows in place of the live services', and where its
/// buttons go instead of the Mac. While `active`, a button that would change a setting outside the in-memory store (the automation server, the
/// Keychain, a backup file, the sync server, login items, a saved preference, a macro playing, a file panel, System Settings) writes a line in `recorded`
/// instead, so no check or picture can reach them. Nothing in the app sets any of it.
@MainActor
enum AutomationPictures {
    static var active = false
    /// What the pages' buttons did while `active`, in order ("automation.enabled false", "backup.now").
    static var recorded: [String] = []

    static var automation: AutomationModel?
    /// The Backup & Sync page's made-up values. Kept in an observed object, so a made-up action that changes them (Forget clears the saved passphrase)
    /// draws the page again, as the service's change would.
    static var backup: BackupSyncModel? {
        get { BackupSyncDemoState.shared.model }
        set { BackupSyncDemoState.shared.model = newValue }
    }
    static var perchSettings: PerchSettingsModel?
    /// The macros that are playing, as the Macros page shows them (nil: the real player's).
    static var macrosRunning: Set<String>?
    /// Accessibility permission as the Macros page sees it (nil: the real one).
    static var macroAccessibility: Bool?
    /// The Typing Test's model (a demo one: nothing typed is saved and no option is written).
    static var typing: TypingTestModel?

    static func reset() {
        active = false; recorded = []
        automation = nil; backup = nil; perchSettings = nil; macrosRunning = nil; macroAccessibility = nil; typing = nil
    }

    static func record(_ what: String) { recorded.append(what) }

    /// Runs `real`, or only writes `name` down while pictures are being made.
    static func perform(_ name: String, _ real: () -> Void) {
        if active { recorded.append(name) } else { real() }
    }
}

/// Where the Backup & Sync page's made-up values live while pictures are made (see `AutomationPictures.backup`).
@MainActor
final class BackupSyncDemoState: ObservableObject {
    static let shared = BackupSyncDemoState()
    @Published var model: BackupSyncModel?
}

// MARK: - Code

/// A line of code (a command or a link) in a monospaced face, selectable, with a Copy button named for the line ("Copy perch focus-dim toggle"), so
/// each of a page's examples is told apart.
struct MaterialCodeLine: View {
    let text: String
    /// Said after the line when the same line is on the page twice ("for Open URLs").
    var context: String?
    let copy: (String) -> Void
    @Environment(\.material) private var material

    var body: some View {
        HStack(spacing: 8) {
            Text(text)
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(material.color(.onSurface))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            MaterialIconButton(systemImage: "doc.on.doc", label: context.map { "Copy \(text), \($0)" } ?? "Copy \(text)", style: .standard, size: .small) { copy(text) }
                .help("Copy")
        }
    }
}

/// A few lines of code under a title ("Examples"), as one item of a section.
struct MaterialCodeBlock: View {
    var title: String?
    let lines: [String]
    var context: String?
    let copy: (String) -> Void
    @PerchTypeface private var interfaceFont

    var body: some View {
        MaterialListBlock(spacing: 4) {
            if let title {
                Text(title).font(interfaceFont.materialFont(.labelLarge)).foregroundStyle(.material(.onSurfaceVariant)).accessibilityAddTraits(.isHeader)
            }
            ForEach(lines, id: \.self) { MaterialCodeLine(text: $0, context: context, copy: copy) }
        }
    }
}

// MARK: - A number field

/// The numbers being typed and not yet committed, so an action can commit them first. A click on a button does not take keyboard focus on macOS, so a
/// number typed and not committed by Return would otherwise be missed by Test, Back up now or Save, or lost when the editor is rebuilt (another macro
/// chosen). Every action that reads such a number calls `commitPending()` first. Nothing is clamped while it is typed: only the commit reads it.
@MainActor
enum TypedEdits {
    private static var pending: [UUID: () -> Void] = [:]
    static func register(_ id: UUID, commit: @escaping () -> Void) { pending[id] = commit }
    static func done(_ id: UUID) { pending[id] = nil }
    /// Commits every number being typed now.
    static func commitPending() {
        let all = pending.values
        pending = [:]
        for commit in all { commit() }
    }
}

/// A whole number typed into a Material text field: kept exactly as typed while it is being typed, and read, clamped (`TypedNumber.commit`) and
/// handed on only on Return or when keyboard focus leaves the field. Nothing readable puts back the value there was.
struct MaterialTypedNumberField: View {
    let label: String
    let value: Int
    let range: ClosedRange<Int>
    var width: CGFloat = 120
    /// A minus and a plus beside the field, named with this ("Increase backups kept"). They step from what is typed when something is (review fixes 2:
    /// they stepped from the value before it).
    var stepLabel: String?
    let commit: (Int) -> Void
    /// What is in the field while it is being typed in (nil: the value).
    @State private var typed: String?
    @State private var id = UUID()

    var body: some View {
        MaterialTextField(text: Binding(get: { typed ?? "\(value)" }, set: { typed = $0; TypedEdits.register(id) { done() } }), label: label)
            .onFocusChange { if !$0 { done() } }
            .onSubmit { done() }
            .onDisappear { done() }
            .frame(width: width)
        if let stepLabel {
            KeyboardNumberSteps(label: stepLabel, value: current, range: range) { n in
                TypedEdits.done(id); typed = nil
                if n != value { commit(n) }
            }
        }
    }

    /// The number now: what is typed (read as a commit would read it), else the value.
    private var current: Int { typed.map { TypedNumber.commit($0, range: range, current: value) } ?? value }

    private func done() {
        TypedEdits.done(id)
        guard let text = typed else { return }
        typed = nil
        let n = TypedNumber.commit(text, range: range, current: value)
        if n != value { commit(n) }
    }
}

// MARK: - Choice cards

/// A set of cards to choose one from (the menu bar pictures, the interface fonts, the colour themes), each drawn as its choice looks. For the keyboard it is
/// ONE Tab stop with roving focus, as a button group is: Tab lands on the card that last had focus, else the chosen one; Left, Right, Up and Down move focus
/// without choosing (Home and End go to the ends); Space or Return chooses the card in focus. VoiceOver hears a group named `label` whose members are
/// buttons named for their choice, the chosen one selected. Each card draws Material's state layer and, with keyboard focus, the focus ring round it.
struct MaterialChoiceCards<ID: Hashable, Card: View>: View {
    enum Arrangement {
        /// One row, `spacing` apart (wrapping is not needed: the rows are short).
        case row(spacing: CGFloat)
        /// Cards of one width (halfway between `minimum` and `maximum`), wrapping onto new rows.
        case grid(minimum: CGFloat, maximum: CGFloat)
    }

    let label: String
    let ids: [ID]
    let name: (ID) -> String
    var hint: ((ID) -> String)?
    @Binding var selection: ID
    var arrangement: Arrangement = .row(spacing: 10)
    /// The card's corner (for its state layer and its ring).
    var corner: CGFloat = 12
    @ViewBuilder let card: (ID, Bool) -> Card

    @FocusState private var focused: Int?
    @State private var roving: Int?
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.material) private var material

    var body: some View {
        let chosen = ids.firstIndex(of: selection)
        let stop = MaterialButtonGroupLogic.tabStop(lastFocused: roving, selection: chosen.map { [$0] } ?? [], enabled: ids.map { _ in true })
        Group {
            switch arrangement {
            case .row(let spacing):
                HStack(alignment: .top, spacing: spacing) { ForEach(ids.indices, id: \.self) { member($0, stop: stop) } }
                    .accessibilityElement(children: .contain).accessibilityLabel(label)
            case .grid(let minimum, let maximum):
                // A wrapping row of equal cards (a lazy grid would hide the group's name from VoiceOver: found by the check).
                ChipFlow(spacing: 10, lineSpacing: 10) {
                    ForEach(ids.indices, id: \.self) { member($0, stop: stop).frame(width: (minimum + maximum) / 2) }
                }
                .accessibilityElement(children: .contain).accessibilityLabel(label)
            }
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end]) { press in
            guard let step = step(for: press.key),
                  let target = MaterialButtonGroupLogic.focus(from: focused ?? roving ?? chosen, step: step, enabled: ids.map { _ in true }) else { return .ignored }
            roving = target
            DispatchQueue.main.async { focused = target }
            return .handled
        }
        .onChange(of: focused) { _, now in if let now { roving = now } }
    }

    private func member(_ index: Int, stop: Int?) -> some View {
        let id = ids[index]
        let isSelected = id == selection
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        return Button { choose(index) } label: { Color.clear }
            .buttonStyle(MaterialStatefulButtonStyle { state in
                card(id, isSelected)
                    .overlay { shape.fill(material.color(.onSurface).opacity(state.layerOpacity)).allowsHitTesting(false) }
                    .overlay { if state.focused { MaterialFocusRing(shape: RoundedRectangle(cornerRadius: corner + MaterialControlMetrics.ringPad, style: .continuous)) } }
                    .contentShape(shape)
            })
            .focusable(false)
            .focusable(index == stop)
            .focused($focused, equals: index)
            .environment(\.materialFocused, focused == index)
            .focusEffectDisabled()
            .onKeyPress(phases: .down) { press in
                guard press.key == .space || press.key == .return else { return .ignored }
                choose(index)
                return .handled
            }
            .materialAccessibility(.groupMember(label: name(id), selected: isSelected, mode: .single, enabled: true))
            .accessibilityHint(hint?(id) ?? "")
            .zIndex(focused == index ? 1 : 0)
    }

    private func choose(_ index: Int) {
        roving = index
        if ids.indices.contains(index), ids[index] != selection { selection = ids[index] }
    }

    private func step(for key: KeyEquivalent) -> MaterialButtonGroupLogic.Step? {
        let rtl = layoutDirection == .rightToLeft
        switch key {
        case .leftArrow: return rtl ? .next : .previous
        case .rightArrow: return rtl ? .previous : .next
        case .upArrow: return .previous
        case .downArrow: return .next
        case .home: return .first
        case .end: return .last
        default: return nil
        }
    }
}

// MARK: - Permissions

/// A permission Perch needs: its name and what it is for, a mark that says whether it is granted (the words say it too), and, when it is not, the button
/// that opens its pane in System Settings, named for it ("Open Settings for Accessibility", which holds the words it shows).
struct PermissionItem: View {
    let name: String
    let detail: String
    let granted: Bool
    var actionTitle = "Open Settings"
    /// Optional permissions say so beside the name.
    var optional = false
    let open: () -> Void
    @Environment(\.material) private var material

    var body: some View {
        MaterialListItem(headline: optional ? "\(name) (optional)" : name, supporting: detail, leading: {
            Image(systemName: granted ? "checkmark.circle.fill" : (optional ? "circle.dashed" : "xmark.circle.fill"))
                .font(.system(size: 20))
                .foregroundStyle(material.color(granted ? AutomationPagesMetrics.grantedMark : (optional ? .onSurfaceVariant : AutomationPagesMetrics.missingMark)))
                .frame(width: MaterialListMetrics.iconSize, height: MaterialListMetrics.iconSize)
                .accessibilityLabel(granted ? "Granted" : "Not granted")
        }, trailing: {
            if granted {
                Text("Granted").font(.system(size: 13)).foregroundStyle(material.color(.onSurfaceVariant)).accessibilityHidden(true)
            } else {
                MaterialButton(title: actionTitle, style: .tonal, size: .small, action: open)
                    .accessibilityLabel("\(actionTitle) for \(name)")
                    .fixedSize()
            }
        })
    }
}
