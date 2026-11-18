import AppKit
import AVFoundation
import RemapperCore
import SwiftUI

// The pieces the presenting pages share (Task 14): Keep Awake, Hide Desktop and Focus Dim, Mirror, Pointer tools, Always On Top, Zoom and Draw,
// Keystrokes, Workspaces and Audio. A button that opens the system's own menu (which has the submenus and checkmarks Material's menu has not), a shortcut
// item, a pick from a few values, an item with a button at the end, a permission card, the key reference, a preview dock, and `PresentingPictures`: the
// made-up state and the recorder the pictures and the accessibility check use instead of the services.

// MARK: - Made-up state, for the pictures and the accessibility check only

/// For the pictures (`--material-snapshot-shell`) and the accessibility check only: the state a page shows in place of the live services', and where its
/// buttons go instead of the Mac. While `active`, a button that would show a screen overlay, start the camera, play a sound, pin a window, run a workspace
/// or open a panel writes a line in `recorded` instead, so no check or picture can reach them. Nothing in the app sets any of it.
@MainActor
enum PresentingPictures {
    static var active = false
    /// What the page's buttons did while `active`, in order ("zoom.try", "awake.on 30").
    static var recorded: [String] = []

    struct KeepAwakeShown { var isOn: Bool; var status: String }
    struct DesktopShown { var hidden: Bool; var dim: Bool }
    struct MirrorShown {
        var isOn = false
        var message: String?
        var cameras: [(id: String, name: String)] = []
        var formats: [CameraFormatChoice.Format] = []
        var live: String?
    }
    struct WorkspaceShown { var runningID: String?; var progress: String?; var result: String? }

    static var screenRecording: Bool?
    static var accessibility: Bool?
    static var keepAwake: KeepAwakeShown?
    static var openApps: [String]?
    static var desktop: DesktopShown?
    static var mirror: MirrorShown?
    static var pins: [AlwaysOnTopService.Pin]?
    static var pinMessage: String?
    static var workspace: WorkspaceShown?
    static var soundPacks: [String]?
    /// The Audio page's rows and whether its controller is running (nil: the real ones).
    static var audioRows: [AudioPageRow]?
    static var audioAvailable: Bool?
    /// Windows the workspace sheets list (see `WorkspaceSheetTest.sampleWindows`).
    static var sampleWindows = false
    /// The Workspaces page opens with "Change the order" unfolded.
    static var orderOpen = false
    /// The menus on the page, by the name of the button that opens them: what the menu holds and what choosing an item does. A menu is a system `NSMenu`, which
    /// runs its own event loop when opened, so the accessibility check calls the page's `choose` with each id instead.
    static var menus: [String: (entries: () -> [ActionMenuEntry], choose: (String) -> Void)] = [:]

    static func reset() {
        active = false; recorded = []
        screenRecording = nil; accessibility = nil; keepAwake = nil; openApps = nil; desktop = nil; mirror = nil; pins = nil; pinMessage = nil
        workspace = nil; soundPacks = nil; audioRows = nil; audioAvailable = nil; sampleWindows = false; orderOpen = false; menus = [:]
    }

    /// Runs `real`, or only writes `name` down while pictures are being made.
    static func perform(_ name: String, _ real: () -> Void) {
        if active { recorded.append(name) } else { real() }
    }

    static var hasScreenRecording: Bool { screenRecording ?? Permissions.screenRecording }
    static var hasAccessibility: Bool { accessibility ?? Permissions.accessibility }
}

// MARK: - A button that opens a menu

/// A Material button that opens the system's own menu of `entries` under it: the menu has submenus, checkmarks, a disabled line and a red destructive one,
/// and works with the arrows and Return as every menu does. The button is the one Tab stop and Space or Return opens the menu. `choose` gets the id of the
/// item chosen. (Same idea as `MaterialPresetMenuButton`, which has no submenus.)
struct MaterialActionMenuButton: View {
    enum Look {
        /// A tonal button with words (and an optional symbol).
        case tonal(title: String, systemImage: String?)
        /// An icon button (the three dots beside a name).
        case icon(systemImage: String)
    }
    let look: Look
    /// What VoiceOver calls the button.
    let label: String
    let entries: () -> [ActionMenuEntry]
    let choose: (String) -> Void
    @State private var anchor = MaterialViewBox()

    var body: some View {
        Group {
            switch look {
            case .tonal(let title, let systemImage):
                MaterialButton(title: title, systemImage: systemImage, style: .tonal, size: .small) { popUp() }
                    .accessibilityLabel(label)
            case .icon(let systemImage):
                MaterialIconButton(systemImage: systemImage, label: label, style: .standard, size: .small) { popUp() }
            }
        }
        .accessibilityHint("Opens a menu")
        .onAppear { if PresentingPictures.active { PresentingPictures.menus[label] = (entries, choose) } }
        .background(MaterialViewReader(box: anchor).allowsHitTesting(false))
        .fixedSize()
    }

    private func popUp() {
        guard let view = anchor.view else { return }
        Self.menu(for: entries(), choose: choose).popUp(positioning: nil, at: NSPoint(x: 0, y: view.isFlipped ? view.bounds.maxY + 4 : -4), in: view)
    }

    /// The `NSMenu` for a list of entries (also what the accessibility check reads, without opening it).
    static func menu(for entries: [ActionMenuEntry], choose: @escaping (String) -> Void) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for entry in entries {
            switch entry {
            case .divider: menu.addItem(.separator())
            case .item(let id, let title, let checked, let enabled, let destructive):
                let item = ActionMenuItem(title: title) { choose(id) }
                item.state = checked ? .on : .off
                item.isEnabled = enabled
                if destructive { item.attributedTitle = NSAttributedString(string: title, attributes: [.foregroundColor: NSColor.systemRed]) }
                menu.addItem(item)
            case .submenu(let title, let inner, let enabled):
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.isEnabled = enabled
                item.submenu = Self.menu(for: inner, choose: choose)
                menu.addItem(item)
            }
        }
        return menu
    }
}

/// An AppKit menu item that runs a closure.
private final class ActionMenuItem: NSMenuItem {
    private let run: () -> Void
    init(title: String, action: @escaping () -> Void) {
        run = action
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError("not used") }
    @objc private func fire() { run() }
}

// MARK: - Items

/// An item with a button (or two) at the end: the headline, its words, and the action. The page's own actions (Try it, Show the map, Pin the front window).
struct MaterialButtonItem<Trailing: View>: View {
    let headline: String
    var supporting: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        MaterialListItem(headline: headline, supporting: supporting, trailing: { trailing })
    }
}

/// One of a few values, as a Material menu at the end of the item. Any `Hashable` value (an enum of the settings, say): the menu's own ids are the places
/// in `options`, so the value does not have to be `Sendable`.
struct MaterialPickItem<Value: Hashable>: View {
    let title: String
    var supporting: String?
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    var anchor: String?
    /// Another control beside the menu (the sound's Play button).
    var accessory: AnyView?

    var body: some View {
        let index = Binding<Int>(get: { options.firstIndex { $0.value == selection } ?? 0 },
                                 set: { if options.indices.contains($0) { selection = options[$0].value } })
        MaterialListItem(headline: title, supporting: supporting, trailing: {
            HStack(spacing: 8) {
                MaterialMenu(label: title, items: options.enumerated().map { MaterialMenuItem(id: $0.offset, title: $0.element.title) }, selection: index)
                if let accessory { accessory }
            }
        })
        .searchAnchor(anchor)
    }
}

/// A shortcut item: the headline, and the recorder at the end.
struct MaterialShortcutItem: View {
    let title: String
    var supporting: String?
    @Binding var keyCode: Int?
    @Binding var modifiers: [String]
    var anchor: String?

    var body: some View {
        MaterialListItem(headline: title, supporting: supporting, trailing: {
            MaterialShortcutRecorder(name: title, keyCode: $keyCode, modifiers: $modifiers)
        })
        .searchAnchor(anchor)
    }
}

/// Click, then press the key combination you want; Esc cancels. The same recording as `ShortcutRecorder` (a local key monitor that swallows the key), with
/// Material buttons: the combination (or "Press a key combination…") is a tonal button, and Clear a text button. Two Tab stops, each named.
struct MaterialShortcutRecorder: View {
    /// What the shortcut is for ("Shortcut to turn it on and off"), so VoiceOver can say it.
    let name: String
    @Binding var keyCode: Int?
    @Binding var modifiers: [String]
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        let description = KeyNames.description(keyCode: keyCode, modifiers: modifiers)
        HStack(spacing: 8) {
            // The name holds the visible words (what a voice control user says), after what the shortcut is for.
            MaterialButton(title: recording ? "Press a key combination…" : description, style: .tonal, size: .small) { recording ? stop() : start() }
                .accessibilityLabel(recording ? "\(name), press a key combination" : "\(name), \(description)")
            if keyCode != nil && !recording {
                MaterialButton(title: "Clear", style: .text, size: .small) { keyCode = nil; modifiers = [] }
                    .accessibilityLabel("Clear \(name)")
            }
        }
        .fixedSize()
        .onDisappear { stop() }
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop(); return nil }            // Esc cancels
            keyCode = Int(event.keyCode)
            modifiers = KeyNames.modifierNames(from: event.modifierFlags)
            stop()
            return nil                                                // swallowed, so it does not also type
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

// MARK: - Cards

/// A permission that is off: Home's permission card (the error container, with its fix button), the words saying what it is for.
struct PagePermissionCard: View {
    let text: String
    let actionTitle: String
    let action: () -> Void
    var body: some View {
        AttentionCard(symbol: "exclamationmark.triangle.fill", tone: PresentingMaterialMetrics.permissionTone, text: text, actionTitle: actionTitle, action: action)
    }
}

/// A message a service reported (the camera could not start, a window could not be pinned): Home's conflict card, with the words saying it.
struct PageNoticeCard: View {
    let text: String
    var body: some View {
        AttentionCard(symbol: "exclamationmark.triangle.fill", tone: PresentingMaterialMetrics.noticeTone, text: text)
    }
}

/// The key reference (Zoom and Draw): each key (or keys) in a quiet pill and what it does beside it, wrapping under it when the column is narrow.
struct ZoomKeyList: View {
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont
    /// The width the list has, so every row takes the same layout: side by side when there is room for the key column and some words, otherwise stacked.
    @State private var width: CGFloat = 0

    var body: some View {
        let sideBySide = width == 0 || width >= PresentingMaterialMetrics.keyColumnWidth + 14 + 260
        MaterialListBlock(spacing: 12) {
            ForEach(ZoomKeyReference.rows, id: \.keys) { row in
                Group {
                    if sideBySide {
                        HStack(alignment: .firstTextBaseline, spacing: 14) { pill(row.keys, width: PresentingMaterialMetrics.keyColumnWidth); words(row.what) }
                    } else {
                        VStack(alignment: .leading, spacing: 4) { pill(row.keys, width: nil); words(row.what) }
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func pill(_ keys: String, width: CGFloat?) -> some View {
        Text(keys)
            .font(interfaceFont.materialFont(.labelLarge))
            .foregroundStyle(material.color(PresentingMaterialMetrics.keyPillText))
            .padding(.horizontal, 10).padding(.vertical, 3)
            .frame(width: width, alignment: .leading)
            .background(material.color(PresentingMaterialMetrics.keyPill), in: RoundedRectangle(cornerRadius: PresentingMaterialMetrics.keyPillCorner.radius(forHeight: 26), style: .continuous))
            .fixedSize(horizontal: width == nil, vertical: true)
    }

    private func words(_ text: String) -> some View {
        Text(text).font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(material.color(.onSurfaceVariant)).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - A preview that stays in view

/// Keeps a live preview at the foot of its page while the settings scroll above it, on a Material card (the cursor ring's dock): the title, what to do with
/// it, and the preview, which draws its own canvas and is hidden from VoiceOver (its caption says what it is).
private struct MaterialPreviewDock<Dock: View>: ViewModifier {
    let title: String
    let caption: String
    let dock: Dock
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            let card = RoundedRectangle(cornerRadius: PresentingMaterialMetrics.previewDockCorner.radius(forHeight: 160), style: .continuous)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Label(title, systemImage: "eye").font(interfaceFont.materialFont(.labelLarge)).foregroundStyle(material.color(.onSurface))
                    Spacer(minLength: 8)
                    Text(caption).font(interfaceFont.materialFont(.bodySmall)).foregroundStyle(material.color(.onSurfaceVariant)).multilineTextAlignment(.trailing)
                }
                .accessibilityElement(children: .combine)
                dock
                    .clipShape(RoundedRectangle(cornerRadius: MaterialCorner.large.radius(forHeight: 120), style: .continuous))
                    .accessibilityHidden(true)
            }
            .padding(12)
            .background(card.fill(material.color(PresentingMaterialMetrics.previewDock)))
            .frame(maxWidth: ShellLayout.contentMaxWidth(for: .form) - 56)
            .padding(.horizontal, 28).padding(.top, 8).padding(.bottom, 16)
            .frame(maxWidth: .infinity)
            .background(material.color(PerchRoles.window))
        }
    }
}

extension View {
    /// Pins a live preview to the foot of the page on a Material card. See `MaterialPreviewDock`.
    func materialPreviewDock<Dock: View>(title: String, caption: String, @ViewBuilder _ dock: () -> Dock) -> some View {
        modifier(MaterialPreviewDock(title: title, caption: caption, dock: dock()))
    }
}
