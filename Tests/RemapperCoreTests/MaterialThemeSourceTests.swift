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

    @Test func everyHostingSiteInstallsTheWindowRoot() throws {
        // A hosting view inherits no SwiftUI environment, so a root without perchWindowRoot draws in the default scheme and the
        // system accent. Every NSHostingController or NSHostingView Perch creates must put it on its root view.
        var sites = 0
        for (name, text) in try appSource() {
            if name == "MaterialSnapshot.swift" {
                // The picture helper builds its root a line earlier, with a given scheme in place of the shared theme.
                #expect(text.contains(".perchWindowRoot(scheme: scheme"))
                continue
            }
            for line in text.split(separator: "\n") where line.contains("NSHostingController(rootView:") || line.contains("NSHostingView(rootView:") {
                sites += 1
                #expect(line.contains("perchWindowRoot("), "\(name): a hosting site without perchWindowRoot: \(line)")
            }
            if name != "InterfaceFont.swift" && name != "MaterialTheme.swift" {
                #expect(!text.contains(".interfaceFontRoot()"), "\(name) uses interfaceFontRoot() on its own; use perchWindowRoot()")
            }
        }
        #expect(sites >= 4, "found \(sites) hosting sites; the settings window panes, its toolbar item, Welcome and the sheet test window have them")
    }

    @Test func theUndoTapIsFiredForAnyToastWhoseActionIsCalledUndo() throws {
        // The old toast fired Haptics.fire(.undo) whenever actionTitle == "Undo". Two callers offer their Undo through show(), not offerUndo: restoring a backup
        // and a sync. Task 10's first version lost the tap for them (the review's I2). The rule is `SnackbarAction.isUndoTitle`, and ToastCenter must use it.
        let toast = try #require(try appSource().first { $0.name == "Toast.swift" }?.text)
        #expect(toast.contains("isUndo: SnackbarAction.isUndoTitle(actionTitle)"), "ToastCenter.show must decide Undo by the action's title")
        #expect(toast.contains("if isUndo { self?.undoFeedback() }") && toast.contains("Haptics.fire(.undo)"))
        let sources = try appSource()
        for name in ["BackupSyncPage.swift", "SyncService.swift"] {
            let text = try #require(sources.first { $0.name == name }?.text)
            #expect(text.contains("actionTitle: \"Undo\""), "\(name) offers its Undo through show(actionTitle: \"Undo\"), the case the rule has to cover")
        }
    }
}
