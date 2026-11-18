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

The matrix drawn: every section in light and dark, at standard contrast and with Increase Contrast, at the default and the largest text size (Vivid); the Soft palette in light and dark at both text sizes; and Reduce Motion on in light. Images are 2x (retina). Taller sections are tall pictures: crop or scale them to read them.

The older flags draw the same views on their own and still work: `--material-snapshot` (Home, Keep Awake, Perch Settings and a sheet, as real pages), `--material-snapshot-buttons`, `-inputs`, `-containers`, `-fonts`. Never use `--snapshot-settings`.

To look in the real app instead (this changes nothing the person has saved, but the window follows the Mac's own settings): set `PERCH_GALLERY=1`, then in System Settings change Appearance (light or dark), Accessibility > Display > Increase contrast, and Reduce motion; and in Perch's Appearance page choose a colour and a palette style. The palette style and colour change every open window at once, with no restart.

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
