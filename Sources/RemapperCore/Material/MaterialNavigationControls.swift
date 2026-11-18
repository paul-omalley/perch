import CoreGraphics

// The Material 3 Expressive navigation rail and navigation drawer as numbers and rules: an item model, what is selected, how the arrow
// keys rove, how items group into sections, which of the two shows at a given window width, and the sizes and colours of each. The
// drawing is in Sources/TrackballRemapper/Material/ (MaterialNavigationRail, MaterialNavigationDrawer).
//
// Sources (read 2026-11-18):
//   - Material Web design tokens, github.com/material-components/material-web (main c6e9a66), tokens/versions/latest/sass:
//       _md-comp-nav-rail-collapsed.scss   the collapsed rail: container 96 wide (80 narrow), 44 from the top, 4 between items, surface;
//       _md-comp-nav-rail-item.scss        an item: 64 tall (56 short), 6 above and below, icon 24, indicator a pill;
//       _md-comp-nav-rail-item-vertical.scss    indicator 56 by 32, icon to label 4, label medium, 16 leading and trailing space;
//       _md-comp-nav-rail-item-horizontal.scss  the expanded rail's item: indicator 56 tall, icon to label 8, label large, 16 each side;
//       _md-comp-nav-rail-expanded.scss    the expanded rail: 220 to 360 wide, 44 from the top, surface;
//       _md-comp-nav-rail.scss and _md-comp-navigation-rail.scss  the colours (indicator secondary container, active icon on secondary
//                                          container, inactive icon and label on surface variant, hovered and pressed ones on surface),
//                                          badges (small 6, large 16 with on-error text on error);
//       _md-comp-navigation-drawer.scss    the standard drawer: 360 wide, items 56 tall with a pill indicator 336 wide (12 each side),
//                                          icon 24, label large, headline title small on surface variant, divider outline, indicator
//                                          secondary container with on-secondary-container text, inactive text on surface variant,
//                                          hovered and pressed inactive text on surface;
//       _md-comp-button.scss / _md-sys-state.scss for the focus ring and state layers (see DesignSystem.swift).
//   - Compose Material3, github.com/androidx/androidx at androidx-main c623b7e (2026-11-18),
//     compose/material3/material3/src/commonMain/kotlin/androidx/compose/material3/NavigationDrawer.kt: a drawer item pads 16 at the
//     start and 24 at the end, with 12 between its icon and label, and 12 each side of the item (NavigationDrawerItemDefaults.ItemPadding).
//
// Where Perch decided and Material has no number (each is a call, recorded in the task report): the badge's text above 999 ("999+"),
// the words VoiceOver says for a badge, that the arrow keys move focus but do not choose (Return, Space or a click does, because choosing
// changes the page), and which of the two shows at which width (the design spec: rail below expanded, drawer from expanded up).
// MaterialContainerTests checks every number and that every text pairing here holds 4.5 : 1 in every scheme.

// MARK: - Items

/// A badge on a navigation item: a small dot, or a count.
public enum NavigationBadge: Equatable, Sendable {
    case dot
    case count(Int)

    /// The largest count drawn as itself; more is "999+" (Perch's own).
    public static let largestShown = 999

    /// The text a large badge shows, nil for a dot (and for a count that is not above zero, which draws nothing).
    public var text: String? {
        switch self {
        case .dot: return nil
        case .count(let n):
            guard n > 0 else { return nil }
            return n > Self.largestShown ? "\(Self.largestShown)+" : "\(n)"
        }
    }

    /// Whether anything is drawn.
    public var isVisible: Bool {
        switch self {
        case .dot: return true
        case .count(let n): return n > 0
        }
    }

    /// What VoiceOver says (the item's value): a count says how many, a dot says there is something new (Perch's own wording).
    public var spoken: String? {
        switch self {
        case .dot: return "new activity"
        case .count(let n):
            guard n > 0 else { return nil }
            return n > Self.largestShown ? "more than \(Self.largestShown) new" : "\(n) new"
        }
    }
}

/// One destination in a navigation rail or drawer. `section` groups consecutive items in the drawer under a headline (nil is the first
/// group, without one).
public struct NavigationItem<ID: Hashable & Sendable>: Identifiable, Equatable, Sendable {
    public let id: ID
    public let title: String
    public let systemImage: String
    /// The icon when this is the chosen item (a filled version of `systemImage`, say); nil keeps `systemImage`.
    public var selectedSystemImage: String?
    public var badge: NavigationBadge?
    public var section: String?
    public var isEnabled: Bool

    public init(id: ID, title: String, systemImage: String, selectedSystemImage: String? = nil, badge: NavigationBadge? = nil,
                section: String? = nil, isEnabled: Bool = true) {
        self.id = id; self.title = title; self.systemImage = systemImage; self.selectedSystemImage = selectedSystemImage
        self.badge = badge; self.section = section; self.isEnabled = isEnabled
    }

    /// The icon to draw for this item.
    public func icon(selected: Bool) -> String { selected ? (selectedSystemImage ?? systemImage) : systemImage }
}

/// A run of consecutive items that share a section name.
public struct NavigationSection<ID: Hashable & Sendable>: Equatable, Sendable {
    public let title: String?
    public let items: [NavigationItem<ID>]
}

// MARK: - Selection and keys

/// What is chosen in a rail or drawer, and how the keyboard moves through it. The rail and the drawer are each ONE Tab stop (roving
/// focus, like the radio group): Tab lands on the chosen item, or the first enabled one if none is chosen or the chosen one cannot
/// take it. The arrow keys (Up and Down; Left and Right do the same in a rail's row form) move focus to the next or previous enabled
/// item, wrapping at the ends and skipping disabled ones; Home and End go to the first and last enabled item. They do NOT choose: choosing
/// changes the page, so it takes Return, Space or a click (WAI-ARIA's manual activation for tabs).
public enum NavigationSelection {
    public static func enabledFlags<ID>(_ items: [NavigationItem<ID>]) -> [Bool] { items.map(\.isEnabled) }

    public static func index<ID>(of id: ID?, in items: [NavigationItem<ID>]) -> Int? {
        guard let id else { return nil }
        return items.firstIndex { $0.id == id }
    }

    /// The item that takes the Tab stop.
    public static func tabStop<ID>(selection: ID?, in items: [NavigationItem<ID>]) -> ID? {
        let flags = enabledFlags(items)
        let selected = index(of: selection, in: items)
        guard let i = MaterialRadioLogic.tabStop(selected: selected, enabled: flags) else { return nil }
        return items[i].id
    }

    /// Where focus goes from `current` for an arrow, Home or End key (nil when no item is enabled).
    public static func move<ID>(from current: ID?, step: MaterialButtonGroupLogic.Step, in items: [NavigationItem<ID>]) -> ID? {
        guard let i = MaterialButtonGroupLogic.focus(from: index(of: current, in: items), step: step, enabled: enabledFlags(items)) else { return nil }
        return items[i].id
    }

    /// What choosing `id` makes the selection: `id` itself, or nil when nothing should change (the item is unknown, disabled, or already
    /// chosen).
    public static func choose<ID>(_ id: ID, selection: ID?, in items: [NavigationItem<ID>]) -> ID? {
        guard let item = items.first(where: { $0.id == id }), item.isEnabled, selection != id else { return nil }
        return id
    }

    /// The items cut into runs of the same section, in order. An item with no section starts a run with no title.
    public static func sections<ID>(of items: [NavigationItem<ID>]) -> [NavigationSection<ID>] {
        var out: [NavigationSection<ID>] = []
        var run: [NavigationItem<ID>] = []
        var runTitle: String?
        for item in items {
            if run.isEmpty { runTitle = item.section; run = [item]; continue }
            if item.section == runTitle { run.append(item) } else {
                out.append(NavigationSection(title: runTitle, items: run))
                runTitle = item.section; run = [item]
            }
        }
        if !run.isEmpty { out.append(NavigationSection(title: runTitle, items: run)) }
        return out
    }

    /// What VoiceOver says for an item: its badge, if any.
    public static func spokenValue<ID>(of item: NavigationItem<ID>) -> String? { item.badge?.spoken }
}

// MARK: - Which one shows

/// The two forms of the main navigation.
public enum MaterialNavigationLayout: CaseIterable, Hashable, Sendable {
    case rail, drawer

    /// The design spec: a navigation rail at compact and medium widths, a navigation drawer from expanded up (840 points).
    public static func forWidth(_ width: CGFloat) -> MaterialNavigationLayout {
        MaterialSizeClass.forWidth(width) >= .expanded ? .drawer : .rail
    }
}

// MARK: - Metrics and colours

public enum MaterialNavigationMetrics {
    // The rail.
    public static let railWidth: CGFloat = 96
    public static let railNarrowWidth: CGFloat = 80
    public static let railTopSpace: CGFloat = 44
    public static let railItemGap: CGFloat = 4
    public static let railItemHeight: CGFloat = 64
    public static let railItemVerticalSpace: CGFloat = 6
    public static let railIndicatorWidth: CGFloat = 56
    public static let railIndicatorHeight: CGFloat = 32
    public static let railIconLabelSpace: CGFloat = 4
    public static let railLabelRole: MaterialTypeRole = .labelMedium

    // The drawer.
    public static let drawerWidth: CGFloat = 360
    /// The drawer's least width (Compose's MinimumDrawerWidth is 240).
    public static let drawerMinimumWidth: CGFloat = 240
    public static let drawerItemHeight: CGFloat = 56
    public static let drawerItemInset: CGFloat = 12
    public static let drawerLeadingSpace: CGFloat = 16
    public static let drawerTrailingSpace: CGFloat = 24
    public static let drawerIconLabelSpace: CGFloat = 12
    public static let drawerLabelRole: MaterialTypeRole = .labelLarge
    public static let drawerHeadlineRole: MaterialTypeRole = .titleSmall
    /// The space above a section's headline and below it (Perch's own; Material gives the headline a 56 point row in the drawer).
    public static let drawerSectionGap: CGFloat = 8
    /// The height of a section's headline row (Perch's own, 40; Material's headline row is 56, which is loose in a settings window).
    public static let drawerHeadlineHeight: CGFloat = 40
    public static let drawerDividerWidth: CGFloat = 1

    // Shared.
    public static let iconSize: CGFloat = 24
    public static let corner: MaterialCorner = .full
    public static let smallBadgeSize: CGFloat = 6
    public static let largeBadgeSize: CGFloat = 16
    public static let largeBadgeRole: MaterialTypeRole = .labelSmall

    /// How much wider the rail is with larger text, and how much taller each item: Perch's own rule, so a label at a large text size is not cut to
    /// a few letters or run into the item below. The width takes 60 percent of the text's growth (a rail that grew with the text would take the
    /// window), the item height takes the growth of its one label line (16 points at the default). `textScale` is `PerchTypeScale.multiplier`;
    /// at 1 both are the official numbers.
    public static func railWidth(textScale: Double) -> CGFloat { railWidth * CGFloat(1 + (max(textScale, 1) - 1) * 0.6) }
    public static func railItemHeight(textScale: Double) -> CGFloat { railItemHeight + 16 * CGFloat(max(textScale, 1) - 1) }

    /// The drawer's width for the room it has: the official 360, no less than 240, and no more than `available`.
    public static func drawerWidth(available: CGFloat) -> CGFloat { max(min(drawerWidth, available), min(drawerMinimumWidth, available)) }

    /// The indicator's width in the drawer for a drawer `width` wide (336 in 360).
    public static func drawerIndicatorWidth(drawerWidth width: CGFloat) -> CGFloat { max(0, width - 2 * drawerItemInset) }

    /// What an item is made of right now. Text is `label`; icons are drawn at 3 : 1 and are not held to 4.5.
    public struct ItemColours: Equatable, Sendable {
        /// The indicator pill behind a chosen item; nil for an item that is not chosen.
        public let indicator: MaterialRole?
        public let icon: MaterialRole
        public let label: MaterialRole
        /// The state layer's colour, at `MaterialInteraction.layerOpacity`, drawn over the indicator's shape.
        public let layer: MaterialRole
    }

    /// The rail's item colours. A chosen item's icon sits on its indicator; its label is `secondary` on the surface (the newer nav-rail
    /// token) and on-surface while hovered, focused or pressed. An item that is not chosen is on-surface-variant, and on-surface while
    /// hovered, focused or pressed.
    public static func railColours(selected: Bool, interaction: MaterialInteraction) -> ItemColours {
        let active = interaction != .rest
        if selected {
            return ItemColours(indicator: .secondaryContainer, icon: .onSecondaryContainer, label: active ? .onSurface : .secondary, layer: .onSecondaryContainer)
        }
        return ItemColours(indicator: nil, icon: active ? .onSurface : .onSurfaceVariant, label: active ? .onSurface : .onSurfaceVariant, layer: .onSecondaryContainer)
    }

    /// The drawer's item colours: the chosen one is on-secondary-container on its indicator throughout; the others are on-surface-variant,
    /// and on-surface while hovered, focused or pressed.
    public static func drawerColours(selected: Bool, interaction: MaterialInteraction) -> ItemColours {
        let active = interaction != .rest
        if selected {
            return ItemColours(indicator: .secondaryContainer, icon: .onSecondaryContainer, label: .onSecondaryContainer, layer: .onSecondaryContainer)
        }
        return ItemColours(indicator: nil, icon: active ? .onSurface : .onSurfaceVariant, label: active ? .onSurface : .onSurfaceVariant, layer: .onSecondaryContainer)
    }

    /// A disabled item's content: on-surface at the disabled opacity.
    public static let disabledPaint = MaterialPaint(.onSurface, MaterialPaint.disabledContent)

    public static let containerRole: MaterialRole = .surface
    public static let headlineRole: MaterialRole = .onSurfaceVariant
    public static let dividerRole: MaterialRole = .outline
    public static let badgeContainer: MaterialRole = .error
    public static let badgeLabel: MaterialRole = .onError

    /// The roles every navigation text is drawn in over `surface`: for the contrast test.
    public static let textOnSurface: [MaterialRole] = [.secondary, .onSurface, .onSurfaceVariant]
}
