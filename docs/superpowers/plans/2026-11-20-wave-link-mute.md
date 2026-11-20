# Wave Link mute and write readback Implementation Plan

> **For agentic workers:** work task by task, commit after each, run `swift test` before every commit. Steps use checkbox syntax.

**Goal:** Perch can really mute the Elgato Wave XLR MK.2 (and other Wave devices) through Wave Link's local API, and never again reports a mute that did not happen.

**Architecture:** (1) CoreAudio writes are read back; a write the device ignores counts as failed and the control is remembered as `.ignored`. (2) A pure `RoutedAudioHardware` (RemapperCore) wraps the CoreAudio hardware and a `WaveLinkService`; Wave devices' input mute is routed to Wave Link, everything else passes through. (3) The real service is `WaveLinkClient` (app target), a JSON-RPC WebSocket client with a cached snapshot. Pure wire parsing is in RemapperCore and tested with real fixtures.

**Tech Stack:** Swift, CoreAudio, URLSessionWebSocketTask, XCTest or Swift Testing as the existing Audio tests use.

## Why (findings, 2026-11-20)

The Wave XLR MK.2 advertises a settable `kAudioDevicePropertyMute` (main element) and `VolumeScalar` on the input scope. Writes return noErr but reading back gives the old value: the driver ignores them. Its mute lives in Wave Link (`isMuted` on input `xlr1`). Perch treated "write accepted" as success, so the toggle showed Mute on while the mic stayed live.

## Wave Link API (verified against Wave Link 3.5.0)

- WebSocket JSON-RPC 2.0 on `ws://127.0.0.1:<port>`, port 1884 here (Wave Link scans upward from 1884; try 1884...1893). Identify it with `getApplicationInfo` -> `{"result":{"appID":"EWL","name":"Wave Link 3","interfaceRevision":2,...}}`.
- `getInputDevices` -> `{"result":{"inputDevices":[{"id":"Wave XLR MK.2 AAY4I54811ZNBR","isWaveDevice":true,"name":"Wave XLR MK.2","deviceType":"commonWave","inputs":[{"id":"xlr1","isMuted":false,"gain":{...},...}]}, ...]}}`. JSON key order varies between responses; non-Wave devices (`isWaveDevice:false`, id like `AppleUSBAudioEngine:...`, `generic` input id) mirror the macOS mute. Some inputs have no `isMuted` key.
- `setInputDevice` params `{"id":"<device id>","inputs":[{"id":"xlr1","isMuted":true}]}` -> result echoes `{"id":...,"inputs":[{"id":"xlr1","isMuted":true}]}`. Missing params -> error `{"code":-32602,"message":"Invalid params"}`.
- Notification (no id): `{"method":"inputDeviceChanged","params":{"id":"<device id>","inputs":[{"id":"xlr1","isMuted":true}]}}`. Treat any other notification whose method starts with `inputDevice` or `inputDevices` as "refetch getInputDevices".
- The CoreAudio UID is `AppleUSBAudioEngine:Elgato:Elgato Wave XLR MK.2:AAY4I54811ZNBR:1,2`. A Wave Link device matches a CoreAudio device when the Wave Link id's last space-separated token (the serial, `AAY4I54811ZNBR`) equals one of the `:`-separated components of the UID, and `isWaveDevice` is true.
- Origin: the probe sent `Origin: streamdeck://`. Check first whether Wave Link accepts a connection with no Origin header; if not, try `perch://`; only if both are refused use another value, and report exactly what was needed (do not guess further).

## Global Constraints

- No em dashes in docs or UI copy. Australian English.
- Main thread only for the AudioHardware seam; the WebSocket callbacks arrive on a background queue and must hop to main before touching state.
- RemapperCore has no CoreAudio and no AppKit; the real WebSocket client lives in `Sources/TrackballRemapper/Audio/`.
- Tests never touch a real audio device or a real Wave Link. Never write to the user's real devices in tests.
- No polling when no Wave device is connected. While one is connected and Wave Link is unreachable, retry the connection at most every 5 s.
- An error reply from Wave Link must never cause a retry loop (see Task 3).
- Do not bump the version, do not push, do not touch `windows/`.
- Keep the existing Audio behaviour and tests unchanged except where this plan says otherwise.

## Review Focus

- A write that is ignored must leave the muted list honest: after a failed first mute attempt on a device whose control turns out unusable, the key is not left on the list showing "muted".
- Wave Link quits or starts while Perch runs: the XLR flips between `.mute` and `.needsWaveLink` and enforcement resumes when it returns.
- An error reply or a dropped socket never loops.
- A non-Wave device that Wave Link mirrors (Insta360, MacBook mic) must keep using CoreAudio.
- Several Wave devices at once; serial matching must not cross-match.

---

### Task 1: Write readback and the `.ignored` control

**Files:**
- Create: `Sources/RemapperCore/Audio/AudioWriteCheck.swift`, `Tests/RemapperCoreTests/AudioWriteCheckTests.swift`
- Modify: `Sources/RemapperCore/Audio/AudioModel.swift`, `AudioEnforcement.swift` (no change expected beyond using `canSilence`), `AudioController.swift`, `Sources/TrackballRemapper/Audio/CoreAudioHardware.swift`, `Sources/TrackballRemapper/Settings/AudioPage.swift`, `docs/audio.md`, the existing audio tests as needed.

**Interfaces:**
- Produces: `MuteControl` gains `.ignored` and `.needsWaveLink` (both added now) plus `public var canSilence: Bool { self == .mute || self == .volumeOnly }`. `AudioWriteCheck.muteStuck(wanted: Bool, read: Bool?) -> Bool` (true when the read matches or is nil, meaning unverifiable) and `AudioWriteCheck.volumeStuck(wanted: Float, read: Float?) -> Bool` (tolerance 0.02; nil read counts as stuck).

- [ ] **Step 1: Tests first** for `AudioWriteCheck` (matches, mismatches, nil, tolerance edges), and controller tests with the existing fake: a muted write the fake reports as refused leaves the key off the list when the device's control afterwards is not `canSilence`; `setMuted(true)` on a device whose control is `.ignored` or `.needsWaveLink` returns the "Could not change" text and does not touch the list; `setMuted(false)` on such a device still clears the list; `mutePlan` and `releasePlan` write nothing for `.ignored` and `.needsWaveLink`.
- [ ] **Step 2: Implement.** In `AudioController.setMuted`, the guard uses `!canSilence`. After a failed mute write, re-read the device from `hardware.devices()`; if its control for the scope no longer `canSilence`, remove the uid from the list and call `settingsChanged`. In `AudioEnforcement`, `.ignored` and `.needsWaveLink` fall in the `.none` branch.
- [ ] **Step 3: CoreAudio readback.** In `CoreAudioHardware.setMuted` and `setVolume`: after a successful write, read the level back with the existing `level(key)`; if `AudioWriteCheck` says it did not stick, wait 50 ms on the main thread and read once more; still not stuck means the write failed: insert the key in an in-memory `ignored: Set<AudioKey>`, log it with `Log.info`, schedule one coalesced `onChange`, and return false. `devices()` reports `.ignored` for a scope whose key is in `ignored` (only when the control would otherwise be `.mute` or `.volumeOnly`). A key leaves `ignored` when its device disappears from the device list. Update the `AudioHardware` doc comment: false now also means the device ignored the write.
- [ ] **Step 4: UI.** `AudioPage` (and the menu model's rows, wherever `.none` is handled) treats `.ignored` like `.none` with the text "macOS can't mute this device: it ignores the change" and `.needsWaveLink` with "Open Wave Link to mute this device". The accessibility hint carries the same text. Add both to the existing accessibility check wherever the `.none` text is asserted (`PresentingAccessibilityCheck.swift`).
- [ ] **Step 5:** `swift build && swift test`. Commit `Audio: read back mute and volume writes`.

### Task 2: Wave Link wire format and routing (pure)

**Files:**
- Create: `Sources/RemapperCore/Audio/WaveLink.swift` (types, wire parsing, matching), `Sources/RemapperCore/Audio/RoutedAudioHardware.swift`, `Tests/RemapperCoreTests/WaveLinkTests.swift`, `Tests/RemapperCoreTests/RoutedAudioHardwareTests.swift`
- Modify: `Tests/RemapperCoreTests/AudioTestSupport.swift` (a fake `WaveLinkService`)

**Interfaces:**
- Produces:
```swift
public struct WaveLinkInput: Equatable, Sendable { public var deviceID: String; public var inputID: String; public var isWaveDevice: Bool; public var isMuted: Bool }
public protocol WaveLinkService: AnyObject {
    var isReachable: Bool { get }
    var inputs: [WaveLinkInput] { get }                    // only inputs that report isMuted; empty when unreachable
    func setMuted(_ muted: Bool, deviceID: String, inputID: String) -> Bool   // false when it cannot be sent
    var wantsConnection: Bool { get set }                  // set by RoutedAudioHardware: true while a Wave device is connected
    var onChange: (() -> Void)? { get set }
}
public enum WaveLinkWire {
    static func applicationInfoRequest(id: Int) -> String
    static func inputDevicesRequest(id: Int) -> String
    static func setMutedRequest(id: Int, deviceID: String, inputID: String, muted: Bool) -> String
    static func isWaveLink(applicationInfo: Data) -> Bool          // appID == "EWL"
    static func parseInputs(_ result: Data) -> [WaveLinkInput]     // from a getInputDevices response
    static func applyChange(_ params: Data, to inputs: [WaveLinkInput]) -> [WaveLinkInput]  // inputDeviceChanged
    static func message(_ data: Data) -> WireMessage               // .response(id, ok: Bool), .notification(method), .other
}
public enum WaveLinkMatch {
    static func input(forUID uid: String, in inputs: [WaveLinkInput]) -> WaveLinkInput?   // serial rule above; isWaveDevice only
    static func looksLikeWaveDevice(uid: String, name: String) -> Bool   // uid hasPrefix "AppleUSBAudioEngine:Elgato:" and name contains "Wave"
}
public final class RoutedAudioHardware: AudioHardware {
    public init(base: AudioHardware, waveLink: WaveLinkService)
}
```
(Mark the members `public` as needed for the app target.)

- [ ] **Step 1: Tests first.** Wire: parse the real response fixtures (inline JSON strings in the test: the XLR with `isMuted:false`, an Insta360 mirror with `isMuted:true` and `isWaveDevice:false`, a device whose input has no `isMuted`, the key order shuffled), `applyChange` updates one input and ignores an unknown device, `message` classifies a response, an error response (`ok: false`), a notification. Match: the XLR UID matches only its own serial; a second Wave device with a different serial does not cross-match; a mirrored non-Wave device never matches; `looksLikeWaveDevice` true for the XLR UID and false for the Wave Link virtual devices and the Insta360. Routing (fake base + fake service): reachable and matched -> input mute is `.mute`, `level` comes from Wave Link, `setMuted` goes to the service not the base, `setVolume` returns false for the routed key, output scope and every other device pass straight through; unreachable and looks like Wave -> input `.needsWaveLink`, the base is never written; unreachable and not Wave -> unchanged; `wantsConnection` true exactly while a Wave-looking device is in the base list; `onChange` fires when either the base or the service reports one.
- [ ] **Step 2: Implement.** `RoutedAudioHardware` sets `base.onChange` and `waveLink.onChange` to call its own `onChange`. Parse with `JSONSerialization` (key order varies; never match on text).
- [ ] **Step 3:** `swift build && swift test`. Commit `Audio: Wave Link wire format and routing`.

### Task 3: The real client, wiring, docs

**Files:**
- Create: `Sources/TrackballRemapper/Audio/WaveLinkClient.swift`
- Modify: wherever `CoreAudioHardware()` is created and handed to `AudioController` (find with grep; `AppDelegate.swift`), `docs/audio.md`, `docs/material.md` only if it lists the `.none` text, `Sources/TrackballRemapper/SelfTest.swift` only if a self-test enumerates MuteControl.

**Interfaces:**
- Consumes: `WaveLinkService`, `WaveLinkWire`, `RoutedAudioHardware` from Task 2.
- Produces: `final class WaveLinkClient: WaveLinkService` and the app creating `RoutedAudioHardware(base: CoreAudioHardware(), waveLink: WaveLinkClient())`.

- [ ] **Step 1: Implement `WaveLinkClient`.** Main-thread API. While `wantsConnection` is true and not connected, try ports 1884 through 1893 in turn (one `getApplicationInfo` each, 1.5 s timeout, `isWaveLink` must pass), then `getInputDevices`, then keep the socket open for notifications. Origin header per the plan note. Cache `inputs`; `setMuted` sends `setInputDevice`, updates the cache optimistically and fires `onChange`. Notifications: `inputDeviceChanged` -> `applyChange`; any other `inputDevice*` notification -> refetch. On an error reply to a write, or a socket failure: drop to a resync (`getInputDevices` if still connected, else disconnected and `inputs` empty), and fire `onChange` at most once; after an error reply, suppress further writes to the same device for 5 s (return false from `setMuted`) so enforcement cannot loop. Disconnect fires `onChange` once (so the page shows `.needsWaveLink`). When `wantsConnection` becomes false, close the socket and stop retrying. Ping or a receive failure detects Wave Link quitting. Retry every 5 s only while `wantsConnection` and not connected.
- [ ] **Step 2: Wire it** in the app delegate where the audio hardware is created. Log (`Log.info`) connect, disconnect and refused writes, without device serials in the log text.
- [ ] **Step 3: Live check against the real Wave Link, read-only.** Add a dev-only way to exercise the client without touching the user's mic: a `--wavelink-probe` command-line flag in the app (or an existing self-test hook if there is one) that connects, prints the parsed inputs, and exits; it must not write. Run it and record the output. Do NOT send a mute write to the real XLR; the lead will hand-check that.
- [ ] **Step 4: Docs.** `docs/audio.md`: a "Wave devices (Elgato Wave XLR, Wave:3)" section: why CoreAudio cannot mute them, that Perch mutes through Wave Link's local API while Wave Link is running, the greyed text when it is not, that nothing is stored, hand-check items (mute the XLR from the panel and confirm Wave Link shows it muted and Voice Memos records silence; quit Wave Link and see the greyed text; reopen it and see the mute applied if the XLR is on the list; unplug and replug), and the readback behaviour for any device that ignores writes. No em dashes.
- [ ] **Step 5:** `swift build && swift test` (whole suite). Commit `Audio: mute Wave devices through Wave Link`.
