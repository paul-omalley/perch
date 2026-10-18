# Logitech on Windows (Perch.Logitech)

This is the Windows port of the Mac app's Logitech support: HID++ 2.0 over the Bolt and Lightspeed receivers (and Bluetooth if
Windows lets the vendor channel open). It covers the MX Master 3S, Spotlight, Spotlight 2, the G PRO X2 Superstrike, and any
other Logitech mouse, trackball or presenter by the name it reports (kind `logi-<name>`, as on the Mac).

Nothing in it could be run on the Mac this was written on. Every decision (message building, parsing, feature tables, DPI lists,
the onboard profile and its CRC, what to write for a changed setting) is in `Perch.Logitech.Core` and is covered by tests against a
simulated mouse. The Windows part (`Perch.Logitech`) is thin: it opens the HID channels, passes requests and answers, and draws pages.

## What it does

* **Finds devices.** Watches HID arrivals and removals. For each receiver it opens the 20-byte "long" vendor channel (usage page
  `FF00`, usage 2, report id 0x11) for requests and answers, and reads (never writes) the 7-byte "short" channel (usage 1, report id
  0x10) for the receiver's "a device connected or dropped" notices. It pings slots 1 to 6 (three tries at first, because the
  Spotlight sleeps; one try on each ten-second rescan afterwards), reads each device's name and type, and lists its remappable
  controls. The mouse and keyboard interfaces of the receivers are never opened (Windows refuses them anyway).
* **Takes controls over (diverts).** Only a control that has a binding doing something in the app in front is taken over
  (`host.Resolved(kind).IsBound(control cid)`). It re-checks when the config changes, when the app in front changes and when Perch
  is paused or resumed. A control with no binding is handed back, and everything is handed back on pause and on exit. The thumb wheel
  is taken over only while one of its two steps is bound. A diverted press and release arrive as notifications and go to the engine
  as `host.Fire(new TriggerEvent(kind, Trigger(control, cid), down, false))`; a thumb wheel step is one `instant` event.
* **Settings** (stored in the shared config, `deviceSettings[kind]`, exactly the Mac's JSON): pointer resolution (0x2201, or the
  extended 0x2202 with lift-off distance on gaming mice), wheel mode and SmartShift (0x2110), reverse wheel (0x2121 bit 2), thumb wheel
  direction (0x2150), Spotlight 2 haptics (0x19B0), report rate (0x8061), the Superstrike's adjustable triggers (0x1B0C), and the
  mouse's own profile (0x8100, format 8, CRC-16/CCITT): run from the mouse's memory, and "save these buttons to the mouse".
* **Reads** battery (0x1004, or 0x1000 on older devices), firmware (0x0003, shown read only), and everything above.
* **The `haptic` action.** Registered with the planner and the engine. A binding that plays waveform 0 to 18 plays it on every
  connected device that has haptics.
* **Standard-button aliases.** A receiver shows Windows one mouse interface however many mice are paired. When exactly one pointing
  device is on a receiver (the Superstrike on the Lightspeed receiver, the MX Master on the Bolt receiver), Perch registers that
  receiver's USB id as that device (`DeviceKinds.RegisterUsb`) so its ordinary buttons are attributed to it. The Spotlight 2 is a
  presenter and does not count.
* **Conflicts.** Warns on the pages if Logi Options+ (`logioptionsplus_agent`, `logioptionsplus`) or G HUB (`lghub`, `lghub_agent`,
  `lghub_system_tray`) is running, as the Mac does for Options+.

## Pages

* Per device: **Settings** and **Controls**. Global: **Logitech** (receivers, devices, and a read-only dump of what each device says
  it can do: its feature list and controls, like the Mac's `--hidpp-probe`).
* Settings shows only what the device has. Sliders write a moment after you stop dragging; switches write at once.
* Controls lists the model's controls, whether each is taken over, and has an action picker per row (the catalogue actions that run
  on Windows, plus the 19 haptic patterns). The Buttons page does the same job with the full picker once it lists Logitech
  controls (see "Needs from the lead" in the report).

## What is written to a device, and when

Everything below is something the Mac also writes. Nothing is written to a device at start-up that the Mac does not write.

| When | What |
| --- | --- |
| A control gets a binding | That control is diverted (one write), then read back and logged "confirmed". |
| A control loses its binding, the app changes, Perch is paused, Perch quits | That control is handed back. |
| You change a setting | Only the groups that changed (resolution, wheel, reverse wheel, thumb wheel, haptics, report rate, triggers, mode), only to devices of that kind. |
| A device is found or wakes up | Stored settings are written only where the device does not already have the value (the Mac writes all of them). Unset settings are never written. |
| A gaming mouse is switched to host mode by Perch | On exit, Perch puts it back on its own profile and reloads that profile's default resolution step. Only if Perch made the switch. |
| "Save to the mouse" | The mouse's profile sector is read, checked (CRC), backed up to `%APPDATA%\Perch\backups`, written, read back, and put back if it differs. |

Reads (status, firmware, the features dump) never change anything.

A gaming mouse (the Superstrike) ignores host-side settings while it runs its own stored profile. As on the Mac, changing any
setting on it stores "Perch is in charge" (`runOnMouse: false`), which switches the mouse to host mode until Perch quits. Turn on
"Run from the mouse's own memory" to put it back, or to make it keep its profile.

Review changes: onboard writes are single-shot (the address is set before every 16-byte chunk, the first unanswered request aborts and
rolls back, only the profile sector the directory points at is written, never sector 0 or 0x100 and up); closing Perch waits for a
running write and the Home chip says so; a control handed back while held is released in the engine; waking or unlocking the PC
releases everything held; a plain connect notice from a device that never dropped changes nothing, and a device that only woke is
re-armed but does not get its stored settings re-sent; a device that does not answer is left alone for 30 s (until it sends
something); a haptic pattern from a haptic device's own control plays on that device only.

## Data it stores

* `config.json`, section `deviceSettings`, key = device kind (`mxMaster3S`, `spotlight2`, `proX2Superstrike`, `logi-...`). Same
  fields as the Mac (`dpi`, `wheelMode`, `smartShift`, `smartShiftThreshold`, `invertScroll`, `invertThumbWheel`, `hapticsEnabled`,
  `hapticLevel`, `reportRate`, `liftOffDistance`, `triggerActuation`, `triggerRapid`, `triggerHaptics`, `runOnMouse`,
  `scrollDirection`). Fields it does not model (`smoothScroll`, `reverseVerticalScroll` and so on) are kept as they were. Other
  devices' entries are never touched. An entry with nothing left in it is removed, as on the Mac.
* Bindings with `control` triggers and `haptic` actions, written into the device's own profile by the Controls page.
* `%APPDATA%\Perch\backups\<kind>-before-write-<time>.txt`: the copy of a mouse's profile taken before "save to the mouse". One line
  per sector: the sector number in hex, a space, then its 255 bytes in hex.
* The log (`%APPDATA%\Perch\logs\perch.log`), lines starting `logitech:`. No typed text and no key presses are logged. Button presses
  of diverted controls are logged (`control 0x0053 DOWN`).

## Testing it on the PC, step by step

Do these in order. Have the log open (`%APPDATA%\Perch\logs\perch.log`). Quit Logi Options+ and G HUB first, except in step 11.

1. **Interfaces.** Start Perch. Open the Logitech page and press "Read everything". Expect, for the Bolt receiver (`046d:c548`) and the
   Lightspeed receiver (`046d:c54d`), a `FF00/0001 in/out 7/7 (short)` and a `FF00/0002 in/out 20/20 (long)` line each. The log
   should say `HID++ interface: ... (Bolt receiver, short and long channels)`. If a line says `could not open ... error N`, send me N.
2. **Devices.** Within about five seconds the log shows `MX Master 3S found on Bolt receiver, slot 2`, `Spotlight 2 found on Bolt
   receiver, slot 4` and `PRO X2 SUPERSTRIKE found on Lightspeed receiver`. The Home page shows cards with connection and battery.
   The Logitech page's dump lists each device's features (`0x1B04 ReprogControlsV4` and so on) and controls.
   Check the log has no `taken over` lines yet: nothing is bound, so nothing should be diverted.
3. **Look at the settings pages, change nothing.** Open each device's Settings. Values should match the device (resolution, SmartShift,
   battery). The log should show no writes while you only look.
4. **MX Master 3S settings.** Move the resolution slider one notch. About half a second later the log shows
   `device settings changed for mxMaster3S (Resolution)` then `resolution set to N, reads back N`, and the pointer speed changes.
   Only that line group should appear. Try the wheel mode (ratchet to free spin), SmartShift sensitivity, "Reverse the wheel
   direction" and the thumb wheel direction. Each should log its own readback and nothing else.
5. **Taking a control over.** On the MX Master's Controls page give the gesture button (thumb) the action "Windows and desktops: Mission
   Control" (Task View). The log shows `control 0x00C3 taken over (confirmed)`. Press it: `control 0x00C3 DOWN`, then the engine's
   own line, and Task View opens. Set it back to "Not assigned": `control 0x00C3 handed back`. Do the same for Back (0x53) and
   Forward (0x56) and check the buttons work normally when not assigned.
6. **Per app.** Bind Back only in one app (Buttons page, app profile, using the same trigger once the Buttons page lists it, or edit the
   config). Switch to another app and back: the control is handed back and taken over again within about a quarter of a second.
7. **Pause and quit.** Pause Perch from the tray: every taken-over control is handed back (`handed back` lines). Resume: taken over
   again. Quit Perch with something taken over: the log ends with the hand-backs, and the buttons work on their own afterwards.
8. **Thumb wheel.** Give "Thumb wheel: left" and "right" actions (scroll left and right, say). Turn the wheel: one action per 14
   counts of rotation. Unassign both: `thumb wheel diverted=False` in the log and the wheel works as before.
9. **Spotlight 2.** On its Settings page, press patterns in the grid: each should buzz (`haptic pattern N played`). Change the haptic
   strength and switch haptics off and on. On its Controls page give "Next" the action "Haptic pulse: Deep breath (17)" and press it
   on the device. Leave it to sleep for ten minutes, then press a button: it should be found again within about ten seconds.
10. **Superstrike.** Its Settings page should list resolutions 100 to 32000, report rates up to 8000 Hz, left and right trigger
    sliders, and "Run from the mouse's own memory". The notice says it is running its own profile.
    * Change the resolution one notch: the log shows `mode host (Perch)` first, then `resolution set to N`. The mouse is now in host mode.
    * Change the report rate; check it in the log (`report rate set to ..., reads back ...`) and in the mouse's own behaviour.
    * Quit Perch: the log shows the mouse going back to its own profile, and its resolution step returns to the stored default.
    * Give G4 the action Task View on the Buttons page, then Settings, "Save to the mouse…". Read the confirmation, press OK. The
      log shows the sector written and read back. With Perch closed, G4 should open Task View. Check
      `%APPDATA%\Perch\backups` has the backup.
11. **Other software.** Start Logi Options+ (and, separately, G HUB). Within ten seconds the device pages show the warning.
12. **Unplug and replug a receiver.** The devices vanish from Home, held controls are released, and they come back within ten seconds
    of replugging. Perch must not freeze at any point.

## If something does not work

* Nothing found: step 1's dump shows what Windows lists. If the long channel is listed but "could not open", another program has it
  open exclusively.
* Found but no settings: the device did not answer a read. Press Refresh on its Settings page after moving the device.
* A control stays taken over after Perch has gone: it clears itself when the device sleeps. Perch also clears a takeover it finds
  left by another program, when Options+ and G HUB are not running.
* Send the log lines starting `logitech:` and the Logitech page's dump.
