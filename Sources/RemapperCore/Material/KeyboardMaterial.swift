import Foundation

// The keyboard pages in Material 3 Expressive (Task 15a): Keys, Keyboard Settings, Advanced, Combos & More, Lighting & Settings, Macros and the two key
// testers. They are settings pages: segmented sections on the surface tiers, on-surface words. The keyboard's picture and its key caps keep their own look
// (a drawing of the real board); only the card around it is Material. Colour goes to a state worth a look (the lock while it is being opened, a half that
// is low, a key that chattered) and to each page's one filled action. Everything here is a role or a value of Perch's own, checked in KeyboardMaterialTests.

/// The lock button of a Vial keyboard: ONE control whose words and action follow the lock, so keyboard focus stays on it when the lock changes under it
/// (Unlock, then Cancel while the keys are held, then Lock once it is open).
public struct VialLockButton: Equatable, Sendable {
    public enum Action: Equatable, Sendable { case unlock, cancel, lock }
    public let title: String
    public let action: Action
    public let isEnabled: Bool

    public init(title: String, action: Action, isEnabled: Bool) { self.title = title; self.action = action; self.isEnabled = isEnabled }

    /// An unlock under way can always be cancelled; Unlock waits until the keyboard has said whether it is locked.
    public static func make(lockRead: Bool, unlocked: Bool, busy: Bool) -> VialLockButton {
        if busy { return VialLockButton(title: "Cancel", action: .cancel, isEnabled: true) }
        if unlocked { return VialLockButton(title: "Lock", action: .lock, isEnabled: true) }
        return VialLockButton(title: "Unlock", action: .unlock, isEnabled: lockRead)
    }
}

/// What the lock looks like: calm while it is simply locked or being asked about (that is how a Vial keyboard is), the good tone once open, the working
/// tone while the keys are held, the problem tone when the unlock failed. The words always say it too.
public enum VialLockTone {
    public static func tone(lockRead: Bool, unlocked: Bool, busy: Bool, failed: Bool) -> SystemStatusTone {
        if failed { return .problem }
        if busy { return .info }
        if lockRead && unlocked { return .good }
        return .quiet
    }

    public static func words(lockRead: Bool, unlocked: Bool) -> String {
        guard lockRead else { return "Checking whether it is locked" }
        return unlocked ? "Unlocked" : "Locked"
    }

    public static func symbol(lockRead: Bool, unlocked: Bool) -> String {
        guard lockRead else { return "questionmark.circle" }
        return unlocked ? "lock.open" : "lock"
    }
}

/// The layer chooser: up to eight layers are one connected button group (one Tab stop, the arrows move); more are rows of eight, each its own group.
public enum KeyboardLayerChoice {
    public static let perRow = 8

    public static func rows(layers: Int, per: Int = perRow) -> [[Int]] {
        guard layers > 0, per > 0 else { return [] }
        return stride(from: 0, to: layers, by: per).map { Array($0..<min($0 + per, layers)) }
    }

    /// A layer's name on its button: "Layer 2", or "Layer 2 · Windows" for a Keychron's systems, with a dot on the one the keyboard is using now.
    public static func title(_ layer: Int, name: String?, live: Int?) -> String {
        "Layer \(layer)" + (name.map { " · \($0)" } ?? "") + (layer == live ? " ●" : "")
    }

    /// The same for VoiceOver, which reads the dot as nothing.
    public static func spoken(_ layer: Int, name: String?, live: Int?) -> String {
        "Layer \(layer)" + (name.map { ", \($0)" } ?? "") + (layer == live ? ", in use now" : "")
    }
}

/// A keyboard macro in a few words. Typed text is never shown in the list: it may be a password.
public enum KeyboardMacroText {
    public static func summary(_ steps: [MacroAction]) -> String {
        if steps.isEmpty { return "Empty" }
        if steps.count == 1, case .text(let s) = steps[0] { return "Types \(s.count) character\(s.count == 1 ? "" : "s")" }
        return "\(steps.count) steps"
    }

    /// How many keys hold the macro, when any do.
    public static func keys(_ count: Int) -> String? { count > 0 ? "\(count) key\(count == 1 ? "" : "s")" : nil }
}

/// One half's battery: a low one (15 percent or less, the old red rule) asks for a look.
public enum KeyboardBatteryTone {
    public static func tone(percent: Int) -> SystemStatusTone { percent <= 15 ? .attention : .quiet }

    public static func symbol(percent: Int) -> String {
        switch percent {
        case 88...: return "battery.100percent"
        case 63...: return "battery.75percent"
        case 38...: return "battery.50percent"
        case 13...: return "battery.25percent"
        default: return "battery.0percent"
        }
    }
}

public enum KeyboardPagesMetrics {
    /// The card the keyboard's picture sits on: the standard tier (what `perchCardSurface` draws), large corners.
    public static let canvasTier: MaterialListTier = .standard
    /// The ring round the chosen key: the accent, a mark held to 3 : 1 on the card.
    public static let selectedKeyRing: MaterialRole = PerchRoles.accent
    /// A chosen macro slot, combo slot or snapshot row: the secondary container (the list's selected state).
    public static let selectedRow: MaterialRole = .secondaryContainer
    public static let selectedRowText: MaterialRole = .onSecondaryContainer
    /// The key tester's figures: the big number role on the low tier.
    public static let statTier: MaterialListTier = .low
}

/// Every text pairing the keyboard pages draw, for the contrast tests.
public enum KeyboardContrastPairs {
    public struct Pair: Sendable {
        public let text: MaterialRole
        public let container: MaterialRole
        public let layer: MaterialRole?
    }

    public static var text: [Pair] {
        var pairs: [Pair] = []
        // The lock and battery chips, and the status cards (not connected, reading, a problem).
        for tone in SystemStatusTone.allCases { pairs.append(Pair(text: tone.content, container: tone.container, layer: nil)) }
        // Items on every tier the pages use, with the hover and press wash (list items that are buttons), and their warning words.
        for tier in MaterialListTier.allCases {
            pairs += [Pair(text: .onSurface, container: tier.role, layer: .onSurface), Pair(text: .onSurfaceVariant, container: tier.role, layer: .onSurface),
                      Pair(text: DeviceMaterialMetrics.warningText, container: tier.role, layer: nil)]
        }
        pairs += [
            // A chosen slot with its wash.
            Pair(text: KeyboardPagesMetrics.selectedRowText, container: KeyboardPagesMetrics.selectedRow, layer: .onSurface),
            // The page's own words (a section's footer, the empty state) on the window.
            Pair(text: .onSurface, container: .surface, layer: nil), Pair(text: .onSurfaceVariant, container: .surface, layer: nil),
            Pair(text: DeviceMaterialMetrics.warningText, container: .surface, layer: nil),
        ]
        return pairs
    }

    /// Marks at 3 : 1: the chosen key's ring on the picture's card.
    public static let marks: [(MaterialRole, MaterialRole)] = [
        (KeyboardPagesMetrics.selectedKeyRing, KeyboardPagesMetrics.canvasTier.role),
    ]
}
