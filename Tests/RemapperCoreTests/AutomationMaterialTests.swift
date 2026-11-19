import Testing
@testable import RemapperCore

/// The app's own pages in Material (Task 15b: Automation, Backup & Sync, Perch Settings, Macros, Typing Test and the Welcome window): a typed number read
/// only when it is committed, what the Backup & Sync page says about where it stands, and every pairing the pages draw.
@Suite struct AutomationMaterialTests {
    @Test func aTypedNumberIsReadOnlyWhenItIsCommittedAndThenClamped() {
        #expect(TypedNumber.commit("507", range: 10...5000, current: 100) == 507)
        #expect(TypedNumber.commit("3", range: 10...5000, current: 100) == 10)
        #expect(TypedNumber.commit("99999", range: 10...5000, current: 100) == 5000)
        // Nothing readable puts back the value there was.
        #expect(TypedNumber.commit("", range: 10...5000, current: 100) == 100)
        #expect(TypedNumber.commit("abc", range: 10...5000, current: 100) == 100)
        #expect(TypedNumber.commit("  ", range: 1...999, current: 7) == 7)
        // Words around the number (a pasted "250 ms") do not stop it being read.
        #expect(TypedNumber.commit("250 ms", range: 0...10_000, current: 1) == 250)
        #expect(TypedNumber.commit("1,500", range: 0...10_000, current: 1) == 1500)
    }

    @Test func aMinusIsReadOnlyWhereTheRangeHasNegatives() {
        #expect(TypedNumber.commit("-3", range: -100...100, current: 0) == -3)
        #expect(TypedNumber.commit("−3", range: -100...100, current: 0) == -3)     // the typographic minus
        #expect(TypedNumber.commit("-3", range: 1...100, current: 5) == 3)           // no negatives here: the digits only
        #expect(TypedNumber.commit("-", range: -100...100, current: 9) == 9)
        #expect(TypedNumber.commit("-500", range: -100...100, current: 0) == -100)
        #expect(TypedNumber.commit("4-2", range: -100...100, current: 0) == 42)       // a minus inside the digits is not a sign
    }

    @Test func aDecimalPointEndsTheNumber() {
        // Only the whole part before the first "." is read: "1.5" is 1, not 15 (final review F1).
        #expect(TypedNumber.commit("1.5", range: 0...10_000, current: 9) == 1)
        #expect(TypedNumber.commit("0.5", range: 0...10_000, current: 9) == 0)
        #expect(TypedNumber.commit("0.5", range: 1...365, current: 9) == 1)          // 0, clamped to the least
        #expect(TypedNumber.commit(".5", range: 0...10_000, current: 9) == 9)         // nothing before the point: the value there was
        #expect(TypedNumber.commit("12.75 ms", range: 0...10_000, current: 9) == 12)
        #expect(TypedNumber.commit("1,500.25", range: 0...10_000, current: 9) == 1500) // the thousands separator still reads
        #expect(TypedNumber.commit("1,500", range: 0...10_000, current: 9) == 1500)
        #expect(TypedNumber.commit("-1.5", range: -100...100, current: 9) == -1)
        #expect(TypedNumber.commit("-3", range: -100...100, current: 9) == -3)
        #expect(TypedNumber.commit("-3", range: 1...100, current: 9) == 3)
        #expect(TypedNumber.commit("", range: 0...100, current: 9) == 9)
        #expect(TypedNumber.commit("abc", range: 0...100, current: 9) == 9)
        // The keyboard pages read the same way, and learn when nothing was readable.
        #expect(TypedNumber.read("1.5", range: 0...100) == 1)
        #expect(TypedNumber.read(".5", range: 0...100) == nil)
        #expect(TypedNumber.read("abc", range: 0...100) == nil)
        #expect(TypedNumber.read("", range: 0...100) == nil)
        #expect(TypedNumber.read("1,500", range: 0...10_000) == 1500)
        #expect(TypedNumber.read("-3", range: -10...10) == -3)
        #expect(TypedNumber.read("-3", range: 0...10) == 3)
    }

    @Test func theBackupPageSaysWhereSyncStandsCalmlyUnlessItNeedsYou() {
        let off = BackupSyncSummary.shown(.off(lastBackupAgo: nil))
        #expect(off.headline == "No backup yet" && off.chip == "Sync off" && off.chipTone == .quiet && off.cardTone == nil && off.chipOpens == nil)
        #expect(BackupSyncSummary.shown(.off(lastBackupAgo: "2 hours ago")).headline == "Backed up 2 hours ago")
        let ok = BackupSyncSummary.shown(.upToDate(ago: "just now", detail: nil))
        #expect(ok.headline == "Synced just now" && ok.subline == "This Mac matches the synced copy." && ok.chipTone == .good && ok.cardTone == nil)
        #expect(BackupSyncSummary.shown(.upToDate(ago: "just now", detail: "Sent 2 changes.")).subline == "Sent 2 changes.")
        let failed = BackupSyncSummary.shown(.failed("The server said 401."))
        #expect(failed.headline == "Sync needs attention" && failed.subline == "The server said 401." && failed.chipTone == .problem && failed.cardTone == .problem)
        let choice = BackupSyncSummary.shown(.needsChoice)
        #expect(choice.chip == "Choose" && choice.chipOpens == .firstSync && choice.cardTone == .attention)
        let conflicts = BackupSyncSummary.shown(.conflicts)
        #expect(conflicts.chip == "Review" && conflicts.chipOpens == .conflicts && conflicts.cardTone == .attention && conflicts.headline == "Two Macs changed the same thing")
        #expect(BackupSyncSummary.shown(.syncing).chipTone == .info && BackupSyncSummary.shown(.syncing).chip == "Syncing")
        // The chip says what the headline says: idle is ready, not already syncing.
        #expect(BackupSyncSummary.shown(.idle).headline == "Ready to sync" && BackupSyncSummary.shown(.idle).chip == "Ready")
        // Highlight (the lime primary container in Vivid light) is never used for where sync stands: it is not the one thing worth a look.
        for state in [BackupSyncSummary.State.off(lastBackupAgo: nil), .idle, .syncing, .upToDate(ago: "now", detail: nil), .failed("x"), .needsChoice, .conflicts] {
            #expect(BackupSyncSummary.shown(state).chipTone != .highlight && BackupSyncSummary.shown(state).cardTone != .highlight, "\(state)")
        }
    }

    /// Every pair the pages draw, for every seed, light and dark, Vivid and Soft, standard, medium and high contrast: text 4.5 : 1 (also under the pressed
    /// wash where one washes over it), marks 3 : 1.
    @Test func everyPairingThePagesDrawIsReadable() {
        for seed in ColourSeed.allCases {
            for variant in MaterialVariant.allCases {
                for dark in [false, true] {
                    for contrast in [MaterialContrast.standard, .medium, .high] {
                        let s = MaterialScheme.make(seed: seed.seedColour(systemAccent: nil), dark: dark, contrast: contrast, variant: variant)
                        let look = "\(seed) \(variant) \(dark ? "dark" : "light") \(contrast)"
                        for pair in AutomationContrastPairs.text {
                            #expect(Contrast.ratio(s[pair.text], on: s[pair.container]) >= 4.5, "\(pair.text) on \(pair.container), \(look)")
                            if let layer = pair.layer, contrast != .medium {
                                let washed = MaterialStateLayer.layered(s[layer], over: s[pair.container], opacity: MaterialStateLayer.pressed)
                                #expect(Contrast.ratio(s[pair.text], on: washed) >= 4.5, "\(pair.text) on \(pair.container) pressed, \(look)")
                            }
                        }
                        for (fg, bg) in AutomationContrastPairs.marks { #expect(Contrast.ratio(s[fg], on: s[bg]) >= 3, "\(fg) on \(bg), \(look)") }
                    }
                }
            }
        }
    }

    @Test func theListOfPairsCoversWhatThePagesDraw() {
        let pairs = AutomationContrastPairs.text.map { "\($0.text) on \($0.container)" }
        let m = AutomationPagesMetrics.self
        for (text, on) in [(m.correctText, m.typingCard.role), (m.untypedText, m.typingCard.role), (m.wrongText, m.typingCard.role), (m.caretText, m.caret),
                           (m.keyCapText, m.keyCap), (m.nextKeyText, m.nextKey), (m.missedKeyText, m.missedKey), (m.selectedMacroText, m.selectedMacro),
                           (MaterialRole.onSurface, m.welcomeWindow), (.onSurfaceVariant, m.welcomeWindow), (m.guardedTone.content, m.guardedTone.container)] {
            #expect(pairs.contains("\(text) on \(on)"), "\(text) on \(on)")
        }
        let marks = AutomationContrastPairs.marks.map { "\($0.0) on \($0.1)" }
        for tier in MaterialListTier.allCases {
            #expect(marks.contains("\(m.grantedMark) on \(tier.role)") && marks.contains("\(m.missingMark) on \(tier.role)"), "\(tier)")
        }
        #expect(marks.contains("\(m.nextKey) on \(m.typingCard.role)"))
        // The choice cards (review fix I1): what the chosen card holds is its on colour; the others' supporting words on their tiers.
        for (text, on) in [(m.chosenCardText, m.chosenCard), (m.chosenCardSupporting, m.chosenCard), (m.cardSupporting, m.card), (m.cardSupporting, m.well)] {
            #expect(pairs.contains("\(text) on \(on)"), "\(text) on \(on)")
        }
        for tier in MaterialListTier.allCases { #expect(pairs.contains("\(m.caption) on \(tier.role)") && pairs.contains("\(m.captionChosen) on \(tier.role)"), "caption on \(tier)") }
        #expect(marks.contains("\(m.chosenCardMark) on \(m.chosenCard)") && marks.contains("\(m.cardText) on \(m.well)"))
        // The key caps' and the caret's fills are not lime in the plain state: the next key is the one lit thing.
        #expect(m.keyCap != .primaryContainer && m.caret != .primary)
    }
}
