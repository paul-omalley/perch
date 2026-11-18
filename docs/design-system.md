> On the Mac, the Material tokens in Sources/RemapperCore/Material supersede this document as of the material branch; it is rewritten for Material in a later task, and the classic version is kept as docs/design-system-classic.md (the Windows reference).

# Perch design system (Mac first, Windows follows)

This is the one place the look and feel of Perch is written down. The Mac is the reference; the Windows app should match it using these numbers (points on the Mac are device-independent pixels on Windows). The Swift lives in `Sources/TrackballRemapper/Settings/` (`Design.swift`, `Motion.swift`, `InterfaceFont.swift`, `Toast.swift`), and the values that can be tested are in `Sources/RemapperCore/DesignSystem.swift` and `ConfigUndo.swift`, with tests in `Tests/RemapperCoreTests/DesignSystemTests.swift`. The Home page rules are in `docs/home-design.md`; its token table is carried into the one below.

The principles come from Apple's fluid interface talks (see the `apple-design` skill and the vault review note): respond on the press, not the release; every movement can be interrupted; a thing leaves the way it came; materials sit over solid content and give way to Reduce Transparency; text is never smaller than it can be read; offer Undo before asking "are you sure?"; say what a control does with a specific label.

## Tokens

| Token | Value |
|:--|:--|
| Spacing scale | 4, 8, 12, 16, 24 (tiles and rows 12 apart; chips 6 apart) |
| Radius | card and hub row 16; quick tile 14; hub symbol square 12; chip 12; small button and back button 8 to 12; sheet 16 or more; toast capsule |
| Card | quaternary label colour at 35 percent over the window background, hairline edge 1 pt at primary 7 percent (35 percent with Increase Contrast). Light card about #F6F6F6 on #FFFFFF; dark card about #2D2A28 on #262220 |
| Window | light #FFFFFF, dark about #262220. Minimum size 640 x 520, opens 1280 x 800 |
| Quick tile | height 66, padding 12 across and 8 down, symbol 18 in a 22 row, title callout semibold, state line caption secondary. On: accent fill, white text, state line white at 80 percent, and a tick (checkmark.circle.fill, 13) at the top right so on never relies on colour alone. Acts (Zoom, a workspace) show a play glyph and are never lit |
| Hub row | card, padding 16; 44 symbol square (accent at 14 percent); title title3 semibold; status callout secondary; chips under; chevron tertiary. The row is one button (an underlay) with the chips as separate buttons above it |
| Chip | caption, primary at 80 percent, padding 9 across 4 down, fill primary 7 percent |
| Page column | Form pages about 704 wide, centred; hub pages 980; Backup & Sync 820; Macros 1100. The page header lines up with the column |
| Status colours | connected green, warning and paused orange, bad and low battery red, info the accent |
| Accent | the system accent on the Mac (Paul's is green, #4BB04A). Windows: its system accent, #4BB04A as the green fallback |
| Icons | SF Symbols, regular weight: 18 in tiles, 22 in hub squares, 18 in attention cards. Windows uses Segoe Fluent Icons of the same meaning |

## Colour and contrast

Secondary and tertiary text are tokens, not the system's `.secondary` (about 3.7 : 1 on a light card, which fails). A small pure function (`Contrast.ratio`, WCAG 2.x) in RemapperCore computes the ratio and the tests require at least 4.5 : 1 for every pair below, on the window, the card and a hovered card.

| Token | Light | Dark |
|:--|:--|:--|
| Primary text | #1D1D1F | #F5F3F1 |
| Secondary (`perchSecondary`) | #5A5A60 | #B3AFAD |
| Tertiary (`perchTertiary`) | #66666B | #A6A2A0 |
| Solid fallback surface (Reduce Transparency) | #F2F2F2 | #2A2624 |

On and Off are never shown by colour alone: a tile that is on says "On" or the time and carries a tick, a chip carries words, a toggle is the system toggle (which has a shape), a selected row also carries the selected trait for VoiceOver.

Known gap: white text on a green accent (#4BB04A) is 2.8 : 1. The quick tile keeps the usual Apple treatment (white on accent) and says On in words and a tick as well; a later pass could pick black or white by contrast (the pure function is ready for it).

## Type

`perchFont(style, weight)` gives a text style in the chosen interface font (Roboto Flex unless the person picked another). Each style maps to a Material 3 role (`MaterialTypeMapping`), which sets the size and weight; the interface font sets the family. The Material roles' own letter spacing is not applied. Sizes never go below 12 pt.

| Style | Material role | Size | Weight |
|:--|:--|:--|:--|
| largeTitle | headlineMedium | 28 | 400 |
| title | headlineSmall | 24 | 400 |
| title2 | titleLarge | 22 | 400 |
| title3 | titleMedium | 16 | 500 |
| headline | titleSmall, emphasised | 14 | 700 |
| body | bodyMedium | 14 | 400 |
| callout, subheadline, footnote, caption, caption2 | bodySmall | 12 | 400 |

A weight passed to `perchFont` replaces the role's weight. The table below is the older Perch scale (`PerchTypeScale`), kept in RemapperCore for reference and its tests; `perchFont` no longer reads it.

| Style | Size | Tracking |
|:--|:--|:--|
| largeTitle | 26 | -0.02 em |
| title | 22 | -0.02 em |
| title2 | 17 | -0.015 em |
| title3 | 15 | -0.01 em |
| headline | 13 (semibold) | -0.01 em |
| body | 13 | 0 |
| callout | 12 | 0 |
| subheadline | 12 | +0.005 em |
| footnote, caption, caption2 | 12 | +0.01 em |

Weights: bold for page titles, semibold for tile titles, hub titles and headlines. Key drawings (the legends on a keyboard picture) scale with the drawing and are not text styles.

## Motion

All movement goes through four tokens, defined once (`PerchMotionTokens`) and turned into SwiftUI animations (`PerchMotion`). Springs are the default because they can be interrupted: a new value takes over from where the old one was, carrying its velocity. Nothing ever locks input while it moves.

| Token | Spec | Used for |
|:--|:--|:--|
| `state` | spring, response 0.30 s, damping 1.0 | any change of state: a tile lit or unlit, a group opened, a row inserted, removed or moved, a sheet's content, toasts, key selection |
| `momentum` | spring, response 0.30 s, damping 0.8 | only after a drag released (a little overshoot because the hand threw it): the settle of a row dropped by drag to reorder, and nothing else |
| `quick` | ease out 0.12 s | hover, and the release of a press |
| `page` | spring, response 0.35 s, damping 1.0 | moving between pages |

`perchAnimation(_ animation, value:)` is `.animation(_, value:)` that returns no animation when Reduce Motion is on. `perchTransition(_)` swaps a transition for an opacity cross-fade (0.2 s) when Reduce Motion is on. `perchInsertRemove()` is the usual way for a row or tile to appear and go (fade and settle from 96 percent).

Page transitions have spatial consistency. Opening a hub or a page from Home slides the new content in from the trailing edge while the old content drifts 12 percent of the width toward the leading edge and fades. Going back runs the same path in reverse: the page being left goes out to the trailing edge and the one before comes back from the leading side. A device page opened from Home does the same. The sidebar and toolbar stay still. Reduce Motion: cross-fade. Windows: use the same offsets and the same spring.

## Navigation

One header on every page (`PageHeader`): a back button at the top left (chevron and the parent's name, "Home", "Presenting", "Shared settings", "Your devices", or the device's name), the page title once as a large title, one line on what the page is for, and any actions on the right. The header is pinned; content scrolls under it and fades out along its lower edge (a short gradient, shown only once something has scrolled under, instead of a hairline; with Increase Contrast it becomes a plain strong line). There is no "Home" button inside a page and no spaced "PERCH" wordmark.

A device's workspace has its back button at the top of its sidebar instead, built from the same back button. Windows does the same (`ShellLayout`): no sidebar on Home, the hubs or shared pages, a device sidebar only on a device's pages, and the back button also over the page when the window is narrow and the sidebar is a drawer.

The toolbar has exactly one house button, "Go to Home", hidden when you are already on Home. Back is a real history: every move to a new screen pushes the one it left onto a back stack (`NavigationBackStack`, capped at 40, the same place twice in a row recorded once), so Back returns to where you were and the button can name it. With no history (the window was opened straight onto a page) Back goes to the page's hub or Home.

Keyboard: Command-K is Search, Command-[ is Back, Command-Shift-H is Home, Command-Option-1, 2 and 3 open Presenting, Shared settings and Your devices (all in the Go menu), Esc closes the search box and Home's Edit sheet (the other sheets rely on their Cancel button, not re-verified).

## Press, hover and focus

`perchPress(radius:hover:scale:)` is applied to every custom tappable surface: quick tiles, hub rows and tiles, chips that are buttons, list rows that are buttons, device cards, the sidebar back row, picker cards. The press answers on the way down: it settles to 97 percent and dims to 70 percent at once, and lets go with `quick`. A hover adds a faint (5 percent) fill in the surface's own corner shape. Keyboard focus draws a 2 pt accent ring in the same shape (the system's rectangular ring is turned off for these). With Reduce Motion on it only dims. Real text fields and system controls are left alone.

Working state: `AsyncActionButton` shows a small spinner in place of the icon the moment it is pressed, ignores a second press, announces "Working", and keeps the spinner at least 0.25 s so a fast command does not flicker. It is used for Sync now and Back up now. Home's quick action tiles show the spinner until the state flips (Keep Awake, Mirror), for up to four seconds, and a workspace tile until the run finishes; the workspace Run button and the firmware Check Only button show it while they work.

## Materials and depth

`perchMaterial(_ material, in: shape)` uses the material normally, falls back to a solid surface when Reduce Transparency is on, and draws a much stronger hairline when Increase Contrast is on. It is used for toasts, the small notes next to typed values and the typing test's start pill. `perchSheetBackground()` does the same for a sheet's own background (Home's Edit sheet and the workspace capture, edit and add sheets), replacing the sheet's default so two translucent layers never stack. Popovers keep the system's own material, which already follows both settings.

The device sidebar is the system's floating Liquid Glass sidebar. A second `NSVisualEffectView` behind it was tried and photographed: it made square corners and a band under the toolbar, and two translucent layers, so it was rejected. `VibrantSidebarBackground` only steps in for Reduce Transparency or Increase Contrast, when it paints the sidebar a solid surface in the same rounded shape.

## Undo instead of "are you sure?"

A deletion that can be restored exactly acts at once and shows a toast, "Deleted Coding" with an Undo button, for 10 seconds. Each such action is a pure function in `ConfigEdits` that changes an `AppConfig` and returns a `ConfigUndo` holding exactly what it replaced; `restore(into:)` puts that back, and only that (a change made to something else in the meantime stays). The tests compare the whole config before and after. The toast respects Reduce Motion, is announced to VoiceOver ("Undo is available for 10 seconds") and offers Undo as an accessibility action. A newer toast replaces the older one, so the change stays and the chance to undo it goes.

### The 14 dialogs, classified

Changed to act at once with Undo (6 dialogs):

| Was | Now | Why it is safe |
|:--|:--|:--|
| Delete a workspace (WorkspacesPage) | "Deleted <name>", Undo | the whole workspaces list is captured; apps and windows were never touched |
| Remove apps from a workspace (Redesign sheet) | "Removed N apps from <name>", Undo | the workspace is captured before the new layout is saved |
| Delete a macro (MacrosPage) | "Deleted <name>, used by N", Undo | the macro list is captured; bindings that play it were never changed |
| Remove an app's profile, Buttons (ScopeToolbar and ButtonsPage) | "Removed the profile for <app>", Undo | profiles captured; the scope goes back to the app on Undo |
| Remove an app's profile, Gestures (TrackpadPage) | the same | the same |
| Forget a mouse (DevicesPage) | "Forgot <name>", Undo | its registry entry and order, its photo file's bytes, its settings, overrides and app profiles are all put back |

Also made undoable although they never had a dialog: remove one app from a workspace, delete a Keep Awake schedule, "Reset to the usual set" for Home's quick actions.

Kept as confirmations (8 sites), with the reason:

| Kept | Why |
|:--|:--|
| Save to the mouse (DevicesPage) | writes the mouse's own memory; the dialog lists exactly what will be written |
| Disconnect from the synced copy (BackupSyncPage) | forgets the sync password held only in the Keychain; Undo would mean keeping a secret in memory |
| Restore a keyboard snapshot (HistoryPage) | writes to the keyboard (Perch saves how it is first, but the write itself is the risk) |
| Reset all settings and buttons (Perch Settings) | replaces every setting; kept as the spec requires |
| Keyboard menu actions: restart, update mode, erase settings (KeyboardMenusPage) | write to hardware |
| Put the keyboard into update mode (FirmwarePage) | firmware flashing |
| Write this firmware (FirmwarePage) | firmware flashing |
| "That didn't work" (BackupSyncPage) | an error message, not a confirmation |

Windows should treat each row the same way.

## Accessibility checklist

Reduce Motion: no movement, cross-fades instead. Reduce Transparency: solid surfaces. Increase Contrast: stronger hairlines and a plain edge line. Every tappable surface has a label and a hint; the toast is announced; state is spoken ("On", "Working"); keyboard focus is visible on custom controls.

## Search (Command-K)

One panel finds any page, setting, command, workspace or device. Command-K (Go menu, "Search..."), the magnifier in the toolbar and a search field at the top of Home open it. It is a panel 600 wide (never wider than the window less 32), 72 from the top, `perchMaterial(.regularMaterial)` in a 16 radius with a 24 radius shadow, over a 24 percent black scrim that closes it when clicked. A 17 pt field with a magnifier, about eight rows visible (40 tall: a 26 square symbol tile at accent 8 percent, the title with the matched letters in bold, then grey "in Presenting > Pointer tools" in `perchSecondary`, and a "Runs" capsule for a command), a footer with the keys (up and down, return, esc). The selected row is accent at 14 percent with a return glyph; the pointer takes the selection only when it actually moves. Empty: the recent choices (up to eight, newest first), then the pages. No match: "Nothing found for ..." and a hint.

Rules (the same on Windows): every word typed must match something, so a longer query narrows it. A word matches a whole word in the title (100), the start of a word (80), anywhere in it (55), a small typo (one slip in a short word, two in a long one), or its letters in order ("ptr" for pointer, 24). The title counts fully, other keywords 0.75, the breadcrumb 0.4, and a synonym 0.85 of the word itself. Bonuses: the whole title (60), a title that starts with it (30), the query being exactly another name of the entry (22), page 6, device 4, setting 3, and a recent choice up to 26. `RemapperCore/Search.swift` holds the engine, the synonyms and the recents; `SearchCatalog.swift` the pages and about seventy settings; both are tested (`SearchTests`), including that every anchor named in the catalogue is attached to a row in the app's source.

Choosing a result: a page or hub opens it; a setting opens its page, scrolls to its row (centred, with the page spring, after the page has arrived) and lights it for 2.2 s (accent at 16 percent with a 1.5 pt accent edge, fading; with Reduce Motion it just appears and goes); a command runs and a toast says so, with a light tap; a workspace runs or opens. A row that only shows while its switch is on (the circle size under Find my pointer) sends you to the switch, with the row just under it. The index is built when the panel opens: the catalogue, the safe automation commands, "Run <workspace>" and "<workspace>" per saved workspace, and per known device its name, each of its pages ("MX Master 3S: Buttons") and, for a connected mouse, its pointer resolution.

## Drag to reorder

A list with an order has a handle (three lines, 22 by 30, tertiary, accent while held; the pointer shows a hand) at the left of each row. `ReorderableColumn` (Settings/Reorder.swift) drives it with the arithmetic in `ReorderMath` (RemapperCore, tested): the picked-up row follows the pointer with the offset it was grabbed at, lifted (scale 1.015, a shadow), kept inside the list; the rows it passes slide out of its way with the `state` spring so a gap opens where it would land (a row moves out when the dragged row's middle passes its middle); on release the list is rearranged at once, without animation, the row is drawn where the hand left it, and it settles with `momentum`. One model change per drop, so one write. With Reduce Motion it drops without the settle. Each row has the VoiceOver actions "Move up" and "Move down" (announced: "Moved Coding to position 2 of 5"), and the handle's menu offers Move to the top, up, down and to the bottom; the visible arrow buttons are gone.

Where it is used: the apps in a workspace, the workspaces (a "Change the order" group at the top of the Workspaces page, because a workspace is a whole section), Home's quick action editor (the ticked group), a Perch macro's steps (the steps have a name that stays with them, so a dragged row is the same row before and after) and a keyboard macro's steps. The Buttons page has no list the person orders, so nothing there.

## Labels and grouping

- The Presenting hub's tiles sit under quiet headings (caption, semibold, secondary): **Screen tools** (Effects, Pointer tools, Find my pointer, Zoom and Draw), **Keep running** (Keep Awake, Hide Desktop, Focus Dim), **Camera, sound and keys** (Mirror, Audio, Keystrokes), **Windows** (Always On Top, Workspaces).
- The old "Desktop" tile is two honest names, **Hide Desktop** and **Focus Dim**, each opening the one page ("Hide Desktop and Focus Dim") at its own section.
- The double-tap spotlight is **Find my pointer** wherever a person reads it (the page section, the hub tile, Home's tile and chip, the automation command titles, Shortcuts, the sync item's name). Technical names keep `spotlight`: command ids, the `spotlight` state feature, the `PointerToolsSettings` keys, the `global/pointerTools` item. Search still finds it by "spotlight". Reason: "Spotlight" is also macOS search, a Logitech remote and the button-held spotlight effect.
- Flagged, not renamed: the Effects page's own "Spotlight" effect (it dims while a button is held, a different thing from Find my pointer); the shared "Pointer Speed" page, which only holds the slow pointer speed; the device pages' "Settings" beside "Shared settings" and "Perch Settings"; and the MX Master's "Haptic feedback" on its device page, which is its own motor and not the Perch setting below.

## Live previews

The page shows the thing, drawn small, changing as the settings change; no camera or permission is needed, and Try buttons stay where a real overlay is useful. The cursor ring page draws the real ring (`RingGraphics`) in a dock at the foot of the page, and presses by itself now and then (left, right) while nobody points at it. Keystrokes draws the real key caps (`KeyCapsView`) in a dock. Mirror draws its window with a sample picture (a person and a lamp, so a flip can be seen) in the chosen shape, proportions, border, shadow, opacity, flip, brightness, contrast and colour, in a dock. Find my pointer shows a sample screen with the circle at the chosen size and the chosen darkness (the size on a screen about 900 points tall). The Draw pen shows a pen stroke at its real width and colour and a highlighter stroke at its strength. The dock (`previewDock`) is a solid surface at the foot of a page with a hairline above it, and the page scrolls above it.

## Haptics

`Haptics.tick()` (an alignment tick) and `Haptics.snap()` (a level change) through `NSHapticFeedbackManager`; nothing happens without a Force Touch trackpad. The moments are `HapticMoment` in RemapperCore, and only these: a typed value that had to move to a step the device has (`snapToStep`), a slider arriving at its default value (`snapToDefault`, from the slider's `defaultValue`), a quick action or command that finished (`commandCompleted`: Home's tile once its state flipped or its workspace ran, a command run from Search) and an undo (`undo`). Never on every tick of a slider, and never on press. Two taps closer than 0.12 s are one. The "Haptic feedback" setting in Perch Settings (under Feel) turns it all off; it is on by default and is a per-Mac preference (`hapticFeedback`), not part of the synced settings.

## Windows follow-ups

Windows should take: the search panel and its rules (the engine and catalogue are plain data, the destinations are names); `ReorderMath` for drag to reorder with the same springs; the Presenting hub's four groups and the label changes (Find my pointer, Hide Desktop, Focus Dim); the previews (the Windows ring, key caps and mirror already have real renderers to reuse); and the haptic moments mapped to whatever a precision touchpad offers (or left out, since there is no equivalent for a mouse). The `spotlight` ids and keys must stay as they are.
