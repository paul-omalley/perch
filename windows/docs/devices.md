# Devices: ELECOM IST Pro and HUGE settings, and other mice

Projects: `Perch.Devices.Core` (pure logic, tested), `Perch.Devices` (Windows glue and pages), `Perch.Devices.Tests` (76 tests).
Feature id `devices`. It mirrors the Mac's ElecomService, DeviceSettings, DeviceCatalog, MouseWatcher and DeviceRegistryStore.

## What it does

* **Devices on Home.** Read from the HID list the app already keeps (`HidWatcher`), refreshed when it changes.
  * IST Pro (`istPro`): shown when HID lists `056E:01A9` (Bridge G1000 dongle) or `056E:018A` (cable). Subtitle says which.
  * HUGE (`huge`): `056E:010C`, `010D`, `011C`, `019B`. Subtitle says wired or wireless, from ELECOM's catalogue.
  * Any other mouse that no other feature owns: a HID mouse collection (usage page 1, usage 2) whose descriptor declares at least two
    buttons, excluding Logitech (`046D`), the IST Pro and HUGE, and the keyboard vendors `4F57` and `3434`. Kind is `usb-vvvv-pppp` (lower-case hex),
    registered with `DeviceKinds.RegisterUsb`, so raw-input attribution names it. Title is the product string. This covers the Glorious Model D (`258A:0033`).
  * A mouse seen before and not plugged in now shows as "Not connected" (subtitle "Seen before").
* **Settings page** (one per device, sidebar title "Settings", id `devices.settings`):
  * IST Pro: photo, three CPI stage sliders (100 to 12,000 in hundreds), an honest status box, "Send to the mouse", "Reset to 500 / 1000 / 1500", connection and USB id.
  * HUGE: photo, connection, and the Mac's note that its resolution is a switch on the mouse.
  * Other mice: name (editable), connection, maker, USB id, button count, where the details came from, the "keystroke-style buttons" notice, Hide and Forget buttons,
    and, for an ELECOM mouse missing from ELECOM's catalogue, a model picker (the Mac's set-up sheet equivalent).
* **Global page "Other mice"** (`devices.mice`): mice seen before, hidden mice, with Hide, Show again and Forget.

## What it writes, and when

The only hardware write is the IST Pro's resolution stages. It happens **only** when you move a slider (700 ms after you stop), press
**Send to the mouse**, or press **Reset**. Never at start-up, on a timer, when the config changes, or when the mouse reconnects (the mouse keeps its stages).

The send is Mouse Assistant's own sequence (`05 00 62 01 <5|6|7> 00 <cpi/100> 00`, three stages, then the commit `05 00 62 40 01`; through the
dongle `05 04 00 62 ...`), as 64-byte feature reports on the dongle's vendor channel (usage page FF00, feature report 5). After every message the mouse is asked
to repeat it back (`GetFeature(5)`); the answer must match (command `0x21`, same id, same value). The dongle's "still working" answer (`05 80 ...`) is waited out
(up to about 600 ms a message through the dongle, 150 ms by cable). If any message goes unanswered the whole sequence is sent once more. After that the status says
"Not confirmed" and why. "Confirmed" only ever means the mouse acknowledged every message: it cannot be asked what it holds.

If a process whose name starts with `MouseAssistant` is running, nothing is written and the page says so.

Stored in the shared config as `deviceSettings["istPro"].cpiStages` (array of three integers), the same key the Mac uses. Only that key is touched; every other key
of the device (scroll direction, smooth scroll) and every other device is kept. The config is always edited on a copy and handed to `host.UpdateConfig`.

Files: `%APPDATA%\Perch\devices.json` (`host.DataDir`), the Mac's registry shape: `{"order":[...],"devices":{kind:{name,maker,vendorID,productID,family,buttonCount,...}},"ignored":[...]}`.
A damaged file is ignored for the run and left alone. The log (`%APPDATA%\Perch\logs\perch.log`) has `IST Pro (dongle): stages 500/1100/1500 acknowledged by the mouse (attempt 1)` or `NOT confirmed ...`.

## How to test it on the PC, step by step

Before you start: quit ELECOM Mouse Assistant (tray icon too). Know the IST Pro's current stages (the stage button on the mouse cycles them; watch the pointer speed).

1. **Home.** Start Perch. With the IST Pro dongle plugged in, a card "IST Pro", subtitle "Bridge G1000 dongle", chip "Connected". Plug in the cable too: subtitle "Bridge G1000 dongle and cable".
   The Glorious Model D appears as "Wired Gaming Mouse" (or whatever Windows calls it), subtitle with its maker and `USB 258A:0033`. A HUGE, if plugged in, appears as "HUGE".
   Check the log has nothing about writing to the mouse yet (it must not write at start-up).
2. **IST Pro page, read only.** Open the IST Pro, then "Settings". The photo shows at the top with rounded corners. The three sliders show 500 / 1000 / 1500 (or what is saved).
   The status box says "Reachable by dongle. Nothing is written until you change a stage."
3. **Mouse Assistant guard.** Start Mouse Assistant. Reopen the page: an amber status says Perch will not write. Move a slider: it saves but says "Saved, but not sent". Quit Mouse Assistant.
4. **Change one stage.** Drag Stage 2 to 1100 and let go. About a second later the status goes to "Sending..." then "Sent 500 / 1100 / 1500 CPI at hh:mm. The mouse acknowledged every message (dongle)."
   Press the stage button on the mouse to reach stage 2 and check the pointer is faster. Check `config.json` now has `"deviceSettings": {"istPro": {"cpiStages": [500,1100,1500]}}` (and whatever else was there).
5. **Reliability (the dongle was about 40 percent reliable on the Mac).** Repeat step 4 ten times with different values. Note how many say "acknowledged" first time, how many say "on the second try", and how many say "Not confirmed". For every "Not confirmed" check whether the pointer speed really changed.
   If the mouse changed but Perch said "Not confirmed", the answer polling is too short or reading the wrong channel: send me the log lines. If it said "Confirmed" but nothing changed, tell me: the echo check is wrong.
6. **Send again.** Press "Send to the mouse": same sequence, same status. "Reset to 500 / 1000 / 1500" moves the sliders and sends.
7. **Cable.** Plug the IST Pro in by cable and repeat step 4. The status should name "cable" (and "dongle" too if the dongle is also plugged in: it may say "Not confirmed by the dongle" if the mouse is not paired to it at that moment, which is correct).
8. **Not reachable.** Unplug the dongle (and the cable), move a slider on the page that is still open: "Saved, but not sent: the mouse is not reachable right now". Plug it back in, press Send to the mouse.
9. **HUGE.** If you have one: the Settings page shows the photo, connection, and the note that its resolution is a switch on the mouse. Nothing is written.
10. **Other mice.** Open the Glorious Model D. Check the name, USB ID `258A:0033`, button count, and the notice about keystroke-style buttons. Rename it (type, click elsewhere): Home and the device sidebar title change.
    Unplug it: it stays on Home as "Not connected". "Hide this mouse" removes it from Home; "Other mice" (Your devices, under Manage) lists it under Hidden with "Show again".
11. **False positives.** Check Home for devices that are not mice (a keyboard or a webcam with a mouse part). Hide them. Tell me which they were so the filter can learn them.
12. **Config safety.** With the Mac's config file, check that after step 4 nothing else in `config.json` changed (diff it).
13. **Self test.** `Perch.exe --selftest-ui` should list the Devices pages as built.

## What to check on failure

* "Windows would not open the mouse's vendor channel (error N)": another program holds it, or Windows refuses. Error 5 is access denied, 32 a sharing violation.
* "Windows lists no vendor channel for it to talk through": the FF00 interfaces with 64-byte feature reports are not in the HID list. Run the app's diagnose output and compare with the spike.
* "Windows refused the write on every channel it tried": `HidD_SetFeature` returned false on every FF00/64 channel. The first message goes to the channel known to carry feature report 5 first, then the rest.

## Not done

* The active stage: the mouse cannot be asked which stage is in use and there is no known message to set it, so the page does not show it. The stage button on the mouse changes it.
* Firmware version: no message for it is known, so it is not shown.
* Report rate, button profiles on the mouse.
* ELECOM catalogue pins on a drawing of the mouse (the Mac's ControlLayout). Only the photo and the model picker are done.
* Looking a mouse up online and cropping or choosing your own photo (the Mac's set-up sheet). A mouse can be renamed, hidden, forgotten or (for ELECOM) assigned a catalogue model.


## Forgetting a mouse (the design pass)

"Forget" (on Other mice, and on a mouse's Settings page when it is not connected) acts at once and a toast offers Undo for ten seconds. Undo puts the mouse back in the registry exactly as it was: its details, its place in the order and whether it was hidden. Saving a Logitech device's settings to the device (Logitech page) still asks first, because it writes the device's own memory.
