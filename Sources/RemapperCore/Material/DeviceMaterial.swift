import Foundation

// The device pages in Material 3 Expressive (Task 13, part 1): the Buttons page's stage, control badges and pins over the mouse, the control list,
// the device cards on Your devices, and the settings rows the device pages share. Everything here is a role or a Perch's-own value, so the views
// stay `.material(role)` only and every text pairing can be checked in tests (DeviceMaterialTests).

/// The number or symbol that names a control: in the control list, at the top of its detail, and as its pin over the mouse.
public enum ControlBadgeTone: CaseIterable, Sendable {
    /// Still its default (or inherited).
    case standard
    /// Changed from its default: the strong colour, so a changed mouse reads at a glance.
    case changed
    /// The chosen control's pin over the picture (only pins use it): the strongest, and drawn larger.
    case selected

    public var container: MaterialRole {
        switch self {
        case .standard: return .surfaceContainerHighest
        case .changed: return .primaryContainer
        case .selected: return .primary
        }
    }
    public var content: MaterialRole {
        switch self {
        case .standard: return .onSurface
        case .changed: return .onPrimaryContainer
        case .selected: return .onPrimary
        }
    }
}

public enum DeviceMaterialMetrics {
    /// The stage the mouse stands on: the low container, in a large rounded card. Perch's own: extra large corners (28), as Home's cards.
    public static let stage: MaterialRole = .surfaceContainerLow
    public static let stageCorner: MaterialCorner = .extraLarge
    /// A pin's ring, so it stands off any photo (dark or light): the surface colour, 2 points. Perch's own.
    public static let pinRing: MaterialRole = .surface
    public static let pinRingWidth: CGFloat = 2
    /// The chosen pin grows by this much (Perch's own; with Reduce Motion it still grows, without the spring).
    public static let selectedPinScale: CGFloat = 1.18
    /// The called-out line from a pin to its real spot, and the dot at the spot.
    public static let calloutLine: MaterialRole = .onSurface

    /// The "3 changed" / "All default" chip over the control list.
    public static let changedChip: (container: MaterialRole, label: MaterialRole) = (.primaryContainer, .onPrimaryContainer)
    public static let defaultChip: (container: MaterialRole, label: MaterialRole) = (.surfaceContainerHighest, .onSurfaceVariant)

    /// A warning written inside a list item (a rate the mouse refused, a macro that is missing): the error colour, with its symbol and words.
    public static let warningText: MaterialRole = .error
    /// The connected dot on a device card and in the page header; not connected is the outline colour (the words always say which).
    public static let connectedDot: MaterialRole = .primary
    public static let awayDot: MaterialRole = .outline
    public static let lowBattery: MaterialRole = .error

    /// A device card on Your devices: the standard list tier, extra large corners, the picture on a lower tier. Perch's own.
    public static let cardTier: MaterialListTier = .standard
    public static let cardCorner: MaterialCorner = .extraLarge
    public static let cardHoverOutline: MaterialRole = .primary
}

/// Every text pairing the device pages draw, for the contrast tests.
public enum DeviceContrastPairs {
    public struct Pair: Sendable {
        public let text: MaterialRole
        public let container: MaterialRole
        public let layer: MaterialRole?
    }

    public static var text: [Pair] {
        var pairs: [Pair] = []
        for tone in ControlBadgeTone.allCases { pairs.append(Pair(text: tone.content, container: tone.container, layer: nil)) }
        let chips = [DeviceMaterialMetrics.changedChip, DeviceMaterialMetrics.defaultChip]
        pairs += chips.map { Pair(text: $0.label, container: $0.container, layer: nil) }
        // List items on every tier the pages use, and the selected item, with the hover/press wash.
        for tier in [MaterialListTier.low, .standard, .high] {
            pairs += [Pair(text: .onSurface, container: tier.role, layer: .onSurface), Pair(text: .onSurfaceVariant, container: tier.role, layer: .onSurface),
                      Pair(text: DeviceMaterialMetrics.warningText, container: tier.role, layer: nil)]
        }
        pairs += [Pair(text: .onSecondaryContainer, container: .secondaryContainer, layer: .onSurface),
                  // Section titles, footers and the page header on the page itself, and on the stage.
                  Pair(text: .onSurfaceVariant, container: .surface, layer: nil), Pair(text: .onSurface, container: .surface, layer: nil),
                  Pair(text: .onSurface, container: DeviceMaterialMetrics.stage, layer: nil), Pair(text: .onSurfaceVariant, container: DeviceMaterialMetrics.stage, layer: nil),
                  Pair(text: DeviceMaterialMetrics.lowBattery, container: DeviceMaterialMetrics.cardTier.role, layer: nil),
                  Pair(text: DeviceMaterialMetrics.warningText, container: .surface, layer: nil)]
        return pairs
    }

    /// Marks at 3 : 1: the pins' rings against their own fill, the dots, the selected pin against the standard ones' fill.
    public static let marks: [(MaterialRole, MaterialRole)] = [
        (DeviceMaterialMetrics.connectedDot, DeviceMaterialMetrics.cardTier.role),
        (DeviceMaterialMetrics.awayDot, DeviceMaterialMetrics.cardTier.role),
        (DeviceMaterialMetrics.connectedDot, DeviceMaterialMetrics.stage),
        (DeviceMaterialMetrics.calloutLine, DeviceMaterialMetrics.stage),
        (DeviceMaterialMetrics.cardHoverOutline, DeviceMaterialMetrics.cardTier.role),
        (ControlBadgeTone.selected.container, ControlBadgeTone.standard.container),
    ]
}
