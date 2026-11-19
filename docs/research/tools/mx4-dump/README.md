# mx4-dump

A small, standalone, read-only HID++ 2.0 dump for the Logitech MX Master 4. It is not part of Perch and shares no code with it. It was written and run once on 2026-11-19 to settle the open questions in `../../2026-11-19-mx-master-4-reverse-engineering.md`; the decoded results are in `../../2026-11-19-mx-master-4-live-dump.md` and the raw (redacted) replies in `dump-2026-11-19.txt`.

## Build and run

```sh
swiftc -O -o /tmp/mx4-dump mx4-dump.swift     # build outside the repo
/tmp/mx4-dump --self-test                      # whitelist check only, opens nothing
/tmp/mx4-dump --slot 1 --out dump.txt          # the dump (slot = Bolt device index, tried first)
```

No packages, only Foundation and IOKit. Every run starts with the self-test and exits before touching any device if it fails.

## How it talks to the mouse

* Opens the Logitech vendor HID++ interfaces the same way Perch does: `IOHIDManager`, vendor `0x046D`, primary usage page `0xFF00` (Bolt receiver `046D:C548`) or `0xFF43` (Bluetooth), with a maximum output report of at least 19 bytes (the long report `0x11`; on this receiver the interface reports primary usage `0x0001`). The manager is opened with `kIOHIDOptionsTypeNone`, so it is shared with Perch and never seized.
* Long reports only: `[0x11, deviceIndex, featureIndex, fn << 4 | swid, params...]`, 20 bytes.
* Device index: pings the `--slot` index first (Perch's log says the MX Master 4 is slot 1) and stops at the first slot that answers; other slots are tried only if that one does not. Over Bluetooth the index is `0xFF`.
* Software ID `0x0B` for every request. Perch cycles software IDs 1 to 15 (and uses `0x0E` for its synchronous release), so there is no nibble Perch never uses. Replies are therefore matched on device index, feature index, function and software ID together, anything else is ignored, and the run was started two seconds after Perch's 120-second status refresh so the two never had requests in flight together. Software ID 0 is never used, because Perch treats software ID 0 replies as device notifications.
* One request in flight at a time, 500 ms timeout, at most 2 retries on silence. A HID++ error reply counts as an answer. If a request gets no answer after the retries the whole dump stops and says so.
* Feature indexes are always looked up through IRoot; nothing is hard-coded.

## The whitelist

`send` refuses any (feature ID, function) pair not listed here, before a byte is written. The `--self-test` proves it refuses `0x19B0` fn2/fn4/fn5, `0x19C0` fn3/fn4/fn6, `0x2111` fn2, `0x2110` fn1, `0x2121` fn2, `0x2150` fn2, `0x2201` fn3, `0x1B04` fn3, `0x1814` fn1/fn3, `0x1815` fn4, `0x0003` fn2, any DFU feature (`0x00D1`, `0x00C3`), `0x1D4B`, `0x0020` and `0x8100`.

| Feature | Functions sent | Why each is a getter |
|---|---|---|
| `0x0000` IRoot | fn0 GetFeature(id), fn1 GetProtocolVersion (ping) | Lookups. fn1's third byte is ping data that is echoed back |
| `0x0001` IFeatureSet | fn0 GetCount, fn1 GetFeatureID(i) | Read the feature table |
| `0x0003` DeviceFwInfo | fn0 GetDeviceInfo, fn1 GetFwInfo(entity) | Read entity count, model and firmware versions. fn2 (serial number) is excluded; the 4-byte unit ID in fn0 is redacted before printing or saving |
| `0x0005` DeviceNameType | fn0 GetNameLength, fn1 GetName(offset), fn2 GetType | Read name and type |
| `0x2111` SmartShift with tunable torque | fn0 GetCapabilities, fn1 GetRatchetControlMode | Named Get in the agent symbols (RE report section 1); fn2 is the set |
| `0x2110` SmartShift | fn0 GetRatchetControlMode | 3S-style get; absent on the MX4, so never sent there |
| `0x2121` Hi-res wheel | fn0 GetWheelCapability, fn1 GetWheelMode | Solaar's capability and mode reads; Perch already reads fn1. fn2 is SetWheelMode and is excluded |
| `0x19B0` Haptics | fn0 getCapabilities, fn1 getHapticConfig, fn3 getHapticInfo, fn6 getPlayingWaveForm | Named get in the agent (RE report section 2). fn2 set, fn4 play, fn5 stop are refused. fn6 answered "invalid function" on this mouse and Perch's policy never sends it |
| `0x19C0` Force-sensing button | fn0 getCapabilities, fn1 getButtonCapabilities(b), fn2 getButtonConfig(b), fn5 getLayerConfig(b) | Each is named get in the agent (RE report section 3). fn3 set, fn4 reset, fn6 setLayerConfig are refused. fn5 answered "invalid function" on this mouse and Perch's policy never sends it |
| `0x2150` Thumb wheel | fn0 GetThumbwheelInfo, fn1 GetThumbwheelStatus | Named Get (RE report section 4); fn2 SetThumbwheelReporting is refused |
| `0x1004` Unified battery | fn0 GetCapabilities, fn1 GetStatus | Reads. (`0x1001` fn0 GetBatteryVoltage only if `0x1004` were absent) |
| `0x1814` Change host | fn0 GetHostInfo, fn4 GetCapabilities | Reads. fn1 SetCurrentHost (switches the mouse away) and fn3 SetCookie are refused; fn2 GetCookies is not needed and not sent |
| `0x1815` Hosts info | fn0 GetFeatureInfos, fn1 GetHostInfos(host), fn3 GetHostFriendlyName(host, offset) | Reads. Name bytes are redacted. fn2 GetHostDescriptor is not sent (it can hold host addresses) |
| `0x2201` Adjustable DPI | fn0 GetSensorCount, fn1 GetSensorDpiList, fn2 GetSensorDpi | Reads; fn3 SetSensorDpi is refused |
| `0x1B04` Reprog controls v4 | fn0 GetCount, fn1 GetCtrlIdInfo(i), fn2 GetCtrlIdReporting(cid) | Reads; fn3 SetCtrlIdReporting (divert) is refused, so nothing is diverted or released |

Other features in the table (`0x1D4B`, `0x0020`, `0x0021`, `0x1701`, `0x00D1`, `0x2250` and so on) are only looked up with IRoot GetFeature; none of their functions is called. No battery-saving, DFU or firmware function is reachable.
