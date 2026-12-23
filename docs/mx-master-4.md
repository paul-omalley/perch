# MX Master 4 in Perch (Mac)

A short guide to the MX Master 4 on the `mx-master-4` branch: what Perch does with it, how to bind the Actions Ring, what Perch will never send to the mouse, how the old generic record moves across, and the list Paul runs by hand on the real mouse. The Mac app only: Windows is not built (see "Windows follow-up").

The research behind it is in `docs/research/2026-11-19-mx-master-4*.md` and the bytes read from Paul's own mouse are in `docs/research/tools/mx4-dump/dump-2026-11-19.txt`. The plan and its tasks are `docs/superpowers/plans/2026-11-19-mx-master-4.md`.

## What is supported

- **Recognised by the mouse, not the receiver.** Perch reads the model ID (`0x0003`, `0xB042`, and `0xB048` for the Business model) and then the name "MX Master 4", so the same mouse is the same device over a Bolt receiver, Bluetooth or the USB-C cable. It is a built-in kind (`mxMaster4`) with its own picture (the Developer Edition side view, `MX-Master-4.png`), not a generic "any mouse".
- **Eight pins, nine controls.** Middle button, top (SmartShift) button, Forward, Back, Gesture button (thumb), Haptic Sense Panel, and the thumb wheel left and right. Each can be bound on its own. Left and right click cannot be taken over, and the virtual gesture control (`0xD7`) has no pin. A control is only taken over when you bind something to it; every other control behaves as it always did.
- **One mouse, one record.** A Bolt receiver offers two vendor interfaces that both reach the mouse. Perch gives each paired mouse one claim and ignores the second interface, so a press fires once.
- **Wheel.** Ratchet or Free spin, SmartShift on or off, the SmartShift sensitivity and Scroll force (feature `0x2111`). Changing only Scroll force while SmartShift is off is written in two steps, because the mouse only takes the new force in ratchet mode.
- **Haptics.** Sixteen patterns including Whisper tap, strength as Subtle, Low, Medium or High, and a battery saving switch. Pattern 17 is not offered on this mouse.
- **Haptic Sense Panel press force.** Light, Medium (default), Hard or Firm (`0x19C0`), read back after each change.
- **Easy-Switch.** Read out only by default: "Channel 1 of 3 (Bolt)" and the three host names. Opt-in switching (`0x1814` fn1) is available only when explicitly enabled in Desk KVM settings, and unpaired slots are always refused.
- **Battery, DPI and the thumb wheel** work as before. The thumb wheel invert bug is fixed (bit 0 only), as is the haptic bit 0 read that kept battery saving.
- **Options+ conflict.** The banner appears for this mouse the same way it does for the 3S.

## The mouse gesture

A control bound to **Gesture (hold and swipe)** (the picker's name for the gesture on a mouse; a trackball keeps "Gesture button (swipe the ball)") behaves like Logi Options+'s gesture button. It is the same `gesture` action with an optional `style`: `mouse` is continuous, `ball` (the default, and what no `style` means) is the trackball's one swipe at a time.

- **Hold, move, it runs.** The action runs as soon as you have moved far enough and keeps running at a steady pace while you keep moving that way (0.4 s across, 0.3 s up and down), and stops when you stop. Reversing needs a full distance of its own.
- **A click is a click.** The small shift of pressing the button (the first 0.12 s) is ignored, and so is movement inside a small dead zone. Letting go with nothing run and the pointer barely moved is a tap, which runs the tap action once.
- **Presets** from Options+ fill the tap and four directions: Window navigation (Mission Control, Mission Control, App Exposé, space left, space right), Media control (play and pause, volume up, volume down, previous, next) and Application navigation (Launchpad, Mission Control, App Exposé, Command-Shift-Tab, Command-Tab). Editing any one makes it Custom. Pan and Zoom and rotate are not offered: they need continuous scroll and pinch output.
- **Speed** (Slow to Fast) is the distance for a swipe: Slow 200 counts, Fast 60, default 120. The pointer is held still and there is no trail by default; the trail switch is still there and, with it on, a mouse gesture runs once on release like a trackball's.
- **Haptics.** On an MX Master 4 with haptics on, each swipe that runs ticks once, through the same switch and play path as the Actions Ring's ticks (the Devices page switch). Nothing new is sent to the mouse.
- **Choosing it** on a mouse starts a mouse gesture on Window navigation. Switching **Behaves like** changes only the style: the five actions are kept. A row with no device chosen (all devices) starts as a trackball gesture, as before.

## The Actions Ring

The Actions Ring is a Perch action, not a feature of the mouse: hold a button, flick towards a bubble, release to run it. It works from any button on any device (the MX Master 4's Haptic Sense Panel is the natural one, and the trackball buttons work too), and nothing is bound to the panel out of the box.

To bind it:

1. Settings > Your devices > the MX Master 4 > Buttons. Choose the control in the list (for example Haptic Sense Panel).
2. In the action picker choose **Actions Ring** (under Pointer). The default ring has eight slots, clockwise from the top, as Options+ does.
3. The editor below the picker shows the slot diagram and one picker per slot, named "Slot 1 (top)", "Slot 2" and so on. **Add Slot** (up to eight) and **Remove** (down to one) are there, and Remove offers Undo.
4. Use it: hold the button, move towards a bubble (the choice is by the direction you move from where you pressed, so you can flick), and release. Release in the centre does nothing. On the MX Master 4 each change of bubble ticks the haptic motor, unless haptic feedback is off for it (the Devices page switch, or the mouse itself says so); on any other device there are no ticks.

Rules worth knowing:

- A slot can hold most actions, including a macro (it runs as one press and release on release). A gesture, a short and long press and another ring cannot be placed in a slot, and a passthrough is not a slot action. Toggles such as effects, pointer speed or scroll mode switch on when the slot runs, and run again to switch off; the cursor ring magnifier runs as its toggle too (a ring release is an instant press, so the hold version would open and close at once). The action picker does not offer Actions Ring on a wheel or tilt notch, a thumb wheel step or a trackpad gesture, which are over in an instant and cannot be held.
- The ring is on screen, so it is in a screen share. A slot that types text, runs a script or opens something shows only its kind ("Type text", "Run script", "Open item"), never its content.
- It closes and runs nothing if the device goes away mid-hold, you switch app (Command-Tab), the display changes, or Perch is paused. A second ring button pressed while one is open is ignored.
- Reduce Motion and Increase Contrast are honoured. VoiceOver is told the highlighted slot.
- CLI and API: a binding has `{kind: "ring", slots: [...]}`, 1 to 8 actions clockwise from the top; an empty slot is `none`. See `docs/cli-api-v2.md`. A bindings export hides the targets of launch, shell and typed-text actions inside a ring slot, as it does elsewhere.

Pictures: `--material-snapshot-ring <folder>` (the overlay) and the shell screens `mx4-settings`, `mx4-buttons` and `ring-editor` (`docs/material.md`).

## What Perch will never send to the mouse

The hardware rule is enforced by `HIDPPPolicy` in `Sources/RemapperCore/HIDPP/` and held by source tests that read `LogitechService` and `HIDPPProbe`. Perch only sends read-only getters plus these documented setters to an MX Master 4:

- `0x1B04` fn3 (divert a control, taken back on quit or unbind), `0x2150` fn2 (thumb wheel), `0x2121` fn2 (wheel invert), `0x2201` fn3 (DPI, three bytes, never the level byte).
- `0x19B0` fn2 `[flags, level]` and fn4 `[waveform, 0]` (haptic setting and play), `0x2111` fn2 `[mode, autoDisengage, torque]` (SmartShift), `0x19C0` fn3 `[button, force_hi, force_lo, l2_hi, l2_lo]` (panel press force).

Never by default: `0x1814` fn1 (host switch: refused unless the user explicitly enables Easy-Switch host switching in Desk KVM settings, and still refuses unpaired slots). Always forbidden: any `0x1815` write, `0x19B0` fn5 and fn6, `0x19C0` fn4 to fn6, `0x0003` fn2 (serial), `0x00D1` (firmware update), and nothing at all, not even a feature lookup, for the 22 hidden engineering features. Perch does not write test values to learn what a feature does, and the probe's `HIDPP_STATE` block is getter-only (it sends only calls `HIDPPPolicy` lists as getters; it is not a write path). The reserved software IDs keep Perch's ordinary requests apart from the probe (`0x0A`), the dump tool (`0x0B`) and the quit-time release (`0x0E`); they have nothing to do with Options+. The one-off dump tool in `docs/research/tools/mx4-dump` did read `0x19B0` fn6 and `0x19C0` fn5 once, on 2026-11-19: both answered "invalid function", and Perch's policy allows neither.

## Migration from the generic record

Before this branch an MX Master 4 was registered by name as the generic device `logi-mx-master-4` (a plain USB mouse with a photo). On the first launch of this build Perch moves that record's settings, photo and pins to the built-in MX Master 4, once:

1. The config is copied aside as `config.before-mx-master-4.json` (kept if it already exists) and a pinned History snapshot is taken. If either fails, nothing moves that run.
2. The config is saved first, then the registry entry is forgotten (the photo file is kept).
3. A toast says the MX Master 4 settings moved, with **Undo**. The toast stays for 10 seconds. The move happens at launch, usually with no window open, so the same Undo is offered again the first time Settings opens, as long as the config has not changed since the move. The backup file is `config.before-mx-master-4.json`. Undo puts the old generic record and its photo back, and the move is then declined for good (`logitechKindMigrationDeclined`): relaunching does not move it again and there is no button to redo it.

Anything that could not move (no matching control on the built-in kind, or settings that make no sense on it) is listed in the log, not lost: the backup file has everything.

## Hand-check list (Paul runs this; nothing in it is done by the build)

Run with Options+ agents off, after installing the branch build. Watch `~/Library/Logs/TrackballRemapper/app.log`. Bolt first, then USB-C. Tick each line.

### Bolt receiver

1. **Launch.** One "MX Master 4 found on Bolt receiver, slot 1 (MX Master 4, model 0xB042, 9 controls)" line and no second one for the other interface. Both interfaces share a location ID and serial (the de-duplication relies on it): if the log says no location ID, say so.
2. **Presses reach Perch.** Bind a test action to the middle button, then quit and relaunch Perch five or six times: it fires once each time. If a press is ever dropped, the receiver delivers notifications on the interface that lost the claim (fix: route the loser's reports to the winner).
3. **Migration.** The toast (or, if you missed it, the one that appears the first time Settings opens) says the MX Master 4 settings moved. `config.before-mx-master-4.json` and a pinned History snapshot exist. Undo brings back the old generic record and its photo, and a relaunch does not move it again.
4. **Devices page.** The Developer Edition picture with eight pins on the right controls. Pin 2 "Top button (SmartShift)" is the control under it, and pins 7 and 8 (thumb wheel) read as two clear callouts. Pins 3 and 6 sit close together at the narrowest width in the dark scheme: check they are still two separate targets.
5. **Every pin.** Bind each control to a test action (middle, top, forward, back, gesture, panel, thumb wheel left and right): each fires once, nothing else fires, and an unbound control keeps its normal job.
6. **SmartShift.** Ratchet, Free spin, SmartShift on and off, sensitivity and Scroll force: each change reads back in the log and feels right. Change only Scroll force while SmartShift is off: the log shows two writes, and the new force takes effect. Then turn SmartShift off and change Scroll force in the same step: a torque change sent in the same write that turns SmartShift off may not take effect, so check the force afterwards and say what the log shows.
7. **Haptics.** The grid shows 16 patterns including Whisper tap and each plays. Strength snaps to Subtle, Low, Medium and High and you can feel the four. The Battery saving switch reads back. With haptics switched off in Perch (the Devices page switch), the ring's ticks (items 10 and 11) should stop; say if they still fire.
8. **Panel press.** Light, Medium, Hard and Firm each read back as chosen and feel different, and nothing rewrites on every reconnect (the log should not repeat the write). Back to Medium.
9. **Easy-Switch.** "Channel 1 of 3 (Bolt)" and your three host names. Nothing switches the mouse.
10. **Ring, basic.** Bind the Haptic Sense Panel to Actions Ring: hold, move to each bubble (a tick on each change, none in the centre), release on Copy copies. Release in the centre does nothing. The log shows opened, slot n, runs slot n, on the MX Master 4 only.
11. **Ring, feel.** A fast flick and release runs the slot under the pointer. The pointer moves normally while held, also with the slow pointer on. A ring near a screen edge or corner still shows every bubble.
12. **Ring, cancel.** Switch the mouse off or out of range while holding: the log says "its button's device went away" then "cancelled" and nothing runs. Command-Tab, a display change and Pause mid-hold each close the ring, and the next press opens a fresh one. A second ring button pressed while one is open is ignored, and its release leaves the first alone.
13. **Ring, other uses.** Bind the ring to a trackball button too: it works with no ticks and no haptic lines. A slot set to effects or pointer speed toggles on, and running it again toggles off. A control bound to the ring here but to a gesture in another profile: does the pointer freeze (known risk, see the gaps)?
14. **Ring, screen.** The overlay shows over a full-screen app and on a second display, and is click-through.
15. **Ring, VoiceOver.** With VoiceOver on, it speaks the highlighted slot as you move (not exercised from an accessory app until now).
16. **The 3S.** If connected: SmartShift, the wheel modes and its buttons behave exactly as before.
17. **Unplug and replug the Bolt receiver** while a control is bound: it is taken over again once, and presses fire once.

### Mouse gesture

20. **Mouse gesture on the panel.** Bind the Haptic Sense Panel to Gesture (hold and swipe) with Window navigation. A plain click fires only the click action, with the small shift of the click doing nothing. Holding and moving left or right keeps switching desktops at a steady pace and stops when you stop. Up and down fire Mission Control and App Exposé. Each fire ticks the haptic motor, and none ticks with haptics off in Perch.
21. **Mouse gesture feel.** Speed Slow to Fast changes how far you move. Preset switches fill the five rows, and editing a row flips Preset to Custom. A trackball gesture elsewhere behaves as before. Also note, for the next pass: a long same-direction roll carried across the 0.3 to 0.4 s pause may slightly weaken an immediate reversal, and a stray count right after the pause can fire from a carried flick.

### Bluetooth

18. **Bluetooth.** Pair over channel 2 and relaunch: same kind and settings. Note whether settings re-apply after a sleep (there is no `0x1D4B` notification over Bluetooth).

### USB-C cable

19. **USB-C.** Plug in and note which interface the log reports (receiver page or Bluetooth page, which device index) and whether the kind and settings apply. This transport has not been seen yet.

## Known gaps and follow-ups

Built and reviewed, but deliberately left for a later pass (the full list with each task's wording is in `.superpowers/sdd/2026-11-19-mx-master-4/progress.md`):

- **Ring.** A ring on a control that is a gesture in another profile of the same device may never move (raw movement is diverted). A display change while only a ring is open cancels other things too. A fast flick can land on a slot that never ticks. Two mice that both have a control with the same ID bound to the ring share one trigger: the second mouse's release closes the first mouse's ring. The picker does not offer Actions Ring on a wheel or tilt notch, a thumb wheel step or a trackpad gesture, but the codec, the CLI and a hand-edited file still accept one there (the codec and schema were left alone); it should open and close at once and run nothing, which has not been tried on a device.
- **Migration message.** The launch-time menu-bar message about the migration backup does not show (the status item does not exist yet at that point); the Settings-open Undo offer is the fallback, and it is skipped if the config changed since the move.
- **Devices.** Only the first model ID a device reports is used to recognise it; any later ones are ignored.
- **Tests.** `labelNeverBelowTwelve` compares the label size, line count and bubble size constants only, so a bubble drawn with another size would not trip it. No test renders the overlay and reads its text back: the words a slot shows are held to `ActionsRingSlotWords` (which hides typed text, a command and a path) by a pure test and by `ActionsRingWiringSourceTests` for both places that supply them, and what is drawn is checked by eye (`--material-snapshot-ring`).
- **Look.** Resting bubbles are faint in the light scheme (a 1 point outline would help). A macro's name is read in full by VoiceOver. A refused Undo is silent.
- **Pulse action.** The Haptic pulse editor now starts on a pattern a connected mouse offers (Light tap on an MX Master 4). A pulse set up with no mouse connected (the row's own default) or already stored as pattern 17 still says 17, which this mouse does not offer: running it only logs a skip.
- **Not in scope.** A ratchet-toggle action for `0xC4`, Options+-style haptic event switches, a host-switch action and the `0x2201` level byte are not built. Task 20 (an online lookup that knows the MX Master 4's HID++ controls) is skipped: unknown Logitech mice are identified as before.
- **Branch.** `main` has not moved since the branch point (5b8c0c7), so nothing needed merging. Nothing is pushed.

## Windows follow-up (tracked, not built here)

The Windows build is not edited and there is no dotnet on this Mac. Until the items below are done the Windows C# conformance test fails the step "the ones that cannot run on their own" (the shared case `docs/conformance/cases/windows/windows-actions.json` now lists `ring`). The same list is in `docs/parity-audit.md`.

- `DeviceKinds.MxMaster4` (`"mxMaster4"`) in `windows/src/Perch.Core/Config/Trigger.cs`, and `Models.IsBuiltIn` (`windows/src/Perch.Logitech.Core/Models.cs`, line 40).
- `Models.BuiltInKindForName` in `windows/src/Perch.Logitech.Core/Models.cs`: "mx master 4" before "mx master 3s"; a model-ID path (`0xB042`, `0xB048`) in `windows/src/Perch.Logitech.Core/Discovery.cs` reading `0x0003` fn0 first.
- `windows/tests/Perch.Logitech.Tests/ProtocolTests.cs`: line 224 asserts `Models.KindFor("MX Master 4", 3)` is `logi-mx-master-4` and changes to `mxMaster4`; line 222 stays (`Models.CustomKind` still makes that slug for an unknown name); and line 396's empty control list for `logi-mx-master-4` becomes the eight-control list for `mxMaster4`.
- `windows/src/Perch.Logitech.Core/LogitechControls.cs`: the MX Master 4 entry (`0x1A0`, `0xD7` renamed), pins reused from the Mac, art copied to `windows/src/Perch.Windows/Assets/VendorArt/` and `windows/src/Perch.Devices/Assets/`.
- The simulator `windows/tests/Perch.Logitech.Tests/SimMouse.cs`: features `0x0003` (model B042), `0x2111`, `0x19B0` caps and config, `0x19C0`, `0x1814`, `0x1815` and the nine controls, fed from the same dump; conformance cases for `device show mxMaster4` under `docs/conformance`.
- The two bug fixes (haptic bit 0 with battery saving kept, thumb invert bit 0), the safety policy and reserved software IDs, link de-duplication, `0x2111` SmartShift, haptic filter and levels, panel press, the Easy-Switch read-out, the `0x8100` banner logic and the migration, in `Features.cs`, `StatusReader.cs` and `SettingsApplier.cs`.
- The `ring` action kind: Windows Core must at least read and keep a config holding one (today an unknown kind would fail the file, as `macro` did for old builds), then the WPF overlay, the same session model and parity tests.
- The `ring` action in Windows' automation contract: rerun `windows/tools/gen_catalog.py` so `windows/src/Perch.Core/Catalog/MacCatalog.g.cs` has `ring` (regenerating alone is not enough, Windows would list it as runnable); add `ring` to `HeldButton` (line 61) in `windows/src/Perch.Pointer.Core/AutomationV2/Modules/Windows/WindowsActions.cs` with parameter `slots` (array, required) and the unavailable reason "Windows does not have the Actions Ring yet" until the overlay exists (the table now lists nine Windows-unavailable actions, not eight); mirror the codec's `ring` view and build in `windows/src/Perch.Pointer.Core/AutomationV2/Modules/Devices/BindingCodec.cs` (slots 1 to 8, each built `inside`, kinds from the slot rule, `ring` refused inside a gesture, press or ring, ring slots counted as sensitive), and note the Mac now accepts a macro in a ring slot, so the codec must accept one too (it would otherwise refuse a config the Mac wrote); and mirror the `BindingPorts` redaction in `windows/src/Perch.Pointer.Core/AutomationV2/Modules/Devices/BindingPorts.cs` (walk a ring's `slots`, naming `action.slots.N.target`).
- Gesture `style` (`ball` or `mouse`, the mouse gesture): the Windows config reader already keeps it (`GestureSpec.Extra`), but Windows needs `Style` on `GestureSpec`, `style` accepted and shown by `windows/src/Perch.Pointer.Core/AutomationV2/Modules/Devices/BindingCodec.cs` (it is refused as `unknown-member` today; the Mac codec accepts `ball` or `mouse`, stores and shows `style` only when it is `mouse`, and refuses any other value as `not-allowed` at `action.style`; no shared conformance case uses it, so the Mac tests for it are Mac only), and a mouse-style engine, or to treat `mouse` as `ball` until then. Details in `docs/parity-audit.md` item 19.
