import Foundation
import Testing
@testable import RemapperCore

@Suite("Key picker groups") struct KeyPickerGroupsTests {
    @Test func theGroupsAreInTheOrderTheMenuShows() {
        #expect(KeyPickerGroups.groups.map(\.title) == ["Letters", "Numbers", "Function keys", "Navigation", "Editing", "Punctuation", "Keypad"])
        #expect(KeyPickerGroups.groups.allSatisfy { !$0.keyCodes.isEmpty })
    }

    @Test func everyListedKeyHasANameAndIsListedOnce() {
        let all = KeyPickerGroups.allKeyCodes
        #expect(Set(all).count == all.count, "a key is in one group only")
        for code in all { #expect(KeyCodeNames.isNamed(code), "key \(code) has no name") }
        // No two keys in the menu read the same, so a choice is never ambiguous.
        #expect(Set(all.map(KeyCodeNames.name(for:))).count == all.count)
    }

    @Test func theGroupsHoldWhatTheirTitlesSay() {
        func names(_ title: String) -> [String] { KeyPickerGroups.groups.first { $0.title == title }!.keyCodes.map(KeyCodeNames.name(for:)) }
        #expect(names("Letters") == (65...90).map { String(UnicodeScalar(UInt8($0))) })
        #expect(names("Numbers") == ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"])
        #expect(names("Function keys") == (1...20).map { "F\($0)" })
        #expect(names("Navigation") == ["Up", "Down", "Left", "Right", "Home", "End", "Page Up", "Page Down"])
        #expect(Set(names("Editing")) == ["Return", "Tab", "Space", "Delete", "Forward Delete", "Esc"])
        #expect(names("Keypad").contains("Keypad 0") && names("Keypad").contains("Keypad Enter"))
    }

    @Test func pickingAKeyRoundTripsThroughItsName() {
        for code in KeyPickerGroups.allKeyCodes {
            let name = KeyCodeNames.name(for: code)
            let back = KeyPickerGroups.allKeyCodes.filter { KeyCodeNames.name(for: $0) == name }
            #expect(back == [code], "\(name) leads back to key \(code)")
        }
        #expect(KeyPickerGroups.group(of: 15) == "Letters")
        #expect(KeyPickerGroups.group(of: 122) == "Function keys")
        #expect(KeyPickerGroups.group(of: 999) == nil)
        #expect(KeyCodeNames.name(for: 999) == "Key 999")
        #expect(!KeyCodeNames.isNamed(999))
    }
}
