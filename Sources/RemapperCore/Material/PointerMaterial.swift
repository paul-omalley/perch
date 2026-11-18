import Foundation

// The pointer pages in Material 3 Expressive (Task 13, part 2): the Trackpad (Gestures) page's pad on its stage, status chip, finger dots and gesture
// list, the haptic pattern cards and their waveforms, the slow pointer gauge, the smooth scrolling try area and the cursor ring's preview dock. Every
// colour here is a role or a Perch's-own value, so the views stay `.material(role)` only and every pairing is checked in tests (PointerMaterialTests).

/// The chip beside "Trackpad" that says whether Perch is reading the pad.
public enum TrackpadStatusTone: CaseIterable, Sendable {
    /// Perch is reading the pad: the strong tone, with a live dot (it breathes while Reduce Motion is off).
    case watching
    /// Nothing is bound, or Perch is paused: quiet.
    case off
    /// This Mac cannot read the pad, or Perch turned it off after a crash: the error container, because something is in the way.
    case blocked

    public var container: MaterialRole {
        switch self {
        case .watching: return .primaryContainer
        case .off: return .surfaceContainerHighest
        case .blocked: return .errorContainer
        }
    }
    public var content: MaterialRole {
        switch self {
        case .watching: return .onPrimaryContainer
        case .off: return .onSurfaceVariant
        case .blocked: return .onErrorContainer
        }
    }
}

public enum PointerMaterialMetrics {
    // The pad, drawn on the Buttons page's stage (DeviceMaterialMetrics.stage).
    /// The pad's face and its edge. Perch's own: the highest container, so it stands off the stage, with the outline as its edge.
    public static let padFace: MaterialRole = .surfaceContainerHighest
    public static let padEdge: MaterialRole = .outline
    /// The fingers and the swipe arrow on the pad, and a corner's zone (the zone is a soft fill under the fingertip dot).
    public static let padMarker: MaterialRole = .primary
    public static let padCornerZone: MaterialRole = .primaryContainer
    /// The chosen gesture's name under the pad, in a pill of its own so it never sits on the stage's coloured wash.
    public static let gestureNamePill: MaterialRole = .surfaceContainerHighest

    /// The test strip's finger dots: a finger on the pad is the strong colour; an empty place is the quiet outline (the count is also in words).
    public static let fingerOn: MaterialRole = .primary
    public static let fingerOff: MaterialRole = .outlineVariant
    /// Perch's own: 12 point dots, 6 apart.
    public static let fingerDot: CGFloat = 12

    // The haptic pattern cards (a grid, one Tab stop, the arrows move).
    /// A card at rest and the chosen one. The chosen card is the selected state (secondary container) and its corners grow (Perch's own:
    /// large at rest, extra large chosen), as the selected list item's do.
    public static let hapticCard: MaterialRole = .surfaceContainerHigh
    public static let hapticCardSelected: MaterialRole = .secondaryContainer
    public static let hapticCardCorner: MaterialCorner = .large
    public static let hapticCardSelectedCorner: MaterialCorner = .extraLarge
    public static func hapticCardText(selected: Bool) -> MaterialRole { selected ? .onSecondaryContainer : .onSurface }
    public static func hapticCardQuiet(selected: Bool) -> MaterialRole { selected ? .onSecondaryContainer : .onSurfaceVariant }
    /// A waveform's bars: what has played (or all of it at rest) and what is still to play while the playhead sweeps. On the chosen card both are its
    /// content colour (no accent passes 3 : 1 on secondary container in every palette), so what is still to play is drawn thinner, not paler.
    public static func waveformPlayed(selected: Bool) -> MaterialRole { selected ? .onSecondaryContainer : .primary }
    public static func waveformPending(selected: Bool) -> MaterialRole { selected ? .onSecondaryContainer : .outline }
    /// The time line under the bars and the playhead.
    public static let waveformTimeline: MaterialRole = .outlineVariant
    public static let waveformPlayhead: MaterialRole = .onSurface

    // The slow pointer gauge on Pointer Speed: normal speed as a full track, the slow speed as the strong bar over it.
    public static let gaugeTrack: MaterialRole = .surfaceContainerHighest
    public static let gaugeBar: MaterialRole = .primary
    /// Perch's own: 12 points tall, fully rounded.
    public static let gaugeHeight: CGFloat = 12

    /// The smooth scrolling try area: a short list in the lowest container, every other line on the high one.
    public static let tryArea: MaterialRole = .surfaceContainerLowest
    public static let tryAreaStripe: MaterialRole = .surfaceContainerHigh
    public static let tryAreaCorner: MaterialCorner = .large

    /// The cursor ring's preview, pinned at the foot of its page: a card on the low container, extra large corners, holding the ring's own dark
    /// canvas (that canvas is the ring's look, an overlay Perch draws, so it is not restyled).
    public static let ringDock: MaterialRole = .surfaceContainerLow
    public static let ringDockCorner: MaterialCorner = .extraLarge
}

/// Moving the keyboard focus through the haptic pattern grid: the patterns sit in groups (one per category), each group laid out in rows of
/// `columns`. Left and Right go to the previous and next pattern (on into the next group), Up and Down to the same column of the row above or
/// below (into the last or first row of the next group, the nearest column there), Home and End to the first and last. It never wraps.
public enum HapticGridNavigation {
    public enum Move: Sendable { case left, right, up, down, home, end }

    /// The flat index (over all groups, in order) the focus moves to from `index`. `groups` are the group sizes.
    public static func move(_ move: Move, from index: Int, groups: [Int], columns: Int) -> Int {
        let total = groups.reduce(0, +)
        guard total > 0 else { return 0 }
        let i = min(max(index, 0), total - 1)
        let cols = max(columns, 1)
        switch move {
        case .left: return max(i - 1, 0)
        case .right: return min(i + 1, total - 1)
        case .home: return 0
        case .end: return total - 1
        case .up, .down:
            // Which group and where in it.
            var start = 0, group = 0
            while group < groups.count, i >= start + groups[group] { start += groups[group]; group += 1 }
            let local = i - start, row = local / cols, column = local % cols
            let rows = (groups[group] + cols - 1) / cols
            if move == .up {
                if row > 0 { return start + (row - 1) * cols + column }
                var g = group - 1, s = start
                while g >= 0, groups[g] == 0 { g -= 1 }
                guard g >= 0 else { return i }
                s = groups[..<g].reduce(0, +)
                let lastRow = (groups[g] - 1) / cols
                return s + min(lastRow * cols + column, groups[g] - 1)
            } else {
                if row < rows - 1 { return start + min((row + 1) * cols + column, groups[group] - 1) }
                var g = group + 1
                while g < groups.count, groups[g] == 0 { g += 1 }
                guard g < groups.count else { return i }
                let s = groups[..<g].reduce(0, +)
                return s + min(column, groups[g] - 1)
            }
        }
    }

    /// How many cards fit in a row `width` points wide, cards at least `minimum` wide with `spacing` between (what an adaptive grid lays out).
    public static func columns(width: CGFloat, minimum: CGFloat, spacing: CGFloat) -> Int {
        max(1, Int((width + spacing) / (minimum + spacing)))
    }
}

/// Every pairing the pointer pages draw, for the contrast tests.
public enum PointerContrastPairs {
    public struct Pair: Sendable {
        public let text: MaterialRole
        public let container: MaterialRole
        public let layer: MaterialRole?
    }

    public static var text: [Pair] {
        var pairs: [Pair] = TrackpadStatusTone.allCases.map { Pair(text: $0.content, container: $0.container, layer: nil) }
        for selected in [false, true] {
            let card = selected ? PointerMaterialMetrics.hapticCardSelected : PointerMaterialMetrics.hapticCard
            pairs += [Pair(text: PointerMaterialMetrics.hapticCardText(selected: selected), container: card, layer: .onSurface),
                      Pair(text: PointerMaterialMetrics.hapticCardQuiet(selected: selected), container: card, layer: .onSurface)]
        }
        // The try area's lines on both of its stripes, the gauge's words on a list item, the gesture list on the stage.
        for stripe in [PointerMaterialMetrics.tryArea, PointerMaterialMetrics.tryAreaStripe] {
            pairs += [Pair(text: .onSurface, container: stripe, layer: nil), Pair(text: .onSurfaceVariant, container: stripe, layer: nil)]
        }
        pairs += [Pair(text: .onSurface, container: PointerMaterialMetrics.ringDock, layer: nil),
                  Pair(text: .onSurfaceVariant, container: PointerMaterialMetrics.ringDock, layer: nil),
                  // The chosen gesture's name under the pad sits in a pill of its own (the stage's wash is primary container at its centre, where
                  // on-surface text would fall under 4.5 : 1 at high contrast, so no text is drawn on the wash itself), and the stage's own words.
                  Pair(text: .onSurface, container: PointerMaterialMetrics.gestureNamePill, layer: nil),
                  Pair(text: .onSurface, container: DeviceMaterialMetrics.stage, layer: nil),
                  Pair(text: .onSurfaceVariant, container: DeviceMaterialMetrics.stage, layer: nil)]
        return pairs
    }

    /// Marks at 3 : 1: the pad's edge and markers on its face, a finger dot and the gauge bar on their containers, the waveform's bars on a card.
    public static var marks: [(MaterialRole, MaterialRole)] {
        var marks: [(MaterialRole, MaterialRole)] = [
            (PointerMaterialMetrics.padEdge, DeviceMaterialMetrics.stage),
            (PointerMaterialMetrics.padMarker, PointerMaterialMetrics.padFace),
            (PointerMaterialMetrics.fingerOn, MaterialListTier.standard.role),
            (PointerMaterialMetrics.gaugeBar, PointerMaterialMetrics.gaugeTrack),
            (PointerMaterialMetrics.gaugeBar, MaterialListTier.standard.role),
            (PointerMaterialMetrics.waveformPlayhead, PointerMaterialMetrics.hapticCard),
        ]
        for selected in [false, true] {
            let card = selected ? PointerMaterialMetrics.hapticCardSelected : PointerMaterialMetrics.hapticCard
            marks.append((PointerMaterialMetrics.waveformPlayed(selected: selected), card))
            marks.append((PointerMaterialMetrics.waveformPending(selected: selected), card))
        }
        return marks
    }
}
