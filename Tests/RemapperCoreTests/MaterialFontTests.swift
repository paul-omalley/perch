import CoreGraphics
import Foundation
import Testing
@testable import RemapperCore

// The text style to Material role table that `perchFont` goes through, and what a saved interface-font value means.

/// The table in the Task 4 brief (Call C1): each SwiftUI text style name, the role it takes and whether it uses the emphasised weight.
private let textStyleTable: [(name: String, role: MaterialTypeRole, emphasised: Bool)] = [
    ("largeTitle", .headlineMedium, false),
    ("title", .headlineSmall, false),
    ("title2", .titleLarge, false),
    ("title3", .titleMedium, false),
    ("headline", .titleSmall, true),
    ("body", .bodyMedium, false),
    ("callout", .bodySmall, false),
    ("subheadline", .bodySmall, false),
    ("footnote", .bodySmall, false),
    ("caption", .bodySmall, false),
    ("caption2", .bodySmall, false),
]

@Test func textStyleMappingTable() {
    for row in textStyleTable {
        let entry = MaterialTypeMapping.role(forTextStyleNamed: row.name)
        #expect(entry.role == row.role, "\(row.name)")
        #expect(entry.emphasised == row.emphasised, "\(row.name)")
    }
}

@Test func everyMappedTextStyleIsAtLeastTwelvePoints() {
    for row in textStyleTable {
        let entry = MaterialTypeMapping.role(forTextStyleNamed: row.name)
        #expect(MaterialTextStyle.style(entry.role, emphasised: entry.emphasised).size >= 12, "\(row.name)")
    }
    // A name SwiftUI does not have takes the smallest body role, still 12 or more.
    let other = MaterialTypeMapping.role(forTextStyleNamed: "somethingNew")
    #expect(other.role == .bodySmall)
}

@Test func headlineIsTheOnlyEmphasisedTextStyle() {
    #expect(textStyleTable.filter(\.emphasised).map(\.name) == ["headline"])
    #expect(MaterialTextStyle.style(.titleSmall, emphasised: true).weight == 700)
}

/// What was saved before this change, with the face it meant then. None of these may change meaning.
private let savedBeforeThisChange: [(stored: String, face: InterfaceFontFace)] = [
    ("rounded", .sanFranciscoRounded),
    ("avenirNext", .family("Avenir Next")),
    ("helveticaNeue", .family("Helvetica Neue")),
    ("inter", .family("Inter")),
    ("geist", .family("Geist")),
    ("manrope", .family("Manrope")),
    ("dmSans", .family("DM Sans")),
    ("jakarta", .family("Plus Jakarta Sans")),
]

@Test func savedExplicitChoicesKeepTheirFace() {
    for row in savedBeforeThisChange {
        #expect(InterfaceFontResolution.face(forStoredValue: row.stored) == row.face, "\(row.stored)")
    }
}

@Test func theStoredDefaultNowResolvesToRobotoFlex() {
    // "system" was the saved value for the default; it still is, and the default is now Roboto Flex.
    #expect(InterfaceFontResolution.defaultStoredValue == "system")
    #expect(InterfaceFontResolution.face(forStoredValue: "system") == .robotoFlex)
    // Nothing saved at all, an empty value and an unknown one are the default too, as they always were.
    #expect(InterfaceFontResolution.face(forStoredValue: nil) == .robotoFlex)
    #expect(InterfaceFontResolution.face(forStoredValue: "") == .robotoFlex)
    #expect(InterfaceFontResolution.face(forStoredValue: "comicSans") == .robotoFlex)
}

@Test func theTwoNewChoicesAreExplicit() {
    #expect(InterfaceFontResolution.face(forStoredValue: "robotoFlex") == .robotoFlex)
    #expect(InterfaceFontResolution.face(forStoredValue: "sanFrancisco") == .sanFrancisco)
}

// MARK: - One-shot migration of an explicit "System" choice

@Test func absentChoiceStaysAbsentAndTheFlagIsSet() {
    let result = InterfaceFontMigration.migrate(stored: nil, alreadyMigrated: false)
    #expect(result.stored == nil)
    #expect(result.migrated == true)
}

@Test func anExplicitSystemChoiceBecomesSanFranciscoOnce() {
    let result = InterfaceFontMigration.migrate(stored: "system", alreadyMigrated: false)
    #expect(result.stored == "sanFrancisco")
    #expect(result.migrated == true)
    // And it still means San Francisco afterwards.
    #expect(InterfaceFontResolution.face(forStoredValue: result.stored) == .sanFrancisco)
}

@Test func anyOtherExplicitValueIsLeftAlone() {
    for value in ["rounded", "inter", "geist", "robotoFlex", "sanFrancisco", "avenirNext", "", "comicSans"] {
        let result = InterfaceFontMigration.migrate(stored: value, alreadyMigrated: false)
        #expect(result.stored == value, "\(value)")
        #expect(result.migrated == true, "\(value)")
    }
}

@Test func afterMigrationASystemValueMeansTheDefaultAndIsLeftAlone() {
    // A later write of "system" through the API means "the default" and must stay that.
    let result = InterfaceFontMigration.migrate(stored: "system", alreadyMigrated: true)
    #expect(result.stored == "system")
    #expect(result.migrated == true)
    #expect(InterfaceFontMigration.migrate(stored: nil, alreadyMigrated: true).stored == nil)
}

// MARK: - The built-font cache key

@Test func fontCacheKeyIdentifiesFaceSizeAndWeight() {
    let a = MaterialFontKey(face: .robotoFlex, size: 14, weight: 400)
    #expect(a == MaterialFontKey(face: .robotoFlex, size: 14, weight: 400))
    #expect(a != MaterialFontKey(face: .sanFrancisco, size: 14, weight: 400))
    #expect(a != MaterialFontKey(face: .family("Inter"), size: 14, weight: 400))
    #expect(a != MaterialFontKey(face: .robotoFlex, size: 12, weight: 400))
    #expect(a != MaterialFontKey(face: .robotoFlex, size: 14, weight: 500))
    #expect(MaterialFontKey(face: .family("Inter"), size: 14, weight: 400) == MaterialFontKey(face: .family("Inter"), size: 14, weight: 400))
    #expect(Set([a, a, MaterialFontKey(face: .robotoFlex, size: 14, weight: 700)]).count == 2)
}

@Test func fontCacheKeyNormalisesWeightToTheAxisRangeAndSizeToAQuarterPoint() {
    // Weights the font cannot have collapse onto the nearest it can, so they share one cached font.
    #expect(MaterialFontKey(face: .robotoFlex, size: 14, weight: 20) == MaterialFontKey(face: .robotoFlex, size: 14, weight: 100))
    #expect(MaterialFontKey(face: .robotoFlex, size: 14, weight: 5000) == MaterialFontKey(face: .robotoFlex, size: 14, weight: 1000))
    // Sizes that differ by less than a quarter point are the same size (no cache entry per float noise).
    #expect(MaterialFontKey(face: .robotoFlex, size: 14.01, weight: 400) == MaterialFontKey(face: .robotoFlex, size: 14, weight: 400))
    #expect(MaterialFontKey(face: .robotoFlex, size: 14.5, weight: 400) != MaterialFontKey(face: .robotoFlex, size: 14, weight: 400))
}
