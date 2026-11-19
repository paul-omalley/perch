# Material on the Mac: the engineering guide

The Mac app is drawn in Material 3 Expressive by Perch itself: a component kit in `Sources/TrackballRemapper/Material/`, pure values in `Sources/RemapperCore/Material/`, and every settings page, the shell, the dialogs, the Welcome window and the menu bar panel built from them. The tokens (colour, shape, type, motion, size classes), the component list and the accessibility rules are in `docs/design-system.md`; why each decision was made is in `docs/superpowers/specs/2026-11-18-material-expressive-design.md`. This page is for working on it: where things are, how to add a page, the rules review taught, how to run the checks and draw the pictures, and what is still not covered. Windows is not part of this; its reference is `docs/design-system-classic.md`.

## Overview

| What | Where |
|:--|:--|
| Tokens and colour generation (pure, tested) | `Sources/RemapperCore/Material/` (`MaterialColour`, `MaterialHCT`, `MaterialShape`, `MaterialType`, `MaterialMotion`, `MaterialSizeClass`, `ShellLayout`) and `Sources/RemapperCore/DesignSystem.swift` (`PerchRoles`, state layers, press morph, `PerchMotionTokens`) |
| Each component's numbers and colours (pure, tested) | `Sources/RemapperCore/Material/Material*Controls.swift`, `MaterialButton.swift`, `MaterialTopAppBar.swift`, `MaterialSnackbarQueue.swift` |
| Each page family's roles, models and contrast pairs (pure, tested) | `HomeMaterial`, `DeviceMaterial`, `PointerMaterial`, `SystemPagesMaterial`, `PresentingMaterial`, `KeyboardMaterial`, `AutomationMaterial`, `MenuPanelModel` and `MenuPanelMaterial` in `Sources/RemapperCore/Material/`, each with a test suite of the same name plus `Tests` |
| The component kit, the theme and the window root | `Sources/TrackballRemapper/Material/` (`MaterialTheme.swift`: `perchWindowRoot`, which every hosting view installs; `MaterialThemeSourceTests.everyHostingSiteInstallsTheWindowRoot` reads the source to make sure) |
| The shell and the pages | `Sources/TrackballRemapper/Settings/` (`SettingsShell.swift`, `MaterialSettingsRows.swift` and the pages) |
| Made-up state for pictures and checks | `HomeDemo`, `SystemPagesDemo`, `PresentingPagesDemo`, `KeyboardPagesDemo`, `AutomationPagesDemo` (Settings) and `MenuPanelDemo` (Material) |
| Pictures | `MaterialSnapshot.swift` (the `--material-snapshot-*` flags), `MaterialDialogSnapshots.swift`, `MenuPanelDemo.swift` |
| Accessibility checks | `MaterialAccessibilityCheck.swift` (the runner and its helpers) and one `*AccessibilityCheck.swift` per family |

## How to add or change a page (the recipe)

Every page migrated in Tasks 12 to 16 follows the same shape. A new page should too.

1. **Pure values first, in RemapperCore, test first.** The page's roles (which container, which on-colour, the one primary action's role), any layout rule and its contrast pairs go in the family's `*Material.swift` with Swift Testing tests. The contrast pairs are built from the same function the drawing calls, and a test sweeps them for every seed, Vivid and Soft, light and dark, standard, medium and high contrast (text 4.5 : 1, marks 3 : 1).
2. **A model and an actions wrapper.** The page is a thin wrapper that reads the live services into a plain-values model (`FirmwareModel`, `BackupSyncModel`, `PerchSettingsModel` and so on) and a set of action closures; a content view draws only the model and calls only the actions. That is what lets the pictures and the check draw the real page with nothing behind it.
3. **A demo.** Add made-up models to the family's `*PagesDemo.swift`, with actions that only write a line into the family's `recorded` list (`AutomationPictures.recorded`, `PresentingPictures.recorded`, `KeyboardPictures.recorded`, `SystemPagesPictures.recorded`). A demo must never reach a device, a service, the Keychain, a file panel, a saved preference or System Settings.
4. **Material pieces.** Native `Form` sections become `MaterialSettingsPage` and `MaterialSettingsSection` with the row types in `MaterialSettingsRows.swift` (switch, slider, choice, menu, value, note, disclosure, colour, actions block). The page's one primary action is a filled `MaterialButton`; secondary actions are tonal or text; a destructive one uses the error roles and keeps its confirmation if it had one. The page header is `pageHeader` (or the device top bar). Keep every `searchAnchor` (`SearchTests.everyAnchorIsAttachedToARow` fails otherwise), every undo hook, accessibility label and identifier. Empty, loading, error and disabled states have words and use the roles (`error`, `onSurfaceVariant`). No card around every row.
5. **Pictures.** Add the page's screens to `MaterialSnapshot.ShellScreen` so `--material-snapshot-shell` draws them at 640, 900, 1280 and 1700, light and dark, with Increase Contrast at 640 and 1280. A sheet is drawn in a stand-in at its own width, at 640 only. Look at them.
6. **An accessibility check block.** Add the page to its family's `*AccessibilityCheck.swift` (or a new one wired into `MaterialAccessibilityCheck`, with its own `PERCH_A11Y_ONLY` value and parts). The usual steps are below ("Accessibility rules learnt in review"). Every new check step is shown failing against a deliberately broken copy of the page first, then the page is restored byte for byte.
7. **Run everything** before a commit: `python3 tools/gen_settings_tables.py --check && swift build && swift test`, then the full `--material-a11y-check`.

## Accessibility rules learnt in review

Each of these was a real finding in a review of Tasks 6 to 16; the checks hold them now.

- **Exactly one Tab stop per control.** A slider is two (its typeable value and the slider); a button group, a set of picture cards, the navigation, a list of controls and the menu bar panel's rows are one each, with the arrows moving focus without choosing and Space or Return choosing. Checks walk a full turn of Tab and count each name (the walk says when it hits its cap).
- **Never swap a view's identity around a focused control.** A button whose words follow its state (Record and Stop, Unlock and Lock, Test and its countdown) is one button. A switch row whose state changes, a passphrase field that appears, a step row in a list: all keep their identity, so focus stays. Layouts chosen by `ViewThatFits` swap controls when the window crosses a breakpoint and drop focus (a known gap, below).
- **The accessible name contains the visible words** (Label in Name). `MaterialButton` sets its title as its accessibility identifier, and `labelsHoldVisibleWords` compares the two with a minimum number of buttons per page, so the check cannot pass by finding none.
- **Names come from the node itself.** Read each control's own label and value; never accept "A || B" or a constant compared with a constant; never `minimum: 0`.
- **Contrast pairs cover every state a control can be in**: the pressed wash, the chosen item on its container, warning words, the focus ring on every container. A filled row draws its focus ring in its own on-colour (secondary failed 3 : 1 on the secondary and tertiary containers at high contrast).
- **Typed numbers** are kept exactly as typed, and read and clamped only on Return or when focus leaves (`MaterialTypedNumberField`, `TypedNumber.commit`). A click does not take keyboard focus on macOS, so every action that reads such a number calls `TypedEdits.commitPending()` first, and a late commit (a field going away) checks it still belongs to the same thing: a macro step's wait only writes while the step is still a wait (Task 17).
- **The focus ring must really draw.** The ring probe draws the window before and after a control takes keyboard focus and fails when too few pixels around it change; it is shown to fail on a control with its focus effect turned off.
- **Focus goes back where it was.** Closing a sheet, the search view, the side sheet or the menu bar panel returns focus to what had it; the menu bar panel gives the keyboard back to the window that had it on any close while Perch is still the active app (Task 17), and not when another app took over.
- **Reduce Motion and Increase Contrast are checked, not assumed**: names, Tab stops and ring probes are run again with Reduce Motion forced on and the high contrast scheme with `colorSchemeContrast` increased.

## Running the checks

```sh
python3 tools/gen_settings_tables.py --check     # the generated settings tables (and so the Windows copy) are current
swift build
swift test                                        # every pure value, model and contrast pair
swift run TrackballRemapper --material-a11y-check # or .build/debug/TrackballRemapper --material-a11y-check after swift build
```

`swift test`: `waitReturnsOnChange` has been known to fail now and then on a busy machine; rerun once if it is the only failure, and say so.

`--material-a11y-check` draws everything offscreen in its own process and prints `ok` or `FAIL` per step, then `ALL CHECKS PASSED` or the number failed. It starts with the line "Full Keyboard Access (Keyboard navigation) as this process sees it: ON" (or OFF). The Tab stop counts are written for Full Keyboard Access on, which is how the check is meant to be run; it never changes the setting. Nothing it does reaches a device, a service, a file outside its own temporary ones, the Keychain or a saved preference: every action goes into a recorder.

While working on one area, run one block:

| `PERCH_A11Y_ONLY=` | Covers | `PERCH_A11Y_PAGE=` parts |
|:--|:--|:--|
| `home` | Home: tiles, attention cards, hub cards and chips, Edit | none |
| `devices` | the Buttons page, Your devices, a device's Settings page, the MX Master 4's Settings page, the Actions Ring editor, the gesture editor, the mouse set-up sheet | none as a switch: the blocks run in this order and each prints under its own prefix (`mx4:`, `ring:` and `gesture:` for the newer ones) |
| `pointer` | Wheel & Scrolling, Pointer Speed, Effects, Trackpad, the haptic grid | none |
| `system` | Firmware, Health, History | none |
| `presenting` | Keep Awake, Hide Desktop and Focus Dim, Mirror, Pointer tools, Always On Top, Zoom and Draw, Keystrokes, Workspaces and its sheets, Audio | `awake,desktop,mirror,pointer,pin,zoom,keys,workspaces,sheets,audio,menus,rings,motion` |
| `keyboard` | the keyboard pages and Key Tester | `keys,lock,picker,settings,combos,lighting,macros,tester,keytester,rings,contrast` |
| `automation` | Automation, Backup & Sync and its sheets, Perch Settings, Macros, Typing Test, Welcome | `automation,backup,sheets,settings,macros,typing,welcome,rings,contrast` |
| `menu` | the menu bar panel | `rows,tab,keys,pages,live,disabled,rings,panel` |

With no `PERCH_A11Y_ONLY` the whole check runs: the component galleries (every control named at the default and the largest text size, the Palette style control's Tab stops, labels and presses, the hidden gallery shortcut being neither a Tab stop nor in the accessibility tree, forced Reduce Motion reaching the components, and Dynamic Type reaching `perchFont` and held to the cap), the dialog and sheet migration, every block above, and the shell block (the real shell at each width: named columns, Tab order, the one-stop navigation, the back button, the search view's focus trap and return, the side sheet's trap and Escape, the supporting pane). Run the whole check before a commit.

**Keyboard only, where it is covered:** the shell (the shell block), a page (every family block walks a full turn of Tab and presses Space and Return on real controls), a dialog (`MaterialDialogMigrationCheck`: a real native sheet, Escape, Return, Tab and Space, the alert panel), and the panel (`menu`: `tab`, `keys`, `pages`, `panel`).

**Pictures** (all drawn offscreen by `MaterialSnapshot`; nothing starts, nothing is read or written outside the folder; run from the repository root so the fonts and the device artwork are found):

| Flag | Draws |
|:--|:--|
| `--material-snapshot-gallery <folder> [section ...]` | the components gallery, the whole matrix (below) |
| `--material-snapshot-shell <folder> [screen ...]` | the real shell and pages with demo data at 640, 900, 1280 and 1700 |
| `--material-snapshot-dialogs <folder>` | dialogs, sheets and snackbars as the app shows them |
| `--material-snapshot-menu <folder>` | the menu bar panel |
| `--material-snapshot-ring <folder>` | the Actions Ring overlay: nothing highlighted, a highlighted slot (also with Reduce Motion), a long label with private slots, three slots, moved in from a screen corner; on a white to black backdrop |
| `--material-snapshot <folder>` | Home, Keep Awake, Perch Settings and a sheet as real pages, including the largest text size |
| `--material-snapshot-buttons`, `-inputs`, `-containers`, `-fonts <folder>` | the per-component galleries and the bundled faces |

`PERCH_SNAPSHOT_LARGEST_TEXT=1` with `--material-snapshot-shell` or `--material-snapshot-menu` draws only the largest text size, in light (Task 17, for measuring what clips). Never use `--snapshot-settings`.

## The components gallery

A hidden screen that shows every component in every state under the colour theme, palette style, light or dark look, contrast, motion setting and text size the window has now.

- Open it with the environment variable `PERCH_GALLERY=1` (the settings window opens on it), or with **Command-Option-Shift-G** in the settings window. It is in no menu, list or search result.
- One section per component family: Palette (Vivid and Soft side by side), Text size, Buttons, Switch/checkbox/radio/chips, Slider/text fields, Lists and progress, Top app bars and search, Navigation rail and drawer, Dialog/snackbar/menu/tooltip/sheet.
- Each family shows default, hover, focus, pressed and disabled (hover, focus and press are forced, because a picture cannot hold a pointer down), error where Material has an error state (destructive buttons, the checkbox, the text field), and long text (wrapping or truncating). A switch, radio, chip, slider, list item, progress indicator and bar have no error state in Material; the section says so.
- Code: `MaterialGalleryPage.swift` (the page, the palette and text size comparisons, and the error and long-text extras). It embeds the three per-component galleries made while the components were built (`MaterialButtonGallery`, `MaterialInputGallery`, `MaterialContainerGallery`) rather than repeating them; those still draw on their own under the older flags below.

## Capturing the matrix

Screenshots are made only with the offscreen helper (`MaterialSnapshot`, an `NSHostingView` drawn to a bitmap in a window that is never shown). Nothing starts: no engine, event tap, HID manager or log file; the configuration, Keychain and defaults are not read or written. Run from the repository so it finds the bundled fonts:

```sh
swift build
.build/debug/TrackballRemapper --material-snapshot-gallery <folder>            # every section, the whole matrix
.build/debug/TrackballRemapper --material-snapshot-gallery <folder> buttons fields   # only these sections
```

The sections are `palette typography buttons selection fields lists bars navigation overlays`. One PNG per section per look, named `gallery-<section>-<look>.png`, where the look is:

| Look | File name part | How it is made |
|---|---|---|
| Light, standard contrast, default text | `light-1148` | colour scheme light; `colorSchemeContrast` standard |
| Dark | `dark-1148` | the same in dark |
| Increase Contrast (light, dark) | `light-high-1148`, `dark-high-1148` | the scheme made at the high contrast level, `colorSchemeContrast` increased, and the system's high-contrast appearance |
| Large text | `...-largetext` (width 1860 instead of 1148) | `dynamicTypeSize(.accessibility5)`, which Perch holds to its largest laid-out size (below) |
| Soft palette | `...-soft-...` | the same looks with the Soft palette style (Vivid is the default and has no part in the name) |
| Reduce Motion | `light-reducemotion-1148` | Reduce Motion forced on (`materialReduceMotionOverride`); components drop the press morph, the indicator growth and the progress movement |

The matrix drawn: every section in light and dark, at standard contrast and with Increase Contrast, at the default and the largest text size (Vivid); the Soft palette in light and dark at both text sizes; and Reduce Motion on in light. Images are 2x (retina: twice as many pixels as points; `MaterialSnapshot.write` makes the bitmap itself, because a window that is never on a screen would give 1x). Taller sections are tall pictures: crop or scale them to read them.

The older flags draw the same views on their own and still work: `--material-snapshot` (Home, Keep Awake, Perch Settings and a sheet, as real pages), `--material-snapshot-buttons`, `-inputs`, `-containers`, `-fonts`, and `--material-snapshot-dialogs <folder>` (the dialogs, sheets and snackbars as the app shows them, below). Never use `--snapshot-settings`.

To look in the real app instead (this changes nothing the person has saved, but the window follows the Mac's own settings): set `PERCH_GALLERY=1`, then in System Settings change Appearance (light or dark), Accessibility > Display > Increase contrast, and Reduce motion; and on the Perch Settings page choose a Colour and a Palette style. The palette style and colour change every open window at once, with no restart.

## Dialogs, sheets and snackbars (Mac)

Every question, form and message Perch shows in its own windows is Material. What changed is the content; where it is presented stayed native, on purpose.

| What | How it is shown | Look |
|---|---|---|
| A confirmation or a notice a page asks (Disconnect, Reset, Write the firmware, "That didn't work") | `materialNativeDialog(isPresented:_:)` or `(item:_:)`: a SwiftUI `.sheet` | `MaterialDialog` (`inNativeWindow`): headline, message, one or two text buttons; a destructive confirm is drawn in the error colour and Cancel is the default |
| A form (Home's Quick actions, mouse set-up, workspace sheets, sync sheets, the key picker) | `materialNativeSheet(isPresented:title:content:)` or `(item:title:content:)`: a SwiftUI `.sheet` | `MaterialSheet` (`inNativeWindow`): title row with a Close button, then the page's own form; the form's footer buttons are `MaterialButton`s |
| A question asked from code with no view (Keep Awake "until when?", a name for a snapshot, the keyboard layout confirmations) | `MaterialAlert.run(spec, field:)`: a small borderless panel run modally (what `NSAlert.runModal` was); `present` is the non-blocking form the checks use | `MaterialDialog` with an optional text field (`MaterialAlertField`) |
| A toast ("Backed up", "Deleted Coding", Undo) | `ToastCenter.shared.show / offerUndo` as before; `toastHost()` draws it | `MaterialSnackbar` driven by a `MaterialSnackbarCenter` |

Why a native sheet and not the in-window overlay (`.materialDialog`, `.materialSheet`): when this was built the settings window was a split view of three panes, each its own SwiftUI root, and an overlay covered only one of them. The adaptive shell (below) is one SwiftUI root, so an overlay would now cover the whole window, but the native sheet was kept: it is window-modal, holds keyboard focus and VoiceOver inside it, answers Escape itself and gives focus back, with no focus guards to get wrong. The two `materialNative...` functions in `MaterialNativePresentation.swift` are still the one place to change if the overlays are wanted later. The shell does use in-window overlays for two things that are not questions: the chosen control's side sheet and the Command-K search view (see the shell section). In a native sheet the system draws the corners and the shadow, so the Material container fills the window and draws neither (`inNativeWindow`); the alert panel has no system chrome, so its dialog draws its own. Neither keeps the overlay's focus guards (`trapsFocus` false: the window holds only the dialog, so its own Tab loop goes round the field and the buttons; with the guards it went the wrong way at the ends). A form sheet opens with the cursor in its first text field (the key picker's search, the connection address, a name) and on Close only when it has none. A dialog message scrolls only when it is taller than 60 percent of the screen (the keyboard layout question is 22 lines and never does); then it shows its bar, is a Tab stop, and Up, Down, Page Up, Page Down, Home and End scroll it.

Kept native: file and folder panels (`NSOpenPanel`, `NSSavePanel`), the photo picker and the system's permission prompts. Popovers (the macro and gesture editors, the haptic pattern picker) are not dialogs and move with their pages.

What the toast kept: a newer message replaces the one showing; 2.5 s, 6 s with an action, 10 s for an Undo; the Undo tap (`Haptics`); the same words for VoiceOver. What it gained from the snackbar: the clock stops while the pointer or keyboard focus is on it, and with VoiceOver running it stays twice as long (never under 10 s).

Capture: `.build/debug/TrackballRemapper --material-snapshot-dialogs <folder>` draws a confirm, a destructive confirm (also with Increase Contrast), a notice, a long message that scrolls, the largest text size, the alert panel with a text field (and with its error), the Home and photo crop sheets, a sheet with long text, and snackbars (Undo, plain, with an action, long text, Increase Contrast), light and dark. The system's own sheet window cannot be drawn offscreen, so the sheets are shown in a stand-in with 26 point corners and a shadow; the content is the real thing. Checks: `--material-a11y-check` presents the real dialog and sheet in real native sheets (offscreen), presses Escape, Return, Tab and Space, and drives the alert panel and the toast API (see `MaterialDialogMigrationCheck`).

## The settings window's shell (Mac)

The settings window is one SwiftUI root, `SettingsShell` (`Sources/TrackballRemapper/Settings/SettingsShell.swift`), in place of the old split view of sidebar, page and inspector. The rules and every width are `ShellLayout` (`Sources/RemapperCore/Material/ShellLayout.swift`, tested in `ShellLayoutTests`).

| Window width (size class) | Navigation | A page's detail (the Buttons page's chosen control) |
|---|---|---|
| 640 to 839 (medium; 640 is the least the window gets) | Rail, 96 wide: icons with labels under them, Search above | Side sheet over the page (`MaterialSheet`, `.side`), opened from the top app bar |
| 840 to 1199 (expanded) | Expanded rail, 240 wide: labels beside icons, the groups' headlines, Search bar above, the device card under | Supporting pane beside the page, 280 wide |
| 1200 to 1599 (large) | Expanded rail, 240 wide | Supporting pane, 360 wide |
| 1600 and up (extra large) | Drawer, 360 wide | Supporting pane, 360 wide |

- The navigation holds Home, Presenting, Shared settings and Your devices, and inside a device's workspace that device's pages in the old sidebar's groups. It is one Tab stop: the arrow keys move focus without choosing, Return or Space chooses; choosing the lit item again from a page inside a hub goes back to the hub. Search (Command-K) sits above it.
- Every page has one top app bar. Perch's own pages: `PageHeader` (Design.swift), a medium flexible bar with the back button (an arrow named for where it goes), the large title, the page's line of purpose (wrapping, never cut) and its actions; it folds into a 64 point row as the page scrolls, and with Reduce Motion it switches at half way without animating. A device's pages: `DeviceTopBar`, a small bar with the page and the device (and how it is connected), the app picker on the Buttons and Gestures pages (the old toolbar's scope control), and the detail button on the Buttons page. Home keeps its own header (the greeting) and is still where the window opens; it has no search bar of its own (Task 12 fix): the navigation's Search is the one way in at every width, so there is one Tab stop and one VoiceOver button called Search.
- Content columns are the documented ones (`ShellLayout.contentMaxWidth`: form 704, hub 980, Backup & Sync 820, wide tables 1100).
- Command-K shows the Material search view over the whole window. Its field is the only Tab stop (Tab and Shift-Tab stay in it), the shell behind it takes no click and is hidden from VoiceOver, Escape closes it and focus goes back. The side sheet keeps Tab and Shift-Tab inside itself (its guards send both ends to its Close button); Escape closes it.
- VoiceOver: the columns are groups named Navigation, Content and Control details. They are labelled groups, not landmarks: SwiftUI on macOS has no landmark role.
- Window chrome: the title bar is transparent and part of the content, with no toolbar; the close, minimise and zoom buttons sit in the room at the top of the navigation. The title stays "Perch" and the subtitle names the place. Full screen works; the window opens centred at 1280 by 800 and is not restored between launches, as before.
- Pictures: `.build/debug/TrackballRemapper --material-snapshot-shell <folder> [screen ...]` draws the real shell with demo data at 640, 900, 1280 and 1700, light and dark (and Increase Contrast at 640 and 1280). Screens: `home hub-presenting keep-awake keep-awake-scrolled buttons buttons-sidesheet buttons-pane-hidden search gallery home-demo home-paused home-empty home-pending devices device-settings istpro-settings mouse-setup shared-editors`. MX Master 4 screens: `gesture-mouse` and `gesture-ball` (the gesture editor in each style: the haptic panel on a mouse gesture, the IST Pro's fourth control on a trackball one; in the pane, or the side sheet below 900), `mx4-buttons` (the Buttons page on the Developer Edition picture with its eight pins), `mx4-settings` (its Settings page: SmartShift, haptics with the 16-pattern grid, panel press, the Easy-Switch read-out; also drawn in the Soft palette) and `ring-editor` (the haptic panel bound to the default Actions Ring, its editor in the supporting pane, or in the side sheet below 900). Task 13 part 2 screens: `wheel pointer effects effects-device effects-ring effects-magnifier trackpad haptics list-focus` (the Trackpad page in its picture mode, `TrackpadPictures`: watching, two fingers, the real pad never read). `shared-editors` draws the action picker and parameter editor the Buttons page shares with the Trackpad gesture editor (Material since part 2) and the Macros page's step editor (the one of the three still native, as the Macros page is), as each shows them. Task 13 part 3 screens (all made-up state, `SystemPagesDemo`; no keyboard or mouse is read and nothing is written): `firmware firmware-doubt firmware-write firmware-flashing firmware-failed firmware-finished firmware-other firmware-unavailable firmware-checking`, `health health-low health-empty health-testing health-keyboard health-keyboard-empty health-keyboard-off`, `history history-list history-restored history-empty history-offline`. The device pictures (Task 13) load the real device artwork from the repository's `Resources/VendorArt` (`VendorArt.useRepositoryArt()`, pictures and checks only), because a `swift build` debug build has no app bundle and without it the Buttons page fell back to the generic drawing (that fallback is what made the MX Master 3S look like the ELECOM/IST Pro art in earlier pictures). Run them from the repository root. `home-pending` and `devices` show a new mouse found (a demo `DetectedMouse`, never saved); `mouse-setup` is the set-up form in a stand-in for its sheet, drawn at 520 wide. The three home-* screens are Home with the demo data switched on in process (`HomeDemo.pictures`: many devices, tiles lit, two attention cards; Perch paused; no quick actions chosen), drawn the whole page tall, and also in the Soft palette at 900 and 1280 and with Increase Contrast in dark at 1280.
- Checks: `--material-a11y-check` ends with a shell block (the real shell in process, at each width): the named columns, the Tab order and the one-stop navigation, the arrows and Return, the back button, the search view's focus trap and focus return, the side sheet's trap both ways and Escape, and the supporting pane.

## The pages, by family

Each family below is a thin wrapper over a model, a demo and a check block, as in the recipe. The screens listed are `--material-snapshot-shell` screen names.

### Settings rows

Settings rows: the first pages off native `Form` use `Settings/MaterialSettingsRows.swift` (`MaterialSettingsPage`, `MaterialSettingsSection`, `MaterialListBlock`, `MaterialSwitchItem`, `MaterialSliderItem`, `MaterialChoiceSliderItem`, `MaterialChoiceItem`, `MaterialMenuChoiceItem`, `MaterialValueItem`, `MaterialActionsBlock`, `ConflictCard`). Task 13 part 2 added `MaterialDisclosureItem` (in place of a native disclosure group), `MaterialNoteItem`, `MaterialRadioChoiceItem`, `MaterialColourItem` (the system colour well at the end of an item), `MaterialPresetMenuButton` (a tonal button opening the system menu, for a slider's Presets and the momentum app lists' Add App) and `presets:` on `MaterialSliderItem`. The four wheel sections are Material now and `NativeFormIsland` is gone. A section's items are segmented by `MaterialListSection` itself: an environment value set on a resolved subview never reaches the view inside it, so the items cannot be told their own index (before Task 13 part 2 every item read the default and no section was segmented). Each item is told only that it is inside a section, draws its content, and publishes its surface (`MaterialListChrome`: container, state layer, focused, selected) as a preference; the section draws the surface, state layer and focus ring with the corners for the item's place, so the ring is whole at the first, middle, last and only item (the check's ring probe and the `list-focus` picture). An earlier version clipped the items, which cut the ring and turned the wifi symbol white.

### Home

Home's check: `--material-a11y-check` also has a Home block (`HomeAccessibilityCheck`): VoiceOver's labels and values for the tiles (a toggle that says on or off and its state line; action tiles are buttons), the attention cards, the hub cards and chips; one Tab stop for the tile grid and for each card's chips; the arrows inside them; Space and Return running a tile (into a recording stand-in for the automation command, nothing runs); a chip opening its page; Edit opening the sheet. `PERCH_A11Y_ONLY=home` runs only that block while working on Home.

### Device pages

The device pages' check (Task 13 part 1, `DevicesAccessibilityCheck`, `PERCH_A11Y_ONLY=devices`): the Buttons page's control list (a group of buttons named by control, the chosen one selected, ONE Tab stop, Up, Down, Home and End choose, a VoiceOver press chooses), the pins' names, the detail's Action picker; Your devices' cards and the new-mouse card's three buttons (Tab reaches each, Space on Not Now puts it away); a device's Settings page's switches, slider, button group (one stop) and menu, and Space on a switch changing the in-memory setting; the mouse set-up sheet (in its stand-in): a turn of Tab finds only named stops, "Increase buttons" and "Decrease buttons" are each a stop, and Space on them changes the button count (the name fields follow it).

The MX Master 4's two blocks (MX4 Tasks 14 and 19, in the same `DevicesAccessibilityCheck`, so `PERCH_A11Y_ONLY=devices` runs them and each line starts `mx4:` or `ring:`):

- **`mx4`**: the Settings page of a demo MX Master 4. Scroll force is two Tab stops (its typeable value and the slider), the haptic strength is one (the slider; Right moves to the next of Subtle, Low, Medium and High from where it sits, Left back), the Battery saving switch is one and Space toggles it, the panel press group (Light, Medium, Hard, Firm) is one stop with Tab landing on the chosen level and the arrows moving without choosing, Light reads its warning ("A light press could cause accidental clicks."), no Easy-Switch item is a Tab stop, every stop has a name, and every button's name holds the words it shows.
- **`ring`**: the Actions Ring editor with the haptic panel on the default ring of eight. Each slot's picker is one Tab stop named "Slot n, <action>" (slot 1 is "Slot 1 (top)"), each Remove is named for its slot, Add Slot is named and held back at eight (neither a press nor Space adds one), the slot diagram says what it shows, Space on Remove for slot 3 leaves seven and the snackbar's Undo puts it back where it was (in its own scope), a slot added by Space reads back from the stored binding as it shows, and a ring of one slot holds its Remove back.

- **`gesture`**: the gesture editor with the haptic panel on a mouse gesture (Window navigation, 120 counts). "Behaves like" is a Material radio group named for its row and one Tab stop (the walk cannot name the radio group's stand-in, so it reads "-", as on the Effects page; Up and Down there prove it is the group); the Preset is a Material menu named Preset and says its preset, one stop; Speed is one stop, the slider, and says its words with the real distance ("Medium (120 counts)"); Right on it is one step faster (110), Left puts it back; editing Swipe Up makes the Preset read Custom and keeps the edit; choosing Trackball changes only the style (the five actions, the distance and the switches are kept, Preset and Speed go, "Distance for a swipe" comes) and choosing Mouse brings them back. The Preset menu's list is its own window and is not opened here (the preset values are unit tested in `GesturePresetsTests` and `ButtonRowTests`). SwiftUI's focus proxy is not asserted after an arrow key in a radio group: it is the group's own behaviour and the Effects page's group does the same.

The overlay itself (`ActionsRingOverlay`) is drawn by `--material-snapshot-ring`. Its roles and every contrast pair are pure and tested in `ActionsRingMaterialTests`, which also holds that a slot never shows the text it types or the command it runs (`privateSlotsShowOnlyTheirKind`). The two places that supply the overlay's words (the app delegate's override and the overlay's own default) are held to that function by a source test (`ActionsRingWiringSourceTests`); no test renders the overlay and reads its text back, so what is drawn is checked by eye with `--material-snapshot-ring`. A guide to the feature is `docs/mx-master-4.md`.

### Pointer pages

The pointer pages' check (Task 13 part 2, `PointerAccessibilityCheck`, `PERCH_A11Y_ONLY=pointer`): Wheel & Scrolling's switches, adjustable sliders with their values, the direction button group (one stop), Advanced, the preset menu, Add App; Pointer Speed's slider and Try it (Space and Return run it); Effects' switches, Preview and Settings buttons, the hold-mode radio group; the Trackpad page's gesture list (one stop, Down chooses), the editor's Action, Coast, the status chip; the haptic grid (one stop on the chosen card, Right and Down move focus without playing). Every Tab stop has a name.

### System pages

The system pages (Task 13 part 3: `FirmwarePage`, `HealthPage`, `HistoryPage`; roles and pairings in `RemapperCore/Material/SystemPagesMaterial.swift`, tested in `SystemPagesMaterialTests`; shared pieces in `Settings/SystemPagesParts.swift`): each page is a thin wrapper that turns the live services into a plain-values model (`FirmwareModel`, `HealthModel`, `HistoryModel`) and a set of actions, and a content view that draws the model. The pictures and the check hand the content a made-up model (`SystemPagesDemo`) and actions that only write a line down, so none of them can reach a device. Calm by default: surface tiers and on-surface text; colour goes to status (`SystemStatusTone`: good is the secondary container, because the primary container is a saturated lime in Vivid light; highlight, the primary container, is kept for the one thing worth a look: a newer firmware file, a finished update, how many things differ in a snapshot), to the step you are on (`SystemStepTone`), and to each page's one primary action. Risky actions keep their confirmation exactly (Enter Update Mode, Write the Firmware and Restore each ask first; Write is a filled error-role button). `MaterialListItem.spokenValue(_:)` (added here) lets an item's VoiceOver value say more than its supporting text (a snapshot's chip says how many things differ).

The system pages' check (Task 13 part 3, `SystemPagesAccessibilityCheck`, `PERCH_A11Y_ONLY=system`): the Firmware, Health and History pages with made-up state. Every button is named and every Tab stop has a name; the three update steps are headings that say where they stand; each status card is a heading with its words; the chart has a name and a summary; a snapshot's value says how many things differ. The snapshot list and the period buttons are ONE Tab stop (Up, Down, Home and End move focus, Space chooses). Real keys: Space or Return on each primary action, and the three confirmations that guard the risky ones (Enter Update Mode, Write the Firmware, Restore): Escape runs nothing, Tab to the confirming button and Space runs it once. Every action goes into `SystemPagesPictures.recorded` instead of the keyboard, so the check can never check, enter or write firmware, restore, delete or save a snapshot, or count a key. Also drawn with Reduce Motion forced on and Increase Contrast on.

### Presenting pages

The presenting pages (Task 14: Keep Awake, Hide Desktop and Focus Dim, Mirror, Pointer tools, Always On Top, Zoom and Draw, Keystrokes, Workspaces with its three sheets, and Audio; roles, menus and the key list in `RemapperCore/Material/PresentingMaterial.swift`, tested in `PresentingMaterialTests`; shared pieces in `Settings/PresentingMaterial.swift`). They are settings pages: a `MaterialSettingsPage` of segmented sections (switch, value, menu and colour items; the words under a section are its footer), no card around every row. Colour goes to a permission that is off (Home's permission card, with its fix button), a message a service reported (Home's conflict card), the tag on a row of a workspace sheet, and each page's one filled action (Pin the front window, Try zoom, Capture open windows; Run on a workspace is an act: a tonal button with a play glyph that is never lit). Native underneath, restyled outside only: the system menus the pages open (`MaterialActionMenuButton`: Keep Awake's Start menu with its submenu of open apps, a workspace's menu, an app's menu and where its window goes, all with checkmarks; `NSMenu` has the submenus and checks Material's menu has not), the system colour well, and the drag-to-reorder column of a workspace's apps (its rows are Material). `MaterialShortcutRecorder` records as `ShortcutRecorder` does (a key monitor that swallows the key) with Material buttons. The previews (Mirror, key caps) sit in a Material dock (`materialPreviewDock`); the key caps, the mirror's sample picture and the pen sample keep their own look. Pictures and checks draw these pages from `PresentingPagesDemo` (made-up state) through `PresentingPictures`: while it is `active` a button that would start the camera, an overlay, a sound, a pin, a workspace run, an audio change or a file panel writes a line in `PresentingPictures.recorded` instead. Screens for `--material-snapshot-shell`: `awake awake-off desktop mirror mirror-nocamera pointer-tools pin pin-permission zoom zoom-permission keystrokes workspaces workspaces-order workspaces-running workspaces-empty workspaces-permission workspace-capture workspace-add workspace-redesign workspace-addapp audio audio-empty audio-unavailable` (the sheets are drawn in a stand-in, at their own width, at 640 only).

The presenting pages' check (Task 14, `PresentingAccessibilityCheck`, `PERCH_A11Y_ONLY=presenting`, and `PERCH_A11Y_PAGE=awake,desktop,mirror,pointer,pin,zoom,keys,workspaces,sheets,audio,menus,rings,motion` to run only some parts): every switch, button, slider, menu, checkbox and recorder named; a full turn of Tab meets each control once (a slider is two stops, its typeable value and the slider, as on every Material page); Space and Return on switches and buttons go into the recorder; the schedule field is typed into and Add and Delete work; the workspace checkboxes, Remove and the capture sheet's Escape; the sheets' rows; the mute and Show in menu switches, Forget, and that the hidden list persists in the (in-memory) config; every Material button's accessible name holds the words it shows (Label in Name: `MaterialButton` sets its title as the accessibility identifier, which the check compares with the name; the headline beside a switch or checkbox is checked for those); keyboard focus stays on Keep Awake's master switch when it turns on or off under it; the menus are built as the pages build them and read without being opened (an `NSMenu` runs its own event loop), and each page's `choose` is then called with every id (Start it, a workspace's menu including Rename, Duplicate, Delete and the snackbar's Undo, an app's menu, every layout and display of the place menu) and its effect read back from the recorder or the in-memory store; and the focus ring probe, which draws the window before and after a control takes real keyboard focus and fails when too few pixels around it change (it is shown to fail on a plain button with its focus effect off). Also drawn with Reduce Motion forced on and the high contrast colour scheme (the window root gets the high scheme, as it does when Increase Contrast is on) plus `colorSchemeContrast` increased, with names, Tab stops and two ring probes checked there; the `-high` pictures are the evidence for how it looks.

### Keyboard pages

The keyboard pages (Task 15a: Keys with the key picker, Keyboard Settings, Advanced, Combos & More with its slot editor, Lighting & Settings, Macros, the keyboard's Key Tester and the shared Key Tester; roles, the lock button, the layer chooser and the pairings in `RemapperCore/Material/KeyboardMaterial.swift`, tested in `KeyboardMaterialTests`; shared pieces in `Settings/KeyboardMaterial.swift`). Settings pages of segmented sections; the keyboard's picture, its key caps and the knob caps keep their own look (Perch's drawing of the board), with a Material card round them. A Vial keyboard's pages start with its Lock section: ONE button whose words follow the lock (Unlock, Cancel while the keys are held, Lock), so keyboard focus stays on it. Up to eight layers are one connected button group; sixteen are two rows of eight where they fit (1280) and one Layer menu where they do not (640, 900). Every control the keyboard's own menus draw is named "<section>, <label>" (a definition can give two controls one label, "Effect"). The system's menus (card picture, a key setting's keys, a macro's Add Step) are `MaterialActionMenuButton`s. The pictures and the check draw REAL `KeyboardBoard`s on pretend keyboards (`KeyboardPagesDemo`: the demo Velvet and the QK Alice Duo on `ErgohavenSimulator`, which also answers macros, Vial's QMK settings, menu values, layout options and the switch matrix; made with `isPicture`, so a board writes no history snapshot, safety copy, remembered layout or preference); a file panel or a modal question writes a line in `KeyboardPictures.recorded`. Run from the repository. Screens for `--material-snapshot-shell`: `kb-keys kb-keys-locked kb-keys-alice kb-keys-offline kb-keys-unplugged kb-keys-reading kb-picker kb-settings kb-advanced kb-combos kb-combo-editor kb-lighting kb-lighting-config kb-lighting-keychron kb-macros kb-macros-none kb-tester key-tester key-tester-permission` (the picker and the slot editor are drawn in a stand-in at their own size, at 640 only).

The keyboard pages' check (Task 15a, `KeyboardAccessibilityCheck`, `PERCH_A11Y_ONLY=keyboard`, `PERCH_A11Y_PAGE=keys,lock,picker,settings,combos,lighting,macros,tester,keytester,rings,contrast`): names, one Tab stop per control over a full turn, Label in Name, real keys with what they send read back from the pretend keyboard (a key changed through the picker and undone, a layout option, settings stepped and typed, menu values, a firmware restart that asks first, a macro saved and read back), focus kept on the lock and Record buttons as they change, every menu's choose path, the focus ring probe, and the high contrast scheme with Reduce Motion.

### The app's own pages, Macros, Typing Test and Welcome

The app's own pages (Task 15b part 1: Automation, Backup & Sync with its four sheets, and Perch Settings, now in `Settings/PerchSettingsPage.swift`; roles, the typed-number rule and the Backup summary in `RemapperCore/Material/AutomationMaterial.swift`, tested in `AutomationMaterialTests`; shared pieces in `Settings/AutomationMaterial.swift`). Each page is a thin wrapper that turns the live services into plain values (`AutomationModel`, `BackupSyncModel`, `PerchSettingsModel`) and actions; the pictures and the check hand them made-up values (`AutomationPagesDemo`) and actions that only write a line in `AutomationPictures.recorded`, so nothing reaches the automation server, the Keychain, a backup file, the sync server, login items, a saved preference or System Settings. Calm: Backup & Sync's summary is the system pages' hero and turns tonal only when sync needs you (problem, or attention with the one button that opens the question); each page has at most one filled action (Make perch available in Terminal, Back up now); Disconnect and Reset still ask first. New shared pieces: `MaterialCodeLine`/`MaterialCodeBlock` (each example its own Copy button, named for its line), `MaterialTypedNumberField` (kept as typed, read and clamped only on Return or when focus leaves: `TypedNumber.commit`), `MaterialChoiceCards` (a set of picture cards that is ONE Tab stop with roving focus: the menu bar pictures, the Keep Awake pictures, the colours and the fonts; a wrapping flow, because a lazy grid hid the group's name from VoiceOver) and `PermissionItem`. Screens for `--material-snapshot-shell`: `automation automation-off backup backup-new backup-failed backup-conflicts backup-connection backup-firstsync backup-conflict-sheet backup-restore perch-settings perch-settings-missing` (the sheets in a stand-in at their own width, at 640 only).

The app's own pages' check (Task 15b, `AutomationAccessibilityCheck`, `PERCH_A11Y_ONLY=automation`, `PERCH_A11Y_PAGE=automation,backup,sheets,settings,rings,contrast`): names (per row: each Copy, each Restore, each waiting keyboard's buttons), one Tab stop per control over a full turn (the walk says when it hits its cap), the choice cards one stop each with the arrows moving focus without choosing and Space or Return choosing, Label in Name with minimums, focus kept on controls whose words or the sections under them change (Allow automation, See changes, Open Perch at login), the typed number one character at a time, Disconnect and Reset asking first, the restore preview, the connection test gating Save, the conflicts sheet opening by itself, the first-sync answers, the ring probe and the high contrast scheme with Reduce Motion.

Task 15b part 2: Macros, the Typing Test and the Welcome window. Macros: the list (the chosen macro on the secondary container, a playing one says so), the editor as segmented sections, each step in ONE layout at every width (its handle, number, type menu, Add below and Remove, then its fields: a layout chosen by width per row made rows differ and dropped focus on resize), every step control named for its step ("Step 2, wait in ms", "Step 3, key, A"), the numbers typed and read only on Return or leaving the field, a Run a Perch action step drawn with the shared action picker and the Material parameter editor on a tier above (opt-in; the Trackpad page is unchanged), and Record, Test and Capture each ONE button whose words follow what it is doing (Test counts down "Starting in 3… Cancel"). In pictures and the check Record, Test, Capture and Stop All write a line down instead of listening to the keyboard or playing anything. The Typing Test keeps its drawing of the text and the keyboard (now in Material colours: the next key primary, a missed one error container, the caret tertiary container) with Material chrome: the limits as two button groups, the options as checkboxes, its own top app bar with New test; Tab no longer starts a new text (it moved focus nowhere else, a keyboard trap): it moves focus on, and Esc or Return start a new text. A demo test (`TypingTestModel(demo:)`) reads and writes no saved option and no history. The Welcome window (`Welcome/WelcomeWindow.swift`, a window of its own, 540 by 760) is a Material surface: the app's icon, the welcome, the permissions as `PermissionItem`s, Start at login as a switch, Logi Options+ on a notice card, and ONE filled button whose words follow whether Accessibility is allowed. Screens: `macros macros-running macros-empty typing typing-results welcome welcome-missing` (the Welcome window in a stand-in at its own size, at 640 only). Check parts: `PERCH_A11Y_PAGE=macros,typing,welcome`.

## The menu bar panel (Mac)

A left click on Perch's menu bar picture opens a Material panel under it (Task 16): a non-activating `NSPanel` at the status bar level, on the display that holds the picture. A right click or a Control-click shows a small native menu with only Settings… and Quit Perch, the way out if the panel ever misbehaves. The rows come from a pure model (`MenuPanelModel`, `Sources/RemapperCore/Material/MenuPanelModel.swift`) built from plain values (`MenuPanelState`); the panel only draws it and hands each row's action back to the app.

### Inventory: every item the old menu had

Taken from `AppDelegate.menuNeedsUpdate` and everything it called (`zoomMenu`, `workspacesMenu`, `presentingItems`, `audioItems` with `AudioMenu`, `advancedMenu`) at b602344, before the menu was replaced. This table is the test oracle: `MenuPanelModelTests.everyOldMenuItemHasAPanelRow` holds the same list (old title, row id, the fixture that shows it) and checks each row against the model built from that fixture; `everyPanelRowIsInTheInventory` checks the other way round. A title in braces is filled in from the state. Submenus (kind "page") are drill-in pages with a Back row (call C2). The test's fixtures are the Core ones (`fixtureFull`, `fixtureAlternate`, `fixtureEmpty`) plus two the test makes from `fixtureAlternate` (Task 17): no output listed, which shows `audio.output.none`, and outputs listed with the default output hidden, which shows `audio.output.hiddenDefault`; with them the test holds 83 entries (81 before).

| Old item | Shown when | Section | Row id | Kind |
|:--|:--|:--|:--|:--|
| Perch (disabled header) | always | header | `header` | info (the panel's tonal header) |
| No devices connected | no device connected | devices | `devices.none` | info |
| {device} (ELECOM {title} for a built-in kind), with its symbol | each connected device that is not Logitech | devices | `devices.device.{kind}` | info |
| {name}  {n}% (charging), with its symbol | each Logitech device Perch talks to | devices | `devices.logitech.{id}` | info |
| Warning: Logi Options+ is running | Options+ running and a Logitech device connected | devices | `devices.optionsPlus` | info (warning) |
| ELECOM Mouse Assistant is running: quit it | Mouse Assistant running and an ELECOM mouse connected | devices | `devices.quitMouseAssistant` | action |
| New mouse found: {name}. Set up… | each mouse waiting to be set up | devices | `devices.pending.{id}` | action (opens Settings) |
| Enabled (checkmark) | always | controls | `enabled` | toggle |
| Stop all macros | there is at least one macro; enabled only while one plays | controls | `macros.stopAll` | action |
| Workspaces (submenu) | always | controls | `workspaces` | page |
| No workspaces yet | no workspaces | Workspaces page | `workspaces.none` | info |
| Create one in Settings… | no workspaces | Workspaces page | `workspaces.create` | action |
| {workspace name} | each workspace; disabled while one runs | Workspaces page | `workspaces.run.{id}` | action |
| Edit workspaces… | at least one workspace | Workspaces page | `workspaces.edit` | action |
| Pin the front window on top / Always On Top: {detail} (checkmark, tooltip) | always | controls | `pin` | toggle |
| Unpin all {n} windows | more than one window pinned | controls | `pin.unpinAll` | action |
| Zoom and Draw (submenu) | always | controls | `zoom` | page |
| Zoom the screen    {shortcut} (checkmark) | always | Zoom and Draw page | `zoom.zoom` | toggle, shortcut hint |
| Draw on the screen    {shortcut} (checkmark) | always | Zoom and Draw page | `zoom.draw` | toggle, shortcut hint |
| Start a break ({n} minutes) / End the break timer    {shortcut} (checkmark) | always | Zoom and Draw page | `zoom.break` | toggle, shortcut hint |
| Start a break for (submenu) | no break running | Zoom and Draw page | `zoom.breakFor` | page |
| 5, 10, 15, 20, 30 minutes | no break running | Start a break for page | `zoom.breakFor.{n}` | action |
| Cursor ring (checkmark) | always | presenting | `ring` | toggle |
| Keystrokes (checkmark) | always | presenting | `keystrokes` | toggle |
| Keep Awake / Keep Awake: on (checkmark, submenu) | always | presenting | `keepAwake` | page (says On and the status) |
| 15 minutes, 30 minutes, 1 hour, 2, 4, 8, 12 hours | always | Keep Awake page | `keepAwake.for.{minutes}` | action |
| Until a time… | always | Keep Awake page | `keepAwake.until` | action (asks for the time) |
| While an app is open (submenu) | always | Keep Awake page | `keepAwake.whileOpen` | page |
| {app}, with its icon | each open app | While an app is open page | `keepAwake.whileOpen.{pid}` | action |
| Let the display sleep (checkmark, tooltip) | always | Keep Awake page | `keepAwake.displaySleep` | toggle |
| {status}, disabled | Keep Awake is on | Keep Awake page | `keepAwake.status` | info |
| Until turned off / Turn off | always | Keep Awake page | `keepAwake.toggle` | action |
| Output Device (submenu) | Audio is on and lists a device or hides the default | presenting | `audio.output` | page (says the device in use) |
| Now: {name} (hidden), disabled | the default output is hidden | Output Device page | `audio.output.hiddenDefault` | info |
| No devices | no output listed and none hidden | Output Device page | `audio.output.none` | info |
| {device} (checkmark on the default) | each listed output | Output Device page | `audio.output.device.{uid}` | choice (selected) |
| Mute {device} (checkmark, tooltip when volume only) | each listed output that can be muted | Output Device page | `audio.output.mute.{uid}` | toggle |
| Input Device (submenu) and its items | as Output Device | presenting, Input Device page | `audio.input`, `audio.input.hiddenDefault`, `audio.input.none`, `audio.input.device.{uid}`, `audio.input.mute.{uid}` | as Output Device |
| Hide Desktop (checkmark) | always | presenting | `hideDesktop` | toggle |
| Focus Dim (checkmark) | always | presenting | `focusDim` | toggle |
| Mirror (checkmark) | always | presenting | `mirror` | toggle |
| Settings… (Command-Comma) | always | app (footer) | `settings` | action, shortcut hint ⌘, |
| Accessibility permission needed, disabled | Accessibility not granted | attention | `permissions.accessibility` | info (warning) |
| Input Monitoring permission needed, disabled | Input Monitoring not granted | attention | `permissions.inputMonitoring` | info (warning) |
| Permissions… | a permission is missing or the event tap is not running | attention | `permissions.open` | action (opens the Welcome window) |
| Advanced (submenu) | always | more | `advanced` | page |
| Accessibility: granted / not granted | always | Advanced page | `advanced.accessibility` | info |
| Input Monitoring: {state} | always | Advanced page | `advanced.inputMonitoring` | info |
| Screen Recording: granted / not granted | always | Advanced page | `advanced.screenRecording` | info |
| Event tap: running / not running | always | Advanced page | `advanced.tap` | info |
| ELECOM HID: open, {n} interface(s) / not open | always | Advanced page | `advanced.hid` | info |
| {interface summary} (indented) | each open ELECOM interface | Advanced page | `advanced.hid.{n}` | info |
| Warning: {app} is running | each conflicting app other than Mouse Assistant | Advanced page | `advanced.conflict.{n}` | info (warning) |
| Quit ELECOM Mouse Assistant (it also takes the buttons) | Mouse Assistant running | Advanced page | `advanced.quitMouseAssistant` | action |
| Try slow pointer ({n}%) (checkmark) | always | Advanced page | `advanced.slowPointer` | toggle |
| Preview effect (3 s) (submenu) | always | Advanced page | `advanced.preview` | page |
| {effect} (Vignette, Magnifier, …) | each effect | Preview effect page | `advanced.preview.{effect}` | action |
| Probe mode (log raw reports, no remapping) (checkmark) | always | Advanced page | `advanced.probe` | toggle |
| Open config file | always | Advanced page | `advanced.openConfig` | action |
| Reload config | always | Advanced page | `advanced.reloadConfig` | action |
| Open log folder | always | Advanced page | `advanced.openLogs` | action |
| Quit Perch | always | app (footer) | `quit` | action |

New in the panel (not old items): each page's Back row (`back`), and "No apps are open" (`keepAwake.whileOpen.none`) where the old submenu was simply empty.

What the old menu did that is not obvious, and where it went:
- The menu was rebuilt each time it opened (`menuNeedsUpdate`), so it never changed while open. The panel re-reads the state twice a second while it is open and redraws only what changed, keeping focus, the scroll position and the page you are on.
- Dynamic titles: Pin, Keep Awake, the break row, Unpin all {n}, the slow pointer's percentage and the battery levels. The panel keeps the same words; the row id stays the same when the words change.
- Shortcut text: Settings… had Command-Comma as its key equivalent; Zoom, Draw and the break row had the chosen shortcut appended to their titles. In the panel each is a shortcut hint at the end of the row, and Command-Comma still opens Settings while the panel is open.
- Tooltips: Pin (`PinText.explanation`), Let the display sleep, and Mute on a device with no mute switch. They are the rows' help text (VoiceOver reads it as the hint; the pointer shows it).
- Icons: most items had an SF Symbol; the While an app is open items had each app's own icon (still shown).
- Zoom, Draw and the break started a quarter of a second after the click, once the menu had closed, so the pointer's display was the one in use. The panel closes first and keeps the same delay.
- No alternate (Option) items and no Option-click behaviour: the old status item opened the same menu on any click. Nothing to keep.
- Not kept: typing a letter to jump to an item (NSMenu's type-select). The arrow keys, Home and End move through the rows.
- Unchanged and not part of the menu: the status item's picture and tooltip (Keep Awake's mark), the dot while a mouse waits to be set up, the short messages shown beside the picture after an action, and the Dock menu (`DockPresence`).

### How the panel behaves

- Rows are Material menu items (44 points, at least 40 to click) on the surface container tier, with no card each; the page's header (Perch, or a page's Back row) is the one tonal touch, on the secondary container, and a chosen sound device is on the tertiary container with a check. Settings… and Quit Perch sit in a footer as two buttons. Colours, sizes and type roles are in `MenuPanelMetrics` (`Sources/RemapperCore/Material/MenuPanelMaterial.swift`); `MenuPanelContrastPairs` is built from the same colour function and swept by `MenuPanelModelTests` for every seed, Vivid and Soft, light and dark, standard, medium and high contrast (text 4.5 : 1 with the pressed wash, marks and the focus ring 3 : 1). A focused filled row draws its ring in its own on colour: Perch's ring colour (secondary) fell under 3 : 1 on the secondary and tertiary containers at Increase Contrast.
- Keyboard: the rows are one Tab stop with roving focus; Tab goes on to Settings… and Quit Perch and comes back. Up and Down move (passing over information and disabled rows, wrapping round), Home and End go to the ends, Right opens a page, Left goes back, Space and Return use a row, Escape goes back one level and then closes, Command-Comma opens Settings.
- A switch row stays open after it is used and shows its new state; a row that opens a window, asks a question, starts Zoom, Draw or the break, or acts on another app's window closes the panel first (`MenuPanelAction.closesPanel`).
- VoiceOver: switch rows are switches with their value and the old tooltip as their hint; a sound device is a button, selected when in use, in a group named Output device or Input device; a page row says "Opens a page" and its value is what it is set to; the Back row is "Back from" its page; information rows are text. Opening and closing are announced ("Perch menu", "Perch menu closed").
- The panel (`MenuBarPanel.swift`): non-activating, at the status bar level, on every space and over full-screen apps; under its item on the item's own display (`MenuPanelPlacement`, tested for one display, displays left, right, above and below with negative origins, a short or narrow display, the notch and a full-screen app's menu bar); closes on a click outside it (in another app, the desktop, the menu bar or another Perch window; not on its own status item, which toggles it), Escape, a row that closes it, Perch losing active status, another app coming forward (Perch itself coming forward is not a reason), another Perch menu opening, a space change or a display change; gives the keyboard back to the window that had it when the panel closed itself (Escape, the status item, a row) or Perch is still active, unless that window is hidden or not on the current Space, and never once another app took over; redraws twice a second while open, keeping focus, the scroll position and the page.
- Pictures: `.build/debug/TrackballRemapper --material-snapshot-menu <folder>` (made-up state from `MenuPanelDemo`; nothing on the Mac is read or changed).
- Check: `PERCH_A11Y_ONLY=menu` runs the panel's block of `--material-a11y-check` alone (`PERCH_A11Y_PAGE=rows,tab,keys,pages,live,disabled,rings,panel` for parts).

## Palette style: Vivid or Soft

Perch Settings > Palette style, `computer.appearance.paletteStyle` (Mac only; `docs/schemas/settings/computer.json`).

- **Vivid** (the default): the primary palette keeps the seed's own chroma (at least 48), the look of Material's baseline scheme.
- **Soft**: Google's TonalSpot, the default Material You theme: primary chroma 36, a less saturated accent; its neutrals carry slightly more tint of the colour than Vivid's (chroma 6 against 4). The same role tones, so contrast holds the same way.
- The rule is `MaterialVariant` (`.vivid`, `.tonalSpot`) in `Sources/RemapperCore/Material/MaterialColour.swift`, checked against Google's `@material/material-color-utilities` 0.4.0 output (`MaterialColourTests`: every role, five seeds, all six schemes, both variants). `PaletteStyle` (`PaletteStyle.swift`) is the setting's value.
- Stored like the colour theme, in the app's defaults (key `paletteStyle`), and nothing is stored while it is Vivid. A missing or unknown value is Vivid. It is also readable and writable through the settings API.
- Contrast: every text pairing is held to 4.5 : 1 (and outlines to 3 : 1) in both styles, for every seed, light and dark, at all three contrast levels (`MaterialColourTests`, `DesignSystemTests`). One exception, found when the second style was added: the medium level, which the app never selects (Increase Contrast selects high), takes on-container text to about 4.2 : 1 under the pressed wash, so the pressed pair is held to 4.5 only at the standard and high levels.
- The gallery's Palette section draws both styles, light and dark, side by side, with the contrast ratio of each text pair printed on its swatch.

## Text size (Dynamic Type)

**Status, plainly: the scaling is inert in the running Mac app.** macOS never sets `dynamicTypeSize` for an app (it is `.large` in every real window), and Perch has no text size setting yet, so no one can make Perch's text larger today. The scaling and the layouts below run only where a size is forced: the gallery, the snapshot pictures (`--material-snapshot`, `--material-snapshot-gallery`) and the accessibility check. They are built and tested so that when a text size source exists (a Perch setting, or a bridge from a macOS preference into `.dynamicTypeSize` at `perchWindowRoot`; recorded as a follow-up, not built here) every page follows through the one `perchFont` path. Everything said below about pages laying out at a step means "in a picture drawn at that forced size".

Every text size in Perch passes through `perchFont` (and the Material components' `interfaceFont.materialFont`), which read the view's `dynamicTypeSize` and scale by `PerchTypeScale` (`Sources/RemapperCore/Material/PerchTypeScale.swift`, tested in `PerchTypeScaleTests`).

- The table is Apple's body text size at each Dynamic Type step over 17 (14, 15, 16, 17, 19, 21, 23, then 28, 33, 40, 47, 53): xSmall 0.82, small 0.88, medium 0.94, large (the default) 1, xLarge 1.12, xxLarge 1.24, xxxLarge 1.35, accessibility1 1.65, up to accessibility5 3.12.
- Larger text grows less than body text (the share of the growth falls as 16 over the size), so a 28 point headline does not outgrow the window.
- Nothing is ever below 12 points.
- **The cap is accessibility1** (text 1.65 times the default). Any larger request is treated as accessibility1. Perch's own choice, made by drawing the gallery and the real pages at forced larger steps at the narrowest window (640 points): in those pictures, at accessibility1 every page drawn was laid out whole. At accessibility2 and 3 the pages' own pickers (the menu bar pictures, the colour swatches, Home's tile titles) broke words or cut labels. That choice was made before the pages moved to Material. Task 17 drew the migrated shell, pages, a dialog and the menu bar panel at the cap and found three places that cut text, two of them fixed ("Known gaps and hand checks"); the cap stays at accessibility1 until a text size source exists and the rest is fixed.
- The components grow with their text rather than clip it: text fields, the top app bar and the navigation rail (`MaterialNavigationMetrics.railWidth(textScale:)`) get taller or wider, the drawer wraps a long label to two lines, buttons and list rows already grew. Icons stay at their sizes.
- In a window the size comes from the environment (`dynamicTypeSize`). Nothing in the app sets it (see the status above), so in the real app the multiplier is always 1.

## Known gaps and hand checks

Not covered by any check here, or known to fall short. Each is a follow-up, not a hidden failure.

**Text size (Task 17 measurements).** There is no text size source on the Mac yet: macOS never sets `dynamicTypeSize` for an app and Perch has no setting, so nobody can make Perch's text larger today (see "Text size"). When a source is added, these are what the pictures showed at the largest size (accessibility 5, held to accessibility 1), drawn with `PERCH_SNAPSHOT_LARGEST_TEXT=1`:
- Fixed in Task 17: the menu bar panel's rows were cut at two lines ("ELECOM Mouse Assistant is running: q…"); with larger text they now take up to three (`menu-top-light-364-largetext.png`). The picture cards' names on Perch Settings ("Bird on…", "Colour bi…", "Bird on a c…", "Perch gr…", "System a…") were cut at one line; they now wrap to two (`shell-perch-settings-light-640-largetext.png`).
- Still clipped: the device top bar on the Buttons page at 900 cuts its title and device name to "Butto…" and "MX Mast…" beside the All Apps picker (`shell-buttons-light-900-largetext.png`); it fits at 1280 and 1700. The fix is a layout change to the bar (the app picker below the title when it does not fit), not done here.
- Not scaled: the font cards' samples and words on Perch Settings stay at their own size (they show each face, not the interface text), and the Action picker in the Buttons pane is a system pop-up button in the system's font size.
- Laid out whole at 640: Home (`shell-home-light-640-largetext.png`), Keep Awake (`shell-keep-awake-light-640-largetext.png`), the search view (`shell-search-light-640-largetext.png`), the dialog with long text at the largest size (`--material-snapshot-dialogs`: `dialog-long-text-largest-light-820-largetext.png`; its two buttons wrap), and the panel's other pages.
- The rail's labels ("Shared settings") reach the rail's edges at 640 but are not cut.

**VoiceOver itself** has not been run on any page in this work: every claim about it is from the accessibility tree the check reads. Known from that tree: the Effects page's hold-mode choice is a radio group VoiceOver hears named, but SwiftUI cannot give each member its own radio role, so it does not say "radio button, 1 of 2". A number's minus and plus are two named Tab stops (`KeyboardNumberSteps`, on the keyboard pages and the mouse set-up sheet); the old `MaterialStepper`, one Tab stop the tree showed unnamed, was removed in the final review fixes.

**Keyboard and focus:**
- TRACK: the keys on a keyboard's picture are not Tab stops and nothing else opens the key picker for one of them, so changing a key on the picture is for the mouse and VoiceOver only (as on `main`). "Choose a key" is only the picker sheet's title, not a keyboard path into it. Full Keyboard Access users cannot change a key on the picture yet (the keys the layout leaves off the picture are Tab stops, and Space on one opens the picker).
- A layout chosen by `ViewThatFits` (the layer rows, the inspector, an actions row) swaps the controls it shows when the window is resized across a breakpoint, and a control that had keyboard focus loses it.
- A long slider (0 to 255) moves a hundredth per arrow key, not one.
- The passphrase field takes focus 0.15 seconds after it appears; a Tab within that time can be pulled back.
- Full Keyboard Access off is not checked (the counts are written for it on).

**Menu bar panel:** no check covers a click in another Perch window while Perch is active (`.outsideClick`): the local monitor calls `previous.makeKey()` before the click is delivered, and the clicked window then takes the keyboard itself if it can become key, so it is benign, but it is untested.

**Not migrated:** TRACK: the mouse lookup's approval sheet (`MouseLookupApproval` in `MouseLookupSheet.swift`, "What the lookup found", opened from the mouse set-up sheet after Look This Up Online) is still a native grouped `Form` with system toggles, inside the Material sheet frame. Moving it to the sheet pattern (Material sections, switches and a selectable photo list, one filled Use These, Escape cancels, focus on appear) needs a seam first: its photos are fetched from the web as the sheet appears, so a picture or a check of it would reach the network. It has no picture and no check block yet.

**Shared components:** a high contrast check of `MaterialButtonGroup`'s selected segment is still to do; the status item's click handler reads `NSApp.currentEvent`, which a VoiceOver or keyboard press on the status item may not have set.

**Not possible in process (for a hand check):**
1. The menu bar panel on a real second display (both arrangements), over a real full-screen app, on a notched display (its top under the menu bar beside the notch).
2. A click in another app, on the desktop and on another app's status item closes the panel; Command-Tab away closes it.
3. With Settings open: open the panel with the mouse, press Escape; typing goes to Settings again. Then open it and change Spaces: the keyboard goes back to Settings only if Settings is visible on the Space you are now on; otherwise no window is made key and nothing is forced. (The check uses a non-activating stand-in for the Settings window, because a normal window is never key in the check's process, and tells the controller whether Perch is active and whether the stand-in is on the active Space, because a second Space cannot be made in process.)
4. Right click and Control-click on the menu bar picture show the small menu; Settings… and Quit work from it.
5. Keyboard only with Full Keyboard Access: Control-F8 to the status item, Space, then the arrows, Tab and Escape in the panel.
6. VoiceOver: the panel's open and close announcements, a switch row's value, the sound device group's name; a toggle and a dialog on a page.
7. The system menus the pages open (Keep Awake's Start menu, a workspace's menu, Add Step) opening and their keyboard use; their ids are chosen in the check without opening them, because an `NSMenu` runs its own event loop.
8. The camera, overlays, sounds, pins, workspace runs, the real recording session and Capture's key monitor, a macro playing, firmware, the real file panels, Keychain, sync server and login items: never run by the pictures or the check.
9. Macros: Save clicked with the mouse while a wait is still being typed; Remove a step with a typed number pending; change a step's type with the mouse while its wait is still being typed (the check does it through the menu's list with VoiceOver presses).
10. Presenting pages: the workspace name and app title fields taking keyboard focus as they appear (set on the next run loop turn), and the colour well's focus (SwiftUI wraps the native well in an unnamed group, so the check reads the well's own name).
11. Keyboard pages: the unlock with real keys held, a real keyboard, and the knob caps (`KeyCapButton`), which no demo keyboard has. The Velvet demo answers VIA protocol 9 and the Alice demo 12, so no picture shows the "older protocol" note.
12. A passphrase field's secure input in a real window (the check reads its secure subrole) and its VoiceOver name.
13. The Welcome window in a real window (drawn in a stand-in; a debug build has no app icon, so the pictures show a folder), and the font cards' samples in fonts that are not installed.
14. Reduce Motion on the menu bar panel's drill-in is checked by reading the code only.
