# Perch design system (Mac): Material 3 Expressive

This describes the **Mac app** as it is built on the `material` branch: Material 3 Expressive, drawn by Perch in SwiftUI and AppKit. The Windows app still follows the earlier Apple-style system, which is kept unchanged as `docs/design-system-classic.md`; that file is the Windows reference.

Where things live:

- Pure values (colour roles and scheme generation, shape, type, motion, size classes, per-page roles and every contrast pair) are in `Sources/RemapperCore/Material/` and `Sources/RemapperCore/DesignSystem.swift`, with Swift Testing tests in `Tests/RemapperCoreTests/` (`MaterialColourTests`, `MaterialTokensTests`, `DesignSystemTests`, `ShellLayoutTests` and one suite per page family).
- Drawing is in `Sources/TrackballRemapper/Material/` (the component kit, the theme, the pictures and the accessibility checks) and in `Sources/TrackballRemapper/Settings/` (the shell and the pages).
- How to build a page, run the checks and draw the pictures: `docs/material.md`. The design decisions and why: `docs/superpowers/specs/2026-11-18-material-expressive-design.md`. Home's own rules: `docs/home-design.md`.

Every token value below is copied from an official Material source, named in the code comment beside it with the commit and the date it was read (2026-11-18). Nothing here is made up; where Perch made its own call (a press morph step, a pane width), it says so.

## Principles that carried over

Two of Perch's earlier principles are kept as they were, because Material does not contradict them:

- **Every movement can be interrupted.** All motion is a spring, and a new value takes over from where the old one was, carrying its velocity. Nothing locks input while it moves. A press answers on the way down, not on release.
- **Undo instead of "are you sure?".** A change that can be put back exactly happens at once and offers Undo (below). A confirmation is kept only where Undo cannot be honest: writing to hardware, firmware, forgetting a secret, replacing everything.

Also kept: text is never smaller than 12 points; on and off are never shown by colour alone; a control says what it does with a specific label.

## Colour

**Roles.** The full Material 3 set (`MaterialRole` in `MaterialColour.swift`): primary, secondary, tertiary and error, each with its on-colour, container and on-container; surface, on-surface, surface variant, on-surface variant, surface dim and bright; the five surface container tiers (lowest, low, container, high, highest); outline and outline variant; inverse surface, inverse on-surface and inverse primary; scrim and shadow. Source: m3.material.io/styles/color/roles and the role list in the Material Expressive skill's `references/design-foundations.md`.

**From one seed to every role.** `MaterialScheme.make` builds tonal palettes in HCT (Material's hue, chroma, tone colour space; `MaterialHCT.swift`, a Swift port of Google's `material-color-utilities` TypeScript reference, commit f242efc) and gives each role its tone from the 2021 colour spec (`color_spec_2021.ts`). `MaterialColourTests` checks every role, for five seeds, light and dark, three contrast levels and both palette styles, against Google's npm package `@material/material-color-utilities` 0.4.0.

**Seeds** (Perch Settings > Colour, `computer.appearance.colourSeed`; `ColourSeed.swift`):

| Choice | Seed |
|:--|:--|
| Perch green (the default) | #4BB04A |
| System accent | the accent colour in System Settings (Perch green if it cannot be read) |
| Violet | #6750A4 (Material's own baseline seed) |
| Ocean | #006494 |
| Amber | #FFC107 (Material's Amber 500) |
| Rose | #984061 |

The seed itself is never painted as is: primary is a tone of the seed's hue (for Perch green, light primary is #006E16 and dark #77DD70), which is why on-colours pass contrast where the old white on #4BB04A (2.8 : 1) did not.

**Palette style: Vivid or Soft** (Perch Settings > Palette style, `computer.appearance.paletteStyle`; `MaterialVariant`):

- **Vivid**, the default: Material's CorePalette rule, which produced the published M3 baseline scheme. Primary keeps the seed's hue at chroma 48 or more; secondary chroma 16; tertiary the hue turned 60 degrees at chroma 24; neutrals chroma 4 and 8.
- **Soft**: Google's TonalSpot, the default Material You theme on Android 12 and 13. Primary chroma 36; neutrals chroma 6 and 8.
- Both give every role the same tone, so contrast holds the same way in both. The error palette is hue 25, chroma 84 in both.

**Contrast levels.** Material defines standard, medium and high. macOS Increase Contrast selects **high**; otherwise **standard**. Medium is built and tested but never chosen automatically.

**What the old helpers draw now** (`PerchRoles` in `DesignSystem.swift`, so the 400-odd call sites of `perchSecondary`, `perchCard` and friends restyled without edits):

| Helper | Role |
|:--|:--|
| Primary text | on-surface |
| `Color.perchSecondary`, `Color.perchTertiary` | on-surface variant (Material has one quiet text colour; `outline` is for edges, never text) |
| Window | surface |
| `perchCard`, `perchCardSurface` | surface container, large corner (16), no edge; a 1 point outline with Increase Contrast |
| `perchFloatingSurface(in:)` (a value being typed, the old translucent material) | surface container high, outline-variant edge; outline at 1.5 points with Increase Contrast |
| Accent (links, the back button, system control tint) | primary |
| Keyboard focus ring | secondary (a filled row draws it in its own on-colour where secondary would fall under 3 : 1) |
| Error text | error |

Nothing is translucent or blurred any more, so Reduce Transparency has nothing to take away.

**Contrast rule, enforced by tests** (`Contrast.ratio`, WCAG 2.x): every text pair at least 4.5 : 1 and every mark (outline, track, handle, focus ring, icon that carries meaning) at least 3 : 1, for every seed, Vivid and Soft, light and dark, at standard, medium and high contrast, including the pressed state layer where a control can be pressed. Each page family has its own pairs (`HomeContrastPairs`, `MenuPanelContrastPairs`, `KeyboardContrastPairs` and the rest), built from the same colour functions the drawing uses. One stated exception: at the medium level (never selected by the app) on-container text under the pressed wash is about 4.2 : 1, so that pair is held to 4.5 only at standard and high.

## Shape

The Material 3 Expressive corner scale (`MaterialCorner`, `MaterialShape.swift`; Material Web `md.sys.shape.corner-*`, design system 34.0.21, confirmed by Compose Material3 `ShapeTokens.kt`):

| Token | Radius (points) |
|:--|:--|
| none | 0 |
| extra small | 4 |
| small | 8 |
| medium | 12 |
| large | 16 |
| large increased | 20 |
| extra large | 28 |
| extra large increased | 32 |
| extra extra large | 48 |
| full | half the height |

**Press morph** (`MaterialPressMorph`): while pressed, a surface's corner goes one step down the scale (a 16 point card is 12 under the pointer, an 8 point chip 4) and springs back on release. The one-step rule is Perch's; every radius is on the official scale. A selected toggle button swaps its shape, as Material Web specifies: a round button becomes square and a square one becomes a pill. Reduce Motion removes the morph.

## Type

The Material 3 type scale with the Expressive emphasised weights (`MaterialTextStyle`, `MaterialType.swift`; Material Web `md.sys.typescale` and its emphasised file, cross-checked against Compose `TypeScaleTokens.kt`). Sizes and line heights in points; weights numeric.

| Role | Size | Line | Weight | Emphasised |
|:--|:--|:--|:--|:--|
| display large, medium, small | 57, 45, 36 | 64, 52, 44 | 400 | 500 |
| headline large, medium, small | 32, 28, 24 | 40, 36, 32 | 400 | 500 |
| title large | 22 | 28 | 400 | 500 |
| title medium, small | 16, 14 | 24, 20 | 500 | 700 |
| body large, medium, small | 16, 14, 12 | 24, 20, 16 | 400 | 500 |
| label large, medium, small | 14, 12, 11 | 20, 16, 16 | 500 | 700 |

Tracking follows Material Web where it and Compose differ (three roles; listed in the source file). The one official size under 12 points, label small (11), is raised to 12: Perch never sets text under 12.

**`perchFont(style, weight)`** keeps its signature and maps each text style to a role (`MaterialTypeMapping`); the role sets the size and weight, the interface font sets the family, and a weight passed in replaces the role's:

| Style | Role |
|:--|:--|
| largeTitle | headline medium (28) |
| title | headline small (24) |
| title2 | title large (22) |
| title3 | title medium (16) |
| headline | title small, emphasised (14, 700) |
| body | body medium (14) |
| callout, subheadline, footnote, caption, caption2 | body small (12) |

**Typeface.** Roboto Flex (bundled, SIL Open Font Licence, `docs/third-party/roboto-flex-OFL.txt`) is the default: the saved value "system" now means Roboto Flex, and a person who picked another face keeps it. If the file cannot be loaded the face falls back to San Francisco. The Font choice in Perch Settings also offers San Francisco, Rounded, Avenir Next, Helvetica Neue and the bundled Inter, Geist, Manrope, DM Sans, Plus Jakarta Sans and Allo. Allo is bundled as four static weights (Regular 400, Medium 500, SemiBold 600, Bold 700, the weights the scale asks for; `docs/third-party/allo-NOTICE.txt`). The face applies to the settings window, the Welcome window and the menu bar panel; the menu bar itself and system menus keep the system font.

**Text size.** Every size passes through `PerchTypeScale` with the view's `dynamicTypeSize`, capped at accessibility 1 (1.65 times). macOS never sets that value for an app and Perch has no text size setting yet, so in the running app the multiplier is always 1; only the pictures and checks force a size. See "Text size" and "Known gaps" in `docs/material.md`.

## Motion

The six Material 3 Expressive springs (`MaterialMotionToken`, `MaterialMotion.swift`; Compose Material3 `ExpressiveMotionTokens.kt`, androidx-main 7720c29, which `MotionScheme.expressive()` uses). Stiffness and damping ratio for a unit mass:

| Token | Stiffness | Damping ratio | Kind |
|:--|:--|:--|:--|
| fast spatial | 800 | 0.6 | position, size, shape: overshoots a little and settles |
| default spatial | 380 | 0.8 | |
| slow spatial | 200 | 0.8 | |
| fast effects | 3800 | 1.0 | colour and opacity: never overshoots |
| default effects | 1600 | 1.0 | |
| slow effects | 800 | 1.0 | |

Material Web publishes only the calmer Standard scheme's springs, so it is not a source for these.

**What Perch uses each for** (`PerchMotionTokens`, turned into SwiftUI springs by `PerchMotion`):

| Perch motion | Spring | Used for |
|:--|:--|:--|
| `state` | default spatial | any change of state that moves something: a tile lit, a group opened, a row inserted, removed or moved |
| `momentum` | fast spatial | only after a drag is released: the settle of a row dropped by drag to reorder |
| `quick` | fast effects | hover, and the state layer's release |
| `effects` | default effects | a colour or opacity change that is not a hover |
| `page` | default spatial | moving between pages |
| `morph` | fast spatial | a pressed surface changing shape |

Page transitions keep their spatial consistency: going forward, the new page slides in from the trailing edge while the old one drifts 12 percent of the width toward the leading edge and fades; going back runs the same path in reverse.

**Reduce Motion** (the system setting, read through `MaterialReduceMotion`, which pictures can force): no bounce, no shape morph, no press scale, no indicator growth or progress movement; a page change, an insertion or a removal becomes a 0.2 second cross-fade; the top app bar switches at half way instead of collapsing smoothly; the menu bar panel's drill-in has no slide. State layers still fade, so a press is still visible.

## States

Material's state layers (`MaterialStateLayer`; Material Web `md.sys.state`): a wash of the content colour over the container, one at a time, pressed over focus over hover: hover 8 percent, focus 10, pressed 10, dragged 16. The keyboard focus ring is 3 points thick, 2 points outside the control, following its corners (`md.sys.state.focus-indicator`). Disabled content is drawn at 38 percent and a disabled container at 12 percent.

`perchPress(radius:hover:scale:morph:)` gives any custom surface (a tile, a hub row, a card that is a button) the same: the state layer, the focus ring in its shape, a settle to 97 percent and the press morph, answering on the way down.

## Size classes and the adaptive shell

Window width classes (`MaterialSizeClass`; androidx `window-core` `WindowSizeClass.kt`): compact under 600, medium from 600, expanded from 840, large from 1200, extra large from 1600 (points, the same numbers as dp). The settings window is never narrower than 640, so it is medium or wider.

The shell (`ShellLayout`, tested in `ShellLayoutTests`; drawn by `SettingsShell`):

| Width | Navigation | A page's detail (the Buttons page's chosen control) |
|:--|:--|:--|
| 640 to 839 (medium) | navigation rail, 96 wide | side sheet over the page |
| 840 to 1199 (expanded) | expanded rail, 240 wide | supporting pane, 280 wide |
| 1200 to 1599 (large) | expanded rail, 240 wide | supporting pane, 360 wide |
| 1600 and up (extra large) | navigation drawer, 360 wide | supporting pane, 360 wide |

The expanded rail at 840 to 1599 and the 280 pane at expanded are Perch's calls (a 360 drawer beside a pane left the Buttons page too narrow); the 360 drawer and pane are Material's widths. Content columns: form pages 704, hubs 980, Backup & Sync 820, wide tables 1100. Every page has one top app bar (`PageHeader`, a medium flexible bar that folds to a 64 point row as the page scrolls; a device's pages have the small `DeviceTopBar`). Home is still where the window opens.

Navigation keys are unchanged: Command-K Search, Command-[ Back, Command-Shift-H Home, Command-Option-1 to 6 for Your devices, Mouse & keyboard, Presenting, Desktop & windows, Sound & displays and Perch (the Go menu). Back is a real history (`NavigationBackStack`, capped at 40).

## The component kit

Built here from the tokens, because there is no native Material set for SwiftUI. The rule (call C4 of the plan): a custom control must keep native keyboard and VoiceOver behaviour; where it cannot, the native control is wrapped and only its outside is restyled.

**Custom drawing, with the system's accessibility underneath** (each stands in for the native element with `accessibilityRepresentation`, or is a real `Button`, so the role, value, label and Space or Return are the system's): buttons (filled, tonal, outlined, text, elevated, with sizes and toggle forms), icon buttons, the floating action button, button groups (one Tab stop, arrows inside), switch, checkbox, radio, chips, slider (with a typeable value beside it), progress indicators, list items and sections, the Material menu (a pop-up picker in its own window, type to select), the navigation rail and drawer, top app bars, dialogs, sheets (side and bottom), the snackbar, tooltips, and the menu bar panel's rows.

**The system's control inside a Material outside**: the text field and search bar (the system text field, so typing, selection, undo, input methods and VoiceOver text behaviour are native), the shortcut recorder, drag-to-reorder lists (native mechanics, Material rows), the colour well, the system menus a few pages open (Keep Awake's Start menu with its submenu of open apps, a workspace's menu, a macro's Add Step: `MaterialActionMenuButton`, because `NSMenu` has submenus and checkmarks Material's menu does not), and the presentation of dialogs and forms (a native window-modal sheet with the Material content inside). File and photo panels and the system's permission prompts are left entirely native.

**The Actions Ring overlay** is a Perch-drawn surface that is not chrome and not restyled presentation: it draws Material roles only (`ActionsRingMaterial`, `RemapperCore/Material/ActionsRingMaterial.swift`; the window is `Overlay/ActionsRingOverlay.swift`) and every pairing is held in `ActionsRingMaterialTests`. A translucent disc (surface at 0.9, decorative, so not held to 3 : 1) sits behind a bubble per slot, 64 points across; a bubble at rest is surface container high with on-surface words, the highlighted one is the primary container with on-primary-container words, and the highlight is never colour alone: it also has a 3 point primary outline and a short primary line from the centre towards it. The centre dot is on-surface variant. Words are 12 points, at most two lines. The marks sit on a disc that is drawn over whatever is on screen, so each is checked on the disc over white and over black (3 : 1), which brackets any backdrop. The ring fades in and the highlighted bubble lifts a little; with Reduce Motion it is simply there and the highlight changes colour and outline only. Increase Contrast selects the high contrast scheme. The window is click-through and never takes focus; VoiceOver is told the highlighted slot. A slot's words show only the kind for anything private (typed text, a script, an item to open), because the ring is on screen in a screen share. Pictures: `--material-snapshot-ring`.

**Not restyled** (they are presentation, not chrome): the cursor ring, keystroke key caps, the vignette, Focus Dim, the magnifier's content, a pinned window's live copy, and the gesture feedback label (which still uses the system glass).

**Calm by default.** Expressive treatment (large shapes, the morph, strong colour) goes to Home's quick tiles, each page's one primary action, toggle buttons, the active navigation indicator and page headers. Settings rows are segmented list sections on the surface container tiers with no card around each row. Colour goes to status, to the step you are on, and to the one action worth a look.

## Accessibility rules

Learnt in review and checked by `--material-a11y-check` (`docs/material.md`):

- **Exactly one Tab stop per control.** A group of choices (a button group, the navigation, a list of controls, picture cards, the panel's rows) is one stop with the arrows moving focus inside it, and Space or Return choosing.
- **Never swap a view's identity around a focused control.** A button whose words change (Record and Stop, Unlock and Lock) stays one button, so keyboard focus stays on it.
- **The accessible name contains the visible words** (Label in Name), so a person using Voice Control can say what they see.
- **Contrast**: 4.5 : 1 for text, 3 : 1 for marks and the focus ring, on every surface it is drawn on.
- **Typed numbers commit on Return or when focus leaves**, never clamped per keystroke; an action that reads one (a click does not take focus on macOS) commits it first.
- **Pointer targets** are at least 40 points for icon buttons and other small controls (Material's 48 is a touch target).
- **Text** is never below 12 points.
- **Reduce Motion** removes bounce, morph and movement (above). **Increase Contrast** selects Material's high contrast scheme, gives cards an outline and floating surfaces a stronger one; the pictures with `-high` in their names are the evidence.
- VoiceOver: on and off is a switch's value, a chosen item carries the selected trait, every Tab stop has a name, and a snackbar is announced.

## Undo instead of "are you sure?"

A deletion that can be restored exactly acts at once and shows a snackbar, "Deleted Coding" with an Undo button, for 10 seconds (a plain message stays 2.5 seconds, one with another action 6). Each such action is a pure function in `ConfigEdits` that changes an `AppConfig` and returns a `ConfigUndo` holding exactly what it replaced; `restore(into:)` puts back that and only that, so a change made to something else in the meantime stays. A newer snackbar replaces the older one, so the change stays and the chance to undo it goes. The clock stops while the pointer or keyboard focus is on the snackbar, and with VoiceOver running it stays twice as long (never under 10 seconds). It is announced, and Undo is also an accessibility action.

Act at once with Undo: delete a workspace, remove apps from a workspace, delete a macro, remove an app's profile (Buttons and Gestures), forget a mouse, remove one app from a workspace, delete a Keep Awake schedule, and "Reset to the usual set" for Home's quick actions.

Kept as confirmations, each with its reason: save to the mouse (writes the mouse's memory and lists what will be written); disconnect from the synced copy (forgets the sync password, which lives only in the Keychain); restore a keyboard snapshot (writes to the keyboard); reset all settings and buttons; the keyboard's restart, update mode and erase settings (write to hardware); put a keyboard into update mode and write firmware. "That didn't work" is a message, not a confirmation. A destructive confirm is drawn in the error colour and Cancel is the default.

## Behaviour kept from before

These are unchanged in what they do; only their look moved to Material.

- **Search (Command-K)**: the Material search view over the whole window; its field is the only Tab stop, Escape closes it and focus goes back. The engine and rules are `RemapperCore/Search.swift` and `SearchCatalog.swift` (tested in `SearchTests`): every word typed must match something; a word matches a whole word in the title (100), the start of a word (80), anywhere in it (55), a small typo, or its letters in order (24); the title counts fully, other keywords 0.75, the breadcrumb 0.4, a synonym 0.85; bonuses for the whole title, a title that starts with it, an exact other name, the kind of entry and a recent choice. Choosing a setting opens its page, scrolls to its row and lights it for 2.2 seconds.
- **Drag to reorder** (`ReorderableColumn`, arithmetic in `ReorderMath`): a handle at the left of each row (on-surface variant, primary while held); the row follows the pointer, the others slide out of the way with `state`, and on release it settles with `momentum`; one model change per drop. VoiceOver has Move up and Move down, and the handle's menu has Move to the top, up, down and to the bottom. With Reduce Motion it drops without the settle.
- **Haptics** (`HapticMoment`): a typed value moved to a step the device has, a slider arriving at its default, a command that finished, and an undo; never on every slider tick or on press; two taps closer than 0.12 seconds are one; off with Haptic feedback in Perch Settings.
- **Live previews**: the cursor ring, Keystrokes' key caps, Mirror, Find my pointer and the Draw pen draw the real thing small, changing as the settings change, in a Material preview dock at the foot of the page.
- **Labels and grouping**: the Presenting hub's four groups (Screen tools, Keep running, Camera, sound and keys, Windows); Find my pointer, Hide Desktop and Focus Dim as the names people read; technical ids keep `spotlight`.
- **Working state**: Home's quick tiles show a spinner from the press until the state flips, for at least a quarter of a second (`PerchMotionTokens.minimumWorkingSeconds`) so a fast command does not flicker; Back up now shows that it is working while the backup is written.
