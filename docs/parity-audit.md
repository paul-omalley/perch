# Perch parity audit: Mac against Windows

Audited on 2026-10-25 from the working tree at commit `8c6e912` (Mac 2.8.2 and Windows 2.8.2), which also holds some uncommitted edits under `windows/`. Read-only: nothing was built, run or changed. Every claim below comes from reading code, not only docs. Where I could not settle something from code, it says so.

**Update (Windows 2.15.0 parity pass, `windows-2.15-parity` branch):** Windows now covers the macOS `2.9.1` through `2.15.0` additions: SyncGuard (v2.9.2), Open Finder/Downloads/Home actions (v2.9.4), Keep Awake "Let the display sleep" (v2.10.1), zip bag icon / updated tray art / coffee beans awake badge, Material 3 Expressive theming with bundled Roboto Flex fonts, calmer Home layout, title-strip Zoom/Draw/Break and WPF popup tray panel, Logitech MX Master 4 (`0x2111` SmartShift, haptics, Easy-Switch), Actions Ring radial menu, Mouse-style gestures, Momentum inertia scrolling and cursor coast, Audio switching (WASAPI + tray subpages), persistent mute and Elgato Wave Link integration, Hyper Key and four-modifier shortcuts, and the Teleprompter (`PdfPig` PDF/Office/HTML/RTF/Markdown import, script cleaner, `WDA_EXCLUDEFROMCAPTURE` probe and optional local `Whisper.net` voice follow with on-demand GGML models). Automated builds, codegen checks and unit tests run on Linux; desktop rendering, screen-share capture exclusion, microphone/WASAPI switching, Wave Link sockets, HID++ haptics, Precision Touchpad coasting and live installer execution still require testing on a real Windows PC.

**Update (keyboards and sync pass, uncommitted work in the `parity-keyboards` worktree):** A2 (keyboard state in Backup, Sync and History, waiting keyboards, sealed macros, device names), A3 (Vial macros), A9 (a read-only Firmware page, with the reasons flashing is not offered on Windows), A11 (Typing Test keyboard) and the keyboard parts of A15 (Shifted symbols, bytes in hex, card picture, `registry/*` names) are built on Windows; none of it has been run on a Windows PC or a real keyboard, and each is described in `windows/docs/keyboards.md` and `windows/docs/sync.md`. The table rows and sections below are as audited, before this pass. One difference stays on purpose: History on Windows never keeps macros on disk (the Mac's keeps the raw macro buffer).

How to read it:

* **Gap size**: none, small (a row, a button, a few hours), medium (a page or a flow, one to three days), large (a subsystem, four days or more).
* **Effort** in section A uses the same words.
* "Mac only" means the Mac has it and Windows does not. Anything that exists on both but behaves differently says how.

Method: Mac inventory from `README.md`, `docs/*.md`, `Sources/TrackballRemapper/Settings/*.swift`, `AppDelegate.swift`, `Sources/RemapperCore/*`. Windows inventory from `windows/README.md`, `windows/docs/*.md`, and the page classes and registries in `windows/src`. I extracted every control title from both sides and diffed them, then opened the code behind each difference.

---

## 1. Summary table

### Shell, Home and Perch Settings

| Feature | Mac | Windows | Gap | Notes |
|:--|:--|:--|:--|:--|
| Home (header, Needs attention, Quick actions, three hubs, chips with battery) | Yes | Equivalent | none | Same quick action ids, edit sheet, reorder, reset, workspace tiles (`Perch.Pointer.Core/Home.cs` mirrors `RemapperCore/Home.swift`). |
| Navigation (back button named for where it goes, device sidebar only inside a device, shortcuts) | Yes | Equivalent | none | Ctrl in place of Command. Windows adds a drawer under 860 wide. |
| Search palette (pages, about 70 settings, commands, workspaces, devices) | Yes | Equivalent | none | Same catalogue ids. Mac-only entries are listed in `SearchCatalog.MacOnlySettings` with reasons. |
| Undo toasts, drag to reorder, previews, typeable sliders | Yes | Equivalent | none | Checked each undo in the Mac list: all present on Windows (macro, workspace, Keep Awake schedule, button clear, forget mouse, quick actions reset). |
| Haptics (Force Touch) | Yes | n/a | n/a | See B. |
| Welcome window on first launch | Yes (permissions, start at login) | None | small | Windows only seeds a starter config (`Program.SeedConfigIfMissing`). |
| Perch Settings: permissions | Yes | n/a | n/a | Windows has no permission model. |
| Perch Settings: appearance, open at login | Yes | Equivalent | none | |
| Perch Settings: menu bar picture (6 choices) | Yes | Single tray icon, plus Keep Awake icon style | small | Awake style exists on both. Windows has no picture choice. |
| Perch Settings: Dock icon | Yes | n/a | n/a | |
| Perch Settings: interface font (10 choices) | Yes | None (system font) | small | Low value. |
| Perch Settings: reset everything to defaults | Yes | None | small | Windows has Reload and Open folder only. |
| Perch Settings: open config in editor, show in Finder | Yes | "Reload", "Open folder" | small | Different buttons, same job. |
| About page / update check | Standard About panel (Dock menu), no update check | "About" text with version, no update check | none | Neither side checks for updates. Windows ships Velopack (`VelopackApp.Build()` only, no `UpdateManager` call). |
| Tray menu / menu bar panel (Mac) | See next rows | | | |
| Menu: connected devices with battery, "New mouse found" | Yes | None | small | `TrayIcon.cs` lists no devices. |
| Menu: Stop all macros | Yes (when macros exist) | None (Macros page only) | small | |
| Menu: "Start a break for 5/10/15/20/30 min" | Yes | Start and End only | small | |
| Menu: Pause, toggles, Keep Awake, Always On Top, Workspaces, Zoom and Draw | Yes | Equivalent | none | |
| Menu: "Quit ELECOM Mouse Assistant" button | Yes | Notice on Home only | small | |

### Buttons, mice and pointer features

| Feature | Mac | Windows | Gap | Notes |
|:--|:--|:--|:--|:--|
| Buttons page: picture with pins, list, inspector, per-device, per-app inheritance, Clear, Leave alone | Yes | Equivalent | none | Windows pins for IST Pro, HUGE and the Logitech models are the Mac's positions. |
| **Pointer actions in the action picker: Highlighter / magnifier, Slow pointer, Scroll mode, Gesture button, Short press and long press** | Yes (own editors: hold or toggle, speed, swipe distance, trail, per-direction actions, hold time) | **Cannot be created or edited.** They run if present in the config | **large** | `ActionPickerWindow.Build` skips every catalogue entry whose spec is null, and these six are null in `MacCatalog.g.cs`. No editor exists anywhere in `Perch.Windows` or `Perch.Pointer`. A binding made on the Mac loads and runs. `windows/docs/pointer.md` test steps 3 to 7 describe a flow the UI does not offer. |
| Haptic pulse action | Picker | Logitech Controls page only | small | Windows has its own picker there. |
| Shortcut action: record by pressing keys | Yes | Typed text ("ctrl+alt+t") | small | |
| Shortcut recorded on the other platform | n/a | Mac key code and modifiers are not translated | small | `ActionPlanner.PlanShortcut`: "A macOS keyboard shortcut cannot be run on Windows". `MacKeyMap` already maps Mac codes for hot keys. The Mac ignores Windows `Target` shortcuts too. |
| Action catalogue coverage | All | All but 8: App Expose, next/previous window, hide app, hide others, Dock, Look Up, screenshot timer | n/a | Correct and explained in `WindowsTable.cs`. OCR and colour picker rely on PowerToys shortcuts. |
| App scope: add from running apps or disk, friendly name, "Remove profile" with undo | Yes | Typed process name in a combo, plus "Use the app in front". No remove | small | `ButtonsPage.cs` lines 53 to 76. |
| ELECOM IST Pro buttons and three CPI stages | Direct HID | Ordinary mouse input, plus keys stored on the mouse for buttons 6 to 8; CPI over HID | n/a | Mouse Assistant is needed once, to store the keys. See B. |
| Other mice: detect, register, rename, hide or ignore, forget | Set-up card (Set Up, Ignore, Not Now) | Auto-listed, rename, Hide, Forget, ELECOM model picker | small | Different flow, same result. |
| Other mice: online lookup, photo choose, cut-out, crop, arrange pins; ELECOM catalogue pictures and pins | Yes | None | medium | `devices.md` "Not done". Low value now. |
| Mac device names and button names (`registry/*` sync items) applied | Yes | Carried through, never applied | small | `sync.md`: "carried through untouched, not applied". |
| Smooth scrolling per mouse | Yes (Glide, Distance, Acceleration, trackpad-style phases) | Equivalent plus presets and smallest step | none | Phases are Mac only and meaningless on Windows (setting is kept, no row). |
| Wheel direction per mouse | Yes | Equivalent (Follow Windows) | none | |
| Slow pointer, scroll mode, gesture engine, highlighter engine | Yes | Equivalent runtime | none | See the picker gap for how they are assigned. The Mac's mouse-style gesture (`style: mouse`) is not on Windows, see item 19. |
| Effects page: spotlight, magnifier, cursor ring and presets | Yes | Equivalent | none | |
| Magnifier: "Show the pointer inside the lens" | Yes | Setting modelled (`LensShowsCursor`), no row, nothing draws it | small | |
| Magnifier: lens size presets | Yes | Zoom presets only | small | |
| Cursor ring shortcut, lens key, 3D tilt, ripple, per-button colours | Yes | Equivalent | none | |
| Logitech: MX Master 3S, Spotlight, Spotlight 2, Superstrike settings, haptics grid, on-mouse profile | Yes | Equivalent | none | Windows writes stored settings only where the device differs (safer). |
| Logitech: MX Master 4 (built-in kind, eight pins, `0x2111` SmartShift, haptics, panel press force, Easy-Switch read-out, one claim per mouse, kind migration) | Yes (`docs/mx-master-4.md`) | **Not built** | **large** | Windows still treats it as the generic `logi-mx-master-4`. The list is the Windows follow-up at the end of A. |
| **Actions Ring** (hold a button, flick to a bubble, release to run it; any button on any device; haptic ticks on the MX Master 4) | Yes (`ring` action, overlay, editor, API) | **Not built**, and the shared conformance case now lists `ring`, so the Windows conformance step "the ones that cannot run on their own" fails until A19 is done | **large** | Windows needs the action kind kept in its config first, then the overlay. |
| Logitech gesture button with raw movement | HID++ raw XY | Not requested (`Diverts.cs`), gesture motion comes from Raw Input | small, unverified | May work through Raw Input attribution. Needs hardware to prove. |
| Trackpad / touchpad gestures (16), thresholds, overlap warning | Yes | Equivalent | none | Windows only sees Precision Touchpads. See B. |
| Macros (mouse macros): format, modes, record, test, stop all | Yes | Equivalent | none | |

### Keyboards

| Feature | Mac | Windows | Gap | Notes |
|:--|:--|:--|:--|:--|
| VIA: Keys page, layers, picker, hex, mod-tap, layer-tap, knobs, layout files, local backup, undo | Yes | Equivalent | none | |
| Picker group "Shifted symbols" | Yes | None | small | `QMKKeycodes.swift` 296. |
| Picker group "One-shot modifiers" | None | Yes | none (see C) | |
| Keyboard macros on VIA boards (edit, record, save, read back) | Yes | Equivalent | none | |
| Keyboard macros on Vial boards (the Velvet) | Editable (protocol 4 and later) | Shown, never changed (`VialMacrosEditable = false`) | medium | Mac checked the bytes against Vial's reader. Windows chose to wait. |
| Lighting and Settings (definition menus), Keychron tab, Windows or macOS switch | Yes | Equivalent | none | |
| Vial: lock, settings, tap dance, combos, key overrides, alt repeat, advanced | Yes | Equivalent | none | |
| RMK native actions: read, name, edit, backup, combos, tap dance | Yes | Equivalent | none | |
| RMK native picker: raw bytes in hex | Yes | None | small | `NativeActionPicker.swift` 286. |
| Matrix Key Tester | Yes | Equivalent | none | |
| Firmware page (chip versions, Keychron STM32 DFU update, guarded) | Yes | None | medium (read-only) / large (flash) | `LightingPage` "About this keyboard" shows versions only. Docs say flashing "is not part of this". |
| History for keyboards: keys, knobs, macros, lighting, Keychron | Yes | Config only (a notice says so) | medium | `DeviceSnapshot.Keyboard` is carried but nothing supplies it. |
| Backup and Sync of keyboard state, "Keyboards waiting for you" | Yes | Carried through untouched, not applied | medium | `foreign-items.json`. |
| Sealed keyboard macros in backups | Yes (opt in, passphrase, Keychain) | Passphrase UI exists, but nothing sets `SyncFeature.MacroProvider` | small | Windows can open a Mac's sealed file only to check the passphrase. |
| Keyboard card picture (choose photo) | Yes | None | small | |
| Keyball61 as one device | Yes | Equivalent | none | |

### Health, tests and tooling

| Feature | Mac | Windows | Gap | Notes |
|:--|:--|:--|:--|:--|
| History for mice | Yes | Equivalent | none | |
| Health: battery history and days-left estimate | Yes | **Never records a reading** | small | `BatteryStore.Record` has no caller in `windows/src`. The page waits for a writer. |
| Health: report-rate test | Yes | Equivalent | none | |
| Health: key use counts, most pressed, chatter | Yes | Equivalent | none | |
| Health: key use heatmap and never-pressed keys | Yes | Left out | small | Needs base-layer codes from the board. |
| Health: Set-up checks | None | Yes | none (see C) | |
| Key Tester (any keyboard) | Yes | Equivalent | none | Windows only sees keys while Perch is in front. |
| Typing Test (modes, adaptive, symbols, history) | Yes | Equivalent except on-screen keyboard | small | "Show keyboard" lighting the next key is Mac only. |
| End-to-end self-test (`--selftest` posts every action and watches the events) | Yes | `--selftest-ui` builds pages; feature checks cover pure parts | medium | Dev tooling only. |

### Presenting and automation

| Feature | Mac | Windows | Gap | Notes |
|:--|:--|:--|:--|:--|
| Keystrokes (caps, sounds, seven packs, bell, shortcut) | Yes | Equivalent | none | Same packs from `Resources/KeyboardSounds`. |
| Keep Awake (modes, schedules, restore, low battery, shortcut) | Yes | Equivalent plus extras | none | |
| Hide Desktop | Yes | Equivalent | none | |
| Focus Dim: Dim, Blur, Dim and blur, blur amount | Yes | Dim only | small to medium | Settings kept (`DimBlurRadius`), no row, no renderer. |
| Mirror (shapes, quality, adjustments) | Yes | Equivalent | none | |
| Pointer tools (Cursor Wrap, Auto Hide, Find my pointer, Mouse Jump) | Yes | Equivalent | none | |
| Zoom, Draw, break timer | Yes | Equivalent | none | |
| Teleprompter | No | Mac only | large | See item 21 and `docs/teleprompter.md`. |
| Always On Top | Live copy panel | Real topmost window | none | See B and C. |
| Workspaces: capture, run, edit, redesign, duplicate | Yes | Equivalent | none | |
| Workspace item: "only a window whose title contains", "minimise after placing" | Editable | Runs from config, no way to set | small | Windows shows the title rule read-only. |
| Automation protocol, CLI, `perch://`, Stream Deck | Yes | Equivalent | none | Same command ids and settings. |
| Automation page: command list, copy-ready lines, port field, Open Shortcuts | Yes | Switches, token, PATH button, text examples | small | |
| Apple Shortcuts and App Intents | Yes | n/a | n/a | Nearest is Power Automate Desktop, already documented. |
| Backup (.perch, daily, restore preview, safety copies, undo) and WebDAV sync (ETag, merge, conflicts) | Yes | Equivalent for settings | none | Byte-compatible, tested against the Mac's code. |

---

## A. Clear gaps worth adding (prioritised)

Effort words: small (under a day), medium (one to three days), large (four days or more).

1. **Assign the pointer actions from the Windows picker.** *Large (the biggest single gap).* Highlighter and magnifier, Slow pointer, Scroll mode, Gesture button and Short press and long press cannot be created or edited on Windows, only run if a Mac config brought them. Windows approach: add a "Pointer and effects" group to `ActionPickerWindow`, with a second step per kind. Mode (hold or toggle) and speed for the first three. A gesture editor using `GestureSpec` (distance, hold still, trail, tap and four direction actions, each opening the same picker). A press editor using the existing `PressSpec` and `PressPlan` (short action, long action, hold time). The runtime, planner and `PointerRuntime.Dispatch` already handle every kind, so this is UI only. Also fix `windows/docs/pointer.md`, whose tests assume it exists.

2. **Keyboard state in Backup, Sync and History.** *Medium to large.* Today a Windows backup holds no keyboard keys, knobs, lighting or native actions, History for a keyboard is config only, and a Mac's keyboard items are kept aside and never applied. Windows approach: have `Perch.Keyboards` expose a provider for a `KeyboardSyncState` (the same JSON as the Mac's `keyboard/*` item) and feed it to `HistoryService` (`DeviceSnapshot.Keyboard` is ready) and to `ConfigItems`. For apply, reuse the verified restore path that backups and layout files already use (`KeyboardBackup`, `RmkBackup`) behind a "Keyboards waiting for you" card, as on the Mac, never writing on its own. Set `SyncFeature.MacroProvider` for opt-in sealed macros at the same time.

3. **Vial macro editing.** *Small to medium.* The Mac edits macros on Vial protocol 4 and later (`KeyboardService.macroEditingBlock`). Windows is hard-wired off (`KeyboardBoard.VialMacrosEditable = false`) on the grounds that the format was unchecked. Windows approach: port the Mac's rule (editable at protocol 4 or later, read only below), check against `docs/fixtures/vial` bytes and the Velvet, then flip the constant. Matters because the Velvet is the Vial board.

4. **Record battery readings.** *Small.* The Health page, battery chart and days-left estimate never fill on Windows because nothing calls `BatteryStore.Record`. Windows approach: call it from `Perch.Logitech` where the battery is already read (the doc gives the call and the 30 minute rule). Also add the key-use heatmap and never-pressed list (small to medium) by giving Health the board's base layer.

5. **Focus Dim blur.** *Small to medium.* The Mac offers Dim, Blur and Dim and blur with an amount. Windows has the settings but dims only. Windows approach: enable acrylic blur-behind on the dim overlay windows (`SetWindowCompositionAttribute`, accent state acrylic or blur-behind), falling back to dim if the call fails, then add the style row and blur amount row.

6. **Tray menu parity.** *Small.* Add the connected devices with battery, "Stop all macros", "Start a break for" with the five lengths, and a "New mouse found" line. Add a "Quit Mouse Assistant" button beside the existing notice (it is a plain process kill of `MouseAssistant*`).

7. **Per-app profiles: pick and remove.** *Small to medium.* Add "Add app" from the list of running windows (the Windows layer already enumerates them for Keep Awake), "Browse for a program", the friendly name, and "Remove the profile for X" with the undo toast. Today the only way in is to type a process name.

8. **Shortcut entry.** *Small.* Use the existing shortcut recorder control (`Perch.Pointer/Pages/ShortcutRecorder.cs`) in the action picker's "Keyboard shortcut" row instead of typed text, and translate a Mac-recorded key code and modifiers into a Windows chord with `MacKeyMap` (Command to Ctrl, Option to Alt) so a Mac config's custom shortcuts do something on Windows.

9. **Firmware page.** *Small (read-only) then large (flash).* Start with a read-only Firmware page for the chip versions and the date check that `LightingPage` partly shows. Flashing a Keychron STM32 over DFU on Windows needs WinUSB (or ST's driver) and a driver install step, so it is the large part and the riskiest. Recommend stopping at read-only plus a link to the vendor tool unless Paul wants it.

10. **First run, Reset, and small Perch Settings items.** *Small.* A first-run card on Home (Open at login, "Mouse Assistant needed for ELECOM", where the tray icon is), "Reset everything to defaults" with an undo toast (Windows has the undo machinery), and "Open in editor".

11. **Typing Test on-screen keyboard.** *Small.* A key grid lighting the next key, behind a "Show keyboard" checkbox, from the same layout data the Keys page draws.

12. **Automation page.** *Small.* Add the full command list with its `guarded` marker (it is generated from `Automation.Commands` on both sides), copy-ready lines for Power Automate Desktop, an "Open Power Automate" button, and the port field.

13. **Workspace item options.** *Small.* Add the "only a window whose title contains" box and "minimise after placing" switch to the item row. The model and runner already support both.

14. **Magnifier details.** *Small.* "Show the pointer inside the lens" (draw the cursor into the lens capture) and lens size presets.

15. **Keyboard odds and ends.** *Small each.* "Shifted symbols" picker group, the native "bytes in hex" box, keyboard Card Picture, apply Mac device names from `registry/*` sync items.

16. **Mouse set-up flow.** *Medium to large, low priority.* ELECOM catalogue pictures and pins (the art is already in `Resources/VendorArt` and the Windows layer reads some of it), manual photo crop, and online lookup. Windows approach for lookup: run `claude -p` the same way if it is on the PATH. There is no Vision-style subject cut-out on Windows, so ship crop only.

17. **End-to-end self-test.** *Medium, dev tooling.* A `--selftest` that fires each action kind with `SendInput` and checks what a low-level hook receives. Windows has only page-build and pure-logic checks, and the Windows docs repeat "never run on a PC", so this would raise confidence the most per hour spent after items 1 to 3.

18. **Check, do not build yet.** Logitech MX Master gesture button on Windows: confirm on hardware whether Raw Input attribution is enough. If not, request HID++ raw movement (`Diverts.ReportingParameters(raw: true)` already exists) for controls bound to a gesture and feed `PointerRuntime.OnRaw`.

19. **MX Master 4 and the Actions Ring on Windows (tracked, not built; the Mac work is `docs/mx-master-4.md`).** *Large.* No Windows source was edited on the Mac branch (there is no dotnet on that Mac), so none of this is built or run:
    * `DeviceKinds.MxMaster4` (`"mxMaster4"`) in `windows/src/Perch.Core/Config/Trigger.cs`, and `Models.IsBuiltIn` (`windows/src/Perch.Logitech.Core/Models.cs`, line 40).
    * `Models.BuiltInKindForName` in `windows/src/Perch.Logitech.Core/Models.cs`: "mx master 4" before "mx master 3s"; a model-ID path (`0xB042`, `0xB048`) in `windows/src/Perch.Logitech.Core/Discovery.cs` reading `0x0003` fn0 first.
    * `windows/tests/Perch.Logitech.Tests/ProtocolTests.cs`: line 224 asserts `Models.KindFor("MX Master 4", 3)` is `logi-mx-master-4` and changes to `mxMaster4`; line 222 stays (`Models.CustomKind` still makes that slug for an unknown name); and line 396's empty control list for `logi-mx-master-4` becomes the eight-control list for `mxMaster4`.
    * `windows/src/Perch.Logitech.Core/LogitechControls.cs`: the MX Master 4 entry (`0x1A0`, `0xD7` renamed), pins reused from the Mac, art copied to `windows/src/Perch.Windows/Assets/VendorArt/` and `windows/src/Perch.Devices/Assets/`.
    * The simulator `windows/tests/Perch.Logitech.Tests/SimMouse.cs`: features `0x0003` (model B042), `0x2111`, `0x19B0` caps and config, `0x19C0`, `0x1814`, `0x1815` and the nine controls, fed from the same dump (`docs/research/tools/mx4-dump/dump-2026-11-19.txt`); conformance cases for `device show mxMaster4` under `docs/conformance`.
    * The two bug fixes (haptic bit 0 with battery saving kept, thumb invert bit 0), the safety policy and reserved software IDs, link de-duplication, `0x2111` SmartShift, haptic filter and levels, panel press, the Easy-Switch read-out, the `0x8100` banner logic and the migration, in `Features.cs`, `StatusReader.cs` and `SettingsApplier.cs`.
    * The `ring` action kind: Windows Core must at least read and keep a config holding one (today an unknown kind would fail the file, as `macro` did for old builds), then the WPF overlay, the same session model, and parity tests.
    * **The conformance break.** The Mac branch edited the shared case `docs/conformance/cases/windows/windows-actions.json` (it now lists `ring` among the actions that cannot run on their own). The Windows C# conformance test loads every file under `cases/`, so it fails the step "the ones that cannot run on their own" until the following is done: rerun `windows/tools/gen_catalog.py` so `windows/src/Perch.Core/Catalog/MacCatalog.g.cs` has `ring` (regenerating alone is not enough, Windows would list it as runnable); add `ring` to `HeldButton` (line 61) in `windows/src/Perch.Pointer.Core/AutomationV2/Modules/Windows/WindowsActions.cs` with parameter `slots` (array, required) and the unavailable reason "Windows does not have the Actions Ring yet" until the overlay exists (the table then lists nine Windows-unavailable actions, not eight); mirror the codec's `ring` view and build in `windows/src/Perch.Pointer.Core/AutomationV2/Modules/Devices/BindingCodec.cs` (slots 1 to 8, each built `inside`, kinds from the slot rule, `ring` refused inside a gesture, press or ring, ring slots counted as sensitive; the Mac accepts a macro in a ring slot, so the codec must accept one too); and mirror the `BindingPorts` redaction in `windows/src/Perch.Pointer.Core/AutomationV2/Modules/Devices/BindingPorts.cs` (walk a ring's `slots`, naming `action.slots.N.target`).
    * **Gesture `style` (mouse gestures, `docs/superpowers/plans/2026-11-20-mouse-gesture.md`).** A `gesture` action has a new optional `style` (`ball`, the default and what the field's absence means, or `mouse`). Read by code only: the Windows config reader keeps it already (`GestureSpec.Extra` in `windows/src/Perch.Pointer.Core/Gestures.cs` is a `JsonExtensionData` bag, and `PointerActions.ForGesture` copies it), but nothing else knows it. Windows must (1) add `Style` to `GestureSpec` and write it only when `mouse`, (2) accept `style` in the `gesture` member list of `ActionMembers` and in the gesture build of `windows/src/Perch.Pointer.Core/AutomationV2/Modules/Devices/BindingCodec.cs` (today `style` is refused as `unknown-member`; the Mac codec now accepts `ball` or `mouse`, stores `style` only when it is `mouse` and shows it only then, so a ball gesture is byte-identical to before), and show it in the action view, (3) keep it through `GestureController` and the picker editor (`ActionPickerEditors.cs`), and (4) until a Windows mouse-style engine exists, treat a `mouse` gesture as the ball gesture, which is what an unaware build does. Not built, not run.
    * **The mouse gesture is Mac only for now.** Windows must keep `style` (and `Extra`) through any edit its own gesture editor makes, the way the Mac's `ButtonRow` now carries it (a Settings edit on the Mac used to drop it), and it does not have the continuous stepper, the presets (Window navigation, Media control, Application navigation), the Speed setting, the haptic tick, or the Mac picker's wording ("Gesture (hold and swipe)" on a mouse, "Behaves like", "Preset", "Speed"). Until it does, a `mouse` gesture runs as a ball gesture there.

20. **The Hyper key and four-modifier shortcuts (Mac only for now; see `docs/hyper-key.md`).** *Medium.* Not built on Windows.
    * The config fields `hyperKey.enabled`, `hyperKey.source`, `hyperKey.tapAction`, `hyperKey.tapKeyCode` and `hyperKey.tapModifiers` are additive. The Windows config reader must keep them through any edit it makes (the settings table lists them as Mac-only, so the Windows API refuses them, but a Mac config that carries them must round trip).
    * Windows approach for the Hyper key itself: a low-level keyboard hook (`WH_KEYBOARD_LL`) that turns the chosen key (Caps Lock by default) into held Left Win, Alt, Ctrl and Shift with `SendInput`, and the same pure state machine (`HyperKeyMachine`: hold, swallow repeats, chord against tap, release on reset). No registry remap is needed. Release everything when the hook is removed or the session locks.
    * The shortcut editor on Windows (`Perch.Pointer/Pages/ShortcutRecorder.cs`, item 8) should get the same four modifier chips, Hyper chip and key menu, and translate a Mac-recorded Hyper (Command, Option, Control, Shift) to Win, Alt, Ctrl and Shift with `MacKeyMap`.

21. **The Teleprompter (Mac only; see `docs/teleprompter.md`).** *Large, not planned.* No Windows source was edited for it.
    * The shared item `global/teleprompter` is carried through untouched by Windows sync (it is not one of `ConfigItems.Globals`), and the generated settings table lists its 44 keys as Mac-only, so the Windows API refuses them.
    * Windows follow-ups when its tables are next refreshed: the eight `teleprompter*` button actions reach `MacCatalog.g.cs` through `windows/tools/gen_catalog.py` and belong in the unsupported list of `WindowsTable.cs`, and the ten `teleprompter.*` command rows (Mac only) reach the Windows CLI table with `tools/gen_automation_tables.py --cs-out`.
    * A Home quick action for the teleprompter is deferred until Windows has a teleprompter: Windows' `HomeCatalog.Actions` must match the Mac's ids one for one and there is no Mac-only list for Home tiles.
    * Done on the Mac branch as a data-only edit: `page:teleprompter` is in `SearchCatalog.MacOnlyPages` and the seven `setting:teleprompter.*` ids are in `MacOnlySettings`.

---

## B. Differences that are fine or unavoidable

| Area | Mac | Windows | Why it is fine |
|:--|:--|:--|:--|
| Permissions (Accessibility, Input Monitoring, Screen Recording), Welcome permission rows, menu bar permission prompts | Yes | None | Windows has no such grants. Screen copy for Zoom and Mouse Jump uses plain GDI. |
| Dock icon, main menu, the Material colours following the Mac accent colour and Increase Contrast | Yes | n/a | Windows maps tokens onto Mica and high contrast themes instead. |
| Haptics | Force Touch taps | n/a | `HapticRules` is kept for a future use. |
| Apple Shortcuts, App Intents, Siri phrases | Yes | n/a | Same protocol is reachable from Power Automate Desktop, `perch.exe`, links and the Stream Deck. |
| Always On Top | Floating live copy (macOS cannot raise another app's window) | Real `SetWindowPos` topmost | Windows is the better result. Copy-only settings (hide copy, send clicks) have no Windows row, correctly. |
| ELECOM IST Pro and HUGE | Direct HID reading and Mac-side resolution writes | IST Pro: ordinary input plus keys stored on the mouse. HUGE: extra buttons not read | Windows blocks mouse HID, and configuring ELECOM's driver blue screened the PC (2.37.1). |
| Trackpad / touchpad | MultitouchSupport, any pad | Raw Input, Precision Touchpads only | Platform limit. Pinch to zoom the lens has no Windows equivalent. |
| Keep Awake | `caffeinate` | `SetThreadExecutionState` | Same modes. |
| Window actions | Mac key shortcuts | Win keys and Perch helpers | Same ids. Eight Mac-only actions are marked unavailable with reasons, nine once the Actions Ring (`ring`) is in the Windows table (A19). |
| OCR and colour picker | Built in | PowerToys shortcut | Needs PowerToys. Worth a one-line note in the picker. |
| Shortcut storage | Key code and modifiers | `ctrl+alt+t` text in `Target` | Needs translation (A8), not a rewrite. |
| App identity in profiles | Bundle id | Process name | Per-app profiles do not carry across platforms. Accepted. |
| Interface font, menu bar picture set | Yes | Segoe UI, single tray icon | Cosmetic. |
| Key Tester sees all apps | Needs Input Monitoring | Only while Perch is in front | Windows rule avoids a global hook seeing a password. |
| Update check | None | None | Both are private and unsigned. Same on both. |
| Vial macros and keyboard backups | Include macros in the safety copy | Never saved (kept in memory, "Undo the last save") | A deliberate Windows safety choice. Revisit with A3. |

---

## C. Things Windows has that the Mac does not

Kept short, nothing padded.

* **Health "Set-up checks".** Config checks for nothing mapped, the same control set twice, a shortcut that cannot run here, and an empty app profile (`Perch.Sync/HealthPage.cs`). The Mac's Health page has no equivalent. A Mac version would warn about a Windows `Target` shortcut or a macro that needs another platform. Worth porting.
* **"One-shot modifiers" picker group.** Windows lists OS Ctrl, Shift, Alt and Gui for each hand. The Mac decodes the codes but does not offer them.
* **Smooth scrolling presets and "Smallest wheel step", and the Scroll test card with a log switch.** The Mac has only sliders. The presets (Off, Subtle, Smooth, Silky) would help there.
* **Keep Awake "Let the PC sleep while the screen is locked" and "What it holds awake".** Windows-specific power semantics. The Mac could offer the lock-screen choice.
* **Camera privacy row on Mirror** with a button to the Windows privacy page. The Mac has the equivalent in Permissions.
* **Real always-on-top** with a thin border, see-through and click-through (see B).
* **Tray "Reset ELECOM driver", `--reset-driver`, `--diagnose` report, `--desktop-check`.** Diagnostics suited to a driver-based device. The Mac has other checks (`--selftest`, `--hidpp-probe`), no one-file diagnose report.
* **`config.seed.json` first-run seeding** (an installer convenience).

---

## D. Docs that no longer match the code

* `windows/docs/pointer.md` (testing steps 3 to 7) and `windows/README.md` describe binding a button to Slow pointer, Scroll mode, Highlighter and Gesture as if the picker offered them. It does not (A1).
* `windows/docs/automation.md` says Windows lacks the Mac's extra window-layout actions in one paragraph, then lists them as working lower down. The lower section is right.
* `windows/docs/sync.md` says the Windows backup "reads no macros". True today, but the "Mac files" test steps imply keyboard items round trip, and they are only kept aside.
* The Mac `README.md` says the Windows build has "same features". It is close, but A1 to A3 are real differences, so the sentence overstates.

## E. What I could not settle from code

* Whether the MX Master thumb gesture works on Windows through Raw Input only (A18).
* Whether any Windows UI I missed creates the pointer actions. I searched every page class and the picker, and `ActionKinds.Gesture`, `Press`, `PointerSpeed`, `ScrollMode` and `Effects` have no editor outside the runtime and planner. Treat A1 as confirmed unless someone knows of a hidden path.
* Everything described as "Windows equivalent" is equivalent on paper. Large parts of Windows (keyboards, touchpad, sync, workspaces, zoom, pointer tools) are marked "not run on a PC yet" in their own docs.

## Evidence index

| Topic | Mac | Windows |
|:--|:--|:--|
| Picker gap | `Sources/TrackballRemapper/Settings/ButtonsPage.swift` | `windows/src/Perch.Windows/Pages/ActionPickerWindow.cs` (Build), `windows/src/Perch.Core/Catalog/MacCatalog.g.cs` |
| Search catalogue and Mac-only list | `Sources/RemapperCore/SearchCatalog.swift` | `windows/src/Perch.Pointer.Core/SearchCatalog.cs` |
| Tray and menu | `Sources/TrackballRemapper/AppDelegate.swift` (menuNeedsUpdate) | `windows/src/Perch.Windows/Tray/TrayIcon.cs` |
| Perch Settings | `Sources/TrackballRemapper/Settings/SettingsView.swift` (GeneralTab) | `windows/src/Perch.Windows/Pages/GeneralPage.cs` |
| Vial macros | `Sources/TrackballRemapper/Keyboard/KeyboardService.swift` (macroEditingBlock) | `windows/src/Perch.Keyboards/KeyboardBoard.cs` (VialMacrosEditable) |
| Backup and sync items | `Sources/TrackballRemapper/Sync/PerchItems.swift` | `windows/src/Perch.Sync.Core/ConfigItems.cs`, `Perch.Sync/BackupService.cs` |
| Battery and History | `Sources/TrackballRemapper/Settings/HealthPage.swift` | `windows/src/Perch.Sync/HealthService.cs`, `HistoryPage.cs`, `Perch.Sync.Core/DeviceHealth.cs` |
| Focus Dim blur | `Sources/TrackballRemapper/Presenting/DesktopService.swift` | `windows/src/Perch.Pointer.Core/Presenting.cs` (DimStyle, DimBlurRadius) |
| MX Master 4 and the Actions Ring | `docs/mx-master-4.md`, `Sources/RemapperCore/HIDPP/`, `ActionsRing.swift` | not built (A19) |
| Logitech divert and raw | `Sources/TrackballRemapper/Logitech/LogitechService.swift` | `windows/src/Perch.Logitech.Core/Diverts.cs` |
| Shortcut handling | `Sources/RemapperCore/ActionCatalog.swift` | `windows/src/Perch.Core/Actions/ActionPlanner.cs`, `WindowsTable.cs` |
| Keycode picker | `Sources/RemapperCore/QMKKeycodes.swift` | `windows/src/Perch.Keyboards.Core/QmkKeycodes.cs`, `Perch.Keyboards/NativePicker.cs` |
| Workspace items | `Sources/TrackballRemapper/Settings/WorkspacesPage.swift` | `windows/src/Perch.Pointer/Pages/WorkspacesPage.cs` |
| Typing Test | `Sources/TrackballRemapper/Settings/TypingTestPage.swift` | `windows/src/Perch.Keyboards/TypingTestPage.cs` |
