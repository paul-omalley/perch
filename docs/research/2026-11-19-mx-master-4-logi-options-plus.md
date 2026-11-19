# MX Master 4: what Logi Options+ knows, and what Perch needs

Date: 2026-11-19 (AEDT). Status: research only. Nothing in Perch was changed, nothing was committed, no HID device was opened and no Logitech agent or service was started, stopped or reconfigured. Everything under /Applications and ~/Library was read only; databases were copied to a scratch folder before they were opened.

This complements `2026-11-19-mx-master-4.md` (online lookups and Perch's own log). The headline is that Options+ left much more behind than expected: a complete device depot for the MX Master 4 (art, pin positions, defaults, haptic map) and a cache of the real HID++ replies from Paul's own mouse, including the full `0x1B04` control list.

Confidence labels used below:

* **FOUND IN OPTIONS+ DATA**: read from a file Options+ wrote or shipped (path given).
* **FROM PAUL'S UNIT**: decoded from cached HID++ replies of Paul's own mouse (a subset of the above).
* **CONFIRMED BY OPEN-SOURCE DOC**: Solaar or similar, URL given.
* **INFERRED**: my reading, not stated anywhere.

## 1. How the data was found, and what was not

### Sources that paid off

| Source | Path | What it holds |
|---|---|---|
| HID++ reply cache | `~/Library/Application Support/LogiOptionsPlus/devio_cache/B042_*.xml` (8 files, 13 Apr to 2 Sep 2026; 7 over a Bolt receiver on different USB ports and hubs, 1 over Bluetooth LE) | the literal request and reply bytes Options+ sent to Paul's MX Master 4: IRoot lookups of ~50 feature IDs, `0x0003` firmware and model, `0x0005` name and type, `0x1B04` all 9 controls, `0x19B0` capabilities, `0x19C0` capabilities, `0x2121` capabilities, `0x2201` DPI list and current DPI. All 8 files show the same firmware. `B034_*.xml` is the same for Paul's MX Master 3S, which makes a direct comparison possible |
| MX Master 4 device depot | `/Library/Application Support/Logi/LogiOptionsPlus/depots/888213/2334eaeb-eeeb-4249-abfd-67002f421230/` (same copy in build `881239`) | art, pin positions (`core_metadata.json`), defaults (`default_configurations.json`, `defaults_slot.json`), haptic event map (`haptic_config.json`), onboarding. Named by UUID; `manifest.json` says `modelId: 2b042`. The build catalogue `builds/888213.json` lists it as `2334eaeb-eeeb-4249-abfd-67002f421230.depot`, depending on the Photoshop and Premiere plugins and the `49a3cbfc..._strings` depot |
| Actions Ring depot | `.../depots/888213/88b73d28-24d8-47bd-84a2-c45cad5640d3/` | the Actions Ring as a virtual device (`modelId 10000000`, `radial-menu-virtual-device-10000000`), 8 slots `c408` to `c415` |
| MX Master 4 strings | `.../depots/888213/49a3cbfc-6157-4d84-b165-370086b0d455_strings/strings/en-US.yaml` | the UI words for haptics, button sensitivity, Actions Ring |
| Options+ settings | `~/Library/Application Support/LogiOptionsPlus/settings.db` (copied; one JSON blob in table `data`) | Paul's own MX Master 4 settings and button assignments, firmware version seen by the updater, connection history |
| Agent binary strings | `/Library/Application Support/Logitech.localized/LogiOptionsPlus/logioptionsplus_agent.app/Contents/MacOS/logioptionsplus_agent` (agent 2.9.994631), via `strings -n 5` | class names, HID++ function names, log formats for `0x2111`, `0x19B0`, `0x19C0`, `0x2121` |
| BLE pid map | `devio_cache/ble_pids.xml`, `paired.xml` | BLE product ID 45122 (`0xB042`) for the mouse |

All copied assets are in `docs/research/mx-master-4-assets/` with a README giving the source of each file.

### What was not findable

* **No decompilation.** The REA tools opened the agent, but no decompiler provider is configured on this Mac (Ghidra, Hopper, IDA and Kuna all unavailable, and the agent is a universal Mach-O). So function and byte layouts below come from cached replies, class and log strings, and Solaar, not from decompiled code. No decompiled snippets are quoted for that reason.
* **No logs.** `~/Library/Logs/xlog_logitech` is empty and there is no `~/Library/Logs/LogiOptionsPlus`. No HID++ traces.
* **Options+ never cached replies for `0x2111`, `0x1004`, `0x2150`, `0x1814/0x1815`, `0x19B0` fn1 or `0x00D1/0x1701`.** Their indexes are known, their data is not.
* **The cache probes a fixed list of ~50 features**, so it does not give the full 45-entry feature table (FeatureSet fn0 reports `0x2D` = 45 features plus IRoot; Solaar's dump lists features such as `0x2250`/`0x2251` that Options+ never asked about).
* **The haptic level numbers behind Subtle, Low, Medium and High** are not in any file. Only "Medium (Default)" = 60 is stated (agent log string "Defaulting to medium (60)").
* The renderer `app.asar` holds no device data (strings come from the depots).

## 2. Device identity

| Item | Value | Label / evidence |
|---|---|---|
| Marketing name | MX Master 4 | FROM PAUL'S UNIT: `0x0005` fn1 reply `4D58204D6173746572203400` ("MX Master 4"); name length 11 (fn0 `0B`) |
| Device type | 3 = mouse | FROM PAUL'S UNIT: `0x0005` fn2 reply `03` |
| HID++ protocol | 4.5 | FROM PAUL'S UNIT: IRoot fn1 reply `0405` |
| Feature count | 45 plus IRoot | FROM PAUL'S UNIT: FeatureSet fn0 reply `2D` |
| Model ID (`0x0003` v8 fn0) | `B042 0000 0000`, extended model `00` | FROM PAUL'S UNIT: reply `04 <unit id> 0002 B04200000000 00 01 00` (4 entities, transport bitmap `0x0002`). The unit ID is recorded there; not copied here |
| Options+ model ID / slot prefix | `2b042`, `mx-master-4-2b042` | FOUND IN OPTIONS+ DATA: depot `manifest.json`, `settings.db` `slot_prefixes_ever_seen`. The leading `2` is Options+'s own prefix (the 3S is `2b034`) |
| Colour variants | `2b042_ext1` to `2b042_ext7`, each with its own art | FOUND IN OPTIONS+ DATA: `manifest.json` |
| Bolt wireless PID | `0xB042` | FROM PAUL'S UNIT: cache file names `B042_*` with a USB Receiver path; CONFIRMED BY OPEN-SOURCE DOC ([Solaar #2964](https://github.com/pwr-Solaar/Solaar/issues/2964)) |
| Bluetooth LE product ID | `0xB042` (45122) | FOUND IN OPTIONS+ DATA: `ble_pids.xml`; `paired.xml` has `pid="B042" name="MX Master 4"` |
| Receiver | Bolt, USB `046D:C548` | FOUND IN OPTIONS+ DATA: `DeviceCompatibility.json` lists `c548` rules; cache paths are `USB Receiver@.../IOUSBHostInterface@2` (HID++ is on USB interface 2) |
| USB vendor | `0x046D` | standard |
| Active firmware | **RBM 27.03, build 0019** ("27.3.19") | FROM PAUL'S UNIT: `0x0003` fn1 entity 2 `00 52424D 27 03 0019 05 B042 ...` (active flag set), cache key `fw="01RBM27030019..."`; `settings.db` updater record `fwVersion: 27.3.19` |
| Other firmware entities | entity 0 bootloader (type 1, prefix "LD", 04.00); entity 1 RBM 27.02 build 0017 (type 0, not active; probably the other bank or the radio image, INFERRED); entity 3 hardware (type 2, "HW", rev 0) | FROM PAUL'S UNIT |
| DFU method | `DeviceFeatureD1` | FOUND IN OPTIONS+ DATA: `settings.db` `last_dfu_helper` (the 3S is `D0`) |
| Serial number | recorded (12 characters, `0x0003` fn2) in `devio_cache`, `settings.db`, `flow/devices`; deliberately not copied | |
| First connected to this Mac | over BLE, 2026-04-13 (Unix 1776074157) | FOUND IN OPTIONS+ DATA: `ever_connected_devices` |
| MX Master 4 for Business | WPID `0xB048` | CONFIRMED BY OPEN-SOURCE DOC ([Solaar #3264](https://github.com/pwr-Solaar/Solaar/issues/3264)); not in Options+ data here |

### HID++ feature table seen on Paul's unit (index, version)

FROM PAUL'S UNIT, IRoot fn0 replies over the Bolt link (identical over BLE except `0x1D4B`, which is absent on BLE):

| Feature | Index | Ver | | Feature | Index | Ver |
|---|---|---|---|---|---|---|
| `0x0001` FeatureSet | 01 | 2 | | `0x19B0` Haptic | 0B | 0 |
| `0x0003` FW info | 02 | 8 | | `0x19C0` Force sensing button | 0C | 0 |
| `0x0005` Name and type | 03 | 5 | | `0x1B04` Reprog controls v4 | 0D | 6 |
| `0x1D4B` Wireless status | 04 | 0 | | `0x1814` Change host | 0E | 2 |
| `0x0020` Config change | 05 | 1 | | `0x1815` Hosts info | 0F | 2 |
| `0x0021` Unique random ID | 06 | 1 | | `0x2111` SmartShift with tunable torque | 11 | 0 |
| `0x1004` Unified battery | 09 | 5 | | `0x2121` Hi-res wheel | 12 | 1 |
| `0x1701` (unknown) | 0A | 0 | | `0x2150` Thumb wheel | 13 | 0 |
| `0x00D1` (DFU, INFERRED from "DeviceFeatureD1") | 16 | 0 | | `0x2201` Adjustable DPI | 14 | 2 |

Absent (index 0): `0x00C3`, `0x1000`, `0x1001`, `0x1300`, `0x1981`, `0x1982`, `0x1983`, `0x1990`, `0x1A00`, `0x1B06`, `0x1F20`, **`0x2110`**, `0x2130`, `0x2205`, `0x2230`, `0x2400`, `0x40A0`, `0x40A2`, `0x40A3`, `0x4220`, `0x4303`, `0x4521`, `0x4531`, `0x4540`, `0x4600`, `0x6501`, `0x8010`, `0x8020`, `0x8040`, **`0x8100`**, `0x8110`.

Paul's MX Master 3S for comparison (`B034_*.xml`): it has **`0x2110`** (index 0E) and **no `0x2111`**, no `0x19B0`, no `0x19C0`, `0x1B04` v5 (8 controls), `0x1004` v3, `0x0003` v4, `0x00C3` present. So Perch's existing 0x2110 SmartShift code is right for the 3S and simply not applicable to the 4.

## 3. Physical controls

From `0x1B04` fn1 replies (FROM PAUL'S UNIT), decoded as `cid, tid, flags1, pos, group, gmask, flags2` with Solaar's flag bits (mse 0x01, reprog 0x10, divert 0x20, persist 0x40, virtual 0x80; flags2: rawXY 0x01, forceRawXY 0x02, analytics 0x04) ([Solaar hidpp20.py](https://github.com/pwr-Solaar/Solaar/blob/master/lib/logitech_receiver/hidpp20.py)). Names and default actions FOUND IN OPTIONS+ DATA (`core_metadata.json` slot names, `default_configurations.json` `SPECIAL_KEYS_1B04`). The Options+ slot ID uses the CID in decimal (`c195` = `0xC3`).

| Control (Options+ slot name) | CID | HID++ task | Flags | Divertable | Raw XY | Options+ default | Pin (x, y %, side view) | MX Master 3S (Paul's unit) |
|---|---|---|---|---|---|---|---|---|
| Left button | `0x50` | `0x38` | mse, group 1, gmask 0, analytics | no | no | left click | not pinned | same, but gmask `0x01` |
| Right button | `0x51` | `0x39` | mse, group 1, gmask 0, analytics | no | no | right click | not pinned | same, gmask `0x01` |
| Middle button (`SLOT_NAME_MIDDLE_BUTTON`, `WHEEL_BUTTON`) | `0x52` | `0x3A` | `0x31` mse+reprog+divert, group 2, gmask `0x03`, rawXY+analytics | yes | yes | MB3 (middle click), card task 58 | 75.5, 19 | same (pin 71, 15) |
| Back (`SLOT_NAME_BACK_BUTTON`) | `0x53` | `0x3C` | as above | yes | yes | macOS back gesture, card task 59 | 47.3, 60 | same (pin 45, 60 in the depot; Perch uses 41, 53.5) |
| Forward (`SLOT_NAME_FORWARD_BUTTON`) | `0x56` | `0x3E` | as above | yes | yes | macOS forward gesture, card task 61 | 42.5, 47 | same (35, 43) |
| Gesture button (`SLOT_NAME_GESTURE_BUTTON`, `THUMB_BUTTON`) | `0xC3` | **`0x9C`** | as above | yes | yes | gesture button, card task 156 with nested modes (window navigation, app navigation, media, pan, zoom/rotate, custom); directions up/down/left/right/click | 38.6, 36.1 | 3S task is **`0xA9`**; pin 8, 58 (the thumb rest is drawn very differently) |
| Top button (`SLOT_NAME_MODESHIFT_BUTTON`, `TOP_BUTTON`) | `0xC4` | `0x9D` | as above | yes | yes | "Mode shift" (toggle ratchet/free spin), card task 157 | 80.5, 39.5 | same (81, 34) |
| **Haptic Sense Panel** (`ASSIGNMENT_NAME_SHOW_RADIAL_MENU`) | **`0x1A0`** | `0x109` | as above | yes | yes | **Show Actions Ring** (`SHOW_RADIAL_MENU`, card task 160) | 30.4, 48.9 | not on the 3S |
| Virtual gesture button | `0xD7` | `0xB4` | `0xA0` divert+virtual, group 3, gmask 0, rawXY+forceRawXY | yes | forced | none (not shown in Options+) | none | same |
| Thumb wheel (`SLOT_NAME_THUMBWHEEL`) | not a CID; feature `0x2150` | | | via `0x2150` | | horizontal scroll (card task 405); per-app: Photoshop brush size, Word and PowerPoint zoom, Chrome and Safari tab navigation, Teams/Zoom volume, Premiere and Final Cut timeline scroll | 56.5, 56.4 | same feature (55, 51.5) |
| Main wheel and ratchet | `0x2121`, `0x2111` | | | | | see section 4 | settings pin 74, 19.5 | 3S: `0x2121` + `0x2110` |
| Easy-Switch button and 3 LEDs (underside) | not in `0x1B04` | | | no | | channel 1 to 3 plus host-change button | back view: 22/65.9, 25.8/64.6, 29.9/65.9; button 25.1/72.7 | same idea |
| Button press sensitivity (of the panel) | `0x19C0` | | | | | Light, Medium, Hard, Firm | 30.4, 48.9 (point/scroll/press view) | not on the 3S |

Notes:

* **The haptic panel press is a normal divertable control (`0x1A0`) with raw XY**, the same flags as the gesture button. So holding it and moving the mouse can be read as raw XY exactly like the gesture button. That is how a Perch Actions Ring can track the pointer without moving it. (FROM PAUL'S UNIT; INFERRED use.)
* None of the controls is persistently divertable (`0x40` not set), on either mouse. Diversion is lost on reconnect, so Perch's existing re-apply on `0x1D4B` matters. (FROM PAUL'S UNIT.)
* `LogitechControls.dpiChange = 0xD7` in Perch is misnamed: on both mice `0xD7` is a virtual control with task `0xB4`, forced raw XY, no physical button. (FROM PAUL'S UNIT.)
* **Paul's own Options+ assignments** (`settings.db`, profile `420fd454...`, slot prefix `mx-master-4-2b042`), useful for migration and for what he expects: gesture button `c195` = Spotlight effects (magnifier plus vignette); **haptic panel `c416` = gesture button** (window navigation, app navigation and so on, not the Actions Ring); top button `c196` = mode shift; back `c83` = screen capture (window to clipboard); forward `c86` = keyboard shortcut Ctrl+Opt+Shift+Cmd+R; middle `c82` = middle click; thumb wheel = horizontal scroll.

## 4. Settings Options+ exposes

| Setting | HID++ | What Options+ data says | Label |
|---|---|---|---|
| Pointer speed / DPI | `0x2201` v2, index 14 | fn1 sensor 0 reply `0000C8 E032 1F40 0000`: 200 to 8000 in steps of 50 (157 values). fn2 reply `00 03E8 03E8`: current 1000, default 1000. Options+ stores pointer speed as a 0 to 1 value plus `dpiLevel` (Paul: 0.6, level 1); default 0.0, `high_resolution_sensor_active: false` | FROM PAUL'S UNIT; FOUND IN OPTIONS+ DATA (`default_configurations.json` `POINTER_SPEED`) |
| SmartShift (ratchet / free spin, sensitivity, torque) | **`0x2111` v0, index 0x11** ("SmartShiftWithTunableTorque"); `0x2110` absent | Agent classes `devio::Feature2111SmartShiftWithTunableTorque` and `IFeature211XSmartShiftBase`; capability log "has_tunable_torque, auto_disangage_default, default_tunable_torque, max_force"; set log "mode, sensitivity, enabled" and "mode, disengage_speed, scroll_force". Options+ settings: `smartshift: {mode: FREESPIN or RATCHET, sensitivity, scrollForce, isScrollForceEnabled}` (Paul: free spin, sensitivity 57, scroll force 75, enabled). Byte layout from Solaar: fn0 capabilities, fn1 read `[mode (1 free, 2 ratchet), auto-disengage, torque]`, fn2 write the same; write the mode with each change | names FOUND IN OPTIONS+ DATA; layout CONFIRMED BY OPEN-SOURCE DOC ([Solaar settings_templates.py](https://github.com/pwr-Solaar/Solaar/blob/master/lib/logitech_receiver/settings_templates.py), `ScrollRatchetEnhanced`/`SmartShiftEnhanced`); mapping of Options+ "sensitivity" to auto-disengage and "scroll force" to torque INFERRED |
| Mode shift button | `0xC4` diverted | Options+ toggles ratchet/free spin on the host when `c196` is pressed (`/devices/wheel_mode_shift`, `mode_shift_reset_info`) | FOUND IN OPTIONS+ DATA |
| Scroll direction, smooth scrolling, speed | `0x2121` v1, index 0x12 | fn0 reply `0F 1C 18 18`: multiplier 15, flags `0x1C` (has invert, has ratchet switch; bit 4 INFERRED as analytics), 24 ratchets per turn, 24 mm wheel. Agent log "GetWheelMode diverted, high_resolution, inverted, priority, rate, analytics". Options+ settings: `dir NATURAL/STANDARD`, `isSmooth`, `speed` (Paul: natural, smooth, 0.1) | FROM PAUL'S UNIT; FOUND IN OPTIONS+ DATA; capability byte meaning CONFIRMED BY OPEN-SOURCE DOC (Solaar `HiResScroll`) |
| Thumb wheel | `0x2150` v0, index 0x13 | `THUMB_WHEEL_2150_SETTINGS` generated; settings `dir`, `isSmooth`, `speed` (Paul: standard, smooth, 0.3). No cached replies | FOUND IN OPTIONS+ DATA |
| Haptic feedback | `0x19B0` v0, index 0x0B | Functions named in the agent: `getCapabilities`, `getHapticConfig`, `setHapticConfig`, `getHapticInfo`, `playHapticWaveForm`, `stopHapticWaveForm`, `getPlayingWaveForm` (seven, so fn0 to fn6; the order is INFERRED from Solaar's fn0 caps, fn1 read, fn2 write, fn4 play). fn0 reply on Paul's unit: `00 01 00 3C 08 00 7F FF`. Bytes 4 to 7 as a big-endian mask `0x08007FFF` = waveforms 0 to 14 plus 27, which is exactly the depot's table (below). Bytes 0 to 3 unknown. Settings: `isGlobalHapticsEnabled`, `hapticFeedbackLevel` (0 to 100, default 60, Paul 25), `isPowerSaveEnabled` (battery saving: off below 10 %), per-source switches. UI levels Subtle, Low, Medium (Default), High; the agent knows `THREE_LEVELS`/`FOUR_LEVELS` formats (`HapticFeedbackLevelFormat`). Breathing-exercise support (`has_breathing_exercise_capability`) exists for devices that have it | FROM PAUL'S UNIT; FOUND IN OPTIONS+ DATA (`haptic_config.json`, `default_configurations.json`, `en-US.yaml`, agent strings) |
| Haptic waveforms | `0x19B0` play | `sharp_state_change 0, damp_state_change 1, sharp_collision 2, damp_collision 3, subtle_collision 4, happy_alert 5, angry_alert 6, completed 7, square 8, wave 9, firework 10, mad 11, knock 12, jingle 13, ringing 14, whisper_collision 27` | FOUND IN OPTIONS+ DATA (`haptic_config.json`); matches Solaar |
| Which events trigger haptics | host side | Actions Ring: hover on action = 4 (subtle collision), slider endpoint = 4, action run = 1 (damp state change). Gestures: desktop left/right, Mission Control, App Exposé, screen capture = 0 (sharp state change); emoji, switch application = 3 (damp collision). Switch screens (pointer crosses displays): 3, off by default. Plugin event sources allowed. Smart Actions can add a haptic step | FOUND IN OPTIONS+ DATA (`haptic_config.json`, `en-US.yaml`) |
| Button press sensitivity (panel force) | `0x19C0` v0, index 0x0C | Functions: `getCapabilities`, `getButtonCapabilities`, `getButtonConfig`, `setButtonconfig`, `resetButtonConfig`, `getLayerConfig`, `setLayerConfig`. fn0 reply `01` (one force button). fn1 (button 0) reply `00 01 15C8 1CF8 116D` (meaning of the three 16-bit values unknown; plausibly min, max and default force, INFERRED, not consistent with a simple min below max reading). Options+ stores `buttonsForceSensingSettings: [{currentForce}]` as a percentage (Paul 50) and shows Light, Medium, Hard, Firm; "Light press could cause accidental clicks" | FROM PAUL'S UNIT; FOUND IN OPTIONS+ DATA |
| Battery | `0x1004` v5, index 9 | not cached. Options+ warns at battery level thresholds (`battery_notify`), last warning at 60 % | FOUND IN OPTIONS+ DATA (index only) |
| Easy-Switch / host info | `0x1814` v2 / `0x1815` v2 | three channels; Options+ can name hosts and set the OS (`easy_switch` capabilities canGetName, canSetName, canSetOs). Easy Switch can also be put on the Actions Ring | FOUND IN OPTIONS+ DATA |
| Backlight | none | no backlight feature | FROM PAUL'S UNIT (`0x1981`/`0x1982`/`0x1983`/`0x1990` absent) |
| Onboard profiles / gaming | none | `0x8100` absent, so `runOnMouse` does not apply | FROM PAUL'S UNIT |
| Actions Ring | software | A virtual device (`modelId 10000000`) with 8 slots `c408` to `c415`; defaults Cut, Copy, Paste, Forward, Back, Undo, Redo, Folder. Per-app rings exist. Opened by the panel by default | FOUND IN OPTIONS+ DATA (`actions_ring_depot_88b73d28/defaults_slot.json`) |
| Per-app profiles | software | one global profile plus per-app defaults (`defaults_slot.json`) | FOUND IN OPTIONS+ DATA |
| Logi Flow | software | the mouse has a Flow record (`flow/devices/176194_*.xml`; 176194 = `0x2B042`): 3 channels, copy/paste and drag/drop on, ctrl-key edge off | FOUND IN OPTIONS+ DATA |
| Copy settings from a 3S | software | Options+ offers to copy MX Master 3/3S assignments, Smart Actions, pointer and scroll settings to a new MX Master 4 | FOUND IN OPTIONS+ DATA (`en-US.yaml`) |

## 5. Mapping to Perch

Perch structures referred to: `DeviceKind` (`Sources/RemapperCore/Profiles.swift`), `DeviceLayout` and `.logi(cid, name, number, x:, y:)` (`Sources/TrackballRemapper/Settings/ControlLayout.swift`), `VendorArt.image(named:)` (loads `<name>.png` from the bundle, `MouseDiagram.swift`), `LogitechControls`, `LogitechService` discovery and `readStatus`, `LogitechDeviceStatus`, `HapticPatternGrid`.

| Capability | What Perch needs | Component to extend | Effort | Risk |
|---|---|---|---|---|
| Recognise the mouse | `DeviceKind.mxMaster4`; match `0x0003` model ID `B042` (and `B048`), then name "mx master 4" before "mx master 3s"; never the receiver PID | `DeviceKind.from(logitechName:)` plus a new `from(logitechModelID:)`, `LogitechService.discover` | S | Low |
| Art | Copy `docs/research/mx-master-4-assets/MX-Master-4.png` to `Resources/VendorArt/` and the two Windows `Assets/VendorArt/` folders; add a line to `VendorArt/README.txt`. Same recipe as the 3S (side view converted from the depot `side_core.webp`, which gives a byte-identical 3S file). The MX4 image is 656 x 1024 while `core_metadata.json` says the origin is 636 x 1024; markers are percentages, so check the pins visually and nudge if needed | `Resources/VendorArt`, `imageName: "MX-Master-4"` | S | Low |
| Button layout and pins | `DeviceLayout.mxMaster4`: `.logi(0x52, "Middle button (wheel click)", "1", x: 75.5, y: 19)`, `.logi(0xC4, "Top button (SmartShift)", "2", x: 80.5, y: 39.5)`, `.logi(0x56, "Forward", "3", x: 42.5, y: 47)`, `.logi(0x53, "Back", "4", x: 47.3, y: 60)`, `.logi(0xC3, "Gesture button (thumb)", "5", x: 38.6, y: 36.1)`, `.logi(0x1A0, "Haptic Sense Panel", "6", x: 30.4, y: 48.9)`, thumb wheel left/right at about 56.5, 56.4 with called-out pins like the 3S. Add `LogitechControls.hapticPanel = 0x1A0`, rename `dpiChange` (0xD7) to `virtualGesture` | `ControlLayout.swift`, `LogitechControls`, Windows `LogitechControls.cs` | S | Low |
| Diversion and gestures | Already generic: `0x1B04` divert with raw XY works for all six divertable controls including `0x1A0`. Fix the double discovery on the two Bolt interfaces first (see the earlier report) | `AppDelegate.controlsToTakeOver`, `LogitechService` | S (plus the dedupe) | Medium until dedupe lands |
| SmartShift | New `0x2111` wrapper: fn0 capabilities (tunable torque, defaults, max force), fn1 read, fn2 write `[mode, auto-disengage, torque]`; UI rows: Ratchet / Free spin, SmartShift sensitivity, Scroll force (torque) with an enable switch. Fall back to `0x2110` on the 3S | `LogitechService.readStatus` and setters, `LogitechDeviceStatus.hasSmartShift`, Devices page rows, Windows `Features.cs` | M | Low (read back after write, as the code already does) |
| Mode shift button | Action "Toggle ratchet" that writes `0x2111` (or `0x2110`) mode; default binding for `0xC4` | Action catalogue | S | Low |
| Haptics | Reuse `0x19B0` level and play. Read fn0 caps and filter `HapticPatternGrid` to the mask (`0x08007FFF`: 0 to 14 and 27); add 27 "Whisper collision". Snap the level slider to four named levels (needs the values, section 6). Add a battery-saver switch only if a device setting exists for it (it may be host side) | `HapticPatternGrid`, `HapticPattern.all`, Devices page | S | Low |
| Haptic events like Options+ | Switches for "Actions Ring" (hover 4, run 1), "Gestures" (desktop switch, Mission Control 0; app switch 3) and "Switch screens" (3, off by default) on top of `HapticRules` | `HapticRules`, gesture engine, display-crossing detector (new) | M | Low |
| Panel press sensitivity | New `0x19C0` wrapper (fn0 count, fn1 button caps, fn2 read, fn3 write, fn4 reset, fn5/fn6 layers; order INFERRED from the agent's function list). UI: Light / Medium / Hard / Firm | `LogitechService`, Devices page | M | Medium: writes force config; the value encoding is not known yet (section 6) |
| Actions Ring | New `ring` action, 8 slots by default (Options+ defaults Cut, Copy, Paste, Forward, Back, Undo, Redo, Folder), overlay at the pointer, raw XY from `0x1A0` picks a slot, waveform 4 on hover change, 1 on run. Option to start with Paul's actual choice (panel as a gesture button) | new overlay, action model in `RemapperCore`, Windows WPF overlay | L | Medium (overlay focus, interplay with gesture mode) |
| Easy-Switch | Read `0x1814`/`0x1815` for current host and host names; optional switch action | `LogitechService`, Devices page | S to M | Low for read, medium for switching |
| Battery | `0x1004` v5 already supported | none | none | none |
| Migration | Map the generic `logi-mx-master-4` record to `.mxMaster4`; optionally import Paul's Options+ choices listed in section 3 as a starting profile | migration code from the earlier report, 4.6 | S | Low |
| Gaming-mouse heuristics | Test for `0x8100` rather than `usesStandardButtons` (the MX4 has no `0x8100`) | Devices page, Options+ banner logic | S | Low |

## 6. What still needs the real mouse

What is still unknown:

1. `0x2111` fn0 and fn1 replies: whether torque is tunable on this unit, default and maximum force, and the current mode, auto-disengage and torque bytes. Needed to map Options+'s "sensitivity" and "scroll force" onto bytes.
2. `0x19B0` fn1 reply (enabled, level and the level-format bits) and the four level values behind Subtle, Low, Medium and High (set each level in Options+ once and read fn1, or read the format flag and derive them).
3. Meaning of `0x19B0` fn0 bytes 0 to 3 (`00 01 00 3C`).
4. `0x19C0` fn1 to fn2 semantics: what `0001 15C8 1CF8 116D` means, the current force value, and the force values for Light, Medium, Hard and Firm.
5. `0x1B04` fn2 (getCidReporting) for each CID, to see whether anything is left diverted.
6. `0x2150` fn0 (thumb wheel capabilities), `0x1004` fn0/fn1, `0x1814`/`0x1815` (host count and names), `0x1D4B`.
7. The full feature table (all 45 entries, through FeatureSet fn1), to catch features Options+ never asks about, plus the meaning of `0x1701` and `0x00D1`.
8. Whether `0x0003` fn0 over BLE differs from Bolt (transport bitmap).

Read-only dump, to run inside Perch's existing `LogitechService` connection (so there is no second HID++ client). Every call is a getter. Notation: `[index, function<<4 | swid, params]`, long report `0x11`, device index from discovery, swid any of Perch's 1 to 15.

```text
IRoot      0x00: fn0 GetFeature(featureID) for every ID below; fn1 GetProtocolVersion
FeatureSet 0x01: fn0 GetCount; fn1 GetFeatureID(i) for i = 1..count  (lists ID, type, version)
0x0003     0x02: fn0 GetDeviceInfo; fn1 GetFwInfo(entity 0..count-1)   (skip fn2: serial)
0x0005     0x03: fn0 GetNameLength; fn1 GetName(offset); fn2 GetType
0x1B04     0x0D: fn0 GetCount; fn1 GetCtrlIdInfo(i); fn2 GetCidReporting(cid) for each CID
0x19B0     0x0B: fn0 getCapabilities; fn1 getHapticConfig; fn3 (getHapticInfo, INFERRED); fn6 (getPlayingWaveForm, INFERRED)
0x19C0     0x0C: fn0 getCapabilities; fn1 getButtonCapabilities(0); fn2 getButtonConfig(0); fn5 getLayerConfig (INFERRED index)
0x2111     0x11: fn0 GetCapabilities; fn1 GetRatchetControlMode
0x2121     0x12: fn0 GetWheelCapability; fn1 GetWheelMode; fn2 GetRatchetSwitchState
0x2150     0x13: fn0 GetInfo; fn1 GetStatus; fn2 GetReporting
0x2201     0x14: fn0 GetSensorCount; fn1 GetSensorDpiList(0); fn2 GetSensorDpi(0)
0x1004     0x09: fn0 GetCapabilities; fn1 GetStatus
0x1814     0x0E: fn0 GetHostInfo
0x1815     0x0F: fn0 GetHostInfo; fn1 GetHostDescriptor(host) for each host; fn3 GetHostFriendlyName(host, 0)
0x1D4B     0x04: (events only; just log them)
```

Do **not** call `0x19B0` fn2/fn4/fn5, `0x19C0` fn3/fn4/fn6, `0x2111` fn2, `0x2121` fn2 set variants, `0x1814` fn1 or `0x1B04` fn3 in the dump: those are writes. The indexes above are Paul's unit's; the dump should look them up with IRoot rather than trust this table. The existing `HIDPP_STATE=1` mode of `--hidpp-probe` must not be used (it calls `0x19B0` fn2 and fn4 and `0x19C0` fn3, as the earlier report says).

The optional "set each level once" checks for haptic levels and press sensitivity need Options+ running, which is against the current rule that its agents stay off. Reading the fn1 values after Perch itself writes each level is the alternative, and that is a write, so it needs Paul's go-ahead.

## 7. Recommended build plan

1. **Read-only dump in `LogitechService`** (section 6 list), logged once per discovered device. Test: plug in the MX Master 4, relaunch Perch once, confirm the log has the feature table and the `0x1B04` list matches section 3 exactly. Record the replies as fixtures.
2. **Bolt interface de-duplication** (one `Dev` per receiver slot). Test: one "found on Bolt receiver" line per mouse; unit test with two fake interfaces for one receiver.
3. **`.mxMaster4` kind, layout, art and `LogitechControls` additions** (Mac and Windows), keyed by model ID `B042`/`B048` then name. Test: kind resolution unit tests (B042, B048, the name, 3S not matching); the Devices page shows the photo with six pins in the right places; bind `0x1A0` to a test action and press the panel.
4. **Migration of the generic record** (settings, photo kept, one Undo). Test: fixture with the current `logi-mx-master-4` record.
5. **`0x2111` SmartShift** wrapper and UI (ratchet/free spin, sensitivity, torque), plus a "Toggle ratchet" action bound to `0xC4`. Test: parse fixtures from step 1; on the mouse, change each setting and confirm by read-back and by feel.
6. **Haptics polish**: capability filter, waveform 27, level snapping, `& 0x01` for "enabled". Test: the grid shows 16 patterns on the MX4 and nothing on the 3S.
7. **`0x19C0` press sensitivity** once step 1 explains the values. Test: read-back plus feel; Reset restores the default.
8. **Actions Ring** (overlay, 8 slots, raw XY selection, hover and run haptics), first on the MX4 panel, then on any control. Test: slot selection and haptic calls on a fake clock with no UI; then on the mouse.
9. **Haptic event switches** (gestures, switch screens) and **Easy-Switch read-out**. Test: each switch on and off, display crossing triggers once per crossing.

Steps 1 and 2 need one relaunch of Perch with the mouse plugged in. Everything after step 3 can be built against the step 1 fixtures before the mouse is back.
