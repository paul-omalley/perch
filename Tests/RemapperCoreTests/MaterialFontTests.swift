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

/// Added after those. Existing saved values above keep their meaning; this one is new.
private let addedChoices: [(stored: String, face: InterfaceFontFace)] = [
    ("allo", .family("Allo")),
]

@Test func savedExplicitChoicesKeepTheirFace() {
    for row in savedBeforeThisChange {
        #expect(InterfaceFontResolution.face(forStoredValue: row.stored) == row.face, "\(row.stored)")
    }
}

@Test func theBundledAlloChoiceResolvesToItsFamily() {
    for row in addedChoices {
        #expect(InterfaceFontResolution.face(forStoredValue: row.stored) == row.face, "\(row.stored)")
    }
    // Choosing it moves nothing else: the families table is the old ones plus Allo.
    #expect(Set(InterfaceFontResolution.families.keys) == Set((savedBeforeThisChange.map(\.stored) + addedChoices.map(\.stored)).filter { $0 != "rounded" }))
    // It is a cache key of its own, distinct from Inter (which it is based on).
    #expect(MaterialFontKey(face: .family("Allo"), size: 14, weight: 500) != MaterialFontKey(face: .family("Inter"), size: 14, weight: 500))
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
    for value in ["rounded", "inter", "geist", "robotoFlex", "sanFrancisco", "avenirNext", "allo", "", "comicSans"] {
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

// MARK: - The picker, the schema and the bundled files agree

private let repositoryRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

@Test func everyBundledChoiceIsInTheSettingsSchemaAndTheOtherWayRound() throws {
    // The values `computer.appearance.interfaceFont` accepts are the ones the picker lists (InterfaceFont's cases) and the resolution knows:
    // the four that are not a bundled or named family, plus every family.
    let url = repositoryRoot.appendingPathComponent("docs/schemas/settings/computer.json")
    let rows = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]] ?? []
    let row = try #require(rows.first { $0["key"] as? String == "computer.appearance.interfaceFont" })
    let listed = Set((row["enum"] as? [[String: Any]] ?? []).compactMap { $0["value"] as? String })
    let expected = Set(["system", "robotoFlex", "sanFrancisco", "rounded"]).union(InterfaceFontResolution.families.keys)
    #expect(listed == expected)
    #expect(listed.contains("allo"))
    // The picker's own source lists Allo with a title and a blurb.
    let picker = try String(contentsOf: repositoryRoot.appendingPathComponent("Sources/TrackballRemapper/Settings/InterfaceFont.swift"), encoding: .utf8)
    #expect(picker.contains("case .allo: return \"Allo\""))
    #expect(picker.contains("jakarta, allo"))
}

@Test func everyBundledFontFileIsInResourcesFontsAndHasItsFamilyName() throws {
    let folder = repositoryRoot.appendingPathComponent("Resources/Fonts")
    for (stored, files) in InterfaceFontResolution.bundledFiles {
        #expect(InterfaceFontResolution.families[stored] != nil, "\(stored) is a family choice")
        for name in files {
            let url = folder.appendingPathComponent(name)
            #expect(FileManager.default.fileExists(atPath: url.path), "\(name) is missing from Resources/Fonts")
            #expect(InterfaceFontResolution.bundledFontExtensions.contains(url.pathExtension), "\(name) has an extension the launch code registers")
        }
    }
    // Allo ships as the four static weights the type scale and picker use (400, 500, 600, 700).
    #expect(InterfaceFontResolution.bundledFiles["allo"] == ["Allo-Regular.otf", "Allo-Medium.otf", "Allo-SemiBold.otf", "Allo-Bold.otf"])
    // Its licence note travels with it.
    let notice = try String(contentsOf: repositoryRoot.appendingPathComponent("docs/third-party/allo-NOTICE.txt"), encoding: .utf8)
    #expect(notice.contains("Josh Puckett") && notice.contains("SIL Open Font License 1.1") && notice.contains("Do not redistribute"))
}
