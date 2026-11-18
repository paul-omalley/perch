import Foundation

// The device system pages in Material 3 Expressive (Task 13, part 3): Firmware, Health and History. They are utility pages, so they stay calm: the
// surface tiers and on-surface text carry them, and the expressive treatment (tone, shape, size) goes only where something needs a look: a status
// card (the firmware the keyboard runs, a check that failed, a battery that is low), the step badges of an update, the chips on a history entry, and
// each page's one primary action. Everything here is a role or a Perch's own value, so the views stay `.material(role)` only and every pairing is
// checked in tests (SystemPagesMaterialTests).

/// What a status card or chip says about a thing: the tone is never the only signal (the words always say it) and never decoration.
public enum SystemStatusTone: CaseIterable, Sendable {
    /// Done, or fine: the keyboard is in update mode, the check passed, a healthy switch. Secondary container: calm (the primary container is a saturated
    /// lime in Vivid light, too loud for a card on a utility page).
    case good
    /// The one expressive spot of a page: a newer firmware file was found, the update finished. Primary container.
    case highlight
    /// Something Perch is doing: reading the firmware, listening for the mouse. The high surface container, so it reads as part of the page.
    case info
    /// Look at this before going on: a file Perch cannot show to be newer, a key that types twice, a low battery that is not charging. Tertiary container.
    case attention
    /// It went wrong, or it is in the way: a failed update, an unreadable firmware, a failed test. Error container.
    case problem
    /// Nothing to say yet, or only a fact: no readings, no snapshots, a keyboard that is not plugged in. The highest surface container.
    case quiet

    public var container: MaterialRole {
        switch self {
        case .good: return .secondaryContainer
        case .highlight: return .primaryContainer
        case .info: return .surfaceContainerHigh
        case .attention: return .tertiaryContainer
        case .problem: return .errorContainer
        case .quiet: return .surfaceContainerHighest
        }
    }
    public var content: MaterialRole {
        switch self {
        case .good: return .onSecondaryContainer
        case .highlight: return .onPrimaryContainer
        case .info: return .onSurface
        case .attention: return .onTertiaryContainer
        case .problem: return .onErrorContainer
        case .quiet: return .onSurfaceVariant
        }
    }
}

/// A numbered step of the firmware update.
public enum SystemStepTone: CaseIterable, Sendable {
    /// Not reached yet: the quiet badge.
    case upcoming
    /// The step to do now: the strong badge.
    case current
    /// Done: the tonal badge, with a tick.
    case done
    /// Cannot be done (no keyboard, no way in): the error container.
    case blocked

    public var container: MaterialRole {
        switch self {
        case .upcoming: return .surfaceContainerHighest
        case .current: return .primary
        case .done: return .primaryContainer
        case .blocked: return .errorContainer
        }
    }
    public var content: MaterialRole {
        switch self {
        case .upcoming: return .onSurfaceVariant
        case .current: return .onPrimary
        case .done: return .onPrimaryContainer
        case .blocked: return .onErrorContainer
        }
    }
}

public enum SystemPagesMetrics {
    /// A status card or hero: extra large corners (28) like Home's cards. Perch's own.
    public static let cardCorner: MaterialCorner = .extraLarge
    /// A neutral hero (the firmware the keyboard runs, the battery now, the history summary): the low container, so it reads as part of the page.
    public static let heroTier: MaterialListTier = .low
    /// The leading shape of a hero: a rounded square of primary container with its symbol, as the hub cards'. Perch's own: 56 points, symbol 26.
    public static let iconShapeSize: CGFloat = 56
    public static let iconSize: CGFloat = 26
    public static let iconShapeContainer: MaterialRole = .primaryContainer
    public static let iconShapeContent: MaterialRole = .onPrimaryContainer
    /// A step's badge: a circle. Perch's own: 36 points.
    public static let stepBadgeSize: CGFloat = 36
    /// A status chip: a pill, 28 tall (it is not a control, so it is not held to 40). Perch's own.
    public static let chipHeight: CGFloat = 28
    /// The big number of a hero (the version, the battery now, the report rate), in the display small role. Perch's own.
    public static let bigNumberRole: MaterialTypeRole = .displaySmall
    /// Under this many percent, and not charging, the battery is called low (the hub chip's rule on Home).
    public static let lowBatteryPercent = 20
    /// The battery chart: its line, the grid behind it and the axis words. The line is a mark held to 3 : 1 on the card.
    public static let chartLine: MaterialRole = .primary
    public static let chartGrid: MaterialRole = .outlineVariant
    public static let chartLabel: MaterialRole = .onSurfaceVariant

    /// A history entry's chip: quiet on every row, so the list stays calm (the primary container is a saturated lime in Vivid light); only the chosen row's
    /// chip, when it has differences, takes the highlight tone. "Same as now" is always quiet.
    public static func historyChipTone(differences: Int, chosen: Bool) -> SystemStatusTone { differences != 0 && chosen ? .highlight : .quiet }
    /// The small words under a card's title (where the old firmware was saved) are in the card's own content colour.
    public static func finishedNote(on tone: SystemStatusTone) -> MaterialRole { tone.content }

    /// The status tone of a battery reading: a low one that is not charging asks for a look.
    public static func batteryTone(percent: Int, charging: Bool) -> SystemStatusTone {
        if charging { return .good }
        return percent < lowBatteryPercent ? .attention : .quiet
    }
}

/// Every text pairing the firmware, health and history pages draw, for the contrast tests.
public enum SystemContrastPairs {
    public struct Pair: Sendable {
        public let text: MaterialRole
        public let container: MaterialRole
        public let layer: MaterialRole?
    }

    public static var text: [Pair] {
        var pairs: [Pair] = []
        for tone in SystemStatusTone.allCases { pairs.append(Pair(text: tone.content, container: tone.container, layer: nil)) }
        for tone in SystemStepTone.allCases { pairs.append(Pair(text: tone.content, container: tone.container, layer: nil)) }
        pairs += [
            Pair(text: SystemPagesMetrics.iconShapeContent, container: SystemPagesMetrics.iconShapeContainer, layer: nil),
            // A hero's words, and a list item's on every tier the pages use (with the hover and press wash where it is a button).
            Pair(text: .onSurface, container: SystemPagesMetrics.heroTier.role, layer: nil),
            Pair(text: .onSurfaceVariant, container: SystemPagesMetrics.heroTier.role, layer: nil),
            Pair(text: DeviceMaterialMetrics.warningText, container: SystemPagesMetrics.heroTier.role, layer: nil),
            // The chart's axis words on the card they sit on (the standard tier), and the page's own words on the surface.
            Pair(text: SystemPagesMetrics.chartLabel, container: MaterialListTier.standard.role, layer: nil),
            Pair(text: .onSurface, container: .surface, layer: nil), Pair(text: .onSurfaceVariant, container: .surface, layer: nil),
            // A selected history entry (secondary container) with its wash, and the chip inside it.
            Pair(text: .onSecondaryContainer, container: .secondaryContainer, layer: .onSurface),
        ]
        return pairs
    }

    /// Marks at 3 : 1: the battery line on its card. (The grid behind it is decoration; the readings are also given in words.)
    public static let marks: [(MaterialRole, MaterialRole)] = [
        (SystemPagesMetrics.chartLine, MaterialListTier.standard.role),
    ]
}
