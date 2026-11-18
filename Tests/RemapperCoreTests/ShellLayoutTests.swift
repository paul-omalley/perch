import CoreGraphics
import Testing
@testable import RemapperCore

// The settings window's adaptive shell (ShellLayout.swift): which navigation shows at a window width, how wide it is, the documented content
// columns, and where a page's detail goes. The size class bounds are Material's (600, 840, 1200, 1600; MaterialSizeClass.swift).

@Test func shellModeFollowsSizeClass() {
    // Compact and medium: the rail (icons with their labels under them).
    for width: CGFloat in [0, 320, 599, 600, 640, 700, 839] {
        #expect(ShellLayout.mode(forWidth: width) == .rail, "\(width)")
    }
    // Expanded and large: the expanded rail (labels beside the icons, and the groups' headlines), narrower than the drawer so a supporting pane still fits.
    for width: CGFloat in [840, 900, 1000, 1199, 1200, 1280, 1599] {
        #expect(ShellLayout.mode(forWidth: width) == .railExpanded, "\(width)")
    }
    // Extra large: the full navigation drawer.
    for width: CGFloat in [1600, 1700, 2560] {
        #expect(ShellLayout.mode(forWidth: width) == .drawer, "\(width)")
    }
    // A width that is not a number, or negative, is the narrowest.
    #expect(ShellLayout.mode(forWidth: .nan) == .rail)
    #expect(ShellLayout.mode(forWidth: -10) == .rail)
    // Every mode agrees with the class rule the components already follow: the rail below expanded, a drawer form from expanded up.
    for width: CGFloat in [640, 839, 840, 1199, 1200, 1700] {
        let mode = ShellLayout.mode(forWidth: width)
        #expect(mode.navigationLayout == MaterialNavigationLayout.forWidth(width), "\(width)")
        #expect(mode == ShellLayout.mode(for: MaterialSizeClass.forWidth(width)))
    }
}

@Test func shellModeNamesItsSizeClasses() {
    #expect(ShellLayout.mode(for: .compact) == .rail)
    #expect(ShellLayout.mode(for: .medium) == .rail)
    #expect(ShellLayout.mode(for: .expanded) == .railExpanded)
    #expect(ShellLayout.mode(for: .large) == .railExpanded)
    #expect(ShellLayout.mode(for: .extraLarge) == .drawer)
}

@Test func navigationWidthsAreTheComponentsOwn() {
    #expect(ShellLayout.navigationWidth(for: .rail) == MaterialNavigationMetrics.railWidth)
    #expect(ShellLayout.navigationWidth(for: .railExpanded) == MaterialNavigationMetrics.drawerMinimumWidth)
    #expect(ShellLayout.navigationWidth(for: .drawer) == MaterialNavigationMetrics.drawerWidth)
    // The rail grows with larger text (the rail's own rule); the drawer forms do not.
    #expect(ShellLayout.navigationWidth(for: .rail, textScale: 1.65) == MaterialNavigationMetrics.railWidth(textScale: 1.65))
    #expect(ShellLayout.navigationWidth(for: .drawer, textScale: 1.65) == MaterialNavigationMetrics.drawerWidth)
}

@Test func contentWidthCapsAtTheDocumentedColumn() {
    // docs/design-system-classic.md, "Page column": form pages about 704 wide, hub pages 980, Backup & Sync 820, Macros (and the other wide tables) 1100.
    #expect(ShellLayout.contentMaxWidth(for: .form) == 704)
    #expect(ShellLayout.contentMaxWidth(for: .hub) == 980)
    #expect(ShellLayout.contentMaxWidth(for: .backup) == 820)
    #expect(ShellLayout.contentMaxWidth(for: .wide) == 1100)
    for column in ShellLayout.Column.allCases {
        let cap = ShellLayout.contentMaxWidth(for: column)
        // Narrower room than the column: the content takes the room. Wider: it stops at the column.
        #expect(ShellLayout.contentWidth(available: 500, column: column) == 500)
        #expect(ShellLayout.contentWidth(available: cap, column: column) == cap)
        #expect(ShellLayout.contentWidth(available: cap + 1, column: column) == cap)
        #expect(ShellLayout.contentWidth(available: 4000, column: column) == cap)
        #expect(ShellLayout.contentWidth(available: -5, column: column) == 0)
        #expect(ShellLayout.contentWidth(available: .nan, column: column) == 0)
    }
    // The pinned page header lines up with the form column and its 20 point sides (the 744 the header has always used).
    #expect(ShellLayout.headerColumn(for: .form, side: 20) == 744)
}

@Test func contentAtTheNarrowestWindowIsNeverSqueezed() {
    // The window's least width is 640: the rail and the content take it all, and the content keeps at least the old content pane's 400.
    #expect(ShellLayout.minimumWindowWidth == 640)
    let left = ShellLayout.contentRoom(windowWidth: ShellLayout.minimumWindowWidth, detail: nil)
    #expect(left == 640 - MaterialNavigationMetrics.railWidth)
    #expect(left >= 400)
}

@Test func detailIsAPaneOnlyFromExpandedAndOnlyWhereAPageHasSome() {
    // No detail: no pane and no sheet, at any width (no page depends on a permanent third pane).
    for width: CGFloat in [640, 900, 1280, 1700] {
        #expect(ShellLayout.detail(forWidth: width, pageHasDetail: false) == nil)
    }
    #expect(ShellLayout.detail(forWidth: 640, pageHasDetail: true) == .sideSheet)
    #expect(ShellLayout.detail(forWidth: 839, pageHasDetail: true) == .sideSheet)
    #expect(ShellLayout.detail(forWidth: 840, pageHasDetail: true) == .supportingPane)
    #expect(ShellLayout.detail(forWidth: 1280, pageHasDetail: true) == .supportingPane)
    #expect(ShellLayout.detail(forWidth: 1700, pageHasDetail: true) == .supportingPane)
    // The same rule as the inspector's own (MaterialInspectorPresentation).
    for width: CGFloat in [640, 839, 840, 1280] {
        #expect(ShellLayout.detail(forWidth: width, pageHasDetail: true) == MaterialInspectorPresentation.forWidth(width))
    }
}

@Test func supportingPaneLeavesTheContentRoom() {
    // Expanded is the tight one: the pane is narrower there, and the content still has more than the old 260 point inspector beside it.
    #expect(ShellLayout.supportingPaneWidth(forWidth: 900) == 280)
    #expect(ShellLayout.supportingPaneWidth(forWidth: 1280) == MaterialSheetMetrics.supportingPaneWidth)
    #expect(ShellLayout.supportingPaneWidth(forWidth: 1700) == MaterialSheetMetrics.supportingPaneWidth)
    for width: CGFloat in [840, 900, 1199, 1200, 1280, 1700] {
        let room = ShellLayout.contentRoom(windowWidth: width, detail: .supportingPane)
        #expect(room >= 320, "\(width): \(room)")
        // From large up the Buttons page keeps the 640 it needs to hold its picture beside its list.
        if width >= 1280 { #expect(room >= 640, "\(width): \(room)") }
        #expect(room + ShellLayout.supportingPaneWidth(forWidth: width) + ShellLayout.navigationWidth(for: ShellLayout.mode(forWidth: width)) == width)
    }
    // A side sheet floats over the content, so it takes none of the content's room.
    #expect(ShellLayout.contentRoom(windowWidth: 640, detail: .sideSheet) == ShellLayout.contentRoom(windowWidth: 640, detail: nil))
}

@Test func everyTextPairingTheShellDrawsIsReadable() {
    // The search view's rows, headers and key hints (on surface container high and highest), the selected row (secondary container), the supporting pane
    // (surface container low) and the drawer's device card (surface): text at 4.5 : 1, the "Runs" chip's outline and the result icons at 3 : 1.
    let text: [(MaterialRole, MaterialRole)] = [
        (.onSurface, .surfaceContainerHigh), (.onSurfaceVariant, .surfaceContainerHigh), (.onSurfaceVariant, .surfaceContainerHighest),
        (.onSecondaryContainer, .secondaryContainer), (.onSurface, .surfaceContainerLow), (.onSurfaceVariant, .surfaceContainerLow),
        (.onSurfaceVariant, .surface), (.onSurface, .surface),
    ]
    let marks: [(MaterialRole, MaterialRole)] = [(.outline, .surfaceContainerHigh), (.onPrimaryContainer, .primaryContainer), (.onSurfaceVariant, .surfaceContainerHighest)]
    for seed in ColourSeed.allCases {
        for dark in [false, true] {
            for contrast in [MaterialContrast.standard, .high] {
                let s = MaterialScheme.make(seed: seed.seedColour(systemAccent: nil), dark: dark, contrast: contrast)
                for (fg, bg) in text { #expect(Contrast.ratio(s[fg], on: s[bg]) >= 4.5, "\(fg) on \(bg), \(seed) \(dark ? "dark" : "light") \(contrast)") }
                for (fg, bg) in marks { #expect(Contrast.ratio(s[fg], on: s[bg]) >= 3, "\(fg) on \(bg), \(seed) \(dark ? "dark" : "light") \(contrast)") }
            }
        }
    }
}
