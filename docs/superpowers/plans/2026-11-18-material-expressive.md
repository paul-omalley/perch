# Material 3 Expressive for Perch Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Restyle every Perch-owned surface (settings window, menu bar, toasts, dialogs, Welcome) in Material 3 Expressive: rich tonal colour, big active shape-morphing buttons, springy motion.

**Architecture:** Pure design values (palette roles, shape, type, motion, size classes) live in `RemapperCore/Material/` with tests. Drawing lives in `Sources/TrackballRemapper/Material/` as a component set. The legacy `perch*` helpers (`perchFont` 467 uses, `perchSecondary` 413, `perchCard` 45 and `perchCardSurface` 34) keep their names and are re-pointed at the new tokens, so most of the 60 settings files restyle without edits; pages whose layout must change are then migrated in batches. The menu bar `NSMenu` becomes a custom panel driven by a pure model.

**Tech Stack:** Swift 6 package, SwiftUI and AppKit on macOS 26, Swift Testing, the existing screenshot flags (`PERCH_DEMO_*`) for visual checks. No new package dependency.

**Spec:** `docs/superpowers/specs/2026-11-18-material-expressive-design.md` (authority; read it first). Skill reference for every design decision: https://github.com/asimawdah/material-expressive-skill (`SKILL.md` and `references/`; fetch with `gh api repos/asimawdah/material-expressive-skill/contents/<path> --jq .content | base64 -d`).

## Global Constraints

- Branch `material`, worktree `~/Developer/perch-material`. Hard cutover: there is no Classic switch. Mac only; Windows, the Stream Deck plugin and the CLI are untouched.
- Presentation overlays (cursor ring, keystroke key caps, vignette, magnifier, pinned-window content) keep their own looks; only chrome Perch draws around them changes.
- Anti-goal: loud everywhere. Expressive treatment (large shapes, morph, strong colour) goes to Home's quick tiles, primary actions, toggle buttons, the active navigation indicator and page headers. Settings rows stay calm; do not wrap every row in a card.
- A custom control keeps native keyboard and VoiceOver behaviour (role, value, label, focus, Space and Return activation). Reduce Motion removes bounce and shape morph. Increase Contrast maps to the M3 medium and high contrast schemes. Text never below 12 pt. Contrast at least 4.5 : 1 for text pairs, enforced by tests using `Contrast.ratio`.
- Every token value (corner scale, type scale, motion springs, size classes, baseline scheme colours) is taken from the official Material sources listed in the skill's `references/official-sources.md`; the code comment or report states the source and date. Do not invent token values.
- No web view, no third-party UI dependency. Font: bundle Roboto Flex (OFL) with SF Pro as the fallback; ship its licence text in `docs/third-party/`.
- Pure testable values go in `RemapperCore` with Swift Testing tests; drawing goes in `Sources/TrackballRemapper/Material/`.
- Pointer hit targets: icon buttons and other small controls are at least 40 pt (the official 48 pt is a touch target; Apple's macOS minimum is much smaller). Later page tasks treat 40 pt as the rule.
- Existing behaviour is preserved: settings wiring and search (Command-K), undo-instead-of-confirm, drag-to-reorder, haptics, back stack and Command-[.
- Australian English in every user-visible string and doc. No em dashes in docs.
- Commit after each task, ending the message with `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`. If `git commit` fails with a 1Password error, stop and report; never bypass signing.
- Branch hygiene: merge `main` into `material` at the start of Task 11, Task 15 and Task 17. Before Task 16 the `audio` branch must be merged into `main` and then into `material`; if it is not, stop and ask.

**Calls from the builder check (spec section "Calls made after the builder check"; binding):**
- C1 font: Roboto Flex is added to the interface-font picker and is the default for people on the system default; an explicit choice is kept; the M3 scale sets size and weight only.
- C2 panel nesting: submenus are drill-in pages in the panel with a back arrow; Escape goes back one level, then closes.
- C3 audio goes first: Material execution starts after `audio` is merged into `main`. If it is not, stop and ask.
- C4 controls: custom for switch, checkbox, radio, slider, buttons, chips, text fields, list items, progress, pop-up pickers (Material menu), segmented choices (button group) and steppers (icon-button pair). Native underneath and restyled outside only: the shortcut-recording field, tables and drag-to-reorder lists, system file and photo panels. If a custom version cannot match native keyboard and VoiceOver behaviour, wrap the native control.
- C5 inspector: a supporting pane beside the content at expanded widths and wider, only where a page has detail to edit; a Material side sheet at compact and medium widths.
- C6 chrome in: pinned-window frame strip and close control, drawing toolbar, break timer window, mouse lookup and setup sheets, Key Tester and Typing Test pages. Out: cursor ring, keystroke key caps, vignette, focus dim, magnifier content, pinned live-copy content.
- C7 docs: copy the current `docs/design-system.md` to `docs/design-system-classic.md` (Windows reference) in Task 5 before it is rewritten in Task 17.

## Review Focus

Failure modes the spec implies that no stage's happy path covers; each has a test or a checked screenshot in the task named.

- Every on-colour against its container, in light and dark, at standard, medium and high contrast, is at least 4.5 : 1 (3 : 1 for large text and non-text outlines per the skill). Task 1.
- A custom switch, button group, chip or text field is operable with the keyboard alone and announces the right role and value to VoiceOver. Tasks 6 to 9 (`accessibilityRepresentation` over the native control where it fits).
- Window at the 640 minimum: the navigation rail shows, nothing clips, and long strings (a 40-character device or workspace name, a translated label, a non-ASCII name) wrap or truncate cleanly. Tasks 8, 11 and 13 to 15.
- Larger text sizes do not clip essential content. Tasks 5 and 9.
- Menu bar panel: opens on the display holding the status item including a second display and a full-screen app, dismisses on outside click, Escape and app deactivation, never steals the Settings window's focus permanently, and survives a rebuild while open. Task 16.
- Reduce Motion and Increase Contrast produce a coherent screen, not a half-styled one. Tasks 5, 9 and 17.
- Every item the old menu bar menu had still exists in the panel. Task 16 (the model is tested against an inventory taken from `AppDelegate` at the start of the task).

## Page recipe (used by Tasks 12 to 15)

For each page: (1) read it and note the controls it uses; (2) replace native `Form` sections with the `MaterialListSection` and `MaterialListItem` set (headline, supporting text, trailing control); (3) primary action as `MaterialButton` filled, secondary tonal or text, destructive uses the error roles; (4) large page header via the top app bar; (5) keep every `searchAnchor`, undo hook, accessibility label and identifier; (6) empty, loading, error and disabled states have copy and use the roles (`error`, `onSurfaceVariant`); (7) capture light and dark screenshots at widths 640, 900 and 1280 with the existing screenshot flags and put the paths in the report; (8) `swift build && swift test` pass.

---

### Task 1: Colour roles and scheme generation (pure)

**Files:**
- Create: `Sources/RemapperCore/Material/MaterialColour.swift`, `Tests/RemapperCoreTests/MaterialColourTests.swift`

**Interfaces:**
- Consumes: `DesignColour` and `Contrast.ratio` from `Sources/RemapperCore/DesignSystem.swift`.
- Produces: `enum MaterialRole: CaseIterable` (primary, onPrimary, primaryContainer, onPrimaryContainer, secondary, onSecondary, secondaryContainer, onSecondaryContainer, tertiary, onTertiary, tertiaryContainer, onTertiaryContainer, error, onError, errorContainer, onErrorContainer, surface, onSurface, surfaceVariant, onSurfaceVariant, surfaceDim, surfaceBright, surfaceContainerLowest, surfaceContainerLow, surfaceContainer, surfaceContainerHigh, surfaceContainerHighest, outline, outlineVariant, inverseSurface, inverseOnSurface, inversePrimary, scrim, shadow); `enum MaterialContrast { case standard, medium, high }`; `struct MaterialScheme: Equatable, Sendable { subscript(_ role: MaterialRole) -> DesignColour { get } ; static func make(seed: DesignColour, dark: Bool, contrast: MaterialContrast) -> MaterialScheme }`.

- [ ] **Step 1: Write failing tests.** `baselineSchemeMatchesPublishedValues` (seed #6750A4, light, standard: primary #6750A4, onPrimary #FFFFFF, primaryContainer #EADDFF, onPrimaryContainer #21005D, secondary #625B71, tertiary #7D5260, surface #FEF7FF, onSurface #1D1B20, outline #79747E; the builder re-checks these against the official baseline and cites it); `darkSchemeDiffersAndKeepsPairs`; `everyOnColourPairingMeetsContrastInAllSixSchemesForPerchGreenAndTheOtherSeeds` (loop seeds, dark, contrast levels; each on-role against its container at least 4.5, outline against surface at least 3); `higherContrastNeverLowersAPairing`; `schemeIsDeterministic`; `allRolesPresent`.
- [ ] **Step 2: Run** `swift test --filter MaterialColourTests`. Expected: FAIL.
- [ ] **Step 3: Implement** the generator. Choose a Swift port of Material's HCT and tonal palettes (CAM16 plus tone solver) with the reference algorithm cited in the file header; no dependency. If a role cannot reach contrast for a seed, adjust per the official scheme rules, not by ad hoc tweaks.
- [ ] **Step 4: Run** the filter, then `swift test`. Expected: PASS.
- [ ] **Step 5: Commit** `Material: colour roles and scheme generation`.

---

### Task 2: Shape, type, size class and motion tokens (pure)

**Files:**
- Create: `Sources/RemapperCore/Material/MaterialShape.swift`, `MaterialType.swift`, `MaterialSizeClass.swift`, `MaterialMotion.swift`, and tests `MaterialTokensTests.swift`

**Interfaces:**
- Produces: `enum MaterialCorner { none, extraSmall, small, medium, large, largeIncreased, extraLarge, extraLargeIncreased, extraExtraLarge, full; func radius(forHeight: CGFloat) -> CGFloat }` (values from the official shape tokens); `enum MaterialTypeRole: CaseIterable` (display, headline, title, body, label each large, medium, small) with `struct MaterialTextStyle { size, lineHeight, tracking, weight, emphasisedWeight }` and `static func style(_ role: MaterialTypeRole, emphasised: Bool = false, minimumSize: CGFloat = 12) -> MaterialTextStyle` (sizes below the minimum are raised, never lowered); `enum MaterialSizeClass { compact, medium, expanded, large, extraLarge; static func forWidth(_ w: CGFloat) -> MaterialSizeClass }` (breakpoints 600, 840, 1200, 1600); `enum MaterialMotionToken { fastSpatial, defaultSpatial, slowSpatial, fastEffects, defaultEffects, slowEffects }` with `struct MaterialSpring { stiffness: Double; dampingRatio: Double }` and `static func spring(_ t: MaterialMotionToken) -> MaterialSpring` (numbers from the official motion tokens).

- [ ] **Step 1: Write failing tests:** `cornerScaleIsStrictlyIncreasing`, `fullCornerIsHalfTheHeight`, `typeScaleSizesDescendWithinEachFamily`, `minimumSizeRaisesSmallRolesTo12`, `emphasisedIsHeavierThanRegular`, `sizeClassBreakpoints` (599.9 compact, 600 medium, 839.9 medium, 840 expanded, 1199 expanded, 1200 large, 1600 extraLarge), `spatialSpringsAreUnderdampedEffectsAreCritical` (per the official tokens: spatial damping below 1, effects exactly 1), `fasterTokensAreStiffer`.
- [ ] **Step 2: Run, implement, run.** `swift test --filter MaterialTokensTests`. Cite the official source and date in each file header.
- [ ] **Step 3: Commit** `Material: shape, type, size class and motion tokens`.

---

### Task 3: Colour seed setting and theme object

**Files:**
- Modify: `Sources/RemapperCore/Config.swift` (the `computer.appearance` settings struct gains `colourSeed: ColourSeed`), the matching schema fragment `docs/schemas/settings/computer.json`, regenerated tables, `Sources/TrackballRemapper/Settings/Appearance.swift`
- Create: `Sources/RemapperCore/Material/ColourSeed.swift`, `Sources/TrackballRemapper/Material/MaterialTheme.swift`, `Tests/RemapperCoreTests/ColourSeedTests.swift`

**Interfaces:**
- Produces: `enum ColourSeed: String, Codable, CaseIterable { perchGreen, systemAccent, violet, ocean, amber, rose }` with `func seedColour(systemAccent: DesignColour?) -> DesignColour` (perchGreen is #4BB04A; systemAccent falls back to perchGreen when nil) and the setting key `computer.appearance.colourSeed` (default `perchGreen`, enum, mac only, tolerant decode); `final class MaterialTheme: ObservableObject` with `@Published var scheme: MaterialScheme` recomputed on seed, system appearance, accent colour and Increase Contrast changes, and `EnvironmentValues.material` plus `View.materialColor(_ role: MaterialRole) -> Color` helpers.

- [ ] **Step 1: Tests first:** `defaultSeedIsPerchGreen`, `unknownSeedDecodesToDefault`, `systemAccentFallsBackWhenUnavailable`, `settingsApiAcceptsAndRejectsSeedValues` (follow `SettingsModuleTests`).
- [ ] **Step 2: Implement** the enum, config wiring (mirror an existing `computer.appearance` enum setting such as `interfaceFont`), schema, `python3 tools/gen_settings_tables.py` then `--check`, the theme object, and an Appearance picker row (seed swatches, labelled, keyboard operable).
- [ ] **Step 3: Run** `swift build && swift test`. Expected: PASS.
- [ ] **Step 4: Commit** `Material: colour seed setting and theme`.

---

### Task 4: Fonts and the type mapping

**Files:**
- Create: `Sources/TrackballRemapper/Material/MaterialFonts.swift`, `Resources/Fonts/RobotoFlex*.ttf` (variable font), `docs/third-party/roboto-flex-OFL.txt`
- Modify: `Sources/TrackballRemapper/Settings/InterfaceFont.swift` (`perchFont`), `Package.swift` or `scripts/package.sh` and `Resources/Info.plist` only as needed to bundle and register the font (`ATSApplicationFontsPath` or `CTFontManagerRegisterFontsForURL` at launch; builder picks the one the existing packaging supports)

**Interfaces:**
- Produces: `MaterialFonts.register()` (called once at launch; failure logs and falls back to SF Pro, never crashes); `func materialFont(_ role: MaterialTypeRole, emphasised: Bool = false) -> Font`; `perchFont(_ style: Font.TextStyle, _ weight: Font.Weight?)` keeps its signature and maps through this table: largeTitle to headlineMedium, title to headlineSmall, title2 to titleLarge, title3 to titleMedium, headline to titleSmall emphasised, body to bodyMedium, callout, subheadline, footnote, caption, caption2 to bodySmall (all at least 12 pt).

- [ ] **Step 1: Tests** (pure part, `Tests/RemapperCoreTests`): `textStyleMappingTable` asserts each `Font.TextStyle` name maps to the listed role through a pure `MaterialTypeMapping.role(forTextStyleNamed:)` in RemapperCore.
- [ ] **Step 2: Implement.** Download Roboto Flex from the official Google Fonts repository, confirm the licence is OFL, include the licence file. Respect the existing interface-font setting: when the person has chosen a specific interface font, honour it; otherwise Roboto Flex.
- [ ] **Step 3: Verify** the fallback by running with the font file renamed once (report the log line), and capture a Settings screenshot showing the new face.
- [ ] **Step 4: Run** `swift build && swift test`. **Commit** `Material: Roboto Flex and the perchFont mapping`.

---

### Task 5: Re-point the legacy helpers (whole app recolours)

**Files:**
- Modify: `Sources/TrackballRemapper/Settings/Design.swift`, `Motion.swift`, `Glass.swift`, `Appearance.swift`; `Sources/RemapperCore/DesignSystem.swift` and `Tests/RemapperCoreTests/DesignSystemTests.swift`

**Interfaces:**
- Keep names, change meaning: `Color.perchSecondary` becomes `onSurfaceVariant`, `perchTertiary` becomes `outline` (adjusted to pass 4.5 : 1 where used as text, else use `onSurfaceVariant`), `perchSolidSurface` becomes `surfaceContainerHigh`; `perchCard` and `perchCardSurface` become a `surfaceContainer` tier with `MaterialCorner.large` and no hairline (outline only at Increase Contrast); `perchMaterial` and `perchSheetBackground` become solid surface tiers (no blur); `PerchPressStyle` and `perchPress` gain M3 state layers (hover 8 percent, focus 10, pressed 10) and, for buttons, the shape morph; `PerchMotion` tokens map to `MaterialMotionToken` springs; window background becomes `surface`; the accent used by controls becomes `primary`. `PerchPalette` and its old tests are removed or rewritten against `MaterialScheme`; `Glass.swift` is deleted if nothing still needs it.

- [ ] **Step 0: Copy** `docs/design-system.md` to `docs/design-system-classic.md` with a one-line note at the top that it is the Windows reference (call C7).
- [ ] **Step 1: Rewrite `DesignSystemTests`** to assert the new mapping and contrast for the pairs the app really draws (text on window, card, hovered card, selected row, in light and dark, standard and high).
- [ ] **Step 2: Implement** the re-pointing. The screenshot flags must still run.
- [ ] **Step 3: Capture** Home, a Form page and a sheet in light and dark and put the paths in the report; confirm no page is unreadable at 640 wide and at the largest system text size.
- [ ] **Step 4: Run** `swift build && swift test`. **Commit** `Material: legacy design helpers now use Material tokens`.

---

### Task 6: Components A: buttons

**Files:**
- Create: `Sources/TrackballRemapper/Material/MaterialButton.swift`, `MaterialIconButton.swift`, `MaterialButtonGroup.swift`, `MaterialFAB.swift`

**Interfaces:**
- Produces: `MaterialButton(title:, systemImage:, style: .filled | .tonal | .outlined | .text | .elevated, size: .extraSmall | .small | .medium | .large | .extraLarge, shape: .round | .square, isDestructive:, action:)` (pressed morphs to the official per-size pressed corner token, the same for round and square, with a spatial spring; Reduce Motion skips the morph; disabled uses on-surface at 10 percent container (current official `md.comp.button` value; 12 percent is deprecated) and 38 percent content; the swap between the round and square shapes belongs to a toggle's SELECTED state, not to pressing; destructive text and outlined labels use `onErrorContainer`, Perch's own call); `MaterialToggleButton(isOn: Binding<Bool>, ...)` (selected state changes shape and container colour; exposes the toggle trait and value to VoiceOver); `MaterialIconButton(systemImage:, label:, style:, action:)` (hit target at least 40 pt, label required); `MaterialButtonGroup` (standard and connected, single and multi select, roving focus with arrow keys); `MaterialFAB(systemImage:, label:, extended:, action:)`.

- [ ] **Step 1: Write pure-logic tests** for anything non-visual (for example `MaterialButtonMetrics.height(for:)`, `containerAlpha(disabled:)`, the shape-morph target, the group's selection reducer) in `Tests/RemapperCoreTests/MaterialButtonTests.swift` and move that logic into `RemapperCore/Material/` so it is testable.
- [ ] **Step 2: Implement** the views with `accessibilityElement`, labels, `isButton` or toggle traits, `.focusable()` and a visible M3 focus ring, state layers, press-on-down feedback.
- [ ] **Step 3: Verify** with the gallery stub from Task 9 not yet existing: render each variant in a throwaway `#Preview` and capture screenshots via the existing flags or an offscreen `ImageRenderer` run; paths in the report.
- [ ] **Step 4: Run** `swift build && swift test`. **Commit** `Material: buttons, button groups and FAB`.

---

### Task 7: Components B: selection and input

**Files:**
- Create under `Sources/TrackballRemapper/Material/`: `MaterialSwitch.swift`, `MaterialCheckbox.swift`, `MaterialRadio.swift`, `MaterialSlider.swift`, `MaterialChip.swift`, `MaterialTextField.swift`, `MaterialListItem.swift` (includes `MaterialListSection`), `MaterialProgress.swift`

**Interfaces:**
- Produces: `MaterialSwitch(isOn:, label:)` (track and thumb morph, optional icon on the thumb, native-toggle accessibility semantics through `accessibilityRepresentation`); `MaterialCheckbox`, `MaterialRadio` (group with arrow-key roving); `MaterialSlider(value:, in:, step:, label:, valueLabel:)` (keyboard step, VoiceOver adjustable); chips `assist | filter | input | suggestion`; `MaterialTextField(text:, label:, supporting:, error:, style: .filled | .outlined)`; `MaterialListItem(headline:, supporting:, leading:, trailing:)` and `MaterialListSection(title:)` on `surfaceContainer` tiers; `MaterialLinearProgress` (determinate, indeterminate, wavy), `MaterialCircularProgress`, `MaterialLoadingIndicator` (expressive); `MaterialStepper(value:, in:, step:, label:)` as a pair of icon buttons with Up and Down arrow keys and VoiceOver adjustable (replaces native steppers, call C4).

- [ ] **Step 1: Pure tests** for value and step logic (slider step snapping, text field error state precedence, radio roving order) in `MaterialInputTests.swift`.
- [ ] **Step 2: Implement.** Every control passes the keyboard and VoiceOver check described in Global Constraints; state the check you ran in the report (Space and Return toggle, arrow keys adjust).
- [ ] **Step 3: Capture** each control in default, hover, focus, pressed, disabled and error states, light and dark; paths in the report.
- [ ] **Step 4: Run** `swift build && swift test`. **Commit** `Material: selection, input, list and progress components`.

---

### Task 8: Components C: containers and navigation

**Files:**
- Create under `Sources/TrackballRemapper/Material/`: `MaterialTopAppBar.swift`, `MaterialNavigationRail.swift`, `MaterialNavigationDrawer.swift`, `MaterialDialog.swift`, `MaterialSnackbar.swift`, `MaterialMenu.swift`, `MaterialTooltip.swift`, `MaterialSearchBar.swift`, `MaterialSheet.swift`

**Interfaces:**
- Produces: `MaterialTopAppBar(title:, subtitle:, navigationIcon:, actions:, style: .small | .medium | .large, scrollOffset:)` (collapses with scroll; Reduce Motion collapses without animation); `MaterialNavigationRail(items:, selection:, header:)` and `MaterialNavigationDrawer(items:, selection:)` over a pure `NavigationItem { id, title, systemImage, badge }`; `MaterialDialog(title:, message:, confirm:, dismiss:, isDestructive:)`; `MaterialSnackbar(message:, action:)` (queue and timing logic pure and tested: `SnackbarQueue`); `MaterialMenu` (popup list for pickers); `MaterialSearchBar` and a search view (hosts the existing Command-K palette content); `MaterialSheet` (modal container replacing `presentationBackground` use).

- [ ] **Step 1: Pure tests** `SnackbarQueueTests` (FIFO, replaces same-id, duration, action dismisses, Undo hook preserved) and `NavigationSelectionTests`.
- [ ] **Step 2: Implement.** The rail shows at least icons plus labels at compact and medium width; the drawer carries labels and groups. Dialog focus is trapped and Escape cancels; the snackbar announces itself to VoiceOver without stealing focus.
- [ ] **Step 3: Capture** each in light and dark and with a 40-character title; paths in the report.
- [ ] **Step 4: Run** `swift build && swift test`. **Commit** `Material: top app bar, navigation, dialog, snackbar, menu and sheet`.

---

### Task 9: Components gallery and accessibility harness

**Files:**
- Create: `Sources/TrackballRemapper/Settings/MaterialGalleryPage.swift`; modify `SettingsView.swift` only to route a hidden screen (opened by `PERCH_GALLERY=1` or a hidden shortcut), and the screenshot-flag file used by the existing harness

**Interfaces:**
- Consumes: every component from Tasks 6 to 8.
- Produces: a gallery showing every component in every state under the current seed, theme, contrast and text size, and a documented screenshot recipe (`docs/material.md`) that captures the gallery in light, dark, Increase Contrast and large text.

- [ ] **Step 1: Build the gallery.** One section per component family, each with default, hover, focus, pressed, disabled, error and long-text examples.
- [ ] **Step 2: Capture** the full matrix (light and dark, standard and high contrast, system text size at default and largest, Reduce Motion on) and list the paths; fix anything clipped.
- [ ] **Step 3: Run** `swift build && swift test`. **Commit** `Material: components gallery`.

---

### Task 10: Dialogs, sheets and toasts migrate

**Files:**
- Modify: `Sources/TrackballRemapper/Settings/Toast.swift` and every `.sheet`, `.alert`, `confirmationDialog` call site found by `grep -rn "\.sheet(\|\.alert(\|confirmationDialog" Sources/TrackballRemapper`; sheets such as `MouseSetupSheet`, `HomeEditSheet`, `WorkspaceEditSheets`, `PhotoCropSheet`, `MouseLookupSheet`

**Interfaces:**
- Consumes: `MaterialDialog`, `MaterialSheet`, `MaterialSnackbar`.
- Produces: `toastHost()` keeps its name and renders `MaterialSnackbar` (existing Undo action preserved); every call site uses the Material container; the classification of the old "14 dialogs" in `docs/design-system.md` is kept (undo instead of confirm where it was).

- [ ] **Step 1: List** every call site and its old category in the report.
- [ ] **Step 2: Migrate** them; no sheet keeps `perchSheetBackground`.
- [ ] **Step 3: Capture** one of each kind in light and dark; paths in the report.
- [ ] **Step 4: Run** `swift build && swift test`. **Commit** `Material: dialogs, sheets and snackbar`.

---

### Task 11: Navigation shell and top app bar

**Files:**
- Modify: `Sources/TrackballRemapper/Settings/SettingsView.swift`, `SettingsWindow.swift`, `ScopeToolbar.swift`, `SearchPalette.swift`; create `Sources/RemapperCore/Material/ShellLayout.swift` and tests

**Interfaces:**
- Consumes: `MaterialSizeClass`, rail, drawer, top app bar, search bar; existing `NavScreen`, `SettingsNavigation`, `NavigationBackStack`.
- Produces: pure `ShellLayout.mode(forWidth:) -> .rail | .railExpanded | .drawer` and `ShellLayout.contentMaxWidth(for:)`; the three-pane split is replaced by the adaptive shell (rail at compact and medium, drawer at expanded and larger) with the top app bar showing title, back button and actions; the inspector pane's content becomes a supporting pane beside the content at expanded widths and wider (only on pages with detail to edit) and a `MaterialSheet` side sheet at compact and medium widths (call C5); Command-K opens the Material search view; Command-[ still goes back.

- [ ] **Step 1: Merge `main` into `material`** and resolve conflicts.
- [ ] **Step 2: Tests first:** `shellModeFollowsSizeClass`, `contentWidthCapsAtTheDocumentedColumn`.
- [ ] **Step 3: Implement** the shell; Home remains the landing screen; the window minimum stays 640.
- [ ] **Step 4: Verify** at widths 640, 900 and 1280: keyboard traversal of rail and content, back stack, Command-K. Paths in the report.
- [ ] **Step 5: Run** `swift build && swift test`. **Commit** `Material: adaptive shell with rail, drawer and top app bar`.

---

### Task 12: Home

**Files:**
- Modify: `HomePage.swift`, `HomeParts.swift`, `HomeEditSheet.swift`, `HomeDemo.swift`

**Interfaces:**
- Consumes: Task 6 to 8 components. Produces: the quick tiles as `MaterialToggleButton` large with shape morph and a state line (on never relies on colour alone: text plus an icon), hub rows as expressive list cards, attention cards on tonal containers. This is where the strongest expressive size and shape contrast is spent.

- [ ] **Step 1:** Follow the Page recipe, plus: tile on and off states, acts (Zoom, a workspace) show a play glyph and are never lit, edit mode and reorder still work.
- [ ] **Step 2: Run** `swift build && swift test`. **Commit** `Material: Home`.

---

### Task 13: Pages batch A, devices and pointer

**Files:** `DevicesPage.swift`, `ButtonsPage.swift`, `TrackpadPage.swift`, `CursorPage.swift`, `ControlLayout.swift`, `MouseDiagram.swift` chrome only, `MouseSetupSheet.swift`, `MomentumControls.swift`, `InertiaScrollSection.swift`, `HapticPatternViews.swift`, `FirmwarePage.swift`, `HealthPage.swift`, `HistoryPage.swift`, the wheel, pointer-speed and effects pages in `SettingsView.swift`

- [ ] **Steps:** Page recipe for each page; commit after each three or four pages (`Material: devices and pointer pages (part n)`).

---

### Task 14: Pages batch B, presenting, workspaces, audio

**Files:** `PresentingPages.swift` (Keep Awake, Desktop, Mirror), `PointerToolsPage.swift`, `AlwaysOnTopPage.swift`, `WorkspacesPage.swift`, `WorkspaceEditSheets.swift`, `ZoomDrawPage.swift`, `KeystrokesPage.swift`, `PresentingPages` siblings, and `AudioPage.swift` if the `audio` branch has been merged

- [ ] **Steps:** Page recipe for each page; preserve the Keep Awake checkmark rows and schedule editor behaviour; commit in batches.

---

### Task 15: Pages batch C, keyboard, macros, automation, backup, tests, settings

**Files:** `KeyboardPages.swift`, `KeyboardVialPages.swift`, `KeyboardVialCard.swift`, `KeyboardMenusPage.swift`, `KeyboardMacrosPage.swift`, `KeyTesterPages.swift`, `MacrosPage.swift`, `AutomationPage.swift`, `BackupSyncPage.swift`, `TypingTestPage.swift`, the Perch Settings page, `Welcome/WelcomeWindow.swift`

- [ ] **Step 1: Merge `main` into `material`.**
- [ ] **Steps:** Page recipe for each; the key and layout drawings keep their own look; commit in batches.

---

### Task 16: Menu bar panel

**Files:**
- Create: `Sources/RemapperCore/Material/MenuPanelModel.swift`, `Tests/RemapperCoreTests/MenuPanelModelTests.swift`, `Sources/TrackballRemapper/Material/MenuBarPanel.swift`, `MenuPanelView.swift`
- Modify: `Sources/TrackballRemapper/AppDelegate.swift` (the status item opens the panel; right-click and Control-click show a minimal native menu: Settings, Quit)

**Interfaces:**
- Produces: a pure `MenuPanelModel` built from the same state the `NSMenu` builder reads (Keep Awake with its checkmark rows and schedules, cursor ring, keystrokes, presenting tools, Zoom and Draw and break timer, Workspaces, audio Output and Input pickers and mute rows, profile or device items, Settings and Quit, and everything else the menu has today). Model type: `struct MenuPanelModel { var sections: [MenuPanelSection] }`, `MenuPanelSection { id, title, rows: [MenuPanelRow] }`, `MenuPanelRow { id, title, systemImage, kind: .toggle(Bool) | .action | .submenu([MenuPanelRow]) | .info, isEnabled, shortcutHint }`; the panel is an `NSPanel` (non-activating, `.statusBar` level) anchored to the status item.

- [ ] **Step 1: Inventory.** Before writing code, list every `NSMenuItem` the current menu creates (read `AppDelegate.swift` menu building, around the Keep Awake, workspaces, presenting, zoom tools and audio code) into `docs/material.md` as a table: old item, panel section and row id. This table is the test oracle.
- [ ] **Step 2: Tests first:** `everyOldMenuItemHasAPanelRow` (driven by the inventory table), `toggleRowsReflectState`, `disabledRowsDoNotFire`, `submenusAreDrillInPagesWithABackRow`, `escapeGoesBackOneLevelThenCloses`, `rowOrderIsStable`.
- [ ] **Step 3: Implement** the model, the panel host (positions under the status item on its own display including a second display, clamps to the visible frame and the notch safe area, appears over a full-screen app, dismisses on outside click, Escape and deactivation, re-renders while open when state changes), and the view with arrow-key, Tab and Return handling plus VoiceOver labels and the open and close announcement.
- [ ] **Step 4: Merge the `audio` branch work** (stop and ask if it is not on `main` yet), include its rows, and delete the old `NSMenu` building code once nothing uses it.
- [ ] **Step 5: Verify** on one display and, if available, a second display, with a full-screen app, outside click, Escape, rapid open and close, keyboard-only, and the right-click escape hatch; record what was and was not testable.
- [ ] **Step 6: Run** `swift build && swift test`. **Commit** `Material: menu bar panel`.

---

### Task 17: Docs, cleanup, accessibility pass

**Files:**
- Modify: `docs/design-system.md` (rewritten around Material tokens, keeping the interruptible-motion and undo-instead-of-confirm principles), `docs/material.md`, `README.md`, remove retired helpers and files nothing uses (`Glass.swift`, hairline and blur helpers), and `docs/home-design.md` if it names old tokens

- [ ] **Step 1: Merge `main` into `material`.**
- [ ] **Step 2: Sweep** with `grep -rn "regularMaterial\|ultraThinMaterial\|perchMaterial\|Glass" Sources/TrackballRemapper` and remove what is dead; run the full gallery matrix again.
- [ ] **Step 3: Accessibility pass** with Reduce Motion, Increase Contrast, largest text, keyboard-only through shell, a page, a dialog and the panel; fix findings.
- [ ] **Step 4: Run** `python3 tools/gen_settings_tables.py --check && swift build && swift test`. **Commit** `Material: docs and cleanup`.

---

## Self-review (done)

- Spec coverage: colour, shape, type, motion tokens (Tasks 1 to 4), Appearance seed setting (3), full component set and honest accessibility (6 to 9), snackbar, dialogs and sheets (8, 10), adaptive shell with rail, drawer, top app bar and search (11), Home expressive treatment (12), page migration in batches (13 to 15), menu bar panel with right-click escape hatch and audio (16), docs rewrite and retired helpers (17). Windows and overlays are excluded in Global Constraints.
- Types are defined before use: roles and scheme (1) feed theme (3), tokens (2) feed components (6 to 8), pure models (button metrics, queue, shell layout, panel model) are tested in RemapperCore.
- Known risk, stated plainly: the numbers the spec calls official (corner scale, type scale, springs, size class breakpoints, baseline colours) are not copied into this plan; Tasks 1 and 2 require citing the official source, and a reviewer should reject unsourced values.
