import Foundation

// The Actions Ring overlay in Material (Task 18): a translucent disc at the press, a bubble per slot with the slot's words, the highlighted bubble on
// the primary container with a primary outline, a short primary line from the centre towards it, and a centre dot. Everything here is a role or a
// Perch's-own value, so the overlay draws `.material(role)` only and every pairing is checked in tests (ActionsRingMaterialTests).

public enum ActionsRingMaterial {
    /// A bubble's container and the words on it: the quiet high container at rest, the primary container while highlighted.
    public static func bubble(highlighted: Bool) -> (container: MaterialRole, content: MaterialRole) {
        highlighted ? (.primaryContainer, .onPrimaryContainer) : (.surfaceContainerHigh, .onSurface)
    }

    /// The faint circle the bubbles sit on. Decorative only (the bubbles and their words carry the meaning), so it is not held to 3 : 1.
    public static let ring: MaterialRole = .outlineVariant
    /// Perch's own: big enough for two lines of 12 point words.
    public static let bubbleDiameter: Double = 64
    /// The slot's words: 12 points, at most two lines, then truncated.
    public static let labelSize: Double = 12
    public static let labelLines = 2

    /// The disc behind the bubbles: the surface, mostly opaque, so the marks on it read over anything on the screen behind.
    public static let scrim: MaterialRole = .surface
    public static let scrimOpacity: Double = 0.9
    /// How far the disc reaches past a bubble's edge.
    public static let discMargin: Double = 8

    /// The highlighted bubble's outline and the line from the centre towards it: the highlight never rests on a container colour alone.
    public static let highlightMark: MaterialRole = .primary
    public static let highlightOutlineWidth: Double = 3
    /// The press point, drawn at the centre of the ring.
    public static let centreDot: MaterialRole = .onSurfaceVariant
    public static let centreDotDiameter: Double = 10

    /// The disc's radius for a ring: the bubbles' outer edge and the margin. It stays inside the room `ActionsRingGeometry.centre` keeps clear.
    public static func discRadius(_ geometry: ActionsRingGeometry) -> Double {
        geometry.radius + bubbleDiameter / 2 + discMargin
    }
}

/// Every colour pairing the ring draws, resolved in a scheme. The marks sit on the translucent disc, so each is listed on the disc laid over white
/// and over black: whatever is on the screen behind the ring falls between the two.
public enum ActionsRingContrastPairs {
    public static func all(_ scheme: MaterialScheme) -> [(name: String, foreground: DesignColour, background: DesignColour, minimum: Double)] {
        var pairs: [(name: String, foreground: DesignColour, background: DesignColour, minimum: Double)] = []
        for highlighted in [false, true] {
            let b = ActionsRingMaterial.bubble(highlighted: highlighted)
            pairs.append(("\(b.content) words on the \(highlighted ? "highlighted " : "")bubble (\(b.container))", scheme[b.content], scheme[b.container], Contrast.minimumText))
        }
        let behind: [(String, DesignColour)] = [("white", DesignColour(r: 1, g: 1, b: 1)), ("black", DesignColour(r: 0, g: 0, b: 0))]
        for (name, backdrop) in behind {
            let disc = MaterialStateLayer.layered(scheme[ActionsRingMaterial.scrim], over: backdrop, opacity: ActionsRingMaterial.scrimOpacity)
            pairs.append(("highlight outline and line on the disc over \(name)", scheme[ActionsRingMaterial.highlightMark], disc, 3))
            pairs.append(("centre dot on the disc over \(name)", scheme[ActionsRingMaterial.centreDot], disc, 3))
        }
        return pairs
    }
}

/// The words a slot's bubble shows (and VoiceOver announces). The ring is on screen, so it is in a screen share or a recording: for an action whose
/// detail is the person's own (the text it types, the command it runs, what it opens) only the kind is shown.
public enum ActionsRingSlotWords {
    public static let empty = "Empty"

    /// `summary` is the row's own summary (the Buttons page's words, which live in the app).
    public static func words(for action: ActionSpec, summary: (ButtonRow) -> String) -> String {
        guard action.kind != .none else { return empty }
        let row = ButtonRow(action: action)
        switch row.actionID {
        case ActionCatalog.typeText: return "Type text"
        case ActionCatalog.shell: return "Run script"
        case ActionCatalog.launch: return "Open item"
        case ActionCatalog.none, ActionCatalog.disable: return empty
        default: return summary(row)
        }
    }
}
