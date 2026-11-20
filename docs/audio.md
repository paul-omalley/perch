# Audio: quick device switching and persistent mute (Mac)

Status: built and unit-tested against a fake system. **Not yet tried on real hardware**: the hand-test checklist at the end is for that. The design is `docs/superpowers/specs/2026-11-18-audio-design.md`.

## What it does

Perch does two jobs with audio, from the menu bar, and nothing else:

1. **Switch the default output and input device.** The menu bar panel has an **Output Device** and an **Input Device** page, opened like the Keep Awake page. The current default is shown chosen, with a check; click another device to make it the default (a toast says "Output: AirPods Pro").
2. **Keep a device muted.** Under the devices on each page is a **Mute** switch per device. A muted device stays muted (see the rule below).

Perch never sits in the audio path: no routing, no virtual driver, no effects, no per-app volume, no volume slider. It reads and writes the same CoreAudio properties the system's own Sound settings do.

The **Audio** page (Settings, Presenting, Audio, or Command-K and type "sound") holds the rest:

- **Show Output and Input in the menu bar** is the master switch. Off hides both pages and stops everything below. Nothing is unmuted when you turn it off; your choices are kept.
- **Keep muted devices muted** turns the persistent rule on and off. Off means a mute is applied when you ask for it, and not repeated if something unmutes the device.
- One section per connected device with **Show in menu**, **Mute output** and **Mute input** (a half the device does not have is not shown). Hide Zoom's virtual device here, for example.
- **Remembered**: devices that are not connected but are still hidden or muted, each with a button to forget it (with Undo).

The page reads the device list again when it opens, after every change, and every two seconds while it is open, so a plug or unplug shows up within a moment.

## The persistent rule

A mute is a rule about a device, not a one-off switch. A muted device is muted whenever it appears, becomes the default, or macOS or another app unmutes it. The main case: you mute the MacBook speakers, plug in headphones, then unplug them. macOS falls back to the speakers (and often unmutes them on the way), and Perch mutes them again.

How it works, in short:

- A device is named by its **UID**, never its numeric id, which changes between plugs and reboots. The config stores UIDs; Perch also remembers the last name it saw for each so a disconnected device is listed by name.
- Mute is per half: a headset has an output and an input, and each has its own mute (`audio.mutedOutputs` and `audio.mutedInputs`). Hiding is a third, separate list (`audio.hiddenDevices`).
- Perch listens for changes to the device list, the two defaults and each muted device's mute and volume. On a change a pure rule works out which listed, connected devices are not silent and writes only those.
- Perch ignores the echo of its own writes (for about 0.4 seconds, with one re-check after that window), and a change can cause at most four passes, so it cannot fight itself or the system in a loop.
- It does not fight you. Turn the master switch or **Keep muted devices muted** off, or untick a device's mute, and enforcement for it stops. Unticking a mute gives the device back (see below).
- If you untick a mute while the device is unplugged, Perch gives it back once, the next time it connects.

Nothing is stored at the defaults. The settings are `audio.enabled` (on), `audio.keepMuted` (on), and the three lists (empty); they are in the settings table, so `perch setting` and the config file can read and change them. Nothing is muted until you tick it.

## The volume fallback

Some devices (many HDMI and USB displays, for example) have a volume control but no mute switch. For those Perch saves the current volume, sets the volume to 0, and puts the saved volume back when you unmute. It only restores while the volume is still 0, so a volume you set yourself in the meantime is never overwritten. The Audio page says "Muting sets the volume to 0" under such a device, and the panel's Mute row has the same note as its help text.

## The limits

- **No mute control.** A device with neither a mute switch nor a volume control cannot be muted by anyone, so Perch does not pretend. Its Mute toggle on the Audio page is greyed out with "This device has no mute control", and the panel leaves out its Mute row. (If a device somehow already sits on the muted list, the toggle can still be switched off to clear it.)
- **A device that ignores the write.** Some devices advertise a mute or volume control, accept a write without an error, and then do nothing with it (the Elgato Wave XLR does this). Perch reads each mute and volume back after writing it, and again 50 milliseconds later for a device that is slow to apply it. A write that did not take counts as failed: the toast says "Could not change <device>", the device is not left on the muted list, and Perch remembers (until the device is unplugged or Perch quits) that its control is ignored. The Audio page then greys the toggle with "macOS can't mute this device: it ignores the change", and the panel leaves out its Mute row. A device that does not report its level cannot be checked, so its writes are trusted.
- **Multichannel devices.** Perch can only reach the left and right channels when a device has per-channel controls and nothing on its main element. On a device with more than two channels (some 5.1 or 7.1 USB and HDMI outputs) that would leave the other channels playing while the level read as muted, so such a device is shown as having no mute control instead. A device whose mute or volume sits on the main element silences every channel and is unaffected.
- **Hidden devices.** A hidden device is left out of the Output and Input pages, even when it is the current default. So that nothing is invisible, the page then starts with a greyed line: **Now: <device> (hidden)**. To switch away from a hidden default, pick another listed device on the page, or unhide it on the Audio page first.
- **A refused write.** If the system refuses a change, the toast and the Audio page say so ("Could not change <device>", with what to do). A mute that was refused stays on the list and is tried again when the device changes, as long as the master switch and **Keep muted devices muted** are on.
- **Disconnected devices** can only be hidden, kept on the muted list, or forgotten; there is nothing to write to. Their mute state is applied when they connect.
- **Mac only.** Windows follows later if wanted. The menu bar panel (Task 16, docs/material.md) draws both pages from the plain `AudioMenuModel`.
- **Alerts follow the output.** Switching the output also moves where alerts and sound effects play, when the device allows it (a Multi-Output aggregate, for one, refuses it). A refused alert write is logged and does not count as a failed switch.

## Hand tests (for Paul, on real hardware)

Nothing below has been run. Test with a spare output you do not mind silencing, and note that muting the built-in speakers while a video plays is the quickest way to see it work.

- [ ] **Switch output.** Open the menu bar panel, Output Device, click another device. The check moves, a toast says "Output: <name>", and System Settings, Sound agrees.
- [ ] **Switch input.** The same, from Input Device.
- [ ] **Persistent mute across an unplug.** Mute the MacBook speakers from the panel (or the Audio page). Plug in headphones and make them the output, then unplug them. macOS falls back to the speakers; confirm they are still muted.
- [ ] **Re-mute after the system unmutes.** With the speakers muted by Perch, unmute them in System Settings, Sound (or with the keyboard mute key). Within a moment Perch mutes them again. Then turn **Keep muted devices muted** off and repeat: this time they stay unmuted.
- [ ] **Unmute from Perch.** Turn the Mute row off in the panel. The device is audible again, at the volume it had before.
- [ ] **Unmute while unplugged.** Mute a headset, unplug it, untick its mute on the Audio page (it is in Remembered), plug it back in. It is unmuted once, and stays so.
- [ ] **Hide a device.** On the Audio page untick **Show in menu** for a device (Zoom's virtual device is a good one). It leaves both pages. Make it the current default in System Settings: the page shows "Now: <name> (hidden)".
- [ ] **A device that ignores the mute.** If you have one (the Elgato Wave XLR is one), try to mute its input from the Audio page: you get "Could not change", the toggle stays off and is then greyed with "macOS can't mute this device: it ignores the change", and the device is not on the muted list.
- [ ] **A device with no mute control.** Find one if you can (an HDMI or USB display speaker). If it has only a volume control, Muting sets the volume to 0 and the previous volume comes back on unmute. If it has neither, the toggle is greyed with "This device has no mute control".
- [ ] **Microphone mute.** Mute the built-in microphone from Input Device, open a call or Voice Memos, and confirm it records silence; then unmute.
- [ ] **Master switch.** Turn **Show Output and Input in the menu bar** off: both pages go, and a muted device is left as it is. Turn it on again: the rule resumes.
- [ ] **Forget.** Unplug a muted device, find it under Remembered, press its forget button, then use Undo in the toast. Forget it again and plug it in: it is unmuted.
- [ ] **Search.** Command-K, type "microphone", "sound" or "keep muted": the Audio page and its settings come up.

## Where the code is

- `Sources/RemapperCore/Audio/`: the plain types, the settings, the menu model, the pure enforcement rules and the controller (tested against a fake in `Tests/RemapperCoreTests/Audio*Tests.swift`).
- `Sources/TrackballRemapper/Audio/`: `CoreAudioHardware` (the only CoreAudio code), `UserDefaultsAudioStash` and `AudioRuntime`. The menu bar rows are drawn by the Material panel from `AudioMenuModel` (`MenuPanelModel`, docs/material.md).
- `Sources/TrackballRemapper/Settings/AudioPage.swift`: the Audio page.
- `docs/schemas/settings/audio.json`: the settings table entries. `perch` and the generated tables read these.
- `--selftest-audio` prints every device, the two defaults and each level, then quits. It is read-only.
