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
