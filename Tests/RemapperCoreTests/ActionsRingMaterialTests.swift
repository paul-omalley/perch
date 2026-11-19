import Foundation
import Testing
@testable import RemapperCore

@Suite struct ActionsRingMaterialTests {
    /// Every pair the ring's overlay draws, for every seed, Vivid and Soft, light and dark, standard, medium and high contrast: text 4.5 : 1, marks
    /// 3 : 1. The marks sit on the translucent disc, so they are checked on the disc laid over white and over black (whatever is behind the ring).
    @Test func ringPairsMeetContrast() {
        var checked = 0
        for seed in ColourSeed.allCases {
            for variant in MaterialVariant.allCases {
                for dark in [false, true] {
                    for contrast in [MaterialContrast.standard, .medium, .high] {
                        let s = MaterialScheme.make(seed: seed.seedColour(systemAccent: nil), dark: dark, contrast: contrast, variant: variant)
                        let look = "\(seed) \(variant) \(dark ? "dark" : "light") \(contrast)"
                        for pair in ActionsRingContrastPairs.all(s) {
                            #expect(Contrast.ratio(pair.foreground, on: pair.background) >= pair.minimum, "\(pair.name), \(look)")
                            checked += 1
                        }
                    }
                }
            }
        }
        #expect(checked > 0)
    }

    /// The pairs are the real ones: both bubble states' words at 4.5, and the marks on the disc at 3.
    @Test func thePairsCoverTheWordsAndTheMarks() {
        let s = MaterialScheme.make(seed: ColourSeed.perchGreen.seedColour(systemAccent: nil), dark: false, contrast: .standard)
        let pairs = ActionsRingContrastPairs.all(s)
        #expect(pairs.filter { $0.minimum == Contrast.minimumText }.count == 2)
        #expect(pairs.filter { $0.minimum == 3 }.count >= 4)
        #expect(pairs.contains { $0.name.contains("highlight") })
        #expect(pairs.contains { $0.name.contains("centre") })
    }

    @Test func labelNeverBelowTwelve() {
        #expect(ActionsRingMaterial.labelSize >= 12)
        #expect(ActionsRingMaterial.labelLines == 2)
        #expect(ActionsRingMaterial.bubbleDiameter >= 64)
    }

    @Test func theBubbleRolesAreTheBriefs() {
        #expect(ActionsRingMaterial.bubble(highlighted: false) == (container: .surfaceContainerHigh, content: .onSurface))
        #expect(ActionsRingMaterial.bubble(highlighted: true) == (container: .primaryContainer, content: .onPrimaryContainer))
        #expect(ActionsRingMaterial.ring == .outlineVariant)
    }

    /// The disc reaches no further from the centre than the room the geometry keeps clear, so a ring moved in from a corner is drawn whole.
    @Test func theDiscFitsInsideTheClearance() {
        let g = ActionsRingGeometry(slotCount: 8)
        #expect(ActionsRingMaterial.discRadius(g) <= g.radius + ActionsRingGeometry.bubbleClearance)
        #expect(ActionsRingMaterial.discRadius(g) >= g.radius + ActionsRingMaterial.bubbleDiameter / 2)
    }

    // MARK: Words

    private func summary(_ row: ButtonRow) -> String { "summary of \(row.actionID)" }

    /// The ring is on screen, so on a screen share or a recording: typed text, a shell command and what is opened are never drawn, only the kind.
    @Test func privateSlotsShowOnlyTheirKind() {
        let typed = ActionsRingSlotWords.words(for: ActionSpec(.typeText, target: "hunter2"), summary: summary)
        let shell = ActionsRingSlotWords.words(for: ActionSpec(.shell, target: "rm -rf ~/secret"), summary: summary)
        let open = ActionsRingSlotWords.words(for: ActionSpec(.launch, target: "/Users/me/Private.pdf"), summary: summary)
        #expect(typed == "Type text")
        #expect(shell == "Run script")      // "command" is wider than a 64 point bubble at 12 points
        #expect(open == "Open item")
        for words in [typed, shell, open] { #expect(!words.contains("hunter2") && !words.contains("rm") && !words.contains("Private")) }
    }

    /// A catalogue action that happens to be a launch (Open Finder) keeps its own name: it is the catalogue's, not the person's.
    @Test func catalogueActionsKeepTheirSummary() {
        let finder = ActionCatalog.entry("openFinder")!.spec!
        #expect(ActionsRingSlotWords.words(for: finder, summary: summary) == "summary of openFinder")
        let copy = ActionCatalog.entry("copy")!.spec!
        #expect(ActionsRingSlotWords.words(for: copy, summary: summary) == "summary of copy")
        #expect(ActionsRingSlotWords.words(for: ActionSpec(.none), summary: summary) == ActionsRingSlotWords.empty)
    }

    // MARK: The app's overlay (source rules: the app target cannot be imported here)

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("Sources/TrackballRemapper").appendingPathComponent(path), encoding: .utf8)
    }

    /// The overlay draws roles only, leaves no timer running, never makes itself key or active, and the app shows and hides it from the engine.
    @Test func theOverlayDrawsRolesOnlyAndIsWiredToTheEngine() throws {
        let overlay = try source("Overlay/ActionsRingOverlay.swift")
        for banned in ["Timer", "asyncAfter", "Color(", "NSColor", "makeKey", "activate(", "accessibilityFocused"] {
            #expect(!overlay.contains(banned), "the overlay uses \(banned)")
        }
        #expect(overlay.contains("OverlayWindow(screen:"))
        #expect(overlay.contains(".announcementRequested"))
        #expect(overlay.contains("ActionsRingSlotWords.words"))
        let app = try source("AppDelegate.swift")
        #expect(app.contains("engine.onRingChanged = {"))
        #expect(app.contains("ringOverlay.update(session)"))
        #expect(app.contains("ringOverlay.hide()"))
    }
}
