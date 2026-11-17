# Material 3 Expressive for Perch (design)

Status: draft for Paul's approval, 2026-11-18. Mac only. Source skill: https://github.com/asimawdah/material-expressive-skill (read its `SKILL.md` and `references/` while building; check `references/official-sources.md` before relying on any token value).

## Intent and why

Paul wants the whole Perch app to look like Material 3 Expressive, the Android design language. In his words: he likes the colour, the big active buttons and the dynamic-looking motion, and he wants it to look "really, really nice". This replaces Perch's current look, which follows Apple's Liquid Glass guidance and is written down in `docs/design-system.md`. It is a hard cutover with no Classic switch (Paul's decision).

## Goals

- Every Perch-owned surface speaks Material 3 Expressive: the settings window, the menu bar (as a custom panel, Paul's choice of option 2), toasts, sheets and dialogs, the Welcome window, and any other window chrome Perch draws.
- The look Paul named is delivered: a rich colour system, large and clearly active buttons, springy responsive motion.
- Light and dark both look right. Contrast stays at or above 4.5 : 1 for text (the existing `Contrast.ratio` tests keep enforcing it).
- Accessibility does not regress: keyboard-only use, VoiceOver, Reduce Motion, Increase Contrast, larger text.

## Non-goals and anti-goals

- Windows, the Stream Deck plugin and the CLI are untouched.
- Presentation overlays keep their own looks (cursor ring, keystroke key caps, vignette, magnifier, pinned windows' content). Only chrome Perch draws around them changes.
- Anti-goal: loud everywhere. The skill is explicit that routine settings and forms need restraint. Expressive treatments (large shapes, shape morph, strong colour) go to Home's quick tiles, primary actions, toggle buttons, the active navigation indicator and page headers; ordinary settings rows stay calm.
- Anti-goal: look-alike that behaves worse. A control must keep its native keyboard and VoiceOver behaviour even when drawn custom.
- No web view, no third-party UI dependency.

## Constraints

- SwiftUI and AppKit on macOS 26, Swift 6 package. No new runtime dependency unless the builder shows a need and Paul agrees.
- The skill's `platform-guidance.md` says there is no native M3 component set for SwiftUI: the components are built here from the semantic tokens, and the handoff must say honestly where Mac conventions (menu bar panel behaviour, keyboard focus, window chrome) limit fidelity.
- Pure, testable values (palette roles, shape and type scales, motion specs, size classes, contrast pairs) go in `RemapperCore` with Swift Testing tests; drawing goes in `Sources/TrackballRemapper/Material/`.
- Existing settings wiring, search (Command-K), undo-instead-of-confirm, drag-to-reorder and haptics behaviour are preserved; only their look changes.
- Audio (the Output and Input menu model, in progress on branch `audio`) must appear in the new menu bar panel; its `AudioMenuModel` is deliberately plain data for this reason.
- This work lives on branch `material` (worktree `~/Developer/perch-material`). `main` keeps taking fixes and the audio merge; the branch merges main regularly. It ships as one release when every stage is done (a major or minor bump is Paul's call at the end).

## Approaches considered

1. **Token swap only.** Re-point colours, radii and type in `Design.swift` and leave native controls. Cheap and fast, but it reads as a recoloured Mac app, not Android. Rejected: not what Paul asked for.
2. **Component library plus staged migration (chosen).** Build a `Material/` component set (switch, buttons, button groups, chips, text fields, list items, navigation rail and drawer, top app bar, dialogs, snackbar, menus), move the shared `perch*` helpers onto it so most pages restyle at once (about 500 uses across 60 files), hand-fix the pages whose layout must change, then build the menu bar panel. Gives the real look with a path that can be reviewed stage by stage.
3. **Web view with real Material Web components.** Real components, but non-native text input and accessibility, a large architectural break, and Material Web is in maintenance. Rejected.

## Decisions

- **Colour:** a full M3 tonal palette generated from a seed, in light and dark, with the M3 contrast levels mapped to macOS Increase Contrast (standard, medium or high). Default seed is Perch green `#4BB04A`. An Appearance setting offers "follow system accent" and a few preset seeds. No wallpaper colour (macOS does not expose it). The palette generator must be checked against the published Material reference values (tests); builder chooses between a Swift port of Material's HCT or a vetted equivalent, and says which. On-colour roles replace the old "white on green is 2.8 : 1" gap.
- **Roles:** the full set the skill's `design-foundations.md` lists (primary, secondary, tertiary, error, surface and the surface-container tiers, on-colours, outline, inverse).
- **Shape:** the M3 corner scale as tokens (none through extra-extra-large and full), with the expressive shape set. Pressed and toggled buttons morph shape (the "big active buttons"); Reduce Motion swaps the morph for a plain state change.
- **Type:** the M3 type scale (display, headline, title, body, label, with emphasised variants), replacing `perchFont`'s sizes. Font: bundle Roboto Flex (OFL) as the default expressive face with SF Pro as fallback, unless the builder finds a licensing or loading problem. Minimum size stays 12 pt. Dynamic Type style behaviour preserved through the existing interface-font setting where it still makes sense.
- **Motion:** the M3 Expressive spring tokens for spatial and effects motion, expressed as SwiftUI springs; interruptible; Reduce Motion removes bounce and morph. Builder takes the numbers from the official motion tokens and records the source.
- **Navigation:** the three-pane split becomes an adaptive shell by window width: navigation rail at compact and medium widths, navigation drawer (or an expanded rail with labels) at wide widths, with a top app bar that collapses on scroll. Minimum window stays 640 wide; Home remains the landing page; back button, Command-[ and Command-K search keep working (search restyled as an M3 search view).
- **Pages:** `Form` pages become grouped list sections on surface-container tiers with trailing switches and clear headline and supporting text; nested cards are avoided (the skill warns against a card around every row). Expressive size contrast is spent on Home and on each page's primary action.
- **Menu bar:** a custom panel anchored under the status item replaces the `NSMenu`. Must support: click-outside and Escape to dismiss, arrow-key and Tab traversal, VoiceOver, the same items the menu has today (builder inventories `AppDelegate` menu building and maps each one, including Keep Awake with its checkmark rows and the audio Output and Input pickers), live state updates while open, and a position that survives multiple displays and the notch. A minimal native menu stays on right-click and Control-click (Settings, Quit) as an escape hatch if the panel misbehaves.
- **Feedback:** the toast becomes an M3 snackbar (with the existing Undo action); alerts and sheets become M3 dialogs.
- **Retired:** Liquid Glass (`Glass.swift`) and the material and hairline helpers; `docs/design-system.md` is rewritten around Material tokens and the old Apple-motion principles that still apply (interruptible, undo instead of "are you sure?") are kept in it.

## Staging (within the one branch)

1. Foundations: palette, shape, type, motion, size classes, tokens, tests, Appearance setting.
2. Components and a hidden "Components" gallery page showing every control in every state, light and dark.
3. Shell: window chrome, navigation rail and drawer, top app bar, search view.
4. Pages in batches (Home first, then the device and pointer pages, then presenting tools, then keyboard, automation and the rest).
5. Menu bar panel, including audio.
6. Snackbar, dialogs and sheets, Welcome window.
7. Docs, cleanup of retired helpers, accessibility pass, release notes.

## Left to the builder

Palette algorithm source, font loading details, spring numbers (from official sources), component naming and APIs, panel anchoring technique, per-page layouts, how to stage the screenshot-test flags that already exist (`PERCH_DEMO_*`), and the exact stage boundaries for review.

## What Paul will check (hand tests)

Screenshots of every page in light, dark and Increase Contrast, at widths 640, 900 and 1280; keyboard-only through the shell and the menu bar panel; VoiceOver spot checks on the panel, a toggle and a dialog; Reduce Motion; a second display; the right-click escape hatch; and that every old menu item still exists in the panel.
