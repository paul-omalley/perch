# Audio: quick device switching and persistent mute (design)

Status: approved by Paul on 2026-11-18. Mac only (Windows follows later, if wanted).

## Intent and why

Paul uses FineTune only to (1) switch the default input and output device and (2) mute sources. FineTune's own audio routing and effects cause weird problems (for example the 2026-10-20 mic echo). Perch should do those two jobs and nothing else, from the menu bar, so FineTune can be removed.

## Goals

- Menu bar **Output Device** and **Input Device** submenus, built like the Keep Awake submenu: a checkmark on the current default, click to make a device the default.
- A **Mute** checkmark per device, outputs and inputs alike. Muting is a **persistent rule**: a muted device stays muted whenever it appears, becomes the default, or macOS or another app unmutes it. Main case: headphones disconnect, macOS falls back to the MacBook speakers, and the speakers are still muted.
- A settings **Audio** page: per-device "Show in menu" switch (so Zoom's virtual device can be hidden), the muted list, and a master "Keep muted devices muted" switch.
- Hidden devices stay hidden from the menu even when they are the current default (the current default is still shown as a status line so nothing is invisible).

## Non-goals and anti-goals

- No audio routing, no virtual driver, no effects, no EQ, no per-app volume, no volume slider. Perch never sits in the audio path.
- Anti-goal: a mute that silently fails. A device with no usable mute control must be shown honestly (see Decisions).
- Anti-goal: fighting the user. Turning the master switch off or unticking a device stops all enforcement and restores nothing surprising.

## Constraints

- macOS 26 only, Swift 6 package, `RemapperCore` for pure logic (Swift Testing), app code in `Sources/TrackballRemapper/`.
- Follow the existing patterns: the config file (`AppConfig`) plus the settings-table schema in `docs/schemas/settings/*.json` and `tools/gen_settings_tables.py --check`, a service owned by `AppDelegate`, thin hooks, pure decision logic in RemapperCore.
- Tests never touch the real audio devices (a seam over CoreAudio, fakes in tests). Test copies must not disturb Paul's real audio setup.
- Menu must work as a native `NSMenu` now. The Material Expressive project will later move it into a custom panel, so the menu-building code takes a plain model (devices, flags, callbacks), not AppKit types.

## Approaches considered

1. **CoreAudio HAL directly (chosen).** `AudioObject` property reads and writes plus property listeners. No driver, nothing in the audio path. Cheap, no new permissions for output or device switching.
2. Shell out to `SwitchAudioSource` or AppleScript. Rejected: extra dependency, no change events, cannot enforce a persistent rule.
3. Virtual aggregate or loopback device that Perch controls. Rejected: that is FineTune's model and the source of its problems.

## Decisions

- **Identify a device by its UID** (`kAudioDevicePropertyDeviceUID`), never by the numeric id, which changes between plugs and reboots. Config stores UIDs plus the last-seen display name.
- **Mute mechanism:** use `kAudioDevicePropertyMute` on the master or per-channel element when it is settable. If the device offers only a volume scalar, fall back to saving the volume and setting it to 0, restoring the saved volume on unmute. If neither exists, the device shows no Mute checkbox and the Audio page says why.
- **Enforcement:** a property listener on the device list, the default output and input devices, and each muted device's mute (and volume, for the fallback) property. On any change, a pure rule decides which muted devices are not muted and re-mutes them. Guard against feedback loops (ignore changes Perch itself made) and rate-limit.
- **Input mute** uses the same mechanism on the input scope.
- **Visibility** is a separate hidden-UIDs list from the muted list.
- **Config shape (flat, quantised like the Momentum keys):** `audio.enabled`, `audio.keepMuted`, `audio.hiddenDevices: [UID]`, `audio.mutedOutputs: [UID]`, `audio.mutedInputs: [UID]` (two lists because mute is per scope and a headset has both; the plan's ruling R-A1), with the settings table and API paths generated from `docs/schemas/settings/audio.json`. Store nothing at defaults.
- **Menu rows:** device name with the default checked; the mute control is a second item (or a modifier-less sub-row) per device, labelled "Muted" with a checkmark. Disconnected muted devices are listed on the Audio page only.
- **Feedback:** a toast via the existing `flash` ("Muted MacBook Pro Speakers", "Output: AirPods Pro").

## Left to the builder

Exact CoreAudio listener plumbing, how the mute row is laid out in the `NSMenu`, the Audio page layout (follow the current design system), default-off or default-on for the feature (recommend: submenus on, nothing muted until Paul ticks it), test seam shape, and hand-test checklist in `docs/audio.md`.

## Hand tests (for Paul, real hardware)

Switch output and input from the menu; mute the speakers, unplug headphones, confirm the speakers stay muted; unmute from the system menu and confirm Perch re-mutes; hide a device and confirm it leaves the menu; a device with no mute control.
