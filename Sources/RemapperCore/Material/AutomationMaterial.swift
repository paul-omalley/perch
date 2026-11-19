import Foundation

// The app's own pages in Material 3 Expressive (Task 15b): Automation, Backup & Sync, Perch Settings, Macros, Typing Test and the Welcome window. What
// a typed number becomes when it is committed, what the Backup & Sync page says about where it stands, and the roles the pages draw with, every pair of
// them listed for the contrast tests (`AutomationMaterialTests`). The roles are the Material scheme's own (Task 1); no new token value is made up here.

// MARK: - A number typed into a field

/// A number typed into a field (a macro's repeat count, a pause, a wait, a scroll) is kept exactly as typed while it is being typed, and read only when
/// it is committed: on Return, or when keyboard focus leaves the field. Never clamped or reformatted per keystroke (typing "5" into a field whose least
/// is 10 must not turn into 10 before the "0" arrives).
public enum TypedNumber {
    /// The value `text` commits to: the digits before any decimal point (and a leading minus when the range has negatives) read as one number and
    /// clamped to `range`. Nothing readable puts back `current`. Separators and words around the number ("1,500", "250 ms") do not stop it being read.
    public static func commit(_ text: String, range: ClosedRange<Int>, current: Int) -> Int {
        read(text, range: range) ?? current
    }

    /// The value `text` reads as, clamped to `range`, or nil when nothing in it is readable (so the caller puts back what there was).
    public static func read(_ text: String, range: ClosedRange<Int>) -> Int? {
        // Only the whole part is read: a decimal point ends the number ("1.5" is 1, never 15; ".5" has nothing to read). A comma is a thousands
        // separator ("1,500").
        let trimmed = String(text.trimmingCharacters(in: .whitespaces).prefix { $0 != "." })
        let negative = range.lowerBound < 0 && (trimmed.first == "-" || trimmed.first == "\u{2212}")
        let digits = trimmed.filter(\.isASCII).filter(\.isNumber)
        guard !digits.isEmpty, let magnitude = Int(digits.prefix(12)) else { return nil }
        let value = negative ? -magnitude : magnitude
        return min(max(value, range.lowerBound), range.upperBound)
    }
}

// MARK: - Backup & Sync: where it stands

/// What the Backup & Sync page's summary says: a headline, a line under it, a chip, and whether the card asks for a look. Calm unless sync needs the
/// person (a failure is the problem tone; a choice or a conflict is the attention tone). Highlight (the primary container, a saturated lime in Vivid light)
/// is never used for it.
public enum BackupSyncSummary {
    /// Where sync stands, as plain values (the app's `SyncStatus` with the words it already worked out).
    public enum State: Equatable, Sendable {
        case off(lastBackupAgo: String?)
        case idle
        case syncing
        case upToDate(ago: String, detail: String?)
        case failed(String)
        case needsChoice
        case conflicts
    }

    /// The question a chip opens, when sync is waiting for one.
    public enum Opens: Equatable, Sendable { case firstSync, conflicts }

    public struct Shown: Equatable, Sendable {
        public var headline: String
        public var subline: String
        public var chip: String
        public var chipTone: SystemStatusTone
        /// The card's tone when it asks for a look; nil for the calm summary.
        public var cardTone: SystemStatusTone?
        /// The chip is a button that opens this question.
        public var chipOpens: Opens?
    }

    public static func shown(_ state: State) -> Shown {
        switch state {
        case .off(let ago):
            return Shown(headline: ago.map { "Backed up \($0)" } ?? "No backup yet",
                         subline: "Back up to a file whenever you like, and turn on sync to keep your Macs matching.", chip: "Sync off", chipTone: .quiet)
        case .idle:
            return Shown(headline: "Ready to sync", subline: "Sync is on. The first round runs in a moment.", chip: "Ready", chipTone: .info)
        case .syncing:
            return Shown(headline: "Syncing…", subline: "Reading the synced copy before sending anything.", chip: "Syncing", chipTone: .info)
        case .upToDate(let ago, let detail):
            return Shown(headline: "Synced \(ago)", subline: detail ?? "This Mac matches the synced copy.", chip: "Up to date", chipTone: .good)
        case .failed(let message):
            return Shown(headline: "Sync needs attention", subline: message, chip: "Problem", chipTone: .problem, cardTone: .problem)
        case .needsChoice:
            return Shown(headline: "Choose which copy to keep", subline: "A synced copy already exists. Nothing has been changed on either side.",
                         chip: "Choose", chipTone: .attention, cardTone: .attention, chipOpens: .firstSync)
        case .conflicts:
            return Shown(headline: "Two Macs changed the same thing", subline: "Pick which version to keep for each. Nothing has been sent.",
                         chip: "Review", chipTone: .attention, cardTone: .attention, chipOpens: .conflicts)
        }
    }
}

// MARK: - Roles

/// The roles the pages draw with beyond the list tiers and status tones every Material page uses.
public enum AutomationPagesMetrics {
    /// A command that needs the tool or a Stream Deck (not a link): the attention tone, in words ("Guarded").
    public static let guardedTone: SystemStatusTone = .attention
    /// The macro being edited, in the list of macros.
    public static let selectedMacro: MaterialRole = .secondaryContainer
    public static let selectedMacroText: MaterialRole = .onSecondaryContainer

    // The typing test (the text and the on-screen keyboard keep their own drawing; these are its colours).
    /// The card the text is drawn on.
    public static let typingCard: MaterialListTier = .standard
    /// A character typed right, one typed wrong, one not typed yet.
    public static let correctText: MaterialRole = .onSurface
    public static let wrongText: MaterialRole = .error
    public static let untypedText: MaterialRole = .onSurfaceVariant
    /// The character the caret is on: a quiet tonal highlight, with its own text colour.
    public static let caret: MaterialRole = .tertiaryContainer
    public static let caretText: MaterialRole = .onTertiaryContainer
    /// A key cap at rest, the next key to press (the one lit thing), and a key that was missed (with its count beside it).
    public static let keyCap: MaterialRole = .surfaceContainerHighest
    public static let keyCapText: MaterialRole = .onSurface
    public static let nextKey: MaterialRole = .primary
    public static let nextKeyText: MaterialRole = .onPrimary
    public static let missedKey: MaterialRole = .errorContainer
    public static let missedKeyText: MaterialRole = .onErrorContainer

    // Choice cards (Perch Settings: the menu bar pictures, the colours, the fonts). The chosen card is the secondary container; everything drawn on it
    // (its words, its supporting line, a picture's icon) is its on colour, never the plain surface's (review fix: the old supporting colour and icon
    // vanished on it with Increase Contrast).
    public static let chosenCard: MaterialRole = .secondaryContainer
    public static let chosenCardText: MaterialRole = .onSecondaryContainer
    public static let chosenCardSupporting: MaterialRole = .onSecondaryContainer
    public static let chosenCardMark: MaterialRole = .onSecondaryContainer
    /// A card that is not chosen (a font) and a picture's well (a menu bar picture), with their words and icons.
    public static let card: MaterialRole = .surfaceContainerHigh
    public static let well: MaterialRole = .surfaceContainerHighest
    public static let cardText: MaterialRole = .onSurface
    public static let cardSupporting: MaterialRole = .onSurfaceVariant
    /// A picture card's caption, under its well on the list item's own tier (not on the well): chosen, and not.
    public static let captionChosen: MaterialRole = .onSurface
    public static let caption: MaterialRole = .onSurfaceVariant

    // Permissions (Perch Settings and the Welcome window).
    /// The symbol beside a permission that is granted, and one that is missing (marks: the words beside them say it).
    public static let grantedMark: MaterialRole = .primary
    public static let missingMark: MaterialRole = .error
    /// The Welcome window's own surface (it is a window of its own, not the settings shell).
    public static let welcomeWindow: MaterialRole = .surface
}

/// Every pair of roles the pages draw, for the contrast tests.
public enum AutomationContrastPairs {
    public struct Pair: Sendable {
        public let text: MaterialRole
        public let container: MaterialRole
        public let layer: MaterialRole?
    }

    public static var text: [Pair] {
        var pairs: [Pair] = []
        // Status chips and cards (Backup & Sync's summary, a command's "Guarded" tag, a permission's state, a test result).
        for tone in SystemStatusTone.allCases { pairs.append(Pair(text: tone.content, container: tone.container, layer: nil)) }
        // Items on every tier, with the hover and press wash (items that are buttons), and their warning words; the code examples are on-surface text.
        for tier in MaterialListTier.allCases {
            pairs += [Pair(text: .onSurface, container: tier.role, layer: .onSurface), Pair(text: .onSurfaceVariant, container: tier.role, layer: .onSurface),
                      Pair(text: DeviceMaterialMetrics.warningText, container: tier.role, layer: nil)]
        }
        let m = AutomationPagesMetrics.self
        pairs += [
            // The chosen macro, with its wash.
            Pair(text: m.selectedMacroText, container: m.selectedMacro, layer: .onSurface),
            // The typing test's text on its card, and the caret.
            Pair(text: m.correctText, container: m.typingCard.role, layer: nil), Pair(text: m.wrongText, container: m.typingCard.role, layer: nil),
            Pair(text: m.untypedText, container: m.typingCard.role, layer: nil), Pair(text: m.caretText, container: m.caret, layer: nil),
            // The key caps: at rest, the next one, and a missed one (also the missed keys' pills under a result).
            Pair(text: m.keyCapText, container: m.keyCap, layer: nil), Pair(text: m.nextKeyText, container: m.nextKey, layer: nil),
            Pair(text: m.missedKeyText, container: m.missedKey, layer: nil),
            // The pages' own words on the window, and the Welcome window's.
            Pair(text: .onSurface, container: .surface, layer: nil), Pair(text: .onSurfaceVariant, container: .surface, layer: nil),
            Pair(text: DeviceMaterialMetrics.warningText, container: .surface, layer: nil),
            Pair(text: .onSurface, container: m.welcomeWindow, layer: nil), Pair(text: .onSurfaceVariant, container: m.welcomeWindow, layer: nil),
            Pair(text: m.guardedTone.content, container: m.guardedTone.container, layer: nil),
            // The choice cards: the chosen card's words and supporting line, and the others' on their tiers.
            Pair(text: m.chosenCardText, container: m.chosenCard, layer: nil), Pair(text: m.chosenCardSupporting, container: m.chosenCard, layer: nil),
            Pair(text: m.cardText, container: m.card, layer: nil), Pair(text: m.cardSupporting, container: m.card, layer: nil),
            Pair(text: m.cardText, container: m.well, layer: nil), Pair(text: m.cardSupporting, container: m.well, layer: nil),
        ]
        // A picture card's caption on every list tier, chosen and not.
        for tier in MaterialListTier.allCases { pairs += [Pair(text: m.captionChosen, container: tier.role, layer: nil), Pair(text: m.caption, container: tier.role, layer: nil)] }
        return pairs
    }

    /// Marks at 3 : 1: a permission's granted and missing symbols on each tier, and the next key on the typing card.
    public static var marks: [(MaterialRole, MaterialRole)] {
        let m = AutomationPagesMetrics.self
        var marks: [(MaterialRole, MaterialRole)] = []
        for tier in MaterialListTier.allCases { marks += [(m.grantedMark, tier.role), (m.missingMark, tier.role)] }
        marks.append((m.nextKey, m.typingCard.role))
        // A menu bar picture's icon in its well, chosen and not.
        marks += [(m.chosenCardMark, m.chosenCard), (m.cardText, m.well)]
        return marks
    }
}
