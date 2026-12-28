# Feature progress (the E to M list)

Read this first in a new session. One feature at a time, each with its own minor version, branch and PR, merged before the next starts.

## Done

| Feature | Version | Notes |
|:--|:--|:--|
| A Reversible Scenes | 2.16.0 | |
| B Talk Timer | 2.17.0 | |
| C Desk KVM | 2.18.0 | |
| D Hold-to-peek cheat sheet | 2.19.0 | fixes in 2.19.1 |
| E part 1: live annotation | 2.20.0 | `docs/live-draw.md` |
| E part 2: live zoom that shows in shares | 2.21.0 | Windows: the magnifier lens drawn by the Magnification control (`Overlay/ShareableLens.cs`). Full-screen transform does **not** show in shares. |
| F cover boxes and privacy curtain | 2.22.0 | `docs/screen-cover.md`. Solid boxes only; tied to Scenes; boxes kept per computer. |
| G Teleprompter v2 | 2.23.0 | `docs/teleprompter.md`. Slides are followed by counting clicks. |
| M in-app updater | 2.24.0 | `docs/updates.md`. Done early at the user's request. Needs a published release with update files. 2.24.0 is published and installed. |
| H push-to-talk and push-to-mute | 2.25.0 | `docs/audio.md`. Default input; rests muted after talk is used. |
| I input extras: axis lock, ratchet toggle, modifier triggers, button chords | 2.27.0 to 2.29.0 | Per-mouse acceleration deferred until there is a Mac. |
| J low-battery notices, Windows shortcuts on the Mac | 2.30.0, 2.31.0 | The Mac catch-up items are not built. |
| Start at login fix, translated shortcuts | 2.31.1, 2.32.0 | |
| K Stream Deck and Raycast | 2.33.0, 2.34.0 | Not tried on a real Stream Deck or in Raycast. |
| L `perch mcp` | 2.35.0 | `docs/mcp.md`. Not tried with an assistant against a real Perch. |
| Desk KVM and HDR | 2.36.0 | |
| Six hubs on Home, pages that widen with the window | 2.37.0 | Mac written blind: the hubs, and the two or three columns of sections (`SectionColumns`) |

## Next

* Build and check the Mac app, then the Mac catch-up items of J (set-up checks, smooth scrolling presets, one-shot modifiers in the VIA key picker, a single-file `--diagnose`).
* Deferred: per-mouse pointer acceleration.

## Not built on a Mac

No Mac is available, so none of this has been compiled or its Swift tests run:

* 2.20.0 to 2.37.0: every Mac change, including `McpServer.swift` and `McpServerTests.swift`.
* All Mac changes from 2.18.1 to 2.19.1 (2.16.0 to 2.18.0 were probably never tested there either).
* 2.27.0: `ScrollConverter` axis lock, `toggleRatchet` in the catalogue, `Engine` and `AppDelegate`, `AxisLockTests.swift`.
* 2.26.0: `restoreSwitches` in `DesktopSettings`, `DesktopService`, `AppDelegate` and the Hide Desktop page.
* 2.25.0: `RemapperCore/Audio/MicHold.swift`, `holdMute` in `AudioController`, `TrackballRemapper/Audio/MicService.swift`, hot keys, engine and Audio page wiring, `MicHoldTests.swift`.
* 2.24.0: `RemapperCore/UpdateCheck.swift`, `TrackballRemapper/Updates.swift`, its menu item and settings section, `UpdateCheckTests.swift`.
* 2.23.0: `RemapperCore/Teleprompter/SlideFollow.swift`, the follow-slides monitor and badge drawing in the teleprompter, its setting and page row, the Home tile and `SlideFollowTests.swift`.
* 2.22.0: `RemapperCore/ScreenCover.swift`, `ZoomTools/CoverService.swift`, its wiring, the Scenes field and `ScreenCoverTests.swift`.
* 2.20.0: `RemapperCore/LiveDraw.swift`, `ZoomTools/LiveDrawOverlay.swift`, the live-draw wiring (service, hot keys, menu panel, page, actions, automation), `LiveDrawTests.swift`. Not added: an Apple Shortcuts intent for live draw.

## Unverified by hand

* 2.27.0: the axis lock with a real ball, and the ratchet toggle on a real MX Master.
* 2.26.0: Hide Desktop and Focus Dim coming back after a restart, and the option to stop that.
* 2.25.0: push-to-talk and push-to-mute on a real microphone, the pill, the shortcuts and the lost-release paths.
* 2.24.0: downloading and installing an update (no release has update files yet).
* 2.23.0: following a real slideshow or clicker, the Home tile and the settings row.
* 2.22.0: the Windows cover windows were checked on their own on two displays (click-through, curtain blocks clicks, editor saves). Not tried: drawing boxes with a real mouse, shortcuts, tray, page, Scenes, or what a viewer sees in a call.
* 2.21.0 lens: checked in a Google Meet call on Windows. The viewer saw it follow the pointer, the hidden teleprompter stayed out of it, and it faded out (a little steppy in Meet). Run from a test harness, not the installed app. Not tried: Teams or Zoom, two monitors, other lens shapes, the ring lens.
* Live draw (`docs/live-draw.md`, Not yet tried by hand).
* D and earlier: see each feature's own doc.

## Working notes (Windows PC)

* .NET 8 SDK, `gh`, Node and `jq` are installed. The repo has `core.autocrlf=false`; generated files and golden help must stay LF (the Python generators write CRLF on Windows, so strip it).
* After adding a command: `python tools/gen_automation_tables.py --golden --perch <windows perch.exe>`, `python tools/gen_settings_tables.py`, `python windows/tools/gen_catalog.py`.

## 2.28.0: modifier + button/wheel

- Done: `modifierBindings` section on both platforms, engine matching, sync, editor on the Buttons page.
- Next: 2.29.0 button chords, 2.30.0 per-mouse acceleration. Later versions follow on.
- Gaps: not in the automation API, `perch` or the cheat sheet.
- Unverified: holding Ctrl/Alt/Shift/Win with a real button and wheel (including that Start and app menus do not open); the editor.
- Mac not compiled: ModifierBindings.swift, Config, SyncItems, Engine.current, ButtonsPage.

## 2.29.0: button chords

- Done: `hold` on `modifierBindings` entries, both engines, editor.
- Next: 2.30.0 per-mouse acceleration (test the trackpad effect first).
- Gaps: starters are middle/back/forward only; a button Perch diverts from the device (Logitech, IST Pro driver) reports differently and may not start a chord.
- Unverified: any chord with a real mouse. Mac not compiled.

## 2.30.0: low-battery notices

- Done: opt-in notice at 20% and 10%, both platforms.
- Next: 2.31.0 Windows to Mac shortcut translation; 2.32.0 Mac catch-up is held until a Mac is available; then K.
- Deferred: per-mouse acceleration (made no noticeable difference on this PC and there is no trackpad to protect; revisit on a Mac).
- Unverified: a real notification. Mac not compiled.

## 2.31.0: Windows to Mac shortcut translation

- Done: parity gap A8, both directions now. Mac only.
- Next: K (Stream Deck and Raycast). 2.32.0 Mac catch-up stays held until a Mac is available.
- Gaps: the API description still ignores a Windows shortcut on the Mac.
- Mac not compiled or tested: WindowsShortcut.swift and its tests, Engine, MacroPlayer, ButtonRow, CheatSheet, ButtonsPage.
- Also in 2.31.0: fixed the Windows tray panel hanging off the screen on its first open (unverified by hand).
- 2.31.1: fixed Open Perch at login on Windows (stale or disabled entry). Not yet tried by hand: signing out and in.
- 2.32.0: translated shortcuts (Windows: Mac-style; Mac: Windows-style). Not yet tried by hand; Mac not compiled. On the Mac, redo and custom targets use US key positions, so non-QWERTY layouts need checking. The Mac catch-up (held until a Mac is available) moves to a later version.
- 2.33.0: K part 1, the Stream Deck plugin on /v2 with events, Scene and Teleprompter buttons, a workspace list. Tested against the mock only; not yet tried on a real Stream Deck or a running Perch. Next: audio commands, Audio buttons, dials and Raycast (2.34.0), then perch mcp (2.35.0).
- 2.34.0: K part 2, audio commands on both platforms, Stream Deck Audio button and dials, Raycast commands. Mac not compiled or tested (AudioController.command, its test, CommandSpecs, AutomationExecutor). Not yet tried by hand: any real audio device, a real Stream Deck or dial, Raycast. Next: perch mcp (2.35.0).
