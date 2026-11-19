# MX Master 4: reverse-engineering Logi Options+ for the missing HID++ details

Date: 2026-11-19 (AEDT). Status: static research only. No HID device was opened, no Logitech agent or service was started, stopped or reconfigured, nothing was installed, nothing in Perch was changed and nothing was committed. Every binary and data file was copied into a scratch folder first and the copy was analysed; `/Applications` and `~/Library` were only read.

This picks up the "What still needs the real mouse" list in `2026-11-19-mx-master-4-logi-options-plus.md`. Most of that list is now answered from the agent binary itself, because the arm64 slice of `logioptionsplus_agent` (2.9.994631) ships with its full local symbol table: every HID++ wrapper (`devio::Feature2111SmartShiftWithTunableTorque`, `devio::Feature19B0HapticFeedback`, `devio::Feature19C0ForceSensingButton` and so on) is named, so the request and reply byte handling could be read straight out of the disassembly.

## Labels and evidence IDs

* **FOUND IN OPTIONS+**: read from the agent disassembly, an embedded protobuf schema or an Options+ data file. The evidence ID is the function symbol and its arm64 address in `logioptionsplus_agent` (for example `Feature2111::GetCapabilities @0x1003e4b34`), or the file path.
* **FROM PAUL'S UNIT**: a cached HID++ reply from Paul's own mouse in `devio_cache/B042_*.xml`.
* **CONFIRMED BY OPEN SOURCE**: matches Solaar (`lib/logitech_receiver/hidpp20.py`, `settings_templates.py`, <https://github.com/pwr-Solaar/Solaar>).
* **INFERRED**: my reading, not stated anywhere.

Notation: `fnN` is the HID++ 2.0 function number (byte 3 of the report is `fn << 4 | swid`). "Params" are the bytes after the function byte; "reply" is the payload after the function byte. Multi-byte values are big-endian on the wire unless stated. Feature indexes on Paul's unit (from the earlier report): `0x19B0` = 0x0B, `0x19C0` = 0x0C, `0x1B04` = 0x0D, `0x1814` = 0x0E, `0x1815` = 0x0F, `0x2111` = 0x11, `0x2121` = 0x12, `0x2150` = 0x13, `0x2201` = 0x14, `0x1004` = 0x09. Perch must still look them up through IRoot.

How the calls were read: each synchronous wrapper calls the transport through its vtable with `w1` = function number, a params vector and a reply vector, then range-checks the reply length and copies bytes out. The asynchronous wrappers (`0x19B0`, `0x19C0`, `0x1B04` set) build the params vector inline and decode the reply in a `then_impl<...>` continuation; those continuations were matched by symbol name.

## A big extra find: `devices.json`

`/Library/Application Support/Logi/LogiOptionsPlus/devices.json` (read only; the MX Master 4 entry, `modelId 2b042`, was copied to the scratch folder) holds the device capability record that the agent loads into `logi.protocol.devices.Capabilities`. It answers the two "UI label to number" questions outright. **FOUND IN OPTIONS+** (`devices.json`, entry `modelId: "2b042"`):

```json
"hapticCapabilities": {
  "defaultHapticFeedbackLevel": 60, "hapticLevelsFormat": "AllLevels", "powerSaveCapability": true,
  "supportedLevels": [ {"levelName": "Subtle", "value": 25}, {"levelName": "Low", "value": 45},
                       {"levelName": "Medium", "value": 60}, {"levelName": "High", "value": 100} ] },
"forceSensingCapabilities": { "buttonForceSensingCapabilities": [
  {"buttonIndex": 0, "minForce": 0, "defaultForce": 50, "highForce": 60, "maxForce": 100} ] },
"forceSensingSettingsOverride": { "buttonsForceSensingSettings": [ {"buttonIndex": 0, "currentForce": 50} ] },
"hapticSettingsOverride": { "hapticFeedbackLevel": 60, "isGlobalHapticsEnabled": true, "isPowerSaveEnabled": false },
"mouseScrollWheelOverride": { "dir": "STANDARD", "isSmooth": false, "speed": 0,
  "smartshift": { "is_enabled": true, "is_scroll_force_enabled": true, "mode": "RATCHET",
                  "scroll_force": 75, "sensitivity": 83 } },
"mouseThumbWheelOverride": { "dir": "STANDARD", "isSmooth": true, "speed": 0 },
"specialKeys": { "programmable": [82, 83, 86, 195, 196, 416] },
"thumbWheelAdapterOverride": { "osxAdapterCardId": "card_global_presets_osx_horizontal_scroll" }
```

The renderer confirms the haptic list is used as is: `app.asar` builds `{SUBTLE, LOW, MEDIUM, HIGH}` by upper-casing each `levelName` from the device's supported levels and reading `value` (copied `app.asar`, function `_0x1961e9`, offset 13968164). **So Paul's haptic 25 is "Subtle"** and his button sensitivity 50 is "Medium".

## 1. SmartShift with tunable torque (`0x2111`)

### Byte layout

| fn | Name in Options+ | Params | Reply | Evidence |
|---|---|---|---|---|
| 0 | `GetCapabilities(bool*, Byte*, Byte*, Byte*, Byte*)` | none | `[0]` bit 0 = `has_tunable_torque`; `[1]` = `auto_disengage_default`; `[2]` = `default_tunable_torque`; `[3]` = `max_force`; `[4]` = a fifth byte (Options+ passes a null pointer for it and never uses it). Reply must be at least 4 bytes | FOUND IN OPTIONS+ `Feature2111::GetCapabilities @0x1003e4b34`; names from `devio_feature_xsmartshift::read_capabilities @0x1009940c8` log "has_tunable_torque, auto_disangage_default, default_tunable_torque, max_force" |
| 1 | `GetRatchetControlMode(uint*, Byte*, Byte*)` | none | `[0]` = mode, `[1]` = auto-disengage, `[2]` = torque. At least 3 bytes | FOUND IN OPTIONS+ `Feature2111::GetRatchetControlMode @0x1003e4cac` |
| 2 | `SetRatchetControlMode(mode, autoDisengage, torque, ...)` | `[mode, autoDisengage, torque]` (exactly 3 bytes) | echoes `[mode, autoDisengage, torque]` as applied | FOUND IN OPTIONS+ `Feature2111::SetRatchetControlMode @0x1003e4df8` |

For comparison `0x2110` (the 3S) is fn0 get `[mode, autoDisengage]`, fn1 set `[mode, autoDisengage]` and has no capabilities call (`Feature2110::GetCapabilities @0x1003e415c` just returns false). That matches what Perch does today. **FOUND IN OPTIONS+**.

### Values

| Field | Wire values | Evidence |
|---|---|---|
| mode | 1 = free spin, 2 = ratchet (0 = unchanged in the protobuf enum, never sent) | FOUND IN OPTIONS+: embedded `ScrollMode { UNCHANGED=0, FREESPIN=1, RATCHET=2 }`, passed straight through in `SettingsManager::write @0x10099674c`; CONFIRMED BY OPEN SOURCE (Solaar) |
| autoDisengage | 4 to 50 = SmartShift threshold (lower = shifts to free spin sooner); 255 = SmartShift off (stays in ratchet) | FOUND IN OPTIONS+: read path clamps to [4, 50], write path produces 255 when SmartShift is off |
| torque ("Scroll force") | 1 to 100 (a percentage; Options+ clamps to this range) | FOUND IN OPTIONS+: `SettingsManager::write @0x10099674c` clamps `scroll_force` to 1..100 and sends it unchanged |

### How Options+ maps the UI onto the bytes (FOUND IN OPTIONS+)

The settings message is `SmartShiftSettings { is_enabled, sensitivity, mode, is_scroll_force_enabled, scroll_force }` (embedded descriptor). From `SettingsManager::write @0x10099674c`:

```text
mode          = settings.mode                       // 1 free spin, 2 ratchet
autoDisengage = settings.is_enabled
                ? 50 + round(clamp(sensitivity, 0, 100) * -46 / 100)   // = 50 - round(0.46 * sensitivity)
                : 255
torque        = clamp(scroll_force, 1, 100)
send 0x2111 fn2 [mode, autoDisengage, torque]
```

and the reverse in `SettingsManager::read @0x1009965c8`:

```text
is_enabled  = (mode == 2 && autoDisengage != 255)
sensitivity = trunc((50 - clamp(autoDisengage, 4, 50)) * 100 / 46)   // 4 -> 100, 50 -> 0
scroll_force = torque
is_scroll_force_enabled = has_tunable_torque (fn0 byte 0 bit 0)
```

So sensitivity 1 to 100 maps onto autoDisengage 50 down to 4; the round trip is lossy by one step (57 becomes 24 and reads back as 56).

Worked examples:

| UI | Bytes Options+ sends (fn2) |
|---|---|
| Paul now: free spin, sensitivity 57, scroll force 75 (SmartShift switch on) | `01 18 4B` (autoDisengage 50 - round(26.22) = 24) |
| Options+ default for the MX4 (`devices.json`): ratchet, SmartShift on, sensitivity 83, force 75 | `02 0C 4B` |
| Ratchet with SmartShift off, force 75 | `02 FF 4B` |

Two behaviours Perch would not guess (FOUND IN OPTIONS+, `devio_feature_xsmartshift::_set_settings @0x100995d14`):

* It reads the device first and **skips the write when nothing would change** (same torque, same enable state, same computed threshold or mode).
* **If only the scroll force changes while the wheel is in ratchet with SmartShift off**, it first writes a copy of the settings with `is_enabled = true`, then writes the real settings. In other words it never changes torque while autoDisengage is 255. I read this as a firmware workaround (INFERRED: torque may not take effect while SmartShift is disabled).

Mode shift (`0xC4`): Options+ toggles mode on the host and rewrites fn2 (earlier report). Not re-checked here.

## 2. Haptic feedback (`0x19B0`)

### Function table (FOUND IN OPTIONS+, function numbers from the `w1` argument in each wrapper)

| fn | Name | Params | Reply | Evidence |
|---|---|---|---|---|
| 0 | `getCapabilities` | none | 8 bytes, see below | `Feature19B0::getCapabilities @0x10038407c`, decoder `@0x10038aa34` |
| 1 | `getHapticConfig` | none | `[flags, level]`: flags bit 0 = haptics enabled, bit 1 = power save (battery saving) enabled; level 0 to 100 | `@0x100384aa4`, decoder `@0x10038c9cc` |
| 2 | `setHapticConfig` | `[flags, level]`: flags = `enabled` (bit 0) OR `0x02` when power save is on; level 0 to 100 | same as fn1 (applied config) | `@0x1003854cc`, decoder `@0x10038d918` |
| 3 | `getHapticInfo` | none | 1 byte (meaning not named; Perch already sees zeros) | `@0x100385f50`, decoder `@0x10038f120` |
| 4 | `playHapticWaveForm(id, enableInfoEvent)` | `[waveformId, enableWaveformInfoEvent]` (second byte 0 or 1) | `[waveformId, status]`: 0 = received and started, 1 = received and ignored | `@0x100386970`, decoder `@0x1003908d0`; names from `PlayWaveFormRequest { waveform_id, enable_waveform_info_event }` and `PlayWaveFormStatus` |
| 5 | `stopHapticWaveForm` | none | 1 byte, running status | `@0x1003873d8`, decoder `@0x1003920cc` |
| 6 | `getPlayingWaveForm` | none | `[waveformId, runningStatus]`: 0 none, 1 software waveform, 2 device waveform, 255 error | `@0x100387dfc`, decoder `@0x10039387c`; enum `WaveformRunningStatus` |

Events (`Feature19B0::onFeatureReport @0x100388820`): event 0 = haptic info `[byte]` (`onHapticInfoEvent`), event 1 = waveform info `[waveformId, runningStatus]` (`onWaveformInfoEvent`, only when fn4 asked for it). FOUND IN OPTIONS+.

### fn0 capabilities decoded (FOUND IN OPTIONS+ decoder `@0x10038aa34`; Paul's unit `00 01 00 3C 08 00 7F FF`)

| Byte | Meaning | Paul's unit |
|---|---|---|
| 0 | not read by Options+ | `00` |
| 1 | four capability bits, bit 0 to bit 3, matching `HapticCapabilities` fields in order: `power_save_capability`, `stop_waveform_capability`, `get_playing_waveform_capability`, `waveform_info_capability` (bit order to field name is INFERRED from the schema order; the four bits are FOUND) | `01`: power save only |
| 2 | `haptic_levels_format`: 0 = `AllLevels` (any 0 to 100), 1 = `SpecificLevels`, in which case Options+ uses the fixed list 25, 50, 75, 100 (constant at `0x102975900` plus literals 75 and 100) | `00`: AllLevels |
| 3 | `default_haptic_feedback_level` | `3C` = 60 |
| 4 to 7 | supported waveform mask: byte 7 bit n = waveform n (0 to 7), byte 6 bit n = waveform 8+n (8 to 15), byte 5 bits 0 to 3 = 16 to 19, byte 4 bit 3 = waveform 27 (`whisper_collision`) | `08 00 7F FF`: 0 to 14 plus 27 |

### Levels behind the UI words

| UI | Value | Evidence |
|---|---|---|
| Subtle | 25 | FOUND IN OPTIONS+ `devices.json` `supportedLevels` |
| Low | 45 | same |
| Medium (Default) | 60 | same; also fn0 byte 3 on Paul's unit and the agent's "Defaulting to medium (60)" |
| High | 100 | same |

Because the firmware reports `AllLevels`, the device accepts any 0 to 100; the four words are a host-side list. Paul's 25 is Subtle.

### Waveform ID table

Device IDs (FOUND IN OPTIONS+ embedded enum `Haptics.WaveformId`, matches `haptic_config.json` and Solaar): 0 sharp state change, 1 damp state change, 2 sharp collision, 3 damp collision, 4 subtle collision, 5 happy alert, 6 angry alert, 7 completed, 8 square, 9 wave, 10 firework, 11 mad, 12 knock, 13 jingle, 14 ringing, 15 simple breathing, 16 box breathing, 17 belly breathing, 18 timer, 19 start/end breathing signal, 27 whisper collision (from `haptic_config.json` and the mask bit), 255 none. The MX4 mask allows 0 to 14 and 27. Options+ swaps subtle collision (4) for whisper collision (27) on Photoshop guide snaps when the device supports 27 (agent log "Overriding SubtleCollision to WhisperCollision for GuideSnapEvent").

### Example writes

| Goal | Bytes |
|---|---|
| Paul's setting: on, Subtle, power save off | fn2 `01 19` |
| On, Medium, power save on | fn2 `03 3C` |
| Off (keep level) | fn2 `00 3C` (or `02 3C` to keep power save) |
| Play damp state change, no info event | fn4 `01 00` |

## 3. Force-sensing button, the Haptic Sense Panel (`0x19C0`)

Feature ID `0x19C0` ("ForceSensingButton"), index 0x0C on Paul's unit. The panel is force button 0.

### Function table (FOUND IN OPTIONS+)

| fn | Name | Params | Reply | Evidence |
|---|---|---|---|---|
| 0 | `getCapabilities` | none | `[buttonCount]` | `@0x10039529c`, decoder `@0x10039b1d0`; Paul `01` |
| 1 | `getButtonCapabilities(button)` | `[button]` | 11 bytes: `[0]` button; `[1]` flags (bit 0 `force_change_capability`, bit 1 `layer_config_capability`); `[2..3]` **default force** (raw u16); `[4..5]` **maximum force** (raw u16); `[6..7]` **minimum force** (raw u16); `[8]` `num_thresholds`; `[9..10]` `default_l2_force` (raw u16) | `@0x100395cc0`, decoder `@0x10039c984`; which raw field is min, default, max comes from `map_level_to_force @0x100ac79ec`; flag and field names from the embedded `ButtonForceSensingCapability` schema (bit-to-name order INFERRED) |
| 2 | `getButtonConfig(button)` | `[button]` | at least 4 bytes, decoded as `[force u16][l2Force u16]` from reply byte 0 (the dump should confirm whether byte 0 is an echoed button index instead) | `@0x1003966fc`, decoder `@0x10039e21c` |
| 3 | `setButtonconfig(button, force, l2Force)` | `[button, force_hi, force_lo, l2_hi, l2_lo]` | `[button, force u16, l2Force u16]` | `@0x100397138`, decoder `@0x10039fa1c` |
| 4 | `resetButtonConfig(button)` | `[button]` | same shape as fn2 | `@0x100397b98`, decoder `@0x1003a0968` |
| 5 | `getLayerConfig(button)` | `[button]` | `[layerBits]` | `@0x1003985d4` |
| 6 | `setLayerConfig(button, layerBits)` | `[button, layerBits]` | `[layerBits]` | `@0x100399010` |

Paul's unit, fn1 button 0: `00 01 15C8 1CF8 116D 00 0000`, so default 5576, maximum 7416, minimum 4461, force change supported, layer config not supported, no thresholds (FROM PAUL'S UNIT).

### UI level to raw force (FOUND IN OPTIONS+ `feature_x19C0_force_sensing_button::map_level_to_force @0x100ac79ec` and `apply_configuration @0x100ac7b44`)

Options+ stores a level (0, 50, 60 or 100, the `minForce`/`defaultForce`/`highForce`/`maxForce` numbers in `devices.json`) and converts it with the device's own fn1 numbers. The MX4 uses model `FOUR_LEVELS` (enum value 0, the default; `devices.json` sets no `haptic_force_model`):

| UI | Stored level | Raw force sent | Paul's unit | L2 force sent (= trunc(force x 2.5)) | fn3 params on Paul's unit |
|---|---|---|---|---|---|
| Light | 0 | minimum (fn1 `[6..7]`) | 4461 `0x116D` | 11152 `0x2B90` | `00 11 6D 2B 90` |
| Medium (Default) | 50 | default (fn1 `[2..3]`) | 5576 `0x15C8` | 13940 `0x3674` | `00 15 C8 36 74` |
| Hard | 60 | round(default x 1.2) | 6691 `0x1A23` | 16727 `0x4157` | `00 1A 23 41 57` |
| Firm | 100 | maximum (fn1 `[4..5]`) | 7416 `0x1CF8` | 18540 `0x486C` | `00 1C F8 48 6C` |

Any other level is rejected ("Unrecognized force level ... skipping"). The `THREE_LEVELS` model (value 1, not the MX4) maps 0, 50, 100 to default, 1.2 x default and 1.44 x default. Reading back (`map_current_force_to_level @0x1009f36ec`): raw equal to minimum is Light, default is Medium, round(1.2 x default) is Hard, maximum is Firm. The 2.5 multiplier is the literal `fmov d8, #2.5` in `apply_configuration`.

"Light press could cause accidental clicks" is only a UI warning; there is no extra device call for it.

## 4. Thumb wheel (`0x2150`)

| fn | Name | Params | Reply | Evidence |
|---|---|---|---|---|
| 0 | `GetThumbwheelInfo` | none | `[0..1]` native resolution, `[2..3]` diverted resolution, `[4]` bit 0 default direction, `[5]` four capability bits (bits 0 to 3), `[6..7]` time unit. At least 8 bytes | FOUND IN OPTIONS+ `@0x1003f2250`. Bits of `[5]`: Options+ names the outputs only by position; Solaar reads them as timestamp, touch, proximity and single tap (CONFIRMED BY OPEN SOURCE for the field list, order INFERRED) |
| 1 | `GetThumbwheelStatus` | none | `[0]` reporting mode (0 native HID, 1 diverted), `[1]` bit 0 invert, bit 1 touch, bit 2 proximity | FOUND IN OPTIONS+ `@0x1003f2430` |
| 2 | `SetThumbwheelReporting(mode, invert)` | `[mode, invert]` | same as fn1 | FOUND IN OPTIONS+ `@0x1003f25d8` |

Event 0 (`onFeatureReport @0x1003f2f08`): `[0..1]` signed rotation, `[2..3]` time stamp, `[4]` rotation status, `[5]` flag bits (touch, proximity, single tap). FOUND IN OPTIONS+ for the byte positions; names CONFIRMED BY OPEN SOURCE.

Options+ on macOS turns the thumb wheel into horizontal scroll through the card `card_global_presets_osx_horizontal_scroll` (`devices.json` `thumbWheelAdapterOverride`), which suggests it diverts the wheel and scrolls in software (INFERRED). Defaults: direction standard, smooth on.

**Perch bug to note:** `readStatus` uses `r[5] != 0` for "inverted". Byte 1 of the status also carries touch and proximity bits, so it should be `r[5] & 0x01`.

## 5. Battery, Easy-Switch and DPI

### `0x1004` unified battery (FOUND IN OPTIONS+ `Feature1004UnifiedBattery`)

| fn | Params | Reply |
|---|---|---|
| 0 GetCapabilities `@0x10031e614` | none | `[0]` supported levels mask, `[1]` capability flags, `[2]` extra byte read only on newer versions |
| 1 GetStatus `@0x10031e790` | none | `[0]` percent, `[1]` level bits (bit 0 critical, bit 1 low, bit 2 good, bit 3 full), `[2]` charging status, `[3]` external power status, `[4]` and `[5]` extra bytes on newer versions (v5 on the MX4) |

Perch's current read (`r[4]` percent, `r[6]` charging) matches. Level names CONFIRMED BY OPEN SOURCE (Solaar `BatteryLevelApproximation`).

### `0x1814` change host (FOUND IN OPTIONS+ `Feature1814ChangeHost`)

| fn | Params | Reply |
|---|---|---|
| 0 GetHostInfo `@0x10033af60` | none | `[0]` host count, `[1]` current host (0-based), `[2]` flags |
| 1 SetCurrentHost `@0x10033b1a4` | `[host]` | (the mouse switches away, so expect no reply) |
| 2 GetCookies `@0x10033b350` | none | one cookie byte per host |
| 3 SetCookie `@0x10033b580` | `[host, cookie]` | |
| 4 GetCapabilities `@0x10033bea8` | none | `[0]` bit 0 = one capability flag |

### `0x1815` hosts info (FOUND IN OPTIONS+ `Feature1815HostsInfos`, function numbers for fn0 to fn3 read from the code, the rest follow Solaar's order and are INFERRED)

| fn | Params | Reply |
|---|---|---|
| 0 GetFeatureInfos `@0x10033fff4` | none | `[0]` capability flags, `[1]` reserved, `[2]` host count, `[3]` current host |
| 1 GetHostInfos(host) `@0x100340180` | `[host]` | 6 bytes: host, status, bus type, page count, name length, name max length (names CONFIRMED BY OPEN SOURCE) |
| 2 GetHostDescriptor(host, page) `@0x100340358` | `[host, page]` | descriptor bytes |
| 3 GetHostFriendlyName(host, offset) `@0x100340494` | `[host, offset]` | `[host, offset, up to 14 name bytes]` |
| SetHostFriendlyName, MoveHost, DeleteHost, Get/SetHostOSVersion | writes; not needed for a read-out | |

### `0x2201` adjustable DPI (FOUND IN OPTIONS+ `Feature2201AdjustableDPI`)

fn0 sensor count, fn1 DPI list (paged), fn2 `[sensor]` returns `[sensor, dpi u16, default u16]`, fn3 set. **Version matters for fn3** (`SetSensorDPI @0x1003f7188`): feature version 0 or 1 sends `[sensor, dpi_hi, dpi_lo]`; version 2 and up (the MX4 is v2) sends `[sensor, dpi_hi, dpi_lo, dpiLevel]`. Perch sends 3 bytes, so the fourth goes out as 0 padding; harmless unless the level byte is meaningful (INFERRED). `devices.json` also gives the MX4's "high resolution sensor" limits: 200 to 4000 by 50 with the sensor off (default 1000), 200 to 8000 by 50 with it on (default 2000).

## 6. Diversion and raw XY (`0x1B04`)

### What Options+ sends (FOUND IN OPTIONS+ `feature_x1b04_special_keys::_divert(cid, rawXY, rawWheel) @0x100af0d6c`, `Feature1B04::SetCtrlIdReportingAsync @0x1003b3460`)

fn3 setControlReporting params are six bytes: `[cid_hi, cid_lo, flags, remap_hi, remap_lo, flags2]`, with remap = the same CID.

| flags value | When |
|---|---|
| `0x33` (divert + valid, rawXY + valid) | the assignment needs movement (divert type `RAW_XY`, for example the gesture button card) |
| `0x23` (divert + valid, rawXY valid but off) | plain divert of a control that currently has raw XY reporting on, to switch it off explicitly |
| `0x03` (divert + valid) | plain divert otherwise |

| flags2 value | When |
|---|---|
| `0x08` (raw wheel valid, off) | normal |
| `0x0C` (raw wheel on) | divert type `RAW_WHEEL` |
| plus `0x03` (analytics on + valid) | only when the analytics setting is in state 2 (Options+ usage analytics; Perch should not set it) |

The persistent bit (`0x04`/`0x08` in flags) is never set by this path, consistent with the MX4 controls not being persistently divertable. Whether an assignment needs raw XY is looked up per CID from the assignment's `DivertType { REGULAR=0, RAW_XY=1, RAW_WHEEL=2 }` (`_key_requires_raw_xy @0x100aea834` is a map lookup, not a hard-coded CID list), so `0xC3` and `0x1A0` get `0x33` only while bound to a gesture-style card. Whether the Actions Ring on `0x1A0` uses raw XY could not be settled statically (INFERRED: likely not, the ring follows the pointer).

Perch today sends five bytes with `0x33`/`0x03` style flags and no flags2. That is equivalent (a missing sixth byte is zero, so no flags2 "valid" bits are set).

### Notifications (FOUND IN OPTIONS+ `Feature1B04::onFeatureReport @0x1003b5eac`)

| Event | Payload |
|---|---|
| 0 diverted buttons | up to four held CIDs, u16 each (`[0..1]`, `[2..3]`, `[4..5]`, `[6..7]`), 0 = none; an empty list means all released |
| 1 raw XY | `[0..1]` dx signed 16-bit, `[2..3]` dy signed 16-bit |
| 2 analytics key events | CID and event records (only with analytics on) |
| 3 raw wheel | flag byte then signed 16-bit wheel delta |

This matches what Perch's `diverted` and `rawMotion` handlers parse.

## 7. MX Master 4 specifics Perch would not guess

1. **SmartShift on the MX4 is `0x2111` with three bytes, not `0x2110`**, and the sensitivity formula is the linear 4 to 50 mapping above. Options+ never changes torque while SmartShift is off (section 1). FOUND IN OPTIONS+.
2. **Haptic config is a flag byte, not a boolean.** Bit 0 is enabled and bit 1 is power save. Perch's `hapticsEnabled = r[4] != 0` reads "on" whenever power save is on, and its write `[enabled ? 1 : 0, level]` clears power save. Use `& 0x01` and preserve bit 1. FOUND IN OPTIONS+.
3. **Force button values are relative to the unit.** Options+ never sends a fixed number; it reads fn1 and sends minimum, default, 1.2 x default or maximum, plus an L2 value of 2.5 x force. Each unit (and firmware) can differ, so Perch must read fn1 first. FOUND IN OPTIONS+.
4. **Layer enable on start.** On start Options+ calls `0x19C0` fn6 `[button, 0x03]` ("Enabled 2 layers of pressure by default") for any button whose fn1 says layer config is supported and `num_thresholds >= 2` (`_populate_capability @0x100ac6d20`). On Paul's firmware neither is true, so nothing is sent; a later firmware might change that. FOUND IN OPTIONS+.
5. **Version checks:** `0x2201` fn3 adds a level byte from version 2 (section 5); `0x1004` reads extra status bytes on newer versions; `0x1B04` sends the sixth flags2 byte. FOUND IN OPTIONS+.
6. **Haptic level change plays a preview.** The agent logs "Haptic level changed and hence playing waveform" after a level write (which waveform was not traced). FOUND IN OPTIONS+ (string); waveform INFERRED as one of the low IDs.
7. **Bolt versus Bluetooth:** the only difference seen is that `0x1D4B` (wireless status) exists on Bolt and not on BLE (earlier report, FROM PAUL'S UNIT). Perch's re-apply on `0x1D4B` therefore does not fire over Bluetooth; it needs another reconnect signal there (INFERRED). No transport-specific branches were found in the feature wrappers above.
8. **Overall write order on connect** was not established. Each feature wrapper applies its own settings when it starts and skips unchanged values; the order the device layer starts them in sits in a large factory and was not traced. NOT FOUND.

## Provider status

* **REA MCP server 6.9.0 is connected and working**, but every deep-analysis provider is unavailable: Ghidra (`GHIDRA_INSTALL_DIR` not set), Hopper (`/Applications/Hopper Disassembler.app` missing), IDA (`REA_IDA_MCP_CONFIG` not set), Kuna (`REA_KUNA_COMMAND` not set). So there was no REA decompiler and no REA pseudocode. `binary_session` shows the native-macOS, artifact-graph and managed-static providers available. No target was opened in REA, so there was nothing to close.
* `npx -y rea-agents@6.5.0 doctor --client claude_code --json` reports `healthy: false`: node 26.13.1 is fine; `registration:claude_code` is `config_drift` (the registered server is 6.9.0, newer than the 6.5.0 doctor, which is expected and harmless); Hopper and Ghidra are `missing_analysis_engine`; IDA and JADX registrations are not configured. Nothing was set up or installed.
* **What did the work instead:** the arm64 slice was extracted with `lipo -thin arm64` into the scratch folder; `nm` plus `c++filt` gave 267,546 symbols including every local function; Xcode's `objdump -d` gave the disassembly of each named function (address ranges between neighbouring symbols); a small Python script found direct callers by scanning `bl` instructions; another decoded the embedded protobuf `FileDescriptorProto`s (`haptics.proto`, `force_sensing.proto`, the mouse settings, `DivertType`, `HapticForceModelType`). `devices.json` and `app.asar` were copied and searched. This is assembly reading, not decompilation, so the "pseudocode" blocks above are my transcription of the instructions at the quoted addresses.
* If Paul wants real decompilation later: install Ghidra 12.1 and set `GHIDRA_INSTALL_DIR`, or install Hopper. That needs his approval and is not required for anything below.

## Ready for Perch

| Capability | Status | What to do |
|---|---|---|
| SmartShift (`0x2111`) | **Enough to implement now** | Prefer `0x2111` when present, else `0x2110`. Read: fn0 (torque supported, defaults) and fn1 `[mode, ad, torque]`. Write: fn2 `[mode, ad, torque]` with `ad = enabled ? 50 - round(0.46 * sensitivity) : 255`, `torque = clamp(force, 1, 100)`; read back from the echo. Show sensitivity as `trunc((50 - clamp(ad, 4, 50)) * 100 / 46)`. When only torque changes with SmartShift off, write once with SmartShift on first, like Options+. Defaults: ratchet, sensitivity 83, force 75. Paul's settings: `01 18 4B` |
| Haptics (`0x19B0`) | **Enough to implement now** | fn1 read `[flags, level]` (bit 0 on, bit 1 power save); fn2 write `[on | powerSave << 1, level]`; fn4 play `[id, 0]`; filter the pattern grid with fn0 bytes 4 to 7; snap the slider to Subtle 25, Low 45, Medium 60, High 100 when fn0 byte 2 is 0 (or 25/50/75/100 when it is 1); add a battery-saver switch when fn0 byte 1 bit 0 is set. Fix the `!= 0` read |
| Panel press sensitivity (`0x19C0`) | **Enough to implement now**, with one check | fn0 count, fn1 `[button]` for min/default/max raw, then fn3 `[button, force u16, trunc(force x 2.5) u16]` with force = min, default, round(1.2 x default) or max for Light, Medium, Hard, Firm; fn4 `[button]` for Reset. One read-only dump of fn2 confirms whether its reply starts with the button index |
| Thumb wheel (`0x2150`) | **Enough to implement now** | Existing fn1/fn2 code is right apart from the invert read, which must be `r[5] & 0x01`. Read fn0 once for resolution and capabilities if wanted |
| Battery (`0x1004`) | Already correct | none |
| Easy-Switch read-out (`0x1814`/`0x1815`) | **Enough for a read-out now** | `0x1814` fn0 `[count, current, flags]`; `0x1815` fn0, fn1 `[host]`, fn3 `[host, offset]` for names. Switching (`0x1814` fn1 `[host]`) needs a decision from Paul, since it sends the mouse to another computer |
| DPI (`0x2201`) | Works; optional tidy | Optionally send the fourth (level) byte for v2; needs a decision on what level Perch wants (0 is what it sends today) |
| Diversion and raw XY (`0x1B04`) | Already correct | Optionally send flags2 `0x08` to match Options+; never set the analytics bits |
| Actions Ring on `0x1A0` | Needs a decision | Whether Perch's ring tracks raw XY (divert `0x33`) or the pointer is a design choice; Options+ data does not settle it |
| Connect-time ordering, Bluetooth reconnect signal | Needs one read-only run | Log feature start order and the BLE reconnect events Perch sees (no writes) |
| Remaining unknowns | Need the read-only dump from the earlier report | `0x2111` fn0/fn1 replies on Paul's unit, `0x19C0` fn2 reply, `0x2150` fn0, `0x1815` host names, the full feature table |

Scratch working files (disassembly helper, protobuf decoder, the copied `devices.json` entry) are in the session scratchpad and are not needed to use this report.
