import CoreGraphics

// The settings window's adaptive shell as numbers and rules: which navigation shows at a window width, how wide it is, the widest a page's
// content gets, and where a page's detail goes (a supporting pane beside the content, or a side sheet over it). The drawing is
// Sources/TrackballRemapper/Settings/SettingsShell.swift.
//
// Sources and calls (read 2026-11-18):
//   - The width classes are Material's (MaterialSizeClass.swift: 600, 840, 1200 and 1600, from androidx window-core).
//   - Which navigation shows: the design spec (docs/superpowers/specs/2026-11-18-material-expressive-design.md, Navigation) says a navigation
//     rail at compact and medium and a drawer (or an expanded rail with labels) from expanded up. Material 3 Expressive's own guidance gives the
//     expanded navigation rail (labels beside the icons, 220 to 360 wide) as the standard drawer's replacement in a resizable window. Perch's
//     call, made from the pictures at 900 and 1280: at expanded and large (840 to 1599) the EXPANDED RAIL, drawn by the drawer component at its
//     least width (240), because a 360 drawer beside a supporting pane leaves the Buttons page 200 points at 900 and 560 at 1280 (under the 640 it
//     needs to keep its picture beside its list); at extra large (1600 up) the full drawer (360, the official width). Both forms carry the labels
//     and the groups' headlines. Compact and medium (below 840) are the rail (96, icons
//     with their labels under them). A compact window cannot happen in the settings window (its least width is 640, medium), but the rule covers it.
//   - The content columns are the ones docs/design-system-classic.md records ("Page column": form pages about 704 wide, centred; hub pages 980;
//     Backup & Sync 820; Macros and the other wide tables 1100). The pinned page header lines up with the column and its sides.
//   - Detail: call C5 of the plan (a supporting pane beside the content from expanded up, only where a page has detail to edit; a side sheet
//     at compact and medium), the same rule as MaterialInspectorPresentation. The pane is the official 360 (MaterialSheetMetrics) from large up and
//     280 at expanded (Perch's own: the least that holds the Buttons inspector's pickers, so the page keeps at least 320 beside it at 840).
// ShellLayoutTests checks every number and rule here.

public enum ShellLayout {
    /// The settings window's least width (unchanged from the three-pane window).
    public static let minimumWindowWidth: CGFloat = 640

    /// The three forms of the main navigation.
    public enum Mode: CaseIterable, Hashable, Sendable {
        /// The navigation rail: icons with their labels under them, 96 wide.
        case rail
        /// The expanded navigation rail: labels beside the icons, with the groups' headlines, 240 wide.
        case railExpanded
        /// The navigation drawer: the same as the expanded rail at the drawer's full 360 (extra large windows).
        case drawer

        /// Which component draws it: the rail, or the drawer (which draws both expanded forms).
        public var navigationLayout: MaterialNavigationLayout { self == .rail ? .rail : .drawer }
        /// Whether item labels sit beside their icons and the groups have headlines.
        public var showsGroups: Bool { self != .rail }
    }

    /// The navigation for a width class: the rail at compact and medium, the expanded rail at expanded and large, the drawer at extra large.
    public static func mode(for sizeClass: MaterialSizeClass) -> Mode {
        switch sizeClass {
        case .compact, .medium: return .rail
        case .expanded, .large: return .railExpanded
        case .extraLarge: return .drawer
        }
    }

    /// The navigation for a window `width` points wide. Not a number, or negative, is the narrowest.
    public static func mode(forWidth width: CGFloat) -> Mode {
        mode(for: MaterialSizeClass.forWidth(width.isFinite ? width : 0))
    }

    /// How wide the navigation is. `textScale` is `PerchTypeScale.multiplier`: the rail grows with larger text (its own rule), the drawer forms do not
    /// (their labels wrap instead).
    public static func navigationWidth(for mode: Mode, textScale: Double = 1) -> CGFloat {
        switch mode {
        case .rail: return MaterialNavigationMetrics.railWidth(textScale: textScale)
        case .railExpanded: return MaterialNavigationMetrics.drawerMinimumWidth
        case .drawer: return MaterialNavigationMetrics.drawerWidth
        }
    }

    // MARK: The content column

    /// The documented page columns.
    public enum Column: CaseIterable, Hashable, Sendable {
        /// A page of settings rows (most pages).
        case form
        /// A hub page.
        case hub
        /// Backup & Sync.
        case backup
        /// Macros and the other pages built round a wide table or keyboard.
        case wide
    }

    /// The widest a page's content gets, in points.
    public static func contentMaxWidth(for column: Column) -> CGFloat {
        // Pages widen with the window; this only stops rows running the length of a very wide display.
        2400
    }

    /// The narrowest a column of settings sections can be.
    public static let sectionColumnMinimum: CGFloat = 520

    /// How many columns of sections a page this wide takes: one to three.
    public static func sectionColumns(forWidth width: CGFloat, spacing: CGFloat) -> Int {
        guard width.isFinite, width > 0 else { return 1 }
        return min(max(Int((width + spacing) / (sectionColumnMinimum + spacing)), 1), 3)
    }

    /// The content's width in `available` points: all of it up to the column, never more, never below 0.
    public static func contentWidth(available: CGFloat, column: Column) -> CGFloat {
        guard available.isFinite, available > 0 else { return 0 }
        return min(available, contentMaxWidth(for: column))
    }

    /// The width the pinned page header is laid out in, so it lines up with the column and its `side` padding.
    public static func headerColumn(for column: Column, side: CGFloat) -> CGFloat { contentMaxWidth(for: column) + 2 * side }

    // MARK: Detail

    /// Where a page's detail goes at a width: nil when the page has none, a supporting pane from expanded up, a side sheet below.
    public static func detail(forWidth width: CGFloat, pageHasDetail: Bool) -> MaterialInspectorPresentation? {
        guard pageHasDetail else { return nil }
        return MaterialInspectorPresentation.forWidth(width.isFinite ? width : 0)
    }

    /// The supporting pane's width at a window width: 280 at expanded, the official 360 from large up.
    public static func supportingPaneWidth(forWidth width: CGFloat) -> CGFloat {
        MaterialSizeClass.forWidth(width.isFinite ? width : 0) >= .large ? MaterialSheetMetrics.supportingPaneWidth : 280
    }

    /// The width left for the page in a window `windowWidth` wide, with its detail shown as `detail` (a side sheet floats over the page and takes none).
    public static func contentRoom(windowWidth: CGFloat, detail: MaterialInspectorPresentation?, textScale: Double = 1) -> CGFloat {
        let nav = navigationWidth(for: mode(forWidth: windowWidth), textScale: textScale)
        let pane = detail == .supportingPane ? supportingPaneWidth(forWidth: windowWidth) : 0
        return max(0, windowWidth - nav - pane)
    }
}
