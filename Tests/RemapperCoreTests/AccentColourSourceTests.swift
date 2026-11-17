import Foundation
import Testing

// The Mac app cannot be imported by these tests (it is an executable), so the rule about the system accent colour is held to
// the source, the way MaterialThemeSourceTests holds the rule about reading the theme.
//
// The rule: SwiftUI code in the Mac app never draws with the system accent colour (`Color.accentColor`, a bare `.accentColor`
// in `.tint(...)`, `.foregroundStyle(...)` and the like). The window's tint, the primary role and every control are Material's
// (`Color.material(PerchRoles.accent)`, or `material.color(PerchRoles.accent)` where a concrete Color is needed), so a seed change
// or Increase Contrast reaches them. A new bare use would quietly bring system blue back next to Material green.
//
// The scan reads code only (comments and string literals are blanked first, so a doc comment may name the thing it forbids) and
// matches across line breaks, so `Color\n    .accentColor` is caught as well as `Color.accentColor`.

/// `source` with every comment and string literal replaced by spaces (newlines kept, so line numbers still match).
func codeOnly(_ source: String) -> String {
    let chars = Array(source)
    var out = chars
    var i = 0
    func blank(_ range: Range<Int>) { for k in range where out[k] != "\n" { out[k] = " " } }
    while i < chars.count {
        let c = chars[i]
        let next: Character? = i + 1 < chars.count ? chars[i + 1] : nil
        if c == "/", next == "/" {
            var j = i
            while j < chars.count, chars[j] != "\n" { j += 1 }
            blank(i..<j); i = j
        } else if c == "/", next == "*" {
            var j = i + 2
            var depth = 1
            while j < chars.count, depth > 0 {
                if chars[j] == "/", j + 1 < chars.count, chars[j + 1] == "*" { depth += 1; j += 2 }
                else if chars[j] == "*", j + 1 < chars.count, chars[j + 1] == "/" { depth -= 1; j += 2 }
                else { j += 1 }
            }
            blank(i..<j); i = j
        } else if c == "\"" {
            let triple = i + 2 < chars.count && chars[i + 1] == "\"" && chars[i + 2] == "\""
            var j = i + (triple ? 3 : 1)
            while j < chars.count {
                if chars[j] == "\\" { j += 2; continue }
                if triple, chars[j] == "\"", j + 2 < chars.count, chars[j + 1] == "\"", chars[j + 2] == "\"" { j += 3; break }
                if !triple, chars[j] == "\"" { j += 1; break }
                if !triple, chars[j] == "\n" { break }       // an unterminated string ends with its line
                j += 1
            }
            blank(i..<min(j, chars.count)); i = j
        } else {
            i += 1
        }
    }
    return String(out)
}

/// One use of the system accent colour in SwiftUI code.
struct AccentUse: Equatable {
    let line: Int
    let text: String
}

/// Every use of the system accent in SwiftUI code in `source`: a token `accentColor` (so `Color.accentColor`, `.accentColor` and
/// `Color\n.accentColor` are all found, `controlAccentColor` is not, being a different name), and `Color(nsColor: .controlAccentColor)`,
/// which is the same thing reached through AppKit.
func systemAccentUses(in source: String) -> [AccentUse] {
    let code = codeOnly(source)
    let lines = source.components(separatedBy: "\n")
    var uses: [AccentUse] = []
    for pattern in [#"\baccentColor\b"#, #"Color\(\s*nsColor:\s*\.controlAccentColor"#] {
        let regex = try! NSRegularExpression(pattern: pattern)
        for m in regex.matches(in: code, range: NSRange(code.startIndex..., in: code)) {
            guard let r = Range(m.range, in: code) else { continue }
            let line = code[..<r.lowerBound].filter { $0 == "\n" }.count      // zero based
            uses.append(AccentUse(line: line + 1, text: lines[line].trimmingCharacters(in: .whitespaces)))
        }
    }
    return uses.sorted { $0.line < $1.line }
}

/// The places that deliberately keep the system accent, each with the reason. A use is allowed only when it is in this file AND its
/// line contains this text, so a second use in the same file still fails the test.
private let deliberateSystemAccent: [(file: String, lineContains: String, reason: String)] = [
    ("Appearance.swift", "Color(nsColor: .controlAccentColor)",
     "the \"System accent\" swatch in the colour picker previews the Mac's own accent colour, which is the point of that swatch"),
]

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

struct AccentColourSourceTests {
    @Test func noSwiftUIViewDrawsWithTheSystemAccentExceptTheAllowListed() throws {
        var found = 0
        for (name, text) in try appSource() {
            for use in systemAccentUses(in: text) {
                found += 1
                let allowed = deliberateSystemAccent.contains { $0.file == name && use.text.contains($0.lineContains) }
                #expect(allowed, "\(name):\(use.line) uses the system accent (\(use.text)); use Color.material(PerchRoles.accent), or material.color(PerchRoles.accent) where a concrete Color is needed")
            }
        }
        #expect(found == deliberateSystemAccent.count, "the allow-list has \(deliberateSystemAccent.count) entries but \(found) uses were found; an entry no longer matches anything, remove it")
    }

    @Test func theScanFindsEveryWayOfSpellingIt() {
        let samples = [
            "x.foregroundStyle(Color.accentColor)",
            "x.tint(flag ? .accentColor : .gray)",
            "x.background(Color\n    .accentColor\n    .opacity(0.2))",
            "x.fill(Color.accentColor.opacity(0.3))",
            "let accent = Color(nsColor: .controlAccentColor)",
            "let accent = Color(\n  nsColor: .controlAccentColor)",
        ]
        for s in samples { #expect(!systemAccentUses(in: s).isEmpty, "missed: \(s)") }
    }

    @Test func theScanLeavesCommentsStringsAndOtherNamesAlone() {
        let samples = [
            "// Color.accentColor is forbidden",
            "/* Color.accentColor,\n   across lines */",
            "let s = \"Color.accentColor\"",
            "let s = \"\"\"\nColor.accentColor\n\"\"\"",
            "x.tint(Color.material(PerchRoles.accent))",
            "NSColor.controlAccentColor.setFill()",
            "let c = NSColor.controlAccentColor.usingColorSpace(.sRGB)",
            "x.accessibilityLabel(\"accentColor \\(1)\")",
        ]
        for s in samples { #expect(systemAccentUses(in: s).isEmpty, "wrongly flagged: \(s)") }
    }

    @Test func aFoundUseReportsItsLine() {
        let uses = systemAccentUses(in: "a\nb\n  x.tint(.accentColor)\nc")
        #expect(uses == [AccentUse(line: 3, text: "x.tint(.accentColor)")])
        let split = systemAccentUses(in: "a\nColor\n  .accentColor")
        #expect(split.first?.line == 3)
    }
}
