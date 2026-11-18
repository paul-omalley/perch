import Foundation
import Testing
@testable import RemapperCore

// The numbers and rules behind the Material top app bar, dialog, menu, tooltip, search bar and view, and sheet, and every text pairing the
// container and navigation components draw. Official values are named in MaterialTopAppBar.swift, MaterialOverlayControls.swift,
// MaterialNavigationControls.swift and MaterialSnackbarQueue.swift. (The navigation and snackbar rules have their own suites.)

@Suite("Material containers") struct MaterialContainerTests {
    // MARK: Schemes

    private static var schemes: [(name: String, scheme: MaterialScheme)] { schemesWithContrast.map { ($0.name, $0.scheme) } }

    private static var schemesWithContrast: [(name: String, scheme: MaterialScheme, high: Bool)] {
        var out: [(String, MaterialScheme, Bool)] = []
        for seed in ColourSeed.allCases {
            for dark in [false, true] {
                for contrast in [MaterialContrast.standard, .high] {
                    out.append(("\(seed) \(dark ? "dark" : "light") \(contrast)",
                                MaterialScheme.make(seed: seed.seedColour(systemAccent: nil), dark: dark, contrast: contrast), contrast == .high))
                }
            }
        }
        return out
    }

    private static let green = MaterialScheme.make(seed: ColourSeed.perchGreen.seedColour(systemAccent: nil), dark: false, contrast: .standard)

    private static let layers = [0, MaterialStateLayer.hover, MaterialStateLayer.focus, MaterialStateLayer.pressed]

    private static func ratio(_ foreground: MaterialRole, on background: MaterialRole, layerRole: MaterialRole? = nil, layer: Double = 0,
                              in s: MaterialScheme) -> Double {
        let base = layer == 0 || layerRole == nil ? s[background] : MaterialStateLayer.layered(s[layerRole!], over: s[background], opacity: layer)
        return Contrast.ratio(s[foreground], on: base)
    }

    /// Holds `foreground` on `background` (with each state layer of `layerRole` over it) to 4.5 : 1 in every scheme.
    private static func expectReadable(_ foreground: MaterialRole, on background: MaterialRole, layerRole: MaterialRole? = nil, _ what: String) {
        for (name, s) in schemes {
            for layer in layers {
                let r = ratio(foreground, on: background, layerRole: layerRole, layer: layer, in: s)
                #expect(r >= Contrast.minimumText, "\(what) in \(name), layer \(layer): \(String(format: "%.2f", r))")
            }
        }
    }

    // MARK: Top app bar

    @Test func appBarHeightsAreTheOfficialOnes() {
        typealias M = MaterialTopAppBarMetrics
        #expect(MaterialTopAppBarStyle.allCases.map { M.expandedHeight(style: $0, hasSubtitle: false) } == [64, 112, 120])
        #expect(MaterialTopAppBarStyle.allCases.map { M.expandedHeight(style: $0, hasSubtitle: true) } == [64, 136, 152])
        #expect(M.collapsedHeight == 64 && M.iconSize == 24 && M.horizontalPadding == 4)
        #expect(M.collapseRange(style: .small, hasSubtitle: true) == 0)
        #expect(M.collapseRange(style: .medium, hasSubtitle: false) == 48 && M.collapseRange(style: .medium, hasSubtitle: true) == 72)
        #expect(M.collapseRange(style: .large, hasSubtitle: false) == 56 && M.collapseRange(style: .large, hasSubtitle: true) == 88)
        #expect(M.mediumTitleBottomPadding == 24 && M.largeTitleBottomPadding == 28)
        #expect(M.titleBottomPadding(style: .medium) == 24 && M.titleBottomPadding(style: .large) == 28)
        #expect(M.titleInset == 16 - M.horizontalPadding)
        #expect(M.iconsBottom == 52, "40 point icons centred in the 64 point row")
        // A one line title and its subtitle fit under the icons at rest (the big title is clipped above the icons' bottom edge).
        for (style, subtitle, titleRole, subtitleRole) in [(MaterialTopAppBarStyle.medium, false, MaterialTypeRole.headlineMedium, MaterialTypeRole?.none),
                                                          (.medium, true, .headlineMedium, .labelLarge), (.large, true, .displaySmall, .titleMedium)] {
            let text = MaterialTextStyle.style(titleRole).lineHeight + (subtitleRole.map { MaterialTextStyle.style($0).lineHeight } ?? 0)
            #expect(M.iconsBottom + text + M.titleBottomPadding(style: style) <= M.expandedHeight(style: style, hasSubtitle: subtitle), "\(style) subtitle \(subtitle)")
        }
        #expect(M.scrolledElevation == MaterialElevation.points(level: 2))
    }

    @Test func appBarTypeAndColourRolesAreTheOfficialOnes() {
        typealias M = MaterialTopAppBarMetrics
        #expect(M.titleRole(style: .small, expanded: true) == .titleLarge && M.titleRole(style: .medium, expanded: false) == .titleLarge)
        #expect(M.titleRole(style: .medium, expanded: true) == .headlineMedium && M.titleRole(style: .large, expanded: true) == .displaySmall)
        #expect(M.subtitleRole(style: .small, expanded: true) == .labelMedium && M.subtitleRole(style: .medium, expanded: true) == .labelLarge)
        #expect(M.subtitleRole(style: .large, expanded: true) == .titleMedium && M.subtitleRole(style: .large, expanded: false) == .labelMedium)
        #expect(M.containerRole == .surface && M.scrolledContainerRole == .surfaceContainer)
        #expect(M.titleRole == .onSurface && M.subtitleRole == .onSurfaceVariant)
        #expect(M.leadingIconRole == .onSurface && M.trailingIconRole == .onSurfaceVariant)
    }

    @Test func theCollapseFractionFollowsTheScrollOffset() {
        func f(_ offset: CGFloat, _ style: MaterialTopAppBarStyle = .medium, subtitle: Bool = false) -> Double {
            MaterialTopAppBarLogic.collapsedFraction(scrollOffset: offset, style: style, hasSubtitle: subtitle)
        }
        #expect(f(0) == 0 && f(-30) == 0, "no scroll, and the rubber band, are expanded")
        #expect(f(24) == 0.5, "half of a 48 point range")
        #expect(f(48) == 1 && f(5000) == 1, "fully collapsed, and no further")
        #expect(f(36, .medium, subtitle: true) == 0.5, "a 72 point range with a subtitle")
        #expect(f(28, .large) == 0.5)
        #expect(f(.nan) == 0 && f(.infinity) == 0 && f(-.infinity) == 0, "not a number or infinity is expanded")
        // A small bar has no range: it is 0 until content moves under it, then 1 (which only changes its colour).
        #expect(f(0, .small) == 0 && f(1, .small) == 1 && f(500, .small) == 1)
    }

    @Test func theBarShrinksWithTheFractionAndNeverBelowTheCollapsedHeight() {
        func h(_ style: MaterialTopAppBarStyle, _ sub: Bool, _ fraction: Double) -> CGFloat { MaterialTopAppBarLogic.height(style: style, hasSubtitle: sub, fraction: fraction) }
        #expect(h(.medium, false, 0) == 112 && h(.medium, false, 1) == 64 && h(.medium, false, 0.5) == 88)
        #expect(h(.large, true, 0) == 152 && h(.large, true, 1) == 64)
        #expect(h(.small, false, 0) == 64 && h(.small, false, 1) == 64)
        #expect(h(.large, false, -3) == 120 && h(.large, false, 9) == 64, "out of range fractions clamp")
    }

    @Test func reduceMotionSwitchesInsteadOfInterpolating() {
        for fraction in stride(from: 0.0, through: 1.0, by: 0.05) {
            let shown = MaterialTopAppBarLogic.displayedFraction(fraction, reduceMotion: true)
            #expect(shown == 0 || shown == 1, "\(fraction) draws as expanded or collapsed")
            #expect(MaterialTopAppBarLogic.displayedFraction(fraction, reduceMotion: false) == fraction)
        }
        #expect(MaterialTopAppBarLogic.displayedFraction(0.49, reduceMotion: true) == 0)
        #expect(MaterialTopAppBarLogic.displayedFraction(0.5, reduceMotion: true) == 1)
        // So the two titles never cross-fade: one is fully shown and the other fully hidden.
        for f in [0.0, 1.0] {
            let expanded = MaterialTopAppBarLogic.expandedTitleOpacity(fraction: f), collapsed = MaterialTopAppBarLogic.collapsedTitleOpacity(fraction: f)
            #expect(expanded + collapsed == 1 && (expanded == 0 || expanded == 1))
        }
        #expect(MaterialTopAppBarLogic.height(style: .large, hasSubtitle: false, fraction: MaterialTopAppBarLogic.displayedFraction(0.3, reduceMotion: true)) == 120)
    }

    @Test func theTwoTitlesCrossFadeLikeCompose() {
        #expect(MaterialTopAppBarLogic.expandedTitleOpacity(fraction: 0) == 1 && MaterialTopAppBarLogic.expandedTitleOpacity(fraction: 1) == 0)
        #expect(MaterialTopAppBarLogic.expandedTitleOpacity(fraction: 0.25) == 0.75)
        #expect(MaterialTopAppBarLogic.collapsedTitleOpacity(fraction: 0) == 0 && MaterialTopAppBarLogic.collapsedTitleOpacity(fraction: 1) == 1)
        #expect(MaterialTopAppBarLogic.collapsedTitleOpacity(fraction: 0.5) < 0.1, "stays hidden until nearly collapsed (cubic-bezier 0.8, 0, 0.8, 0.15)")
        #expect(MaterialTopAppBarLogic.collapsedTitleOpacity(fraction: 0.9) < 1)
        var last = 0.0
        for f in stride(from: 0.0, through: 1.0, by: 0.05) {
            let o = MaterialTopAppBarLogic.collapsedTitleOpacity(fraction: f)
            #expect(o >= last - 1e-9, "never goes back"); last = o
        }
        #expect(!MaterialTopAppBarLogic.collapsedTitleIsAccessible(fraction: 0.49) && MaterialTopAppBarLogic.collapsedTitleIsAccessible(fraction: 0.5))
    }

    @Test func theContainerMovesFromSurfaceToSurfaceContainer() {
        let s = Self.green
        #expect(MaterialTopAppBarLogic.containerColour(in: s, fraction: 0) == s[.surface])
        #expect(MaterialTopAppBarLogic.containerColour(in: s, fraction: 1) == s[.surfaceContainer])
        #expect(MaterialTopAppBarLogic.containerMix(fraction: 0) == 0 && MaterialTopAppBarLogic.containerMix(fraction: 1) == 1)
        #expect(MaterialTopAppBarLogic.containerMix(fraction: 0.5) < 0.5, "FastOutLinearIn starts slowly")
        #expect(MaterialTopAppBarLogic.elevation(fraction: 0) == 0 && MaterialTopAppBarLogic.elevation(fraction: 1) == 3)
        #expect(MaterialTopAppBarLogic.containerMix(fraction: -1) == 0 && MaterialTopAppBarLogic.containerMix(fraction: 2) == 1)
    }

    @Test func appBarTextIsReadableOnTheContainerAtEveryFraction() {
        for (name, s) in Self.schemes {
            for fraction in stride(from: 0.0, through: 1.0, by: 0.125) {
                let bg = MaterialTopAppBarLogic.containerColour(in: s, fraction: fraction)
                for role in [MaterialTopAppBarMetrics.titleRole, MaterialTopAppBarMetrics.subtitleRole] {
                    let r = Contrast.ratio(s[role], on: bg)
                    #expect(r >= Contrast.minimumText, "\(role) in \(name) at \(fraction): \(String(format: "%.2f", r))")
                }
            }
        }
    }

    // MARK: Dialog

    @Test func dialogSizesAreTheOfficialOnes() {
        typealias M = MaterialDialogMetrics
        #expect(M.minWidth == 280 && M.maxWidth == 560 && M.padding == 24 && M.iconSize == 24)
        #expect(M.titleBottomSpace == 16 && M.bodyBottomSpace == 24 && M.actionSpace == 8 && M.iconBottomSpace == 16)
        #expect(M.corner == .extraLarge && M.elevation == MaterialElevation.points(level: 3))
        #expect(M.titleRole == .headlineSmall && M.messageRole == .bodyMedium && M.actionRole == .labelLarge)
        #expect(M.container == .surfaceContainerHigh && M.title == .onSurface && M.message == .onSurfaceVariant && M.action == .primary && M.icon == .secondary)
        #expect(M.container == PerchRoles.sheet, "the sheet background Perch had is Material's dialog container")
    }

    @Test func dialogWidthFollowsItsContentWithinItsLimitsAndTheRoom() {
        typealias M = MaterialDialogMetrics
        #expect(M.width(content: 100, available: 1000) == 280)
        #expect(M.width(content: 400, available: 1000) == 400)
        #expect(M.width(content: 900, available: 1000) == 560)
        #expect(M.width(content: 400, available: 360) == 312, "24 of room each side")
        #expect(M.width(content: 400, available: 200) == 200, "never wider than the window")
    }

    @Test func aDialogMessageScrollsOnlyWhenItWouldNotFitTheScreen() {
        typealias M = MaterialDialogMetrics
        #expect(M.minMessageHeight == 260, "13 lines of body medium")
        #expect(M.maxMessageHeight(screenHeight: 900) == 540 && M.maxMessageHeight(screenHeight: 1200) == 720, "60 percent of the screen")
        #expect(M.maxMessageHeight(screenHeight: 300) == 260, "never under 13 lines")
        #expect(!M.scrollsMessage("This replaces your button bindings and every setting with the defaults.", screenHeight: 800))
        #expect(!M.scrollsMessage("", screenHeight: 800), "no message, nothing to scroll")
        // The firmware dialog's message is the longest one written by hand: about 520 characters, 8 lines.
        let firmware = String(repeating: "Do not unplug the keyboard until it finishes. ", count: 11)
        #expect(!M.scrollsMessage(firmware, screenHeight: 800))
        // The keyboard-layout question lists one line per changed key (up to 14), then a note and a long warning: 22 lines. It must NOT scroll on a 13 inch
        // MacBook Air (about 875 points usable) or even on a 740 point one; the first version hid its end behind a 260 point cap (review I3).
        let keyLines = (1...14).map { "Layer \($0 % 2 + 2), row \($0) column 2: \($0 % 2 == 0 ? "Win" : "Opt") to \($0 % 2 == 0 ? "\u{2325} Opt" : "Win")" }
        let layout = "24 keys on the Windows layers will change. A backup is saved first and one Undo takes the whole copy back. Keys that only exist on one system are left alone.\n\n"
            + keyLines.joined(separator: "\n") + "\n\u{2026}and 10 more.\n\nThe two sets differ in more than the modifier keys (macros, the function row and so on), and this copy replaces all of it."
        #expect(M.estimatedMessageLines(layout) >= 20 && M.estimatedMessageLines(layout) <= 24)
        #expect(!M.scrollsMessage(layout, screenHeight: 875) && !M.scrollsMessage(layout, screenHeight: 740))
        // A message far past a screen still scrolls.
        let huge = (1...80).map { "Layer 2, row \($0) column 2: Win to Opt" }.joined(separator: "\n")
        #expect(M.scrollsMessage(huge, screenHeight: 875))
        #expect(M.estimatedMessageLines("one\ntwo\n\nthree") == 4, "a blank line is a line")
        #expect(M.estimatedMessageLines(String(repeating: "x", count: 71)) == 2, "one character past a line wraps")
    }

    @Test func theKeysMoveALongMessageByLinesAndPagesAndStayInsideIt() {
        typealias S = MaterialDialogScroll
        // A 1000 point message in a 400 point viewport: the last offset is 600.
        func at(_ k: S.Key, _ offset: CGFloat) -> CGFloat { S.target(k, offset: offset, viewport: 400, content: 1000) }
        #expect(at(.down, 0) == 20 && at(.up, 20) == 0 && at(.up, 0) == 0, "a line, never above the top")
        #expect(at(.pageDown, 0) == 380 && at(.pageUp, 380) == 0, "a page is the viewport less a line")
        #expect(at(.pageDown, 500) == 600 && at(.down, 600) == 600, "never past the end")
        #expect(at(.home, 333) == 0 && at(.end, 0) == 600)
        #expect(S.target(.end, offset: 0, viewport: 400, content: 300) == 0, "content that fits has nowhere to go")
        #expect(S.target(.pageDown, offset: 0, viewport: 10, content: 1000) == 20, "a tiny viewport still moves a line")
    }

    @Test func escapeCancelsReturnPressesTheDefaultAndSpacePressesTheFocusedButton() {
        typealias L = MaterialDialogLogic
        #expect(L.outcome(for: .escape, focused: .confirm, isDestructive: false, hasDismiss: true) == .press(.dismiss))
        #expect(L.outcome(for: .escape, focused: nil, isDestructive: true, hasDismiss: true) == .press(.dismiss))
        #expect(L.outcome(for: .escape, focused: nil, isDestructive: false, hasDismiss: false) == .press(.confirm), "a dialog with one button: Escape presses it")
        #expect(L.outcome(for: .return, focused: .dismiss, isDestructive: false, hasDismiss: true) == .press(.confirm), "Return presses the default whatever has focus")
        #expect(L.outcome(for: .return, focused: nil, isDestructive: false, hasDismiss: true) == .press(.confirm))
        #expect(L.outcome(for: .return, focused: .confirm, isDestructive: true, hasDismiss: true) == .press(.dismiss), "a destructive dialog's default is Cancel")
        #expect(L.outcome(for: .return, focused: nil, isDestructive: true, hasDismiss: false) == .press(.confirm), "no Cancel to fall back on")
        #expect(L.outcome(for: .space, focused: .confirm, isDestructive: true, hasDismiss: true) == .press(.confirm), "Space presses a focused Confirm even if destructive")
        #expect(L.outcome(for: .space, focused: .dismiss, isDestructive: false, hasDismiss: true) == .press(.dismiss))
        #expect(L.outcome(for: .space, focused: nil, isDestructive: false, hasDismiss: true) == .ignore)
    }

    @Test func theButtonsAreInDrawnOrderAndTheDefaultOpensFocused() {
        #expect(MaterialDialogLogic.buttons(hasDismiss: true) == [.dismiss, .confirm] && MaterialDialogLogic.buttons(hasDismiss: false) == [.confirm])
        #expect(MaterialDialogLogic.defaultButton(isDestructive: false, hasDismiss: true) == .confirm)
        #expect(MaterialDialogLogic.defaultButton(isDestructive: true, hasDismiss: true) == .dismiss)
        #expect(MaterialDialogLogic.defaultButton(isDestructive: true, hasDismiss: false) == .confirm)
        #expect(MaterialDialogLogic.index(of: .confirm, hasDismiss: true) == 1 && MaterialDialogLogic.index(of: .confirm, hasDismiss: false) == 0)
        #expect(MaterialDialogLogic.index(of: .dismiss, hasDismiss: false) == nil)
    }

    // MARK: Focus trap

    @Test func focusThatLeavesTheEndsIsSentBackInside() {
        #expect(MaterialFocusTrap.redirect(from: .endGuard, elementCount: 2) == 0, "Tab past the last goes to the first")
        #expect(MaterialFocusTrap.redirect(from: .startGuard, elementCount: 2) == 1, "Shift-Tab before the first goes to the last")
        #expect(MaterialFocusTrap.redirect(from: .startGuard, elementCount: nil) == 0, "a layer that does not know its elements keeps focus on the first")
        #expect(MaterialFocusTrap.redirect(from: .element(1), elementCount: 2) == nil)
        #expect(MaterialFocusTrap.redirect(from: .startGuard, elementCount: 0) == 0)
    }

    @Test func tabGoesRoundAndNeverOut() {
        #expect(MaterialFocusTrap.next(from: 0, count: 2, backward: false) == 1)
        #expect(MaterialFocusTrap.next(from: 1, count: 2, backward: false) == 0)
        #expect(MaterialFocusTrap.next(from: 0, count: 2, backward: true) == 1)
        #expect(MaterialFocusTrap.next(from: nil, count: 3, backward: false) == 0 && MaterialFocusTrap.next(from: nil, count: 3, backward: true) == 2)
        #expect(MaterialFocusTrap.next(from: 7, count: 3, backward: false) == 0, "an index that is not there starts again")
        #expect(MaterialFocusTrap.next(from: 0, count: 0, backward: false) == nil)
        #expect(MaterialFocusTrap.next(from: 0, count: 1, backward: false) == 0)
    }

    // MARK: Scrim and elevation

    @Test func theScrimAndElevationLevelsAreTheOfficialOnes() {
        #expect(MaterialScrimMetrics.opacity == 0.32 && MaterialScrimMetrics.role == .scrim)
        #expect(MaterialElevation.levels == [0, 1, 3, 6, 8, 12])
        #expect(MaterialElevation.points(level: -1) == 0 && MaterialElevation.points(level: 9) == 12)
    }

    // MARK: Menu

    @Test func menuSizesAreTheOfficialOnes() {
        typealias M = MaterialMenuMetrics
        #expect(M.itemHeight == 44 && M.itemLeadingSpace == 16 && M.itemTrailingSpace == 16 && M.itemVerticalSpace == 8 && M.itemBetweenSpace == 12)
        #expect(M.iconSize == 20 && M.itemGap == 2 && M.minWidth == 112 && M.maxWidth == 280)
        #expect(M.containerCorner == .large && M.elevation == MaterialElevation.points(level: 2) && M.container == .surfaceContainerLow)
        #expect(M.labelRole == .labelLarge && M.supportingRole == .bodySmall)
        #expect(M.anchorHeight == 40 && M.anchorTrailingIconSize == 18 && M.anchorOutlineWidth == 1 && M.anchorCorner == .full)
        #expect(M.itemHeight >= MaterialButtonMetrics.minimumHitTarget && M.anchorHeight >= MaterialButtonMetrics.minimumHitTarget)
        #expect(MaterialCorner.large.radius(forHeight: 100) - M.containerPadding == MaterialCorner.medium.radius(forHeight: 100), "item corners are concentric in the container's")
    }

    @Test func menuItemCornersAndColours() {
        typealias M = MaterialMenuMetrics
        #expect(M.corners(index: 0, count: 3, selected: false) == M.Corners(top: .medium, bottom: .extraSmall))
        #expect(M.corners(index: 1, count: 3, selected: false) == M.Corners(top: .extraSmall, bottom: .extraSmall))
        #expect(M.corners(index: 2, count: 3, selected: false) == M.Corners(top: .extraSmall, bottom: .medium))
        #expect(M.corners(index: 1, count: 3, selected: true) == M.Corners(top: .medium, bottom: .medium))
        #expect(M.corners(index: 0, count: 1, selected: false) == M.Corners(top: .medium, bottom: .medium))
        let selected = M.itemColours(selected: true)
        #expect(selected.container == .tertiaryContainer && selected.label == .onTertiaryContainer && selected.layer == .onTertiaryContainer)
        let plain = M.itemColours(selected: false)
        #expect(plain.container == nil && plain.label == .onSurface && plain.icon == .onSurfaceVariant && plain.supporting == .onSurfaceVariant)
    }

    @Test func menuWidthFitsItsContentAndTheAnchor() {
        typealias M = MaterialMenuMetrics
        #expect(M.width(content: 50, anchor: 0) == 112)
        #expect(M.width(content: 200, anchor: 100) == 200)
        #expect(M.width(content: 400, anchor: 100) == 280)
        #expect(M.width(content: 100, anchor: 300) == 300, "at least as wide as its anchor, even past 280")
    }

    @Test func menuAnchorColoursFollowTheOutlinedMenuButton() {
        typealias M = MaterialMenuMetrics
        let rest = M.anchorColours(interaction: .rest, open: false, disabled: false)
        #expect(rest.label == MaterialPaint(.primary) && rest.outline == MaterialPaint(.outline))
        #expect(M.anchorColours(interaction: .focused, open: false, disabled: false).outline == MaterialPaint(.primary))
        #expect(M.anchorColours(interaction: .rest, open: true, disabled: false).outline == MaterialPaint(.primary))
        let off = M.anchorColours(interaction: .hovered, open: false, disabled: true)
        #expect(off.label.role == .onSurface && off.label.opacity == 0.38 && off.outline.opacity == 0.12)
    }

    @Test func menuKeysMoveTheHighlightAndChoose() {
        typealias L = MaterialMenuLogic
        let enabled = [true, true, false, true]
        #expect(L.initialHighlight(selected: 3, enabled: enabled) == 3)
        #expect(L.initialHighlight(selected: 2, enabled: enabled) == 0, "a disabled chosen item cannot take the highlight")
        #expect(L.initialHighlight(selected: nil, enabled: enabled) == 0)
        #expect(L.initialHighlight(selected: nil, enabled: [false, false]) == nil)
        #expect(L.action(for: .down, highlight: 1, enabled: enabled) == .highlight(3), "skips the disabled item")
        #expect(L.action(for: .down, highlight: 3, enabled: enabled) == .highlight(0), "wraps")
        #expect(L.action(for: .up, highlight: 0, enabled: enabled) == .highlight(3))
        #expect(L.action(for: .home, highlight: 3, enabled: enabled) == .highlight(0) && L.action(for: .end, highlight: 0, enabled: enabled) == .highlight(3))
        #expect(L.action(for: .return, highlight: 1, enabled: enabled) == .choose(1) && L.action(for: .space, highlight: 3, enabled: enabled) == .choose(3))
        #expect(L.action(for: .return, highlight: 2, enabled: enabled) == .ignore, "a disabled item cannot be chosen")
        #expect(L.action(for: .return, highlight: nil, enabled: enabled) == .ignore)
        #expect(L.action(for: .escape, highlight: 1, enabled: enabled) == .close && L.action(for: .tab, highlight: 1, enabled: enabled) == .close)
        #expect(L.action(for: .down, highlight: nil, enabled: enabled) == .highlight(0))
        #expect(L.action(for: .down, highlight: 0, enabled: [false]) == .ignore)
    }

    // MARK: Type to select

    @Test func typingAddsUpWithinASecondAndStartsAfreshAfterOne() {
        var t = MaterialTypeAhead()
        #expect(t.type("n", now: 0) == "n")
        #expect(t.type("e", now: 0.4) == "ne")
        #expect(t.type("w", now: 1.3) == "new", "0.9 seconds after the last key, still the same word")
        #expect(t.type("x", now: 2.4) == "x", "1.1 seconds later it starts again")
        t.reset()
        #expect(t.buffer == "")
    }

    @Test func typeToSelectMatchesTitlePrefixesIgnoringCaseAndAccents() {
        let titles = ["Apple", "avocado", "Banana", "Éclair", "Blueberry", "Cherry"]
        let on = [Bool](repeating: true, count: titles.count)
        #expect(MaterialTypeAhead.match(buffer: "b", titles: titles, enabled: on, from: nil) == 2)
        #expect(MaterialTypeAhead.match(buffer: "bl", titles: titles, enabled: on, from: 2) == 4, "a longer word finds the item that still matches")
        #expect(MaterialTypeAhead.match(buffer: "ban", titles: titles, enabled: on, from: 2) == 2, "and keeps the current item when it still matches")
        #expect(MaterialTypeAhead.match(buffer: "e", titles: titles, enabled: on, from: nil) == 3, "accents are ignored")
        #expect(MaterialTypeAhead.match(buffer: "CH", titles: titles, enabled: on, from: nil) == 5)
        #expect(MaterialTypeAhead.match(buffer: "z", titles: titles, enabled: on, from: nil) == nil)
        #expect(MaterialTypeAhead.match(buffer: "", titles: titles, enabled: on, from: nil) == nil)
    }

    @Test func aRepeatedLetterStepsThroughTheItemsThatStartWithIt() {
        let titles = ["Apple", "avocado", "Banana", "Apricot"]
        let on = [Bool](repeating: true, count: 4)
        #expect(MaterialTypeAhead.match(buffer: "a", titles: titles, enabled: on, from: nil) == 0)
        #expect(MaterialTypeAhead.match(buffer: "aa", titles: titles, enabled: on, from: 0) == 1)
        #expect(MaterialTypeAhead.match(buffer: "aaa", titles: titles, enabled: on, from: 1) == 3)
        #expect(MaterialTypeAhead.match(buffer: "aaaa", titles: titles, enabled: on, from: 3) == 0, "wraps")
        #expect(MaterialTypeAhead.match(buffer: "b", titles: titles, enabled: on, from: 2) == 2, "the only match is the current one")
    }

    @Test func typeToSelectSkipsDisabledItemsAndBadInput() {
        let titles = ["Alpha", "Alto", "Beta"]
        #expect(MaterialTypeAhead.match(buffer: "al", titles: titles, enabled: [false, true, true], from: nil) == 1)
        #expect(MaterialTypeAhead.match(buffer: "b", titles: titles, enabled: [true, true, false], from: nil) == nil)
        #expect(MaterialTypeAhead.match(buffer: "a", titles: titles, enabled: [true], from: nil) == nil, "mismatched arrays match nothing")
        #expect(MaterialTypeAhead.match(buffer: "a", titles: [], enabled: [], from: nil) == nil)
        #expect(MaterialTypeAhead.match(buffer: "a", titles: titles, enabled: [true, true, true], from: 99) == 0, "a stale current index starts at the top")
    }

    @Test func onlyPrintableKeysCountAsTyping() {
        var t = MaterialTypeAhead()
        #expect(t.isTypeable("a", now: 0) && t.isTypeable("7", now: 0) && t.isTypeable("é", now: 0))
        #expect(!t.isTypeable(" ", now: 0), "a space with nothing typed is for choosing")
        t.type("n", now: 0)
        #expect(t.isTypeable(" ", now: 0.5), "a space soon after letters is part of the word")
        #expect(!t.isTypeable(" ", now: 1.5), "a space a long time after is for choosing again")
        #expect(t.isActive(now: 1.0) && !t.isActive(now: 1.01))
        #expect(!t.isTypeable("\r", now: 0) && !t.isTypeable("\t", now: 0) && !t.isTypeable("\u{1B}", now: 0))
        #expect(!t.isTypeable("\u{F700}", now: 0) && !t.isTypeable(String(UnicodeScalar(UInt32(0xF728))!), now: 0), "arrow and function keys are not text")
        #expect(!t.isTypeable("", now: 0))
        t.reset()
        #expect(!t.isActive(now: 0))
    }

    // MARK: Popup placement

    @Test func aPopupOpensBelowItsAnchorWhenItFits() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let r = MaterialPopupPlacement.frame(anchor: CGRect(x: 100, y: 100, width: 200, height: 40), size: CGSize(width: 150, height: 300), screen: screen)
        #expect(!r.opensUpward)
        #expect(r.frame == CGRect(x: 100, y: 144, width: 200, height: 300), "left edges together, 4 below, as wide as the anchor")
    }

    @Test func aPopupFlipsAboveWhenThereIsNoRoomBelow() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let r = MaterialPopupPlacement.frame(anchor: CGRect(x: 100, y: 600, width: 200, height: 40), size: CGSize(width: 150, height: 300), screen: screen)
        #expect(r.opensUpward && r.frame == CGRect(x: 100, y: 296, width: 200, height: 300))
    }

    @Test func aPopupTooTallForEitherSideTakesTheLargerOneAndShortens() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let low = MaterialPopupPlacement.frame(anchor: CGRect(x: 0, y: 500, width: 100, height: 40), size: CGSize(width: 100, height: 900), screen: screen)
        #expect(low.opensUpward && low.frame.height == 500 - 4 - 8 && low.frame.minY == 8)
        let high = MaterialPopupPlacement.frame(anchor: CGRect(x: 0, y: 100, width: 100, height: 40), size: CGSize(width: 100, height: 900), screen: screen)
        #expect(!high.opensUpward && high.frame.maxY == 800 - 8 && high.frame.minY == 144)
    }

    @Test func aPopupStaysOnTheScreenSideways() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let right = MaterialPopupPlacement.frame(anchor: CGRect(x: 950, y: 100, width: 40, height: 40), size: CGSize(width: 200, height: 100), screen: screen)
        #expect(right.frame.maxX == 992 && right.frame.width == 200, "shifted left to keep its margin from the edge")
        let left = MaterialPopupPlacement.frame(anchor: CGRect(x: -50, y: 100, width: 40, height: 40), size: CGSize(width: 100, height: 100), screen: screen)
        #expect(left.frame.minX == 8)
        let huge = MaterialPopupPlacement.frame(anchor: CGRect(x: 0, y: 0, width: 40, height: 40), size: CGSize(width: 5000, height: 100), screen: screen)
        #expect(huge.frame.width == 984 && huge.frame.minX == 8, "never wider than the screen less its margins")
    }

    @Test func aPopupOnASecondDisplayIsPlacedInThatDisplaysSpace() {
        let screen = CGRect(x: 1000, y: -200, width: 1200, height: 900)
        let r = MaterialPopupPlacement.frame(anchor: CGRect(x: 2100, y: 100, width: 80, height: 40), size: CGSize(width: 150, height: 100), screen: screen)
        #expect(r.frame.maxX == 2192, "kept inside the second display, not the first")
    }

    @Test func theUpwardSpaceGivesTheSameAnswerAsTheDownwardOne() {
        // AppKit screen space: y grows up. A 1000 by 800 screen at (0, 0); an anchor near the TOP of the screen is at a high y.
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let nearTop = MaterialPopupPlacement.frameYUp(anchor: CGRect(x: 100, y: 660, width: 200, height: 40), size: CGSize(width: 150, height: 300), screen: screen)
        #expect(!nearTop.opensUpward, "below the anchor on screen is lower y")
        #expect(nearTop.frame == CGRect(x: 100, y: 660 - 4 - 300, width: 200, height: 300))
        let nearBottom = MaterialPopupPlacement.frameYUp(anchor: CGRect(x: 100, y: 60, width: 200, height: 40), size: CGSize(width: 150, height: 300), screen: screen)
        #expect(nearBottom.opensUpward && nearBottom.frame == CGRect(x: 100, y: 104, width: 200, height: 300), "flipped above, which is a higher y")
        // A second display above and to the right of the first.
        let second = CGRect(x: 1000, y: 200, width: 1200, height: 900)
        let there = MaterialPopupPlacement.frameYUp(anchor: CGRect(x: 2100, y: 600, width: 80, height: 40), size: CGSize(width: 150, height: 100), screen: second)
        #expect(there.frame.maxX == 2192 && second.contains(there.frame))
    }

    // MARK: Tooltip

    @Test func tooltipSizesAndColoursAreTheOfficialOnes() {
        typealias M = MaterialTooltipMetrics
        #expect(M.corner == .extraSmall && M.maxWidth == 200 && M.textRole == .bodySmall)
        #expect(M.container == .inverseSurface && M.text == .inverseOnSurface)
        #expect(M.showDelay == 0.5)
    }

    @Test func aTooltipShowsWhileHoveredOrFocusedUntilDismissed() {
        typealias L = MaterialTooltipLogic
        #expect(L.shouldShow(hovering: true, focused: false, dismissed: false, hasText: true))
        #expect(L.shouldShow(hovering: false, focused: true, dismissed: false, hasText: true))
        #expect(!L.shouldShow(hovering: false, focused: false, dismissed: false, hasText: true))
        #expect(!L.shouldShow(hovering: true, focused: true, dismissed: true, hasText: true), "Escape or a press dismisses it until the pointer leaves")
        #expect(!L.shouldShow(hovering: true, focused: false, dismissed: false, hasText: false))
    }

    // MARK: Search

    @Test func searchSizesAreTheOfficialOnes() {
        typealias M = MaterialSearchMetrics
        #expect(M.barHeight == 56 && M.barCorner == .full && M.barElevation == MaterialElevation.points(level: 3))
        #expect(M.leadingSpace == 16 && M.trailingSpace == 16 && M.iconSize == 24 && M.iconTextSpace == 16 && M.textRole == .bodyLarge)
        #expect(M.viewHeaderHeight == 56 && M.viewCorner == .extraLarge && M.viewElevation == MaterialElevation.points(level: 3))
        #expect(M.barContainer == .surfaceContainerHigh && M.viewContainer == .surfaceContainerHigh)
        #expect(M.input == .onSurface && M.supporting == .onSurfaceVariant && M.divider == .outline)
        #expect(M.viewWidth(available: 2000) == 720 && M.viewWidth(available: 640) == 608 && M.viewWidth(available: 20) == 0 && M.viewWidth(available: 0) == 0)
    }

    // MARK: Sheet

    @Test func sheetSizesCornersAndContainersAreTheOfficialOnes() {
        typealias M = MaterialSheetMetrics
        #expect(M.sideDockedWidth == 256 && M.handleWidth == 32 && M.handleHeight == 4 && M.handleOpacity == 0.4)
        #expect(M.container(kind: .side) == .surfaceContainerLow && M.container(kind: .bottom) == .surfaceContainerLow)
        #expect(M.container(kind: .centred) == PerchRoles.sheet, "a centred sheet is what the native sheet background was")
        #expect(M.elevation(kind: .side) == 1 && M.elevation(kind: .bottom) == 1 && M.elevation(kind: .centred) == 6)
        #expect(M.corners(kind: .side) == M.Corners(topLeading: .large, bottomLeading: .large, bottomTrailing: .none, topTrailing: .none))
        #expect(M.corners(kind: .bottom) == M.Corners(topLeading: .extraLarge, bottomLeading: .none, bottomTrailing: .none, topTrailing: .extraLarge))
        #expect(M.corners(kind: .centred).topLeading == .extraLarge && M.corners(kind: .centred).bottomTrailing == .extraLarge)
        #expect(M.closesOnEscape)
    }

    @Test func sheetWidthFollowsTheRoom() {
        typealias M = MaterialSheetMetrics
        #expect(M.width(kind: .side, requested: nil, available: 1000) == 360)
        #expect(M.width(kind: .side, requested: 500, available: 1000) == 500)
        #expect(M.width(kind: .side, requested: nil, available: 400) == 344, "leaves a 56 point strip of scrim")
        #expect(M.width(kind: .side, requested: 100, available: 1000) == 256, "never under the docked width")
        #expect(M.width(kind: .side, requested: nil, available: 300) == 256)
        #expect(M.width(kind: .centred, requested: nil, available: 1000) == 640)
        #expect(M.width(kind: .centred, requested: nil, available: 500) == 452)
        #expect(M.width(kind: .bottom, requested: 300, available: 1000) == 300)
    }

    @Test func anInspectorIsAPaneFromTheExpandedWidthAndASideSheetBelow() {
        #expect(MaterialInspectorPresentation.forWidth(640) == .sideSheet)
        #expect(MaterialInspectorPresentation.forWidth(839) == .sideSheet)
        #expect(MaterialInspectorPresentation.forWidth(840) == .supportingPane)
        #expect(MaterialInspectorPresentation.forWidth(1280) == .supportingPane)
        #expect(MaterialSheetMetrics.supportingPaneWidth == 360)
    }

    // MARK: Contrast of every text pairing

    @Test func navigationTextIsReadableOnTheSurface() {
        // Rail labels (secondary when chosen, on-surface while hovered or focused, on-surface-variant otherwise) sit on the surface with no wash.
        for role in MaterialNavigationMetrics.textOnSurface { Self.expectReadable(role, on: .surface, "rail label \(role) on the surface") }
        // Drawer items: the chosen one on its indicator with each layer; the others on the surface with each layer; the headline on the surface.
        Self.expectReadable(.onSecondaryContainer, on: .secondaryContainer, layerRole: .onSecondaryContainer, "chosen drawer item")
        Self.expectReadable(.onSurfaceVariant, on: .surface, layerRole: .onSecondaryContainer, "idle drawer item")
        Self.expectReadable(.onSurface, on: .surface, layerRole: .onSecondaryContainer, "hovered drawer item")
        Self.expectReadable(MaterialNavigationMetrics.headlineRole, on: .surface, "drawer headline")
        // The same on every surface Perch puts a page on, since the shell may sit on a card or window colour.
        for surface in PerchRoles.textSurfaces {
            Self.expectReadable(.onSurfaceVariant, on: surface, "idle navigation label on \(surface)")
        }
        Self.expectReadable(MaterialNavigationMetrics.badgeLabel, on: MaterialNavigationMetrics.badgeContainer, "badge count")
        // Every state the item colour function can return. A rail's label sits under its indicator, on the surface; a drawer's sits on it.
        for selected in [false, true] {
            for interaction: MaterialInteraction in [.rest, .hovered, .focused, .pressed] {
                let rail = MaterialNavigationMetrics.railColours(selected: selected, interaction: interaction)
                Self.expectReadable(rail.label, on: .surface, "rail label \(rail.label) (\(selected), \(interaction))")
                let drawer = MaterialNavigationMetrics.drawerColours(selected: selected, interaction: interaction)
                Self.expectReadable(drawer.label, on: drawer.indicator ?? .surface, layerRole: drawer.layer, "drawer label \(drawer.label) (\(selected), \(interaction))")
            }
        }
    }

    @Test func snackbarTextIsReadableOnTheInverseSurface() {
        Self.expectReadable(MaterialSnackbarMetrics.message, on: MaterialSnackbarMetrics.container, "snackbar message")
        // The action is inverse-primary where that clears 4.5 : 1 under every state layer, and inverse-on-surface where it does not (the official pairing
        // falls to about 4.4 under a layer in the standard dark schemes).
        var tinted = 0, neutral = 0
        for (name, s, _) in Self.schemesWithContrast {
            let role = MaterialSnackbarMetrics.actionRole(in: s)
            if role == .inversePrimary { tinted += 1 } else { neutral += 1 }
            for layer in Self.layers {
                let r = Self.ratio(role, on: MaterialSnackbarMetrics.container, layerRole: MaterialSnackbarMetrics.actionLayer, layer: layer, in: s)
                #expect(r >= Contrast.minimumText, "snackbar action \(role) in \(name), layer \(layer): \(String(format: "%.2f", r))")
            }
            if role == .inverseOnSurface {
                #expect(Self.layers.contains { Self.ratio(.inversePrimary, on: MaterialSnackbarMetrics.container, layerRole: MaterialSnackbarMetrics.actionLayer, layer: $0, in: s) < Contrast.minimumText },
                        "the fallback is only used where inverse-primary fails (\(name))")
            }
        }
        #expect(tinted > 0 && neutral > 0, "the accent shows wherever it can (\(tinted) schemes) and the neutral label only where it must (\(neutral))")
    }

    @Test func dialogTextIsReadableOnTheDialogContainer() {
        typealias M = MaterialDialogMetrics
        Self.expectReadable(M.title, on: M.container, "dialog title")
        Self.expectReadable(M.message, on: M.container, "dialog message")
        Self.expectReadable(M.action, on: M.container, layerRole: M.action, "dialog action")
        // A destructive Confirm is a text button in the destructive label colour: the standard one at standard contrast, the Increase Contrast one in
        // the high schemes (the schemes Increase Contrast selects).
        for (name, s, high) in Self.schemesWithContrast {
            let role = MaterialButtonRoles.destructiveLabel(increasedContrast: high)
            for layer in Self.layers {
                let r = Self.ratio(role, on: M.container, layerRole: role, layer: layer, in: s)
                #expect(r >= Contrast.minimumText, "destructive confirm in \(name), layer \(layer): \(String(format: "%.2f", r))")
            }
        }
        // The icon is a graphic (3 : 1), not text; it is still checked so it is never lost.
        for (name, s) in Self.schemes {
            #expect(Contrast.ratio(s[M.icon], on: s[M.container]) >= 3, "dialog icon in \(name)")
        }
    }

    @Test func menuTextIsReadableOnItsContainer() {
        typealias M = MaterialMenuMetrics
        let plain = M.itemColours(selected: false), chosen = M.itemColours(selected: true)
        Self.expectReadable(plain.label, on: M.container, layerRole: plain.layer, "menu item label")
        Self.expectReadable(plain.supporting, on: M.container, layerRole: plain.layer, "menu item supporting text")
        Self.expectReadable(chosen.label, on: .tertiaryContainer, layerRole: chosen.layer, "chosen menu item")
        Self.expectReadable(chosen.supporting, on: .tertiaryContainer, layerRole: chosen.layer, "chosen menu item supporting text")
        // The anchor's label is primary, drawn on whatever surface the picker sits on, with its own wash.
        for surface in PerchRoles.textSurfaces {
            Self.expectReadable(M.anchorColours(interaction: .rest, open: false, disabled: false).label.role, on: surface, layerRole: .primary, "menu anchor on \(surface)")
        }
    }

    @Test func tooltipAndSearchTextIsReadable() {
        Self.expectReadable(MaterialTooltipMetrics.text, on: MaterialTooltipMetrics.container, "tooltip text")
        typealias S = MaterialSearchMetrics
        for container in [S.barContainer, S.viewContainer] {
            Self.expectReadable(S.input, on: container, layerRole: S.layer, "search input")
            Self.expectReadable(S.supporting, on: container, layerRole: S.layer, "search placeholder")
        }
        // Result rows hosted in the view are list items on the view's container.
        Self.expectReadable(.onSurface, on: S.viewContainer, layerRole: .onSurface, "result headline in a search view")
    }

    @Test func sheetTextIsReadableOnEveryContainer() {
        for kind in MaterialSheetKind.allCases {
            let container = MaterialSheetMetrics.container(kind: kind)
            Self.expectReadable(.onSurface, on: container, "sheet title (\(kind))")
            Self.expectReadable(.onSurfaceVariant, on: container, "sheet supporting text (\(kind))")
            Self.expectReadable(.primary, on: container, layerRole: .primary, "sheet action (\(kind))")
        }
    }
}
