import CoreGraphics
import Foundation

// The menu bar panel's look as plain values (Task 16): its size, the type roles, and the colours of each kind of row, which the panel draws and the
// contrast test sweeps (so the two cannot drift apart). Also the made-up states the tests, the pictures and the check use: nothing in them is read
// from this Mac.
//
// The panel is a Material menu grown into a panel (MaterialMenuMetrics: 44 point items, medium item corners, a large container corner, the
// selected item on the tertiary container), on the surface container tier. It is calm: rows are list items with no card each. Its one expressive
// touch is the tonal header (the secondary container) that names the page, and a switch's own colour when it is on.

public enum MenuPanelMetrics {
    /// Perch's own: wide enough for "Quit ELECOM Mouse Assistant (it also takes the buttons)" on two lines and a 40 character device name on one.
    public static let width: CGFloat = 340
    public static let rowHeight: CGFloat = MaterialMenuMetrics.itemHeight
    /// A row with a second line (what a page is set to).
    public static let rowHeightWithDetail: CGFloat = 56
    public static let rowCorner: MaterialCorner = .medium
    public static let corner: MaterialCorner = MaterialMenuMetrics.containerCorner
    /// Space round the rows, inside the panel.
    public static let padding: CGFloat = 8
    /// Between sections (no rule is drawn: the space is the divider).
    public static let sectionGap: CGFloat = 8
    public static let iconSize: CGFloat = MaterialMenuMetrics.iconSize
    public static let leadingSpace: CGFloat = 12
    public static let trailingSpace: CGFloat = 12
    public static let betweenSpace: CGFloat = MaterialMenuMetrics.itemBetweenSpace

    public static let container: MaterialRole = .surfaceContainer

    public static let labelRole: MaterialTypeRole = MaterialMenuMetrics.labelRole        // 14
    public static let supportingRole: MaterialTypeRole = MaterialMenuMetrics.supportingRole        // 12
    public static let hintRole: MaterialTypeRole = .labelMedium        // 12
    public static let sectionTitleRole: MaterialTypeRole = .labelMedium        // 12
    public static let headerRole: MaterialTypeRole = .titleMedium        // 16

    /// Each kind of row the panel draws.
    public enum RowStyle: CaseIterable, Sendable {
        /// An action, a switch row or a page row.
        case plain
        /// A chosen sound device.
        case selected
        /// Words only.
        case info
        /// A warning (Options+ running, a permission missing).
        case warning
        /// The top level's header ("Perch").
        case header
        /// A page's Back row, which is also its header.
        case back
    }

    public struct Colours: Equatable, Sendable {
        public let container: MaterialRole
        public let label: MaterialRole
        public let supporting: MaterialRole
        public let hint: MaterialRole
        public let icon: MaterialRole
        /// The state layer, at `MaterialInteraction.layerOpacity`.
        public let layer: MaterialRole
        /// Whether the row draws its own container (otherwise it is the panel's).
        public let fills: Bool
        /// The focus ring: Perch's ring colour on the panel; on a filled row, the row's own on colour (the ring colour is the secondary role, which falls
        /// under 3 : 1 on the secondary and tertiary containers at Increase Contrast: found by the swept test).
        public var ring: MaterialRole { fills ? label : PerchRoles.focusRing }
    }

    public static func colours(_ style: RowStyle) -> Colours {
        switch style {
        case .plain:
            return Colours(container: container, label: .onSurface, supporting: .onSurfaceVariant, hint: .onSurfaceVariant, icon: .onSurfaceVariant, layer: .onSurface, fills: false)
        case .selected:
            let item = MaterialMenuMetrics.itemColours(selected: true)
            return Colours(container: item.container ?? .tertiaryContainer, label: item.label, supporting: item.supporting, hint: item.label, icon: item.icon, layer: item.layer, fills: true)
        case .info:
            return Colours(container: container, label: .onSurfaceVariant, supporting: .onSurfaceVariant, hint: .onSurfaceVariant, icon: .onSurfaceVariant, layer: .onSurface, fills: false)
        case .warning:
            return Colours(container: container, label: DeviceMaterialMetrics.warningText, supporting: .onSurfaceVariant, hint: .onSurfaceVariant,
                           icon: DeviceMaterialMetrics.warningText, layer: .onSurface, fills: false)
        case .header, .back:
            return Colours(container: .secondaryContainer, label: .onSecondaryContainer, supporting: .onSecondaryContainer, hint: .onSecondaryContainer,
                           icon: .onSecondaryContainer, layer: .onSecondaryContainer, fills: true)
        }
    }

    /// The style a row is drawn in.
    public static func style(of row: MenuPanelRow) -> RowStyle {
        switch row.kind {
        case .back: return .back
        case .choice(true): return .selected
        case .info: return row.id == "header" ? .header : (row.isWarning ? .warning : .info)
        default: return row.isWarning ? .warning : .plain
        }
    }

    /// A row's height: taller with a second line.
    public static func height(of row: MenuPanelRow) -> CGFloat { row.detail == nil ? rowHeight : rowHeightWithDetail }
}

/// Every pair of roles the panel draws, from `MenuPanelMetrics.colours`, for the contrast tests.
public enum MenuPanelContrastPairs {
    public struct Pair: Sendable {
        public let text: MaterialRole
        public let container: MaterialRole
        public let layer: MaterialRole?
    }

    public static var text: [Pair] {
        var pairs: [Pair] = []
        for style in MenuPanelMetrics.RowStyle.allCases {
            let c = MenuPanelMetrics.colours(style)
            // Rows that can be pressed are checked under the pressed wash too.
            let layer: MaterialRole? = style == .info || style == .header ? nil : c.layer
            for role in [c.label, c.supporting, c.hint] { pairs.append(Pair(text: role, container: c.container, layer: layer)) }
        }
        // Section titles on the panel.
        pairs.append(Pair(text: .onSurfaceVariant, container: MenuPanelMetrics.container, layer: nil))
        return pairs
    }

    /// Marks at 3 : 1: each style's icon on its container, the focus ring on every container a focused row can have, and a switch's track, handle and
    /// outline on the panel.
    public static var marks: [(MaterialRole, MaterialRole)] {
        var marks: [(MaterialRole, MaterialRole)] = []
        for style in MenuPanelMetrics.RowStyle.allCases {
            let c = MenuPanelMetrics.colours(style)
            marks.append((c.icon, c.container))
            marks.append((c.ring, c.container))
        }
        let on = MaterialSwitchMetrics.colours(selected: true, interaction: .rest, disabled: false)
        let off = MaterialSwitchMetrics.colours(selected: false, interaction: .rest, disabled: false)
        marks += [(on.track.role, MenuPanelMetrics.container), (on.handle.role, on.track.role)]
        if let outline = off.outline { marks.append((outline.role, MenuPanelMetrics.container)) }
        marks.append((off.handle.role, off.track.role))
        return marks
    }
}

// MARK: - Made-up states (tests, pictures and the check)

extension MenuPanelState {
    /// Everything showing: devices with a battery, both warnings, a mouse to set up, macros playing, two workspaces, two windows pinned, Keep Awake on
    /// with two open apps, sound devices with mute rows and a hidden default input, permissions missing, the Advanced page's interfaces and conflicts.
    public static var fixtureFull: MenuPanelState {
        var s = MenuPanelState()
        s.devices = [Device(id: "ist-pro", title: "ELECOM IST PRO", symbol: "computermouse")]
        s.logitech = [LogitechDevice(id: "mx-master-3s", name: "MX Master 3S", symbol: "computermouse", batteryPercent: 80, charging: true)]
        s.optionsPlusWarning = true
        s.mouseAssistantWarning = true
        s.pendingMice = [Named(id: "1234-abcd", name: "Rodent 3 Pro")]
        s.enabled = true
        s.hasMacros = true
        s.macrosRunning = true
        s.workspaces = [Named(id: "w1", name: "Morning"), Named(id: "w2", name: "Recording")]
        s.pinOn = true
        s.pinDetail = "2 windows"
        s.pinCount = 2
        s.breakMinutes = 10
        s.zoomShortcut = "⌃⌥Z"; s.drawShortcut = "⌃⌥D"; s.breakShortcut = "⌃⌥B"
        s.ringOn = true
        s.keystrokesOn = false
        s.keepAwakeOn = true
        s.keepAwakeStatus = "On for 1:05:09"
        s.keepAwakeDisplaySleep = true
        s.openApps = [OpenApp(pid: 101, name: "Keynote"), OpenApp(pid: 102, name: "Zoom")]
        s.audio = AudioMenuModel(
            outputs: [AudioMenuRow(uid: "spk", title: "MacBook Pro Speakers", isDefault: true, isMuted: false, muteControl: .mute),
                      AudioMenuRow(uid: "studio", title: "Studio Display Speakers", isDefault: false, isMuted: false, muteControl: .volumeOnly)],
            inputs: [AudioMenuRow(uid: "mic", title: "Studio Display Microphone", isDefault: false, isMuted: true, muteControl: .mute)],
            hiddenDefaultOutput: nil, hiddenDefaultInput: "AirPods Pro")
        s.focusDim = true
        s.accessibilityGranted = false
        s.inputMonitoringGranted = false
        s.inputMonitoringState = "denied"
        s.screenRecordingGranted = true
        s.tapRunning = false
        s.hidOpen = true
        s.hidInterfaces = 2
        s.hidSummaries = ["IST PRO, wired", "IST PRO, receiver"]
        s.conflicts = ["Logi Options+ agent"]
        s.mouseAssistantRunning = true
        s.slowPointerPercent = 50
        return s
    }

    /// The other words: Keep Awake off, a break running, nothing pinned, a workspace running, no macro playing, every permission granted, and sound
    /// outputs with no input listed.
    public static var fixtureAlternate: MenuPanelState {
        var s = fixtureFull
        s.keepAwakeOn = false
        s.keepAwakeStatus = ""
        s.breakRunning = true
        s.pinOn = false
        s.pinDetail = ""
        s.pinCount = 0
        s.workspaceRunning = true
        s.macrosRunning = false
        s.accessibilityGranted = true
        s.inputMonitoringGranted = true
        s.inputMonitoringState = "granted"
        s.tapRunning = true
        s.audio = AudioMenuModel(outputs: fixtureFull.audio.outputs, inputs: [], hiddenDefaultOutput: nil, hiddenDefaultInput: nil)
        return s
    }

    /// Nothing connected or set up: no devices, macros, workspaces or open apps, Audio listing nothing, ELECOM's interface not open.
    public static var fixtureEmpty: MenuPanelState {
        var s = MenuPanelState()
        s.breakMinutes = 10
        s.slowPointerPercent = 50
        return s
    }
}
