# Pointer (scroll mode, slow pointer, smooth scrolling, gestures, effects)

The Pointer feature is the Windows port of the Mac app's pointer features. It adds four action kinds that bindings made on
the Mac already use (`effects`, `pointerSpeed`, `scrollMode`, `gesture`), a smooth and reversible mouse wheel, and two pages for
every mouse: **Pointer** and **Effects**. It owns no devices of its own; it adds pages to mice that other features find.

## What it does

| Feature | Behaviour on Windows |
|:--|:--|
| Highlighter (spotlight, magnifier) | Hold: nothing shows when the button goes down. Moving the ball more than 20 counts, or holding more than 0.5 s, starts the effect. A quick release is a click; two quick releases inside 1 s cycle the effect. Toggle: one click on, one click off (a second click inside 0.4 s cycles). All numbers are the Mac's, and tunable on the Effects page. |
| Pointer while an effect is held | "Freeze the pointer, the effect moves" (the hook swallows the mouse's moves and the effect follows the mouse's raw counts, one count is one pixel) or "The pointer moves, the effect follows". Toggle mode always follows the pointer. |
| Scroll mode | The ball scrolls like a wheel while held or toggled. The pointer stays put. Wheel steps are sent with SendInput at about 125 times a second, two wheel units per scrolled pixel (a 120 unit notch is about 60 pixels, the Mac's figure). |
| Slow pointer | Hold or toggle. Moves are scaled by the factor (default 30 percent) on a virtual cursor kept in floating point, so slow movement never stalls. |
| Smooth scrolling | Per mouse, off until switched on, and when switched on it starts as the **Smooth** preset. A notch becomes a quick start and a long, soft, eased tail (one notch is a normal Windows notch, about 100 px, times Distance). Wheel travel is continuous, so a mouse in high-resolution mode (many small steps per notch) glides the same as one that sends whole notches. Several quick notches add up, and spinning fast travels further (Acceleration). Turning the wheel the other way brakes at once. Output is small wheel steps up to 240 times a second, in multiples of the "smallest wheel step" (default 12 of 120; raise it to 120 for apps that ignore small steps), with the fractions carried so tails never stall. Presets: Off, Subtle (the Mac default), Smooth, Silky. Ctrl, Shift, Alt or Windows held leaves the wheel alone. A notch you have bound to an action is left to the binding. Not done in an elevated window (Windows would drop it). |
| Wheel direction | Per mouse: Follow Windows, Natural or Traditional. Windows mice are traditional, so Natural flips the wheel and Traditional does not. Only the chosen mouse is touched. |
| Cursor ring | A ring that follows the pointer, in one small transparent window (`RingWindow`) so it costs almost nothing. It reacts to the left and right buttons (read with `GetAsyncKeyState`, so a release that happens in another app cannot leave it stuck): it shrinks or grows, tilts in 3D (the outline is turned about the vertical axis with perspective, `RingMath`, so the left side dips for the left button and the right side for the right), springs back, and can ripple. Shape, line, size, weight, glow, tint, opacity, a different colour per button, hiding while the pointer rests or moves, and pulsing to catch your eye are all settings. It is **one of the effects that take turns** (the Cursor ring effect holds the real ring on while it lasts), or it can be shown at all times, in which case it leaves the cycle. The tray menu has a Cursor ring item, and any button can be bound to "Turn the ring around the pointer on or off". A shortcut set on the Cursor ring page (shared with the Mac, which keeps its own key code) turns it on and off from anywhere: it is registered as a global hotkey (Option is Alt, Command is the Windows key), re-registered when the setting changes or a sync changes it, and given back when Perch quits. The colour rows open a picker (hue strip, saturation and brightness square, hex box). While nothing moves the frame timer drops from every 8 ms to every 16 ms and draws nothing (it still polls the pointer, buttons and lens key, and puts the window back on top twice a second); any movement, click, fade or animation takes it straight back to 8 ms. |
| Cursor ring magnifier | A lens that opens while a chosen key is held (default Right Alt), or while a button or key bound to "Cursor ring magnifier" (held, or press to open and close) is. It takes the ring's colour and shape, is live, and the wheel changes its zoom (never, only while Shift is held, or always). Alt and the Windows key normally open a menu or Start when they are pressed and let go on their own, so when one of them opens the lens Perch sends an unassigned key (VK_E8, marked as Perch's own) in between, which makes it a chord and stops the menu. On an AltGr layout Right Alt also types characters, so Right Ctrl may suit better. The live lens needs Windows 10 version 2004 (build 19041) or newer to keep the ring out of its own picture; on an older build the ring cannot be left out of the capture (a note is written to the log) and the lens is a snapshot. |
| Keystrokes | Key caps on screen and keyboard sounds, one setting for the PC (a page of its own, a Home tile, a tray item and a bindable "Turn Keystrokes on or off" action). The keyboard hook now tells it about every key (it never swallows or changes one, ignores Perch's own, and nothing typed is kept: the model that decides what is showing forgets a key as it fades). It shows nothing and plays nothing while a password field has the keyboard, or when Windows cannot say whether one does. Styles Retro, Flat and Glass; five sizes; Blob, Fade, Slide, Pop or no transition; nine positions on the pointer's screen, the main screen or every screen; all keystrokes or only shortcuts (Ctrl, Alt or Win with a key). Sounds are seven keyboard packs mixed through NAudio (so fast typing never cuts a sound short), each key always using the same recording, panned toward its side of the keyboard. The packs are the Mac's, decoded from an installed Klack by `scripts/import-klack-sounds.py`, and are shipped in a `KeyboardSounds` folder next to the program: private repository only. |
| Gestures | Hold the button, swipe the ball up, down, left or right (or just tap), release. With feedback on you see a trail and a floating label of what will happen, and it runs on release. With feedback off it runs the moment the swipe is long enough, and you can swipe again without letting go. Actions inside a gesture are run by the same planner as button bindings. |

All the decisions (the activation gate, the toggle click detector, the gesture recogniser, the scroll converter, the slow pointer
maths, the smooth scroller, the whole effects flow and the gesture flow) live in `Perch.Pointer.Core`, ported from the Swift code
with its tests. `Perch.Pointer` is thin glue: the hook filter, overlay windows, timers and pages.

## What it stores

Everything is in the shared `config.json`, in the Mac's exact shapes (see `Config.swift`, `DeviceSettings.swift`):

* `effects`, `gate`, `pointerSpeed`, `scroll`: the shared settings for every mouse.
* `keystrokes`: Keystrokes, one for the whole PC (Mac shape: `enabled`, `showKeys`, `displayMode`, `style`, `size`, `transition`, `position`, `soundPack` and so on). The Mac's toggle shortcut is kept so it survives.
* `ring`: the cursor ring, one for the whole PC (Mac shape: `alwaysOn`, `shape`, `style`, `diameter`, `glow`, the click colours, `hide`, `magnifierKey` and so on). The toggle shortcut is used (see above). Pinch zoom (`magnifierPinchZoom`) is kept so it survives but does nothing on Windows: the touchpad recogniser reports swipes and taps, not pinches, so there is no switch for it.
* `sharedWheel`: `scrollDirection` and `smoothScroll` for every mouse that has not chosen its own. A mouse can opt out (Follow Windows, or smooth scrolling off). The touchpad never gets them.
* `effects.magnifierShape`, `.magnifierScrollMode` (never, withShift, whileOpen; the older `.magnifierScrollZoom` flag is still written) and `.magnifierCrisp`.
* `deviceOverrides[kind]`: a mouse's own copy of any of those four. The first change you make on a mouse's page gives it its own
  copy of what it was using; "Use the shared settings" removes it.
* `deviceSettings[kind].scrollDirection`, `.smoothScroll` (and the older `.reverseVerticalScroll` and `.reverseHorizontalScroll`,
  which are read, and replaced when you choose a direction). Other fields of `deviceSettings` (dpi, wheel mode, haptics) belong to
  other features and are never touched.
* A binding's `gesture` field is the Mac's `GestureSpec` (`threshold`, `freezePointer`, `showFeedback`, `actions`).

Unknown fields in all of these survive a save. The feature writes nothing to any device. It writes no files of its own.

## Safety

* A filter passes everything through when nothing is active, and never sees the left or right buttons.
* Every hold ends when Perch is paused, on exit, and on a display change. A held mode whose release was lost ends itself: scroll
  mode and gestures after 30 s with the ball still, the highlighter likewise; a toggled scroll mode after 2 minutes still. For
  middle, back and forward buttons the hook also confirms the real release.
* The "Try it" slow pointer button reverts itself after 15 s.
* Hook callbacks only decide and return; nothing throws out of them (everything is in try and catch, and logged).

## Testing it on the PC, step by step

Do these in order. Keep a second mouse or the keyboard handy for the first run in case a mode misbehaves (Pause from the tray
turns every mode off at once).

1. **Pages.** Open Perch, pick a mouse on Home. The device sidebar that comes in should show Buttons, **Pointer** and **Effects**. Both new pages
   should build with no red notice, in light and dark. Run `Perch.exe --selftest-ui` and check there are no FAIL lines for
   `pointer.pointer` or `pointer.effects`.
2. **Mac bindings load.** Copy a Mac `config.json` with an `effects`, `scrollMode`, `pointerSpeed` and `gesture` binding. On the
   Buttons page they should say what they do and not "not on Windows yet".
3. **Slow pointer.** On the Pointer page press "Try it for 15 seconds". The pointer should slow to the set percentage, tiny
   movements should still move it (no sticking), and it should stop at screen edges and move across a second monitor. After 15 s
   (or pressing again) it should be normal. Then bind a button to Slow pointer, hold, and check it slows only while held; try toggle.
4. **Scroll mode.** Bind a button to Scroll mode (hold). Open a long web page. Hold the button and roll the ball: the page scrolls,
   the pointer does not move, and on release the pointer is exactly where it was with no jump. Check up/down and sideways
   (a wide sheet), the speed slider, the invert toggles, and "lock to one direction". Try toggle mode too. Check slow rolls still
   scroll (no dead zone). If a program ignores the small steps (some old apps), note which.
5. **Spotlight and magnifier.** (The Effects page's Spotlight is the dimming effect of a held button; it is not Find my pointer.) On the Effects page press "Preview spotlight" then "Preview magnifier" (3 seconds each, following
   the pointer). Check the hole is round and sized by the slider, the dim and colour change, and the rim colour changes. Bind a button
   to Effects (hold): press and release quickly (nothing shows), press and move (the effect appears and the pointer freezes), release
   (fades). Double press cycles. Try "The pointer moves, the effect follows", "Keep the effect after releasing" (a click, a key such as
   Esc, or moving the pointer takes it away), "Centre the pointer", "Confine to the screen", and a second monitor with a different
   scale (150 percent next to 100 percent).
6. **Live magnifier.** With Live on, scroll a page or play a video under the lens: the lens should update at the chosen frame rate
   and follow the pointer smoothly, and must not show a picture of itself. If it does, turn Live off (snapshot) and tell me.
7. **Gestures.** Bind a button to a gesture with, say, up = Task View and tap = Back. Hold and roll the ball up: a trail and a label
   appear, release runs it. A diagonal says Cancelled and does nothing. Turn feedback off and check it runs as soon as the swipe is
   long enough. Make sure a plain tap runs the tap action and holding without moving does nothing.
8. **Smooth scrolling.** On a plain wheel mouse switch it on (it should start as Smooth and look clearly eased), scroll a page, and
   try the presets (Off, Subtle, Smooth, Silky) and then Glide, Distance and Acceleration with the "try" list. One notch should
   glide and settle; several quick notches should go further and faster; turning back should stop it at once. If an app scrolls
   choppily or not at all, raise "Smallest wheel step". Do this for both the IST Pro and the Superstrike (with G HUB and Options+
   running, then quit). Check Ctrl+wheel still zooms and Shift+wheel still scrolls sideways, and that a wheel notch you bound to an action
   still runs the action. Leave it off for a free-spinning wheel.
9. **Scroll test card.** At the bottom of the Pointer page, scroll each mouse's wheel over the window. Each notch appears with the
   time, the mouse Perch named (or "unknown"), the amount (120 is a notch; smaller numbers mean high-resolution mode), and
   "smoothed" or why not (smoothing off for this mouse, modifier held, bound, elevated window, sent by another program,
   unattributed). Switch on "Log wheel events" to write the same lines to the log (`wheel:` lines) for two minutes. Send me those lines
   if the Superstrike is not smoothed.
10. **Wheel direction.** Choose Natural for a mouse: the wheel should be reversed for that mouse only (the touchpad and other mice
   unchanged). Choose Traditional or Follow Windows to put it back.
11. **Pause and exit.** Hold scroll mode and press Pause from the tray: the pointer should move again at once. Quit Perch while a
    mode is on: nothing should be left frozen or on screen.
12. **The log.** `%APPDATA%\Perch\logs\perch.log`: look for "Pointer feature started", then the mode lines ("Scroll mode on", "Effect
    started", "Gesture ended") and no ERROR lines from the pointer filter.

## Pointer tools (Cursor Wrap, Auto Hide Cursor, Find my pointer, Mouse Jump)

Four small helpers that match the Mac's Pointer tools page. The settings are the shared `pointerTools` section (the Mac's `global/pointerTools`), so they sync and back up with everything else, and all four are off until they are turned on. They live on Home, Presenting, Pointer tools, and Cursor Wrap and Auto Hide Cursor are also quick switches on Home and in the tray menu. The code is in `Perch.Pointer.Core/PointerTools.cs` (settings and the pure logic), `PointerToolsLogic.cs` (hiding safely, Mouse Jump), `MacKeyMap.cs` (Mac key codes to Windows keys) and `Perch.Pointer/PointerTools/` (the Windows side).

- **Cursor Wrap.** Push the pointer against the outer edge of all the displays and it comes out on the far side, level with where it left (left and right, top and bottom, each switchable). It never wraps between two displays that sit side by side, never with only one display unless "Also with a single display" is on, and never while a mouse button is held unless "Also while a button is held" is on. It runs in the existing low-level mouse hook: `SetCursorPos` to the target, and the move that reached the edge is dropped so Windows does not move the pointer back. Positions are physical pixels on the virtual desktop, so mixed DPI needs no conversion.
- **Auto Hide Cursor.** The pointer hides after it has been still for the chosen time, or as soon as you type, and comes back on any movement or click. Windows has no "hide the pointer for everyone" call, so Perch swaps the standard system cursors for a transparent one (`SetSystemCursor`) and puts them back with `SystemParametersInfo(SPI_SETCURSORS)`, which reloads your own cursor scheme. A note, `%APPDATA%\Perch\cursor-hidden`, is written before anything is hidden and removed only after the pointer is back, so a Perch that is killed or crashes while the pointer is hidden puts it back at the next start. It is also restored when the feature is switched off, when Perch is paused or resumes from sleep, on exit and on `ProcessExit`. A key press only tells it that you are typing; which key is never recorded or logged. Programs that draw their own pointer (some games and drawing tools) still show it.
- **Find my pointer (`spotlight` in commands, state and config).** The double-tap spotlight is called Find my pointer on screen, as on the Mac; the command ids, the `spotlight` state feature and the `spotlightEnabled` and related keys in `global/pointerTools` keep the old name so scripts, links and older configs work. Tap the chosen key twice (Ctrl, Alt, Shift or the Windows key; Alt is the Mac's Option and the Windows key is Command) and every display dims except a circle around the pointer, which follows it. Another key in between (Ctrl+C) is not a tap. It ends on a click, Esc, another double tap, or after the "Fade away after" time; the fade is 0.18 s. It reuses the cursor-ring effect's dim overlay. "Try it" on the page and `spotlight.show` in automation show it without the double tap.
- **Mouse Jump.** A global shortcut (registered with `RegisterHotKey` on a message-only window, `Perch.Platform/Native/GlobalHotKey.cs`, which anything else can reuse) opens a map of the displays centred on the one the pointer is on: each display is drawn where it is with its number and name, a picture of it when "Show a picture of each display" is on (a plain GDI screen copy taken before the map is shown), and a dot where the pointer is. Click a display to put the pointer there, press 1 to 9 to jump to the middle of that display, Esc or a click outside closes it. The shortcut is stored as a Mac key code and modifier names (control, option, command, shift), where option is Alt and command is the Windows key; `MacKeyMap` covers letters, digits, F1 to F20, arrows, space, return, tab, backspace, delete, home, end, page up and down, the punctuation keys and the number pad. The page has a small recorder; it asks for at least one modifier (an F key may go without one).

Automation: `cursor-wrap`, `auto-hide-cursor` and `spotlight` have `on`, `off` and `toggle`; `spotlight.show` and `mouse-jump.show` open the spotlight and the map now; the state reports `cursorWrap`, `autoHideCursor` and `spotlight`. See `automation.md`.

## Things to check closely (could not be run here)

Keystrokes was written and unit tested (the key caps, the display model, the sound choice) but never run on a PC: check that the key caps appear over a full-screen app and fade after a second, that the "Blob" arrival looks right (it is WPF's elastic ease, tuned by guess), that holding Ctrl shows "ctrl" while it is held, that nothing shows when a password box has focus, and that the sounds are heard without delay or crackle (the output latency is 60 ms) and never in a password box.

The cursor ring and its lens were written and unit tested (the shapes, the 3D tilt, the springs, the settings and the cycle) but never run on a
PC: check that the ring follows the pointer without lag across monitors of different scale, that its glow looks right (it is a blurred copy of the
outline), that a Right Alt hold opens the lens (and what your keyboard layout's AltGr does), that the wheel changes the zoom with Shift held, and that
the ring does not appear in the live lens, that the ring shortcut works from every app and is refused politely when another program has it, that a lone Alt or Windows key hold no longer opens a menu or Start (try it in Notepad and in an app with an Alt menu bar), that the ring starts moving with the pointer after it has been still without a visible catch-up, and that the colour picker's popup looks right in light and dark.

See the assumptions in the report: the hook freezing the cursor without a jump, `SetCursorPos` inside the hook, small wheel steps in
real apps, full-screen transparent windows across mixed scaling, and whether Windows leaves the lens out of its own screen capture.

The pointer tools were written and unit tested (the settings, the wrap and map maths, the double-tap rules, hiding safely, Mouse Jump's behaviour, the key map) but never run on a PC. Check on a real machine: that Cursor Wrap moves the pointer on the very move that reaches the edge (and whether the mouse hook reports positions past the edge or stops reporting at it, which decides how a hard push against the edge behaves), on mixed-scale monitors and with a monitor to the left of or above the primary one; that Auto Hide Cursor really makes the pointer invisible in several apps and that it always comes back (move, click, turn it off, pause, quit, kill Perch in Task Manager and start it again); that the spotlight follows the pointer smoothly on every display and ends on click, Esc and a second double tap, and that tapping Alt or the Windows key does not leave a menu or Start open; and that the Mouse Jump map takes the focus when the shortcut is pressed (and from `perch mouse-jump show`), closes when clicking elsewhere, shows each display's picture, and puts the pointer in the right place on a display with a different scale.


## Previews and Search on these pages (the design pass)

Each of these pages shows a drawing under it that follows the settings: the cursor ring (the Cursor ring part of Effects: the real ring code and springs, pressing by itself every few seconds), Find my pointer (a sample screen, the circle sized as on a 900 point screen, and the chosen darkness), Keystrokes (the real key caps), Mirror (a sample picture of a person and a lamp through the real brightness, contrast and colour code, in the chosen shape, proportions, border, shadow, opacity and flip) and the Draw pen (a pen stroke at its real width and a highlighter stroke at its strength). Every row Search can find carries an anchor (`.Anchor("ring.size")`); Effects opens the right part for a ring or magnifier setting before scrolling to it.
Check on a PC: the previews change as sliders move and never leave a timer running after leaving the page; Search from Home to "ring size" opens Effects at the Cursor ring part with the row lit; Pointer tools' dock is not covered by the page's last row when the window is short.
