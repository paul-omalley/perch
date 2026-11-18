# Material components: gallery, palette style and text size (Mac)

The Mac app is built from the Material 3 Expressive components in `Sources/TrackballRemapper/Material/`. This page says how to look at all of them at once, how to capture the matrix of looks they must hold up in, and the two settings that change every one of them: the palette style and the text size. (The per-component inventory and the old-to-new mapping are written when the pages are migrated; the design is in `docs/superpowers/specs/2026-11-18-material-expressive-design.md`.)

## The components gallery

A hidden screen that shows every component in every state under the colour theme, palette style, light or dark look, contrast, motion setting and text size the window has now.

- Open it with the environment variable `PERCH_GALLERY=1` (the settings window opens on it), or with **Command-Option-Shift-G** in the settings window. It is in no menu, list or search result.
- One section per component family: Palette (Vivid and Soft side by side), Text size, Buttons, Switch/checkbox/radio/chips, Slider/stepper/text fields, Lists and progress, Top app bars and search, Navigation rail and drawer, Dialog/snackbar/menu/tooltip/sheet.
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

To look in the real app instead (this changes nothing the person has saved, but the window follows the Mac's own settings): set `PERCH_GALLERY=1`, then in System Settings change Appearance (light or dark), Accessibility > Display > Increase contrast, and Reduce motion; and in Perch's Appearance page choose a colour and a palette style. The palette style and colour change every open window at once, with no restart.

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
- Pictures: `.build/debug/TrackballRemapper --material-snapshot-shell <folder> [screen ...]` draws the real shell with demo data at 640, 900, 1280 and 1700, light and dark (and Increase Contrast at 640 and 1280). Screens: `home hub-presenting keep-awake keep-awake-scrolled buttons buttons-sidesheet buttons-pane-hidden search gallery home-demo home-paused home-empty home-pending devices device-settings istpro-settings mouse-setup shared-editors`. `shared-editors` draws the action picker and parameter editor the Buttons page shares with the Trackpad gesture popover and the Macros step editor, as those (still native) pages show them. The device pictures (Task 13) load the real device artwork from the repository's `Resources/VendorArt` (`VendorArt.useRepositoryArt()`, pictures and checks only), because a `swift build` debug build has no app bundle and without it the Buttons page fell back to the generic drawing (that fallback is what made the MX Master 3S look like the ELECOM/IST Pro art in earlier pictures). Run them from the repository root. `home-pending` and `devices` show a new mouse found (a demo `DetectedMouse`, never saved); `mouse-setup` is the set-up form in a stand-in for its sheet, drawn at 520 wide. The three home-* screens are Home with the demo data switched on in process (`HomeDemo.pictures`: many devices, tiles lit, two attention cards; Perch paused; no quick actions chosen), drawn the whole page tall, and also in the Soft palette at 900 and 1280 and with Increase Contrast in dark at 1280.
- Home's check: `--material-a11y-check` also has a Home block (`HomeAccessibilityCheck`): VoiceOver's labels and values for the tiles (a toggle that says on or off and its state line; action tiles are buttons), the attention cards, the hub cards and chips; one Tab stop for the tile grid and for each card's chips; the arrows inside them; Space and Return running a tile (into a recording stand-in for the automation command, nothing runs); a chip opening its page; Edit opening the sheet. `PERCH_A11Y_ONLY=home` runs only that block while working on Home.
- The device pages' check (Task 13 part 1, `DevicesAccessibilityCheck`, `PERCH_A11Y_ONLY=devices`): the Buttons page's control list (a group of buttons named by control, the chosen one selected, ONE Tab stop, Up, Down, Home and End choose, a VoiceOver press chooses), the pins' names, the detail's Action picker; Your devices' cards and the new-mouse card's three buttons (Tab reaches each, Space on Not Now puts it away); a device's Settings page's switches, slider, button group (one stop) and menu, and Space on a switch changing the in-memory setting.
- Settings rows: the first pages off native `Form` use `Settings/MaterialSettingsRows.swift` (`MaterialSettingsPage`, `MaterialSettingsSection`, `MaterialListBlock`, `MaterialSwitchItem`, `MaterialSliderItem`, `MaterialChoiceSliderItem`, `MaterialChoiceItem`, `MaterialMenuChoiceItem`, `MaterialValueItem`, `MaterialActionsBlock`, `ConflictCard`). `NativeFormIsland` hosts the four wheel sections on a device's Settings page until they move with the Wheel page (Task 13 part 2); remove it then.
- Checks: `--material-a11y-check` ends with a shell block (the real shell in process, at each width): the named columns, the Tab order and the one-stop navigation, the arrows and Return, the back button, the search view's focus trap and focus return, the side sheet's trap both ways and Escape, and the supporting pane.

## Palette style: Vivid or Soft

Appearance > Palette style, `computer.appearance.paletteStyle` (Mac only; `docs/schemas/settings/computer.json`).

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
- **The cap is accessibility1** (text 1.65 times the default). Any larger request is treated as accessibility1. Perch's own choice, made by drawing the gallery and the real pages at forced larger steps at the narrowest window (640 points): in those pictures, at accessibility1 every page drawn was laid out whole. At accessibility2 and 3 the pages' own pickers (the menu bar pictures, the colour swatches, Home's tile titles) break words or cut labels. Those pages move to Material in later tasks; raise `PerchTextStep.largestLaidOut` then and re-run the capture.
- The components grow with their text rather than clip it: text fields, the top app bar and the navigation rail (`MaterialNavigationMetrics.railWidth(textScale:)`) get taller or wider, the drawer wraps a long label to two lines, buttons and list rows already grew. Icons stay at their sizes.
- In a window the size comes from the environment (`dynamicTypeSize`). Nothing in the app sets it (see the status above), so in the real app the multiplier is always 1.

## Checks

- `swift test`: the palette and type scale values, the palette style setting, and the contrast of every pair in both styles.
- `.build/debug/TrackballRemapper --material-a11y-check`: draws the components offscreen and checks, among much else, the Tab stops, labels and presses of the Palette style control, that the hidden gallery shortcut is not a Tab stop and not in the accessibility tree, that every control in the gallery sections has a name at the default and the largest text size, that forced Reduce Motion reaches the components, and that Dynamic Type reaches `perchFont` and is held to the cap. The Tab stop counts hold with Full Keyboard Access on or off; the check prints which it saw and never changes the setting.
- `python3 tools/gen_settings_tables.py --check`: the generated settings tables (and so the Windows copy) are current.
