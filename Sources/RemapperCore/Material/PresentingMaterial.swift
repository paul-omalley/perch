import CoreGraphics
import Foundation

// The presenting pages in Material 3 Expressive (Task 14): Keep Awake, Hide Desktop and Focus Dim, Mirror, Pointer tools, Always On Top, Zoom and Draw,
// Keystrokes, Workspaces (and its sheets) and Audio. They are settings pages, so they stay calm: the surface tiers and on-surface text carry them, and
// colour goes to a permission that is off (the attention tone), a message that is an error (the problem tone), a tag that matters and each page's one
// primary action. Everything here is a role or a Perch's-own value, so the views stay `.material(role)` only and every pairing is checked in tests
// (PresentingMaterialTests). The menus the pages open (the system's own `NSMenu`, which has submenus and checkmarks no Material menu has) are described
// here as plain `ActionMenuEntry` lists, so what is checked, disabled or dangerous is tested without a screen.

public enum PresentingMaterialMetrics {
    /// A permission that is off ("Screen Recording permission is off"): Home's permission card (the error container, with its fix button turned round), so
    /// it reads the same on every page that needs one.
    public static let permissionTone: HomeAttentionTone = .permission
    /// A message a service reported when something did not work or is in the way (the camera could not start, a pin was refused): Home's conflict card
    /// (the tertiary container): look at this, nothing is broken.
    public static let noticeTone: HomeAttentionTone = .conflict
    /// A live preview (Mirror, key caps) pinned at the foot of its page: a card on the low container with extra large corners, holding the preview's own
    /// canvas (that canvas is the look of an overlay Perch draws, so it is not restyled). The same card as the cursor ring's dock.
    public static let previewDock: MaterialRole = .surfaceContainerLow
    public static let previewDockCorner: MaterialCorner = .extraLarge
    /// The key reference's key column (Zoom and Draw): the keys in a quiet pill, the words beside them. Perch's own: 150 points of key column.
    public static let keyColumnWidth: CGFloat = 150
    public static let keyPill: MaterialRole = .surfaceContainerHighest
    public static let keyPillText: MaterialRole = .onSurface
    public static let keyPillCorner: MaterialCorner = .small
}

// MARK: - Menus

/// One line of a menu a button opens. The page maps the id of a chosen item to what it does, so the builders below are plain values.
public indirect enum ActionMenuEntry: Equatable, Sendable {
    case item(id: String, title: String, checked: Bool = false, enabled: Bool = true, destructive: Bool = false)
    case divider
    case submenu(title: String, entries: [ActionMenuEntry], enabled: Bool = true)
}

public extension Array where Element == ActionMenuEntry {
    /// The ids of every item, submenus included, in order.
    func flattenedIDs() -> [String] {
        flatMap { entry -> [String] in
            switch entry {
            case .item(let id, _, _, _, _): return [id]
            case .divider: return []
            case .submenu(_, let inner, _): return inner.flattenedIDs()
            }
        }
    }
}

/// What Keep Awake's "Start it" can be told to do, and the id each choice goes by in the menu.
public enum KeepAwakeStartChoice: Equatable, Sendable {
    case minutes(Int)
    case untilTime
    /// The running app at this place in the list the menu was made from.
    case whileOpen(Int)
    case untilOff

    public var id: String {
        switch self {
        case .minutes(let m): return "minutes:\(m)"
        case .untilTime: return "untilTime"
        case .whileOpen(let i): return "whileOpen:\(i)"
        case .untilOff: return "untilOff"
        }
    }

    public init?(id: String) {
        if id == "untilTime" { self = .untilTime }
        else if id == "untilOff" { self = .untilOff }
        else if id.hasPrefix("minutes:"), let m = Int(id.dropFirst("minutes:".count)) { self = .minutes(m) }
        else if id.hasPrefix("whileOpen:"), let i = Int(id.dropFirst("whileOpen:".count)) { self = .whileOpen(i) }
        else { return nil }
    }
}

/// Keep Awake's "Start it" menu: the durations, then a time and the apps, then until it is turned off.
public enum KeepAwakeStartMenu {
    public static func entries(durations: [Int], apps: [String]) -> [ActionMenuEntry] {
        var list: [ActionMenuEntry] = durations.map { .item(id: KeepAwakeStartChoice.minutes($0).id, title: "For \(KeepAwakeSettings.title(minutes: $0))") }
        list.append(.divider)
        list.append(.item(id: KeepAwakeStartChoice.untilTime.id, title: "Until a time…"))
        // With no app open there is nothing to choose: the submenu is off rather than empty.
        list.append(.submenu(title: "While an app is open",
                             entries: apps.enumerated().map { .item(id: KeepAwakeStartChoice.whileOpen($0.offset).id, title: $0.element) },
                             enabled: !apps.isEmpty))
        list.append(.divider)
        list.append(.item(id: KeepAwakeStartChoice.untilOff.id, title: "Until I turn it off"))
        return list
    }

    public static func flattenedIDs(_ entries: [ActionMenuEntry]) -> [String] { entries.flattenedIDs() }
}

/// A workspace's own menu (the three dots beside its name).
public enum WorkspaceMoreMenu {
    public static func entries() -> [ActionMenuEntry] {
        [.item(id: "add", title: "Add apps to this workspace…"),
         .item(id: "addApp", title: "Add an app that is not open…"),
         .item(id: "redesign", title: "Redesign from open windows…"),
         .item(id: "update", title: "Update positions from open windows"),
         .divider,
         .item(id: "rename", title: "Rename"),
         .item(id: "duplicate", title: "Duplicate"),
         .divider,
         .item(id: "delete", title: "Delete", destructive: true)]
    }
}

/// An app's menu inside a workspace: the window title it looks for, minimising after placing, and the exact numbers.
public enum WorkspaceItemMenu {
    public static func entries(hasTitleRule: Bool, minimised: Bool, showingNumbers: Bool) -> [ActionMenuEntry] {
        var list: [ActionMenuEntry] = [.item(id: "title", title: hasTitleRule ? "Change the title it looks for" : "Only a window with a title…")]
        if hasTitleRule { list.append(.item(id: "anyWindow", title: "Any window of the app")) }
        list.append(.item(id: "minimised", title: "Minimise it after placing", checked: minimised))
        list.append(.item(id: "numbers", title: "Exact position (numbers)", checked: showingNumbers))
        return list
    }

    public static func flattenedIDs(_ entries: [ActionMenuEntry]) -> [String] { entries.flattenedIDs() }
}

/// Where an app's window goes: a layout (or "only open it") and the display, each with a check beside the one in force.
public enum WorkspacePlaceMenu {
    public static func entries(preset: WorkspacePreset?, hasFrame: Bool, displays: [DisplayInfo], currentDisplayIndex: Int?, currentIsFallback: Bool,
                               hasDisplayRef: Bool) -> [ActionMenuEntry] {
        var list: [ActionMenuEntry] = []
        for (n, group) in WorkspacePreset.groups.enumerated() {
            if n > 0 { list.append(.divider) }
            for p in group { list.append(.item(id: "preset:\(p.rawValue)", title: p.title, checked: hasFrame && preset == p)) }
        }
        list.append(.divider)
        list.append(.item(id: "none", title: "Only open it, do not place it", checked: !hasFrame))
        if displays.count > 1 || hasDisplayRef {
            list.append(.divider)
            for d in displays {
                let name = d.name.isEmpty ? "Display \(d.index + 1)" : d.name
                list.append(.item(id: "display:\(d.index)", title: "On \(name)", checked: currentDisplayIndex == d.index && !currentIsFallback))
            }
        }
        return list
    }

    public static func flattenedIDs(_ entries: [ActionMenuEntry]) -> [String] { entries.flattenedIDs() }
}

// MARK: - Workspaces

public enum WorkspaceRunRule {
    /// Run is offered while nothing else is running and the workspace has something to place.
    public static func canRun(isRunning: Bool, itemCount: Int) -> Bool { !isRunning && itemCount > 0 }
    public static func title(running: Bool) -> String { running ? "Running…" : "Run" }
}

/// The tag at the end of a row of the Add apps and Redesign sheets: quiet for what the workspace has, the attention tone for an app that is not open (it
/// will be skipped), and the good tone (not the lime primary container: it is a fact, not an alarm) for a window the workspace does not have yet.
public enum WorkspaceEditTag {
    public static func tag(for state: WorkspaceEditRow.State) -> (text: String, tone: SystemStatusTone) {
        switch state {
        case .inWorkspace: return ("In this workspace", .quiet)
        case .notOpen: return ("Not open", .attention)
        case .newWindow: return ("New", .good)
        }
    }
}

// MARK: - Zoom and Draw

/// The keys that work while a zoomed or drawing picture shows, as the page lists them.
public enum ZoomKeyReference {
    public struct Row: Equatable, Sendable {
        public let keys: String
        public let what: String
    }

    public static let rows: [Row] = [
        Row(keys: "Mouse", what: "Pans the zoomed picture. The point you point at stays under the pointer."),
        Row(keys: "Wheel, Up, Down", what: "Zoom in and out, in steps of 25 percent, from 1x to 8x."),
        Row(keys: "Click, then drag", what: "Draw freehand in the pen colour. Drawing freezes the picture where it is."),
        Row(keys: "Shift", what: "Hold while dragging for a straight line."),
        Row(keys: "Command", what: "Hold while dragging for a rectangle (with Shift, an arrow)."),
        Row(keys: "Option", what: "Hold while dragging for an ellipse."),
        Row(keys: "R G B O Y P", what: "Red, green, blue, orange, yellow, pink. Hold Shift for a translucent highlighter."),
        Row(keys: "[ and ]", what: "Thinner and thicker pen (or Option with the wheel)."),
        Row(keys: "T", what: "Text: click to place it, type, then Return or Esc. The wheel changes its size."),
        Row(keys: "W and K", what: "A whiteboard or a blackboard. Press again to get the picture back."),
        Row(keys: "E", what: "Erase everything you drew."),
        Row(keys: "Command Z", what: "Undo, as many times as you like."),
        Row(keys: "Space", what: "Put the pointer back in the middle of the display."),
        Row(keys: "Command C and S", what: "Copy the picture to the clipboard, or save it as a PNG."),
        Row(keys: "Esc or right click", what: "Leave drawing (back to the zoom if it began there), then leave."),
    ]
}

// MARK: - Contrast

/// Every text pairing the presenting, workspaces and audio pages draw, for the contrast tests.
public enum PresentingContrastPairs {
    public struct Pair: Sendable {
        public let text: MaterialRole
        public let container: MaterialRole
    }

    public static var text: [Pair] {
        var pairs: [Pair] = [PresentingMaterialMetrics.permissionTone, PresentingMaterialMetrics.noticeTone].map { Pair(text: $0.content, container: $0.container) }
        // The card's fix button is drawn in the card's pair turned round: its label on its container.
        pairs += [PresentingMaterialMetrics.permissionTone, PresentingMaterialMetrics.noticeTone].map { Pair(text: $0.buttonLabel, container: $0.buttonContainer) }
        pairs += [SystemStatusTone.good, .quiet, .attention].map { Pair(text: $0.content, container: $0.container) }
        pairs += [
            // A list item's words on the tiers a section uses, and the page's own words (a footer, a section title) on the surface.
            Pair(text: .onSurface, container: MaterialListTier.standard.role), Pair(text: .onSurfaceVariant, container: MaterialListTier.standard.role),
            Pair(text: .onSurface, container: .surface), Pair(text: .onSurfaceVariant, container: .surface),
            // The preview dock's title and caption, and the key reference's pills.
            Pair(text: .onSurface, container: PresentingMaterialMetrics.previewDock), Pair(text: .onSurfaceVariant, container: PresentingMaterialMetrics.previewDock),
            Pair(text: PresentingMaterialMetrics.keyPillText, container: PresentingMaterialMetrics.keyPill),
            // A warning inside an item (the error colour of the supporting line) on the item surface.
            Pair(text: DeviceMaterialMetrics.warningText, container: MaterialListTier.standard.role),
        ]
        return pairs
    }

    /// Marks at 3 : 1: the symbol on the preview dock.
    public static let marks: [(MaterialRole, MaterialRole)] = [(.primary, PresentingMaterialMetrics.previewDock)]
}
