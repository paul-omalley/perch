import CoreGraphics

// Home in Material 3 Expressive, as numbers and rules: the quick tiles (large toggle buttons that change shape when they are on), the grid they sit
// in and how the keyboard moves through it, the attention cards' tonal containers, the hub cards and the greeting. The drawing is in
// Sources/TrackballRemapper/Settings/HomePage.swift and HomeParts.swift. Home is where the page spends its expressive size, shape and colour
// contrast (docs/superpowers/specs/2026-11-18-material-expressive-design.md, Pages); everything else on it stays calm.
//
// Official values used: the large button (96 tall, `MaterialButtonMetrics`), its square shape and the selected shape swap (square becomes a pill)
// and the pressed corner (large, 16), the filled toggle button's roles (`MaterialButtonRoles`), the corner scale and the segmented list's 2 point
// gap and corners (`MaterialListMetrics`). Everything marked "Perch's own" below is a call made for Home, not a Material token.

/// A quick tile: what it is now.
public enum HomeTileKind: Equatable, Sendable {
    /// A switch that is off.
    case off
    /// A switch that is on (lit).
    case on
    /// An action that only does something (Zoom, Draw, a workspace). It is never lit.
    case act
}

/// The quick tiles and their grid.
public enum HomeTileMetrics {
    /// The tiles are large toggle buttons: 96 points tall at least (Material's large button), taller when the title wraps.
    public static let size: MaterialButtonSize = .large
    /// They rest square (the large square corner, extra large 28); a tile that is on swaps to a pill and a pressed one goes to large (16).
    public static let shape: MaterialButtonShape = .square

    /// The narrowest a tile may be, in points. Perch's own: three across at the narrowest window (640, a 512 point column), the titles still on
    /// one or two lines.
    public static let minimumWidth: CGFloat = 156
    /// The most tiles across, however wide the window. Perch's own: six at the widest Home column (1000).
    public static let maximumColumns = 6
    /// The space between tiles, across and down. Perch's own (the old grid's 12).
    public static let spacing: CGFloat = 12

    /// The space inside a tile, in points. Perch's own: far enough in that the content stays clear of a pill's corners when the tile is on.
    public static let leadingSpace: CGFloat = 22
    public static let trailingSpace: CGFloat = 18
    public static let verticalSpace: CGFloat = 18
    /// The symbol, in points. Perch's own (the large button's icon is 32; a tile carries text under it, so it is a little smaller).
    public static let iconSize: CGFloat = 26
    /// The title and the state line.
    public static let titleRole: MaterialTypeRole = .titleMedium
    public static let lineRole: MaterialTypeRole = .labelLarge

    /// How many tiles go across a grid `width` points wide: as many as fit at `minimumWidth`, at least one, at most `maximumColumns`.
    public static func columns(forWidth width: CGFloat) -> Int {
        guard width.isFinite, width > 0 else { return 1 }
        let fit = Int(((width + spacing) / (minimumWidth + spacing)).rounded(.down))
        return min(max(fit, 1), maximumColumns)
    }

    /// The corner a tile has now, from the button rules (square at rest, a pill when on, large while pressed, no change on press with Reduce Motion).
    /// An action tile is never on, so it never takes the pill.
    public static func corner(kind: HomeTileKind, pressed: Bool, reduceMotion: Bool) -> MaterialCorner {
        MaterialButtonMetrics.corner(shape: shape, size: size, selected: kind == .on, pressed: pressed, reduceMotion: reduceMotion)
    }

    /// What a tile draws with. The container and the state layer's colour are the filled toggle button's (off: surface container and
    /// on-surface-variant; on: primary and on-primary). Perch's own: an off tile's title is on-surface (the strongest text), its state line
    /// on-surface-variant; an action tile looks like an off tile and carries a play mark on primary container.
    public struct Roles: Equatable, Sendable {
        public let container: MaterialRole
        /// The state layer's colour (the button's content role).
        public let layer: MaterialRole
        public let title: MaterialRole
        public let line: MaterialRole
        public let icon: MaterialRole
    }

    public static func roles(_ kind: HomeTileKind) -> Roles {
        let button = MaterialButtonRoles.colours(style: .filled, selected: kind == .on)
        switch kind {
        case .on: return Roles(container: button.container ?? .primary, layer: button.content, title: .onPrimary, line: .onPrimary, icon: .onPrimary)
        case .off, .act: return Roles(container: button.container ?? .surfaceContainer, layer: button.content, title: .onSurface, line: .onSurfaceVariant, icon: .onSurfaceVariant)
        }
    }

    /// The play mark on an action tile: a small circle of primary container with the glyph in on-primary-container. Perch's own.
    public static let playMarkContainer: MaterialRole = .primaryContainer
    public static let playMark: MaterialRole = .onPrimaryContainer
    public static let playMarkSize: CGFloat = 28
    /// An off or action tile's symbol: primary, the one touch of colour on a tile at rest. Perch's own. (A lit tile's symbol is on-primary.)
    public static let offIcon: MaterialRole = .primary
}

/// How the keyboard moves through a grid of `count` items laid out `columns` across (the quick tiles), or a row (`columns` equal to `count`:
/// the chips of a hub card). The group is one Tab stop; these keys move focus inside it.
public enum HomeGridFocus {
    public enum Move: Sendable { case left, right, up, down, first, last }

    /// The item focus moves to from `index`. Left and Right go to the previous and next item and wrap at the ends; Up and Down go a row up or
    /// down and stay put at the top and bottom (in a single row they act as Left and Right); Home and End go to the first and last item.
    /// Right to left layouts swap Left and Right before calling this.
    public static func target(from index: Int, move: Move, count: Int, columns: Int) -> Int {
        guard count > 0 else { return 0 }
        let i = min(max(index, 0), count - 1)
        let cols = max(columns, 1)
        let singleRow = cols >= count
        switch move {
        case .left: return (i - 1 + count) % count
        case .right: return (i + 1) % count
        case .up: return singleRow ? (i - 1 + count) % count : (i - cols >= 0 ? i - cols : i)
        case .down: return singleRow ? (i + 1) % count : (i + cols < count ? i + cols : i)
        case .first: return 0
        case .last: return count - 1
        }
    }

    /// The item that holds the Tab stop: the one that last had focus while it still exists, otherwise the first.
    public static func tabStop(lastFocused: Int?, count: Int) -> Int? {
        guard count > 0 else { return nil }
        if let lastFocused, (0..<count).contains(lastFocused) { return lastFocused }
        return 0
    }
}

/// A "needs attention" card. Perch's own: a conflict with another app sits on tertiary container, a missing permission on error container
/// (it stops Perch working), each with its own on-container text and icon. The tone is never the only signal: each card says what is wrong in words.
public enum HomeAttentionTone: Equatable, Sendable, CaseIterable {
    /// `newDevice` is a mouse or keyboard Perch has just found (the pending cards, Task 13): an invitation, not a fault, so the secondary container: tonal,
    /// quieter than the faults and than the lit tiles (primary container was a saturated lime in Vivid light, the loudest thing on Home; Task 13 fix I2).
    case conflict, permission, newDevice

    public var container: MaterialRole {
        switch self { case .conflict: return .tertiaryContainer; case .permission: return .errorContainer; case .newDevice: return .secondaryContainer }
    }
    public var content: MaterialRole {
        switch self { case .conflict: return .onTertiaryContainer; case .permission: return .onErrorContainer; case .newDevice: return .onSecondaryContainer }
    }
    /// The fix button belongs to its card: a filled pill in the card's own pair turned round, the on-container colour as its container and the
    /// container colour as its label (dark red on a light red card in light, light on dark red in dark; the same for tertiary). The pair is at
    /// least 4.5 : 1 both ways at every contrast level, so the label reads and the button stands off the card. Perch's own (review fix: a green
    /// primary button on the error container clashed, worst in dark; error on error container falls to about 1.5 : 1 with Increase Contrast).
    public var buttonContainer: MaterialRole { content }
    public var buttonLabel: MaterialRole { container }
    /// The corner of the card. Perch's own: extra large (28), the expressive card corner.
    public static let corner: MaterialCorner = .extraLarge
}

/// The three hub cards under "Your Perch": a segmented list (2 points apart, large corners at the outer ends, extra small where they meet) on the
/// standard tier, with a large leading shape that turns from a rounded square into a circle under the pointer, focus or a press.
public enum HomeHubMetrics {
    public static let tier: MaterialListTier = .standard
    /// The leading shape, in points, and its colours. Perch's own.
    public static let iconContainerSize: CGFloat = 56
    public static let iconSize: CGFloat = 26
    public static let iconContainer: MaterialRole = .primaryContainer
    public static let icon: MaterialRole = .onPrimaryContainer
    public static func iconCorner(active: Bool, reduceMotion: Bool) -> MaterialCorner {
        // With Reduce Motion the shape does not change.
        active && !reduceMotion ? .full : .large
    }
    public static let titleRole: MaterialTypeRole = .titleLarge
    public static let statusRole: MaterialTypeRole = .bodyMedium
    /// A hub card's own padding. Perch's own.
    public static let padding: CGFloat = 20
    /// A chip on a hub card: the assist chip's height and corner, its outline and label roles. A connected device's dot is primary; a battery under
    /// 20 percent is drawn in error, with its percentage beside it (never the colour alone).
    public static let chipLabel: MaterialRole = .onSurface
    public static let chipIcon: MaterialRole = .onSurfaceVariant
    public static let connectedDot: MaterialRole = .primary
    public static let lowBattery: MaterialRole = .error
}

/// The greeting at the top of Home. Perch's own words and hours.
public enum HomeGreeting {
    /// "Good morning" from 5 to 11, "Good afternoon" from 12 to 17, "Good evening" from 18 to 4.
    public static func text(hour: Int) -> String {
        switch hour {
        case 5...11: return "Good morning"
        case 12...17: return "Good afternoon"
        default: return "Good evening"
        }
    }

    /// The greeting's role (the biggest type in the app) and the status line's. Perch's own.
    public static let greetingRole: MaterialTypeRole = .displaySmall
    public static let statusRole: MaterialTypeRole = .bodyLarge
    /// "Paused" in the status line: tertiary, beside the word itself.
    public static let paused: MaterialRole = .tertiary
}

/// Every text and mark pairing Home draws, so a test can hold each to 4.5 : 1 (text) and 3 : 1 (marks) in every scheme.
public enum HomeContrastPairs {
    /// Text on a container, with the state layer colour (nil for none) that can wash over that container.
    public struct Pair: Sendable {
        public let text: MaterialRole
        public let container: MaterialRole
        public let layer: MaterialRole?
    }

    public static var text: [Pair] {
        var pairs: [Pair] = []
        for kind in [HomeTileKind.off, .on, .act] {
            let r = HomeTileMetrics.roles(kind)
            pairs += [Pair(text: r.title, container: r.container, layer: r.layer), Pair(text: r.line, container: r.container, layer: r.layer)]
        }
        for tone in HomeAttentionTone.allCases {
            // The card's words, also under a text button's pressed wash (the pending cards' Not Now and Ignore are text buttons in the card's colours).
            pairs.append(Pair(text: tone.content, container: tone.container, layer: tone.content))
            pairs.append(Pair(text: tone.buttonLabel, container: tone.buttonContainer, layer: tone.buttonLabel))
        }
        let hub = HomeHubMetrics.tier.role
        pairs += [Pair(text: .onSurface, container: hub, layer: .onSurface), Pair(text: .onSurfaceVariant, container: hub, layer: .onSurface),
                  Pair(text: HomeHubMetrics.chipLabel, container: hub, layer: .onSurface),
                  Pair(text: HomeHubMetrics.lowBattery, container: hub, layer: nil),
                  Pair(text: .onSurface, container: .surface, layer: nil), Pair(text: .onSurfaceVariant, container: .surface, layer: nil),
                  Pair(text: HomeGreeting.paused, container: .surface, layer: nil), Pair(text: .primary, container: .surface, layer: nil)]
        return pairs
    }

    /// Marks (icons, dots, the play glyph) at 3 : 1.
    public static let marks: [(MaterialRole, MaterialRole)] = [
        // The fix button's edge against its card.
        (HomeAttentionTone.conflict.buttonContainer, HomeAttentionTone.conflict.container),
        (HomeAttentionTone.permission.buttonContainer, HomeAttentionTone.permission.container),
        (HomeAttentionTone.newDevice.buttonContainer, HomeAttentionTone.newDevice.container),
        (HomeHubMetrics.icon, HomeHubMetrics.iconContainer), (HomeTileMetrics.playMark, HomeTileMetrics.playMarkContainer),
        (HomeHubMetrics.connectedDot, HomeHubMetrics.tier.role), (HomeHubMetrics.chipIcon, HomeHubMetrics.tier.role),
        (HomeTileMetrics.offIcon, HomeTileMetrics.roles(.off).container),
    ]
}
