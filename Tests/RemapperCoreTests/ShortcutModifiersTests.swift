import Foundation
import Testing
@testable import RemapperCore

@Suite("Shortcut modifiers") struct ShortcutModifiersTests {
    @Test func theFourModifiersHaveSymbolsAndTitlesInTheOrderMacOSShowsThem() {
        #expect(ShortcutModifier.allCases == [.control, .option, .shift, .command])
        #expect(ShortcutModifier.allCases.map(\.symbol) == ["⌃", "⌥", "⇧", "⌘"])
        #expect(ShortcutModifier.allCases.map(\.title) == ["Control", "Option", "Shift", "Command"])
        #expect(ShortcutModifiers.hyper == ["control", "option", "shift", "command"])
    }

    @Test func togglingAddsAndRemovesAndKeepsTheOrderStable() {
        var names: [String] = []
        names = ShortcutModifiers.toggled(names, .command)
        #expect(names == ["command"])
        names = ShortcutModifiers.toggled(names, .control)
        #expect(names == ["control", "command"])
        names = ShortcutModifiers.toggled(names, .shift)
        names = ShortcutModifiers.toggled(names, .option)
        #expect(names == ShortcutModifiers.hyper)
        names = ShortcutModifiers.toggled(names, .shift)
        #expect(names == ["control", "option", "command"])
        names = ShortcutModifiers.toggled(names, .command)
        names = ShortcutModifiers.toggled(names, .option)
        names = ShortcutModifiers.toggled(names, .control)
        #expect(names.isEmpty)
    }

    @Test func aliasesAndDuplicatesFoldAndCaseDoesNotMatter() {
        #expect(ShortcutModifiers.normalised(["cmd", "ctrl", "alt"]) == ["control", "option", "command"])
        #expect(ShortcutModifiers.normalised(["Command", "command", "COMMAND", "Shift"]) == ["shift", "command"])
        #expect(ShortcutModifiers.normalised(["shift", "command", "option", "control"]) == ShortcutModifiers.hyper)
        #expect(ShortcutModifiers.normalised([]) == [])
        // A hand-edited name this build does not know about is kept (after the four), so toggling a chip never loses it.
        #expect(ShortcutModifiers.normalised(["fn", "cmd"]) == ["command", "fn"])
        #expect(ShortcutModifiers.toggled(["fn", "cmd"], .shift) == ["shift", "command", "fn"])
        #expect(ShortcutModifiers.toggled(["alt"], .option) == [])
    }

    @Test func isHyperIsTrueOnlyForExactlyAllFour() {
        #expect(ShortcutModifiers.isHyper(ShortcutModifiers.hyper))
        #expect(ShortcutModifiers.isHyper(["cmd", "alt", "ctrl", "shift"]))
        #expect(ShortcutModifiers.isHyper(["command", "command", "option", "control", "shift"]))
        #expect(!ShortcutModifiers.isHyper([]))
        #expect(!ShortcutModifiers.isHyper(["control", "option", "shift"]))
        #expect(!ShortcutModifiers.isHyper(["option", "shift", "command"]))
        #expect(!ShortcutModifiers.isHyper(["control", "option", "shift", "command", "fn"]))
    }

    @Test func theHyperChipSetsAllFourOrClearsThemAndLeavesOtherNamesAlone() {
        #expect(ShortcutModifiers.togglingHyper([]) == ShortcutModifiers.hyper)
        #expect(ShortcutModifiers.togglingHyper(["shift"]) == ShortcutModifiers.hyper)
        #expect(ShortcutModifiers.togglingHyper(ShortcutModifiers.hyper) == [])
        #expect(ShortcutModifiers.togglingHyper(["control", "option", "shift", "command", "fn"]) == ["fn"])
        #expect(ShortcutModifiers.togglingHyper(["fn", "command"]) == ShortcutModifiers.hyper + ["fn"])
    }

    @Test func containsReadsAnAliasedList() {
        #expect(ShortcutModifiers.contains(["cmd"], .command))
        #expect(ShortcutModifiers.contains(["alt"], .option))
        #expect(!ShortcutModifiers.contains(["alt"], .control))
    }
}
