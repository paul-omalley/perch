# MX Master 4: live read-only HID++ dump

Date: 2026-11-19, run at 07:21:05 UTC (18:21 AEDT), over the Logi Bolt receiver (`046D:C548`, slot 1). Status: one read-only run. No setting on the mouse was changed, no control was diverted or released, Perch was left running untouched, Logi Options+ agents were not touched, nothing was installed and nothing was committed.

This follows `2026-11-19-mx-master-4-reverse-engineering.md` (the "RE report", byte layouts from the Options+ agent) and `2026-11-19-mx-master-4-logi-options-plus.md` (the "Options+ report", cached replies). The tool is `tools/mx4-dump/` (README lists every request sent and why it is a getter); the raw replies are in `tools/mx4-dump/dump-2026-11-19.txt`.

## How the run was done

* A standalone Swift tool, opened the HID++ interface shared (never seized) exactly as Perch does: vendor `0x046D`, usage page `0xFF00`, long report `0x11`. Device index 1 answered the ping first, so no other slot was touched.
* A code whitelist of getter functions; anything else is refused before a byte is written. The built-in self-test (run before the device is opened, every time) proved it refuses 21 set, play, stop, divert, host-change, reset, DFU and serial functions. It passed.
* One request in flight, 500 ms timeout, up to 2 retries; 156 reports in about 5 seconds, every request answered (two with a HID++ error, see below), nothing timed out.
* Software ID `0x0B`. **Perch cycles software IDs 1 to 15**, so there is no nibble Perch never uses. To avoid any crossed replies, replies were matched on device index, feature index, function and software ID together, and the run was started two seconds after Perch's 120-second status refresh finished (Perch log 07:21:02.212), so Perch had no request in flight. Perch's log shows nothing unusual afterwards.
* Redacted: the 4-byte unit ID in `0x0003` fn0 and all host friendly name bytes from `0x1815` fn3. `0x0003` fn2 (serial number) was never sent.

Labels: **LIVE** = read from the mouse in this run; **MATCHES OPTIONS+** = identical to a cached Options+ reply; **INFERRED** = my reading.

## 1. Full feature table (LIVE)

HID++ protocol 4.5 (IRoot fn1 `04 05`, ping byte `5A` echoed). IFeatureSet fn0 count `2D` = 45 features plus IRoot. Index, ID and version from IFeatureSet fn1; every one was cross-checked with IRoot GetFeature, and all agree. Type bits: `0x40` hidden, `0x20` engineering, `0x10` manufacturing-deactivatable, `0x08` compliance-deactivatable.

| Idx | Feature | Ver | Type | Name | | Idx | Feature | Ver | Type | Name |
|---|---|---|---|---|---|---|---|---|---|---|
| 01 | `0x0001` | 2 | 00 | FeatureSet | | 18 | `0x1803` | 1 | 70 | GPIO access (INFERRED) |
| 02 | `0x0003` | 8 | 00 | Device FW info | | 19 | `0x1807` | 4 | 70 | configurable properties (INFERRED) |
| 03 | `0x0005` | 5 | 00 | Name and type | | 1A | `0x1816` | 0 | 70 | unknown |
| 04 | `0x1D4B` | 0 | 00 | Wireless status | | 1B | `0x1805` | 0 | 60 | OOB state (INFERRED) |
| 05 | `0x0020` | 1 | 00 | Config change | | 1C | `0x1830` | 0 | 70 | power modes (INFERRED) |
| 06 | `0x0021` | 1 | 00 | Unique random ID | | 1D | `0x1891` | 9 | 68 | RF test (INFERRED) |
| 07 | `0x0007` | 0 | 00 | **new**: device friendly name (INFERRED, Solaar's name for 0x0007) | | 1E | `0x18A1` | 0 | 70 | unknown |
| 08 | `0x0011` | 0 | 00 | **new**: property access (INFERRED) | | 1F | `0x1E00` | 0 | 40 | enable hidden features (INFERRED) |
| 09 | `0x1004` | 5 | 00 | Unified battery | | 20 | `0x1E02` | 0 | 60 | manage deactivatable features (INFERRED) |
| 0A | `0x1701` | 0 | 00 | unknown (not called) | | 21 | `0x1E22` | 1 | 70 | unknown |
| 0B | `0x19B0` | 0 | 00 | Haptic feedback | | 22 | `0x1E30` | 0 | 70 | unknown |
| 0C | `0x19C0` | 0 | 00 | Force-sensing button | | 23 | `0x1602` | 0 | 00 | **new**: password authentication (INFERRED) |
| 0D | `0x1B04` | 6 | 00 | Reprog controls v4 | | 24 | `0x1EB0` | 0 | 70 | unknown |
| 0E | `0x1814` | 2 | 00 | Change host | | 25 | `0x1861` | 1 | 70 | battery calibration (INFERRED) |
| 0F | `0x1815` | 2 | 00 | Hosts info | | 26 | `0x9205` | 1 | 70 | test feature (INFERRED) |
| 10 | `0x2250` | 1 | 00 | **new**: wheel-related, layout unknown (not called) | | 27 | `0x9201` | 0 | 70 | test feature (INFERRED) |
| 11 | `0x2111` | 0 | 00 | SmartShift with tunable torque | | 28 | `0x9300` | 1 | 70 | test feature (INFERRED) |
| 12 | `0x2121` | 1 | 00 | Hi-res wheel | | 29 | `0x9401` | 0 | 70 | test feature (INFERRED) |
| 13 | `0x2150` | 0 | 00 | Thumb wheel | | 2A | `0x9402` | 0 | 70 | test feature (INFERRED) |
| 14 | `0x2201` | 2 | 00 | Adjustable DPI | | 2B | `0x9001` | 1 | 70 | test feature (INFERRED) |
| 15 | `0x2251` | 0 | 00 | **new**: wheel-related, layout unknown (not called) | | 2C | `0x18B1` | 0 | 70 | unknown |
| 16 | `0x00D1` | 0 | 00 | DFU (INFERRED; never called) | | 2D | `0x18C0` | 0 | 70 | unknown |
| 17 | `0x1802` | 0 | 70 | device reset (INFERRED) | | | | | | |

Absent (IRoot index 0): `0x1001`, `0x1000`, `0x2110`, `0x8100`.

Names marked INFERRED come from my memory of Solaar's feature list, not re-checked. Indexes `0x17` to `0x2D` (apart from `0x1602`) are hidden engineering and test features: **Perch must never call any of them**, and should not even look them up. Only IRoot GetFeature was sent for them.

## 2. Each getter decoded

### `0x0003` Device FW info (index 02)

| Request | Reply | Decoded |
|---|---|---|
| fn0 | `04 [unit ID redacted] 00 02 B0 42 00 00 00 00 00 01 00` | 4 entities, transport bitmap `0x0002`, model ID `B042 0000 0000`, extended model `00`, capability byte `01`. MATCHES OPTIONS+ |
| fn1 entity 0 | `01 4C 44 00 04 00 00 00 00 00 00 64 2B A1 A1` | type 1 bootloader, "LD", 04.00 |
| fn1 entity 1 | `00 52 42 4D 27 02 00 17 00 B0 42 38 86 09 4C` | type 0 application, "RBM" 27.02 build 0017, not active, PID B042 |
| fn1 entity 2 | `00 52 42 4D 27 03 00 19 05 B0 42 03 CE 08 D8` | type 0 application, **"RBM" 27.03 build 0019, active** (flag byte `05`, bit 0), PID B042 |
| fn1 entity 3 | `02 48 57 00 ...` | type 2 hardware, "HW", rev 0 |

### `0x0005` Name and type (index 03)

fn0 `0B` (11 characters), fn1 offset 0 `4D 58 20 4D 61 73 74 65 72 20 34` = "MX Master 4", fn2 `03` = mouse. MATCHES OPTIONS+.

### `0x2111` SmartShift with tunable torque (index 11), new

| Request | Reply | Decoded against RE report section 1 |
|---|---|---|
| fn0 GetCapabilities | `01 0A 4B 0E 00` | byte 0 bit 0 = 1: **tunable torque supported**; auto-disengage default **10**; default torque **75**; max_force **14** (`0x0E`); fifth byte `00` |
| fn1 GetRatchetControlMode | `02 FF 4B` | mode 2 = **ratchet**; auto-disengage `0xFF` = **SmartShift off** (stays in ratchet); torque **75** |

So right now the wheel is in ratchet with SmartShift switched off and scroll force 75. Options+ would show that as "Ratchet, SmartShift off, scroll force 75". The firmware default auto-disengage 10 corresponds to Options+ sensitivity `trunc((50 - 10) * 100 / 46)` = 86, not the 83 in `devices.json` (which would write 12); a small mismatch between Options+'s default and the firmware's.

`max_force = 14` does not sit on the 1 to 100 torque scale Options+ clamps to and does not limit what Options+ sends. I cannot say from a read what unit it is in (INFERRED: a physical force figure, not a cap Perch should apply).

### `0x2121` Hi-res wheel (index 12)

fn0 `0F 1C 18 18`: multiplier 15, flags `0x1C`, 24 ratchets per turn, 24 mm wheel; MATCHES OPTIONS+. fn1 GetWheelMode `00`: not diverted, **hi-res off, not inverted** on the device. Paul's Options+ setting is "natural" scrolling; on this unit that direction is not held in the wheel mode byte right now (INFERRED: Options+ sets bit 2 when its agent runs, or macOS's own natural scrolling does the work).

### `0x19B0` Haptic feedback (index 0B)

| Request | Reply | Decoded against RE report section 2 |
|---|---|---|
| fn0 getCapabilities | `00 01 00 3C 08 00 7F FF` | capability bits `01` = power save only; levels format 0 = AllLevels; default level 60; waveform mask `0x08007FFF` = waveforms 0 to 14 and 27. MATCHES OPTIONS+ |
| fn1 getHapticConfig | `01 28` | flags `01`: **haptics on, power save off**; **level 40** |
| fn3 getHapticInfo | `00` | one byte, zero (as Perch already sees) |
| fn6 getPlayingWaveForm | **error 0x07, invalid function** | not implemented on this firmware |

The level 40 on the device is Perch's (its log says "haptics on level 40, reads back 1 / 40" at 07:15:50), not Options+'s stored 25 (Subtle). 40 is not one of Options+'s four named levels; it sits between Subtle 25 and Low 45.

### `0x19C0` Force-sensing button, the Haptic Sense Panel (index 0C)

| Request | Reply | Decoded against RE report section 3 |
|---|---|---|
| fn0 getCapabilities | `01` | one force button. MATCHES OPTIONS+ |
| fn1 getButtonCapabilities(0) | `00 01 15C8 1CF8 116D 00 0000` | button 0; flags `01` (force change yes, layer config no); **default 5576, maximum 7416, minimum 4461**; 0 thresholds; default L2 force 0. MATCHES OPTIONS+ |
| fn2 getButtonConfig(0) | `15 C8 00 00` | **force 5576** (= default = Medium), **L2 force 0**. Byte 0 is the force high byte, not a button index |
| fn5 getLayerConfig(0) | **error 0x07, invalid function** | not implemented on this firmware |

So the panel is at Medium (Options+'s stored 50 also means Medium). Note the current L2 force is 0, while Options+ always writes L2 = trunc(force x 2.5) (13940 for Medium). Either the firmware ignores L2 with no thresholds, or the panel has never had a set from Options+ since its last reset (INFERRED; cannot tell from a read).

### `0x2150` Thumb wheel (index 13), new

| Request | Reply | Decoded against RE report section 4 |
|---|---|---|
| fn0 GetThumbwheelInfo | `00 14 00 78 00 03 03 E8` | native resolution **20**, diverted resolution **120** per turn; default direction bit `0` (standard); capability bits `0x03` = bits 0 and 1 (timestamp and touch in Solaar's order; proximity and single tap not reported; order INFERRED); time unit `0x03E8` = 1000 |
| fn1 GetThumbwheelStatus | `00 00` | reporting mode 0 = **native HID (not diverted)**; not inverted; no touch, no proximity |

### `0x1004` Unified battery (index 09)

fn0 `0F 03 00`: levels mask `0x0F` (critical, low, good, full all supported), capability flags `0x03`, third byte 0. fn1 `3C 08 00 00 00 00`: **60 %**, level bits `08` (bit 3, "full" in the RE report's mapping, which looks odd at 60 %; INFERRED that the approximation bits are coarse), charging status 0 = discharging, external power 0 = none, extra v5 bytes `00 00`.

### `0x1814` Change host (index 0E)

fn0 GetHostInfo `03 00 00`: **3 hosts, current host 0 (channel 1)**, flags 0. fn4 GetCapabilities `00`: the one capability bit is clear.

### `0x1815` Hosts info (index 0F)

fn0 GetFeatureInfos `13 08 03 00`: capability flags `0x13`, second byte `0x08` (the RE report called it reserved; it is not zero), 3 hosts, current host 0. INFERRED: flags bits 0, 1 and 4 are the "can get name", "can set name" and "can set OS" capabilities Options+ lists.

| Host | fn1 GetHostInfos reply | Status | Bus | Name length / max | Name |
|---|---|---|---|---|---|
| 0 (current) | `00 01 05 01 0F 18` | 1 paired | 5 = Bolt (BLE Pro) | 15 / 24 | readable, redacted |
| 1 | `01 01 04 01 0A 18` | 1 paired | 4 = Bluetooth LE | 10 / 24 | readable, redacted |
| 2 | `02 01 04 01 0F 18` | 1 paired | 4 = Bluetooth LE | 15 / 24 | readable, redacted |

fn3 GetHostFriendlyName answers `[host, offset, up to 14 name bytes]` as the RE report says; names longer than 14 characters need a second read at offset 14. Bus numbers follow Solaar's bus-type list (INFERRED from memory).

### `0x2201` Adjustable DPI (index 14)

fn0 one sensor. fn1 sensor 0 page 0 `00 00C8 E032 1F40 0000`: 200, step 50 (`0xE032`), to 8000, end. fn2 `00 03E8 03E8`: current 1000, default 1000. MATCHES OPTIONS+.

### `0x1B04` Reprog controls v4 (index 0D)

fn0 count 9. fn1 for indexes 0 to 8 returned exactly the nine controls in the Options+ report section 3 (CIDs `0x50`, `0x51`, `0x52`, `0x53`, `0x56`, `0xC3`, `0xC4`, `0x1A0`, `0xD7`, same tasks, same flags, groups and masks). MATCHES OPTIONS+.

fn2 GetCtrlIdReporting, new: every one of the nine answered `[cid] 00 00 00`: **no control is diverted, none has raw XY on, none is remapped.** Nothing is left diverted by anyone, Perch included.

## 3. Compared with Options+

### Matches

| Item | Options+ cache | Live |
|---|---|---|
| Firmware | RBM 27.03 build 0019 active, RBM 27.02 build 0017, LD 04.00, HW 0 | identical |
| Model, protocol, feature count | `B042`, HID++ 4.5, 45 features | identical |
| Feature indexes and versions it cached | 18 entries | identical; no index has moved |
| DPI | 200 to 8000 step 50, current and default 1000 | identical |
| Controls | 9 CIDs with tasks and flags | identical |
| Haptic capabilities and mask | `00 01 00 3C 08 00 7F FF`, mask `0x08007FFF` | identical |
| Force button capabilities | `00 01 15C8 1CF8 116D` | identical |
| Wheel capability | `0F 1C 18 18` | identical |

### New (never cached by Options+)

| Item | Live value |
|---|---|
| `0x2111` fn0 | tunable torque yes, default auto-disengage 10, default torque 75, max_force 14, fifth byte 0 |
| `0x2111` fn1 | ratchet, SmartShift off (`FF`), torque 75 |
| `0x19C0` fn2 (raw force) | current force 5576 (Medium), L2 0; with fn1: minimum 4461, default 5576, maximum 7416 |
| Haptics on the device | on, power save off, level 40 (set by Perch) |
| Thumb wheel | resolution 20 native / 120 diverted, capabilities `0x03`, time unit 1000; now native, not inverted |
| Battery | 60 %, discharging, no external power |
| Hosts | 3 channels, on channel 1 (Bolt); channels 2 and 3 paired over Bluetooth LE; all three have names |
| Feature table | 27 features Options+ never asked about, including `0x0007`, `0x0011`, `0x1602`, `0x2250`, `0x2251` and 22 hidden engineering features |
| Diversion | nothing diverted |

### Differs from Paul's Options+ settings

The device does not hold what Options+ last stored: SmartShift is ratchet with SmartShift off (Options+: free spin, sensitivity 57), haptics 40 (Options+: 25), wheel not inverted (Options+: natural). With the agents off, nothing re-applies the Options+ settings, so these are firmware or power-on states plus Perch's haptic write (INFERRED that the mouse does not keep SmartShift settings across a power cycle or reconnect; Options+'s "skip if unchanged" write logic suggests it re-applies on every connect).

## 4. The open questions, answered where a read can

| Open item (RE report and Options+ report) | Answer |
|---|---|
| `0x2111` fn0 and fn1 replies on Paul's unit | **Settled**, section 2. Torque is tunable |
| `0x2111` fn0 fifth byte | **Settled**: `00` on this unit |
| `0x19C0` fn2: does the reply start with the button index? | **Settled: no.** Reply is `[force u16][l2Force u16]` from byte 0, as Options+'s decoder reads it |
| `0x19C0` current force and the Light/Medium/Hard/Firm values | **Settled** for this unit: current 5576 = Medium; Light 4461, Medium 5576, Hard 6691, Firm 7416 (the RE report's table holds, built from the live fn1) |
| `0x19C0` fn1 flag bit order (bit 1 = layer config) | **Supported**: bit 1 is clear and fn5 getLayerConfig is rejected as an invalid function |
| `0x19B0` fn1 on the device | **Settled**: `01 28`, on, power save off, level 40 |
| `0x19B0` fn0 capability bit order | **Partly supported**: byte 1 bit 2 (get playing waveform) is clear and fn6 is rejected as invalid. Bit 1 (stop) is also clear; fn5 was not sent because it is a stop, so that bit stays INFERRED |
| `0x19B0` fn3 meaning | **Not settled**: `00`, no other value seen |
| Haptic level values behind the UI words | Already settled by `devices.json`; the live AllLevels format confirms the device takes any 0 to 100 |
| `0x2150` fn0 | **Settled**, section 2. The order of capability bits 0 to 3 stays INFERRED (only bits 0 and 1 are set) |
| `0x1004` fn0/fn1 | **Settled**, section 2 |
| `0x1814`/`0x1815` host count and names | **Settled**: 3 hosts, current 0, buses Bolt/BLE/BLE, names readable (15, 10, 15 characters; content redacted) |
| `0x1B04` fn2: anything left diverted? | **Settled: nothing** |
| Full feature table, `0x1701`, `0x00D1` | Table **settled** (section 1). `0x1701` and `0x00D1` are present at 0A and 16; their meaning needs calls the whitelist does not allow, so **not settled** |
| Does torque take effect while SmartShift is off? | **Cannot be settled without a write.** Note the device is in exactly that state now (`02 FF 4B`), so a torque change test would hit the Options+ workaround case |
| Which waveform the "level changed" preview plays | Cannot be settled without a write (or watching Options+) |
| Meaning of the `0x2201` v2 level byte | Cannot be settled without a write |
| `0x0003` fn0 over BLE versus Bolt | Not settled: this run was over Bolt only |
| Connect-time ordering, BLE reconnect signal | Not settled by a dump; needs Perch's log over a reconnect |
| `0x2250`/`0x2251` | Present (v1 and v0); layouts unknown, not called |

## 5. Ready for Perch

1. **Feature indexes are stable**: everything Perch uses is where the Options+ cache said; still resolve through IRoot. Do not look up or call anything at indexes `0x17` to `0x2D` or `0x00D1`.
2. **SmartShift on the MX4**: implement `0x2111` now. Read fn0 for "torque supported" (bit 0 set here) and fn1 for state; today's state is `02 FF 4B` (ratchet, SmartShift off, force 75). Show sensitivity disabled when auto-disengage is `0xFF`. Use the firmware's own fn0 defaults (auto-disengage 10, torque 75) for a "Reset" rather than `devices.json`'s 83. Treat `max_force` as information, not a limit. Perch's `0x2110` read can stay for the 3S; it correctly finds nothing on the MX4.
3. **Panel press sensitivity**: implement `0x19C0` now with fn2 decoded as `[force u16, l2 u16]` from byte 0 (no button index). Current 5576 reads back as Medium. Do not call fn5/fn6 when fn1 bit 1 is clear (fn5 is rejected on this firmware).
4. **Haptics**: read `& 0x01` for on and keep bit 1 (power save) on write. Do not call fn6 when fn0 byte 1 bit 2 is clear (it is rejected here). Consider snapping Perch's default level to a named level (Perch writes 40, which Options+ would show as none of Subtle/Low/Medium/High).
5. **Thumb wheel**: native resolution 20, diverted 120; the status byte is `00 00` now, so Perch's `r[5] != 0` invert bug is latent, not live. Still fix it to `& 0x01`.
6. **Battery**: Perch's `r[4]` percent and `r[6]` charging reads match the live layout (60 %, discharging).
7. **Easy-Switch read-out**: `0x1814` fn0 gives count and current; `0x1815` fn1 gives each host's bus (Bolt 5, BLE 4) and name length, fn3 the names in 14-byte pages. Ready for a read-only "Channel 1 of 3 (Bolt)" display. Switching stays a decision for Paul.
8. **Diversion**: nothing is diverted on the MX4 right now, so Perch currently has no bindings applied to it; applying them is the next step (with the Bolt de-duplication from the Options+ report first, although this run saw only one receiver interface).
9. **Natural scrolling**: the device's wheel invert bit is off; if Perch offers "natural" per device it must write `0x2121` itself (needs Paul's go-ahead, it is a write).
10. **Software ID clash**: Perch uses all of 1 to 15. Any future side tool, or Perch's own debug probes, can collide with Perch's pending requests; reserving one nibble in Perch (for example skip `0x0B` in its cycle) would make side tools safe without timing tricks.
