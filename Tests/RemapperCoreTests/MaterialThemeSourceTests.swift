import Foundation
import Testing

// The Mac app target cannot be imported by these tests (it is an executable), so the rules about how views read Material
// colours are held to the source instead, the way SearchTests holds the search anchors to it.
//
// The rule: a colour read must go through the view's environment. A bare read of the shared theme's scheme is not tracked by
// SwiftUI, so a view that did it would keep stale colours after a switch to dark, a new seed or Increase Contrast.

private func appSource() throws -> [(name: String, text: String)] {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let folder = root.appendingPathComponent("Sources/TrackballRemapper")
    let files = try #require(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
    var out: [(String, String)] = []
    for case let url as URL in files where url.pathExtension == "swift" {
        out.append((url.lastPathComponent, (try? String(contentsOf: url, encoding: .utf8)) ?? ""))
    }
    return out
}

struct MaterialThemeSourceTests {
    @Test func noHelperReadsTheSharedThemeWithoutObservation() throws {
        for (name, text) in try appSource() {
            #expect(!text.contains("MaterialTheme.shared.scheme"), "\(name) reads the shared scheme directly; use @Environment(\\.material) or .material(role)")
            #expect(!text.contains("func materialColor("), "\(name) declares a materialColor helper; it would be a stale-colour trap")
        }
    }

    @Test func theSafeStyleExistsAndResolvesFromTheEnvironment() throws {
        let theme = try #require(try appSource().first { $0.name == "MaterialTheme.swift" }?.text)
        #expect(theme.contains("struct MaterialColorStyle: ShapeStyle"))
        #expect(theme.contains("static func material(_ role: MaterialRole) -> MaterialColorStyle"))
        #expect(theme.contains("environment.material.color(role)"), "the style must read the scheme from the environment it is given")
    }
}
