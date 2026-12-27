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
| Cursor ring magnifier | A lens that opens while a chosen key is held (default Right Alt), or while a button or key bound to "Cursor ring magnifier" (held, or press to open and close) is. It takes the ring's colour and shape, is live, and the wheel changes its zoom (never, only while Shift is held, or always). Alt and the Windows key normally open a menu or Start when they are pressed and let go on their own, so when one of them opens the lens Perch sends an unassigned key (VK_E8, marked as Perch's own) in between, which makes it a chord and stops the menu. On an AltGr layout Right Alt also types characters, so Right Ctrl may suit better. The live lens is drawn by Windows' Magnification control, so a screen share of the whole display shows it (from 2.21.0; a share of a single window or tab does not). |
| Keystrokes | Key caps on screen and keyboard sounds, one setting for the PC (a page of its own, a Home tile, a tray item and a bindable "Turn Keystrokes on or off" action). The keyboard hook now tells it about every key (it never swallows or changes one, ignores Perch's own, and nothing typed is kept: the model that decides what is showing forgets a key as it fades). It shows nothing and plays nothing while a password field has the keyboard, or when Windows cannot say whether one does. Styles Retro, Flat and Glass; five sizes; Blob, Fade, Slide, Pop or no transition; nine positions on the pointer's screen, the main screen or every screen; all keystrokes or only shortcuts (Ctrl, Alt or Win with a key). Sounds are seven keyboard packs mixed through NAudio (so fast typing never cuts a sound short), each key always using the same recording, panned toward its side of the keyboard. The packs are the Mac's, decoded from an installed Klack by `scripts/import-klack-sounds.py`, and are shipped in a `KeyboardSounds` folder next to the program: private repository only. |
| Gestures | Hold the button, swipe the ball up, down, left or right (or just tap), release. With feedback on you see a trail and a floating label of what will happen, and it runs on release. With feedback off it runs the moment the swipe is long enough, and you can swipe again without letting go. Actions inside a gesture are run by the same planner as button bindings. |

All the decisions (the activation gate, the toggle click detector, the gesture recogniser, the scroll converter, the slow pointer
maths, the smooth scroller, the whole effects flow and the gesture flow) live in `Perch.Pointer.Core`, ported from the Swift code
with its tests. `Perch.Pointer` is thin glue: the hook filter, overlay windows, timers and pages.

## Assigning the pointer actions (the action picker)

The Buttons page's **Change...** opens the action picker. Under **Pointer & effects** it lists the five choices the Mac has, each with its own options
(code: `Perch.Windows/Pages/ActionPickerWindow.cs` and `ActionPickerEditors.cs`; the pure part, `Perch.Pointer.Core/PointerActions.cs`, writes and reads
the Mac's own shapes, so a binding made on either computer loads on the other):

| Choice | Options | Stored as |
|:--|:--|:--|
| Highlighter / magnifier | When: Hold or Toggle | `kind: "effects"`, `mode` |
| Slow pointer (sniper) | When; the shared slow speed, or its own speed (5 to 100 percent) | `kind: "pointerSpeed"`, `mode`, `speedFactor` (a fraction) |
| Scroll mode (ball scrolls) | When | `kind: "scrollMode"`, `mode` |
| Gesture button (swipe the ball)... | An action for Press without swiping and for each swipe (up, down, left, right); distance for a swipe (30 to 400 counts); hold the pointer still; show the trail | `kind: "gesture"`, `gesture: { threshold, freezePointer, showFeedback, actions }` |
| Short press and long press... | A short press action, a long press action, and Hold for (0.2 to 1.5 s) | `kind: "press"`, `press: { longPressSeconds, actions }` |

A new choice starts as a **Toggle**, as on the Mac. Each gesture and press row opens the picker again (nested: no gesture, press or macro inside, "Nothing" in place
of "swallow the control"); an action inside is always stored as a toggle for the three mode choices, which is how the Mac does it. Directions left on "Nothing" are not
stored. Fields this version does not know (an older file's `sequences`, for example) are kept. The Buttons list and the inspector word each binding as the Mac does
("Highlighter / magnifier · Hold", "Gesture · 3 actions") with the Mac's hint line under it.

**Keyboard shortcut.** The picker's Keyboard shortcut choice has a recorder: click it and press the keys (Ctrl, Alt, Shift or Win with a key; a lone key such
as F5 is fine). It is stored as the text the planner runs (`ctrl+alt+t`, in `Target`), and shown as "Ctrl + Alt + T". Windows keeps some combinations for itself
(Win+L, Ctrl+Alt+Delete, Alt+Tab) so they never reach the box: type those in the text box under it. A shortcut a person recorded on a Mac (a key code and
modifier names, no `Target`) now runs here: Command acts as Ctrl (so Command+C is Ctrl+C), Option is Alt, Shift is Shift, and Control is Ctrl unless
Command is also held (then it is the Windows key). Fn is ignored, and a key Windows has no match for (the `MacKeyMap` table) stays "not on Windows" with the reason. The
picker opens such a binding with the translated keys filled in; saving it stores the Windows text. Code: `Perch.Core/Actions/ChordText.cs` (`MacShortcuts`, with
its key table set by `PointerKinds.Register`) and `ActionPlanner.PlanShortcut`.

## Per-app profiles

The Buttons page's **In app** row lists "Any app" and every app that has a profile, by name. **Add app...** opens a list of the running programs that have a window
(named as the program names itself, from its file description) with **Browse for a program...** (an Open dialog that starts in the Start menu; a shortcut gives its
program) and a box to type a file name such as `chrome.exe`. The new profile starts empty (the app inherits everything) and stays in the list. **Use the app in front**
adds the program that was in front. **Remove profile** takes the chosen app's profile away for every mouse, at once, with an Undo toast that brings back every button it had.
Profiles are keyed by the program's file name in lower case (`AppProfiles` in `Perch.Pointer.Core`), so they do not carry across to a Mac (which keys by bundle id).

## Focus Dim: Dim, Blur, Dim and blur

The Focus Dim section of Hide Desktop and Focus Dim has **What it does to the rest** (Dim, Blur, Dim and blur) and, for the two blur styles, **Blur amount** (1 to 30).
Everything outside the bright windows and the taskbar is worked out, for each monitor, as a few non-overlapping rectangles (`FocusDimLook.Complement` / `BlurRectsIn`, in
`Perch.Pointer.Core/FocusDimLook.cs`, tested without Windows). Each rectangle is one small, plain Win32 window (not WPF), click-through, never active and topmost
(`Perch.Pointer/Presenting/NativeFill.cs`): a **tint** window filled with the dimming colour, and for the blur styles a **frost** window directly under it
(`DimBlur.cs`, `BlurPiece`), which carries Windows's own blur-behind (`SetWindowCompositionAttribute`, acrylic where Windows has it, the plain blur-behind otherwise).
Windows's blur accent frosts a window's whole rectangle and ignores a window region (the first version cut a region and the whole screen came out frosted, the bright window
included), which is why the frost is built from rectangles that never cover a bright window, not even by a pixel (`FocusDimLook.BlurHoleMargin`, 0, can pull the frost 1 px
back if the acrylic edge bleeds). Strength is the window's alpha (`SetLayeredWindowAttributes`), so the compositor does the dimming and the blur on the graphics card.
Windows has one blur strength, so **Blur amount** sets how much of the frosted layer shows (a quarter to all of it) rather than a radius. If Windows refuses the blur Focus
Dim dims only, and says so once in the log ("Windows would not blur the screen here"). The pieces come from a small pool per monitor (`DimLayers.cs`): unused ones are hidden,
and four hidden spares per monitor are kept ready (see Smoothness), the rest closed.

## Focus Dim: smoothness

Reported on a three monitor PC (a 27 inch, a 3440x1440 ultrawide, a third): dragging the active window was choppy, and moving it from one monitor to another flickered and left
blur artefacts. The causes, and what replaced them:

* **A software repaint per frame.** Every move re-rendered a full-monitor WPF layered window (`AllowsTransparency`) with a new `CombinedGeometry` on the UI thread, which on
  3440x1440 is far slower than a frame. Now no WPF window is drawn at all: moving a bright window moves a handful of plain windows and repaints nothing.
* **Polling.** The window was found by an 80 ms timer, so a drag updated about 12 times a second. Now `WinEventHooks.cs` follows it with `SetWinEventHook`
  (`EVENT_SYSTEM_FOREGROUND`, `MOVESIZESTART/END`, `OBJECT_LOCATIONCHANGE` for the window itself, `OBJECT_DESTROY`, `MINIMIZESTART/END`), out of context on the UI thread, taken
  off again when Focus Dim turns off. Foreground, move/size start and end and minimise are rare, so they are hooked for every process; location change and destroy are raised
  system-wide for every window, caret and the mouse cursor, so they are hooked **only for the processes that own the bright windows** (the `idProcess` argument, re-hooked
  whenever the bright windows change), and Windows never posts the rest to Perch. That includes Perch's own process when its own window is the bright one (so dragging Perch's
  window still updates the dimming live; this is why `WINEVENT_SKIPOWNPROCESS` is not used). If a process hook cannot be set it falls back to one system-wide hook for those two
  events. The callback is a `static readonly` delegate that routes to the active instance (null after the hooks are taken off), so a late queued event can never reach a collected
  delegate. The 80 ms timer stays as a safety net for what no event reports (a window opening, the order of windows); if the hooks cannot be set it
  runs at 33 ms and says so in the log.
* **A flood of events.** A 1000 Hz mouse raises hundreds of location events a second. `UpdateThrottle` (Core) lets the first through at once and then at most one batch per
  8 ms (in practice one per display frame); events in between join the waiting one. Only events for the bright windows count.
* **Dim and frost moved at different moments.** The tint was one WPF window, the frost several windows moved one `SetWindowPos` at a time, so they disagreed for frames.
  Now every change to every monitor (tint and frost) is ONE `BeginDeferWindowPos` / `EndDeferWindowPos` batch (`DimLayers.Present`). A hole that spans two monitors cuts both,
  and the destination monitor's rectangles are in the same batch as the source's, so nothing waits for the window to arrive. `RectSlots` (Core) keeps each rectangle on the
  window that already carried it and only the windows whose rectangle changed are in the batch (a pure move uses `SWP_NOSIZE`, so it repaints nothing; a resize only fills the new
  area with a flat colour, and the new area is painted before the next frame is composed).
* **The glide fighting the drag.** The eased glide of the bright area ("Fade between windows") ran on while the user dragged, so the hole lagged the window. Now
  `FocusDimMotion.DecideMove` (Core) glides only when focus moves to another window on the same monitors and the user is not dragging or sizing a window; a drag cancels any glide
  and the hole is the window's live visible frame (`DWMWA_EXTENDED_FRAME_BOUNDS`, rounded outward) every batch; a new bright window on another monitor snaps. The fade in and out
  when Focus Dim turns on or off is the same as before (window alpha, stepped together for tint and frost).
* **No window made in the middle of a drag.** A bright window reaching a screen edge changes how many rectangles the rest of the monitor splits into, and a new window
  means a `CreateWindowEx` plus the glass and blur calls. So each monitor's pool (`RectSlots.Trim`) is kept at the windows in use plus four hidden spares (tint, and frost for the
  Blur styles), made shortly after the first look is on screen, when the UI thread is idle, and kept (hidden, never shown) when the dimming fades away. A rectangle count that
  goes up takes a spare that already exists. All of the windows are closed when Focus Dim is switched off, the monitors change, or Perch closes.
* **Accepted:** with rectangles the window's rounded corners can show tiny dim triangles at the hole's corners.

To diagnose it on a PC: while a window is being dragged Focus Dim writes one line a second (never more, and none unless at least three batches were made in that second) to
the Perch log, for example

    Focus Dim smoothness: 60 batches/s, average 1.20 ms, longest 3.80 ms, 6.0 windows moved per batch, 410 window events/s

`batches/s` is how many one-batch updates ran (about 60 on a 60 Hz display is smooth; a lot lower means the UI thread is busy), `average` and `longest` are how long the batch
took (it should be a millisecond or two; if `longest` is tens of milliseconds, a window had to be made or a large resize painted), `windows moved per batch` is how many of the
pooled windows changed, and `window events/s` is how many location events for the bright window arrived (many more than `batches/s` is expected, that is the throttle). The log
is `perch.log` (General page, Logs, Open folder). To put the blur windows back on WPF if the plain ones do not frost on some PC, set the environment variable `PERCH_DIM_WPF_BLUR=1` before starting
Perch (slower, and it may flicker again).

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
   Buttons page they should say what they do ("Highlighter / magnifier · Hold", "Gesture · 3 actions") and not "not on Windows yet". Choose
   Change... on one: the picker opens on the right choice with the same options (hold or toggle, speed, swipe actions) filled in. Press Cancel and
   check the binding is unchanged.
3. **Slow pointer.** On the Pointer page press "Try it for 15 seconds". The pointer should slow to the set percentage, tiny
   movements should still move it (no sticking), and it should stop at screen edges and move across a second monitor. After 15 s
   (or pressing again) it should be normal. Then on the Buttons page choose a button, Change..., **Pointer & effects > Slow pointer (sniper)**: set
   When to Hold, leave "Use the shared slow speed" on, Save. Hold the button and check it slows only while held. Change it again, switch the shared
   speed off, drag "Speed for this control" to 10 percent and Save: it should be slower than before. Try Toggle.
4. **Scroll mode.** Change a button to **Scroll mode (ball scrolls)** (Hold). Open a long web page. Hold the button and roll the ball: the page scrolls,
   the pointer does not move, and on release the pointer is exactly where it was with no jump. Check up/down and sideways
   (a wide sheet), the speed slider, the invert toggles, and "lock to one direction" (those are on the Pointer page). Check slow rolls still
   scroll (no dead zone). If a program ignores the small steps (some old apps), note which. Try Toggle mode too.
5. **Spotlight and magnifier.** (The Effects page's Spotlight is the dimming effect of a held button; it is not Find my pointer.) On the Effects page press "Preview spotlight" then "Preview magnifier" (3 seconds each, following
   the pointer). Check the hole is round and sized by the slider, the dim and colour change, and the rim colour changes. Change a button to
   **Highlighter / magnifier** (Hold): press and release quickly (nothing shows), press and move (the effect appears and the pointer freezes), release
   (fades). Double press cycles. Try "The pointer moves, the effect follows", "Keep the effect after releasing" (a click, a key such as
   Esc, or moving the pointer takes it away), "Centre the pointer", "Confine to the screen", and a second monitor with a different
   scale (150 percent next to 100 percent).
6. **Live magnifier.** With Live on, scroll a page or play a video under the lens: the lens should update at the chosen frame rate
   and follow the pointer smoothly, and must not show a picture of itself. If it does, turn Live off (snapshot) and tell me. While sharing your whole screen in a call, the viewer should see the lens, and must not see the teleprompter in it when you magnify over the teleprompter. Then switch on
   **Show the pointer inside the lens** (it appears under Live): the arrow should be drawn in the lens, magnified with the picture, and sit where the real
   pointer is. It is a live-lens option only, as on the Mac. On the cursor ring's magnifier, check the new Small, Medium and Large lens size presets
   set the Lens size slider to 200, 310 and 440.
7. **Gestures.** Change a button to **Gesture button (swipe the ball)...**. Set the Up swipe to Task View and Press without swiping to Back (each row has
   Choose... which opens the picker again; a gesture cannot hold another gesture, a press or a macro). Save. Hold the button and roll the ball up: a
   trail and a label appear, release runs it. A diagonal says Cancelled and does nothing. Turn "Show the trail" off and check it runs as soon as the swipe is
   long enough. Make sure a plain tap runs the tap action and holding without moving does nothing. Then try **Short press and long press...**: short
   press = Back, long press = Slow pointer; check a quick press goes back and holding for the set time (Hold for, 0.2 to 1.5 s) slows the pointer.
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

## Things to check on a PC (the pointer actions, profiles, Focus Dim blur)

* **Picker.** Every choice under Pointer & effects opens its options; Save then Change... again shows the same options; the window scrolls when a gesture is chosen on a short screen;
  the shortcut recorder takes Ctrl+Shift+T (shown "Ctrl + Shift + T"), refuses a lone Shift, and Esc cancels the recording.
* **Mac bindings.** A Mac config with `command` + C shortcut (key code 8) runs Ctrl+C on a button; the Buttons list says "Shortcut ctrl+c".
* **Profiles.** Add app lists only programs with a visible window, in name order, without the ones that already have a profile; Remove profile then Undo brings the profile and its buttons back, and the
  In app row goes back to it.
* **Focus Dim blur.** With Blur or Dim and blur: the screen outside the active window should be frosted (not black, not clear), the bright window and the taskbar sharp, and following focus should move
  the frosted rectangles with the window. Check these in order: (1) the focused window is sharp, with no
  frosted fringe on its border (if the acrylic edge bleeds a pixel or two over it, set `FocusDimLook.BlurHoleMargin` to 1); (2) no thin line of unfrosted screen between neighbouring rectangles
  (this is where a gap would show, as sharp strips above, below and at the sides of the window); (3) the second monitor and a window dragged across the seam; (4) the blur amount slider (it works through
  each window's alpha; if Windows ignores that for a blurred window the blur shows in full at every amount). The frost windows are now plain Win32 windows, not WPF: if the screen goes black, stays clear, or is
  still frosted over the focused window, set `PERCH_DIM_WPF_BLUR=1` to compare with the old recipe, then switch the style to Dim and send the log lines that start "Focus Dim". Fallback if
  acrylic itself will not behave over the window's edge: change `AccentAcrylicBlurBehind` to be skipped in `BlurPiece.TurnOnBlur` so only the plain blur-behind (accent 3) is used.
* **Focus Dim smoothness** (Dim, Blur and Dim and blur in turn). Drag the active window slowly and quickly in a circle on one monitor: the bright area stays exactly on the window with no lag and no
  choppiness, and no frost shows over the window. Drag it from one monitor to the next and back, across the seam, slowly: no flicker, no strip of unfrosted or undimmed screen, no black frame. Resize it by
  an edge and a corner. Click another window on the same monitor with Fade between windows on: the bright area glides; on another monitor it snaps. Look at the `Focus Dim smoothness` log line during a drag
  (see Focus Dim: smoothness above): about 60 batches/s and an average of a few milliseconds or less.
* **Lens.** Show the pointer inside the lens: the arrow appears magnified and in the right place, also over a text cursor and a busy cursor (it uses the cursor Windows reports now).

