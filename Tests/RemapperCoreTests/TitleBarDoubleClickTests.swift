import Testing
@testable import RemapperCore

@Suite struct TitleBarDoubleClickTests {
    @Test func theSystemSettingChoosesTheAction() {
        // System Settings, Desktop & Dock, "Double-click a window's title bar to": Zoom (stored as "Maximize"), Minimize, or nothing.
        #expect(TitleBarDoubleClick.action(forPreference: "Maximize") == .zoom)
        #expect(TitleBarDoubleClick.action(forPreference: "Zoom") == .zoom)
        #expect(TitleBarDoubleClick.action(forPreference: "Minimize") == .minimise)
        #expect(TitleBarDoubleClick.action(forPreference: "None") == .doNothing)
    }

    @Test func aMissingOrUnknownSettingIsTheDefaultZoom() {
        #expect(TitleBarDoubleClick.action(forPreference: nil) == .zoom, "a Mac that has never set it zooms")
        #expect(TitleBarDoubleClick.action(forPreference: "") == .zoom)
        #expect(TitleBarDoubleClick.action(forPreference: "Fill") == .zoom, "a value a later macOS adds is not guessed at")
        #expect(TitleBarDoubleClick.action(forPreference: "Banana") == .zoom)
    }

    @Test func caseAndSpacesDoNotMatter() {
        #expect(TitleBarDoubleClick.action(forPreference: "minimize") == .minimise)
        #expect(TitleBarDoubleClick.action(forPreference: " NONE ") == .doNothing)
    }

    @Test func fullScreenDoesNothing() {
        for preference in ["Maximize", "Zoom", "Minimize", "None", nil, "Banana"] {
            #expect(TitleBarDoubleClick.action(forPreference: preference, inFullScreen: true) == .doNothing, "\(preference ?? "nil")")
        }
        #expect(TitleBarDoubleClick.action(forPreference: "Minimize", inFullScreen: false) == .minimise)
    }

    @Test func theStripIsTheTitleBarsHeight() {
        #expect(TitleBarDoubleClick.stripHeight == 28)
        #expect(TitleBarDoubleClick.preferenceKey == "AppleActionOnDoubleClick")
    }
}
