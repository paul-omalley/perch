# Perch for Windows

The Windows side of Perch: a tray app that remaps the ELECOM IST Pro's buttons (without ELECOM's driver), and the
middle, side, wheel and tilt controls of any mouse, with per-app profiles. It reads and writes the same `config.json` as the
Mac app.

![Perch Home on Windows](../docs/images/home.png)

## ELECOM mice

Perch does not configure ELECOM's filter driver. Doing so blue screened Windows (bug check `0x10D` in `ElcMouFilter.sys`)
when the driver passed a button press to Perch, so since 2.37.1 the ELECOM engine is never started.

- **IST Pro buttons 4 and 5, wheel and tilt** reach Perch like any mouse's, so leave them at their defaults on the mouse.
- **IST Pro buttons 6 to 8** are keys stored on the mouse. Set them once: connect it by USB cable, open ELECOM Mouse
  Assistant, choose **Hardware Mode**, and give button 6 numpad `*`, button 7 `Pause` and button 8 `Scroll Lock`. They then
  work over the cable or the dongle. A bound one also acts as the button when the same key is typed on a keyboard.
- **HUGE**: its extra buttons were only read through the driver, so Perch does not see them now.
- **CPI stages** are still set from Perch, directly over HID. Quit Mouse Assistant first.

The driver engine is still in the source, along with `Perch.exe --reset-driver` to clear a filter an older version set up.


- `src/Perch.Core`: config model, binding resolution, action catalogue and Windows action plans, ELECOM driver byte layouts (unused at run time).
  Pure C#, tested on any OS.
- `src/Perch.Keyboards.Core` and `src/Perch.Keyboards`: VIA and Vial keyboards (keys, settings, tap dance, combos, key overrides, matrix tester), the Key Tester and the Typing Test. A keyboard's whole state (keys, knobs, lighting, native actions) is in History, Backup and Sync, with waiting keyboards that are only applied when you press Apply; Vial macros are editable; each keyboard has a read-only Firmware page. See `docs/keyboards.md`, `docs/sync.md` and `../docs/vial.md`.
- Always On Top (the real `SetWindowPos` topmost) and Workspaces (named sets of apps and window places, launched with one click) live in `src/Perch.Pointer.Core` and `src/Perch.Pointer`, share `global/windowTools` and `global/workspaces` with the Mac, and have a self check, `Perch.exe --window-tools-check <prefix>`. See `docs/window-tools.md`.
- Cover boxes and a privacy curtain for screen shares (two hot keys, the tray, `cover toggle`, `cover edit`, `cover curtain`, Scenes; see `../docs/screen-cover.md`)
- Live draw (drawing over the running apps with click-through, laser ink and step stamps; two hot keys, the tray, `draw live`, `draw through`; see `../docs/live-draw.md`)
- Zoom and Draw (a still zoom of the display the pointer is on, drawing on it, and a full-screen break timer; three hot keys, a tray submenu, `zoom show`, `draw show`, `break start --minutes 5`) shares `global/zoomTools` with the Mac and has a self check, `Perch.exe --zoom-check <prefix>`. See `docs/zoom-draw.md`.
- **2.15.0 parity additions**: Material 3 Expressive theming (HCT seed colour, Vivid/Soft palette, bundled Roboto Flex fonts) with a calmer Home layout, title-strip Zoom/Draw/Break access and a WPF popup tray panel; zip bag app icon with updated tray pictures and coffee beans Keep Awake mark; Logitech MX Master 4 support (`0x2111` SmartShift, haptics, Easy-Switch), the Actions Ring radial menu and Mouse-style gestures; Momentum inertia scrolling and cursor coast; Audio switching (Output/Input subpages in the tray panel), persistent mute and Elgato Wave Link integration (`--audio-check`, `--wavelink-probe`); Hyper Key and four-modifier shortcuts; Teleprompter (`PdfPig` PDF/Office/HTML/RTF/Markdown import, cleaner rules, screen-share exclusion and optional local `Whisper.net` voice follow with GGML models downloaded on demand).
- **2.16.0 additions**: **Reversible Scenes** (`../docs/scenes.md`): bundle presenting tools, audio devices, microphone mute state and an optional Workspace into one reversible switch, with starter presets (Live Demo, Recording, Focus), opt-in app auto-triggers, tray panel and Home quick actions, search entries, `global/scenes` sync and CLI commands (`perch scene on|off|toggle`).
- **2.17.0 additions**: **Talk Timer & Haptic Pacing Coach** (`../docs/talk-timer.md`): countdown timer with haptic pacing cues on compatible Logitech devices (Spotlight 2, MX Master 4), a screen-share-excluded draggable floating pill, opt-in bidirectional Teleprompter sync, Home tile, tray panel subpage, search entries, `global/talkTimer` sync and CLI commands (`perch talk-timer start|stop|pause|resume|toggle|adjust`).
- **2.19.0 cheat sheet**: hold a button or a shortcut to see the front app's mouse bindings, Actions Ring and keyboard layers (`../docs/cheat-sheet.md`). Not yet tried on a PC.
- **2.18.1 fixes**: exiting a Scene restores the microphone it switched to and the Keep Awake session that was running, and stays exited when turned on by hand; a synced Talk Timer is no longer paused by the script ending, and adding time no longer announces a warning that never applied; `--display 2` picks the second monitor. Not yet tried on a real PC.
- **2.18.0 additions**: **Desk KVM Mode** (`../docs/desk-kvm.md`): external monitor brightness, contrast and input source over DDC/CI (`dxva2.dll`), opt-in Logitech Easy-Switch host switching (`0x1814` fn1, off by default and refuses unpaired slots), named desk presets (**Switch to Mac**, **Switch to PC**, **Bright Day**, **Evening**), Home tiles, tray panel subpage, search entries, `global/deskKvm` sync and CLI commands (`perch desk-kvm brightness|contrast|input|host|preset|read`).
- Automation API v2 and the `perch` tool (`perch doctor`, `perch capabilities`, `perch events`, `perch job ...`, `--help` at every level, exit codes 0 to 13) are in `src/Perch.Pointer.Core/AutomationV2` (the server core: router, jobs, events, tiers; one module per area) and `src/Perch.Pointer.Core/Cli` (the table-driven tool); the Windows host is `src/Perch.Windows/Control/AutomationV2`. The contract is `docs/cli-api-v2.md`; the Windows notes, tiers and the real-PC checklist are in `docs/automation.md`. `tools/remote-test/api-v2-smoke.ps1` exercises it on a PC.
- Command line: `docs/cli.md` at the repository root (`../docs/cli.md` from here) is the user guide for the `perch` tool on both platforms (commands, `--json`, exit codes, `perch doctor --check` and `--fix`, `perch log tail`, the new extras commands for Keep Awake schedules, backups, sync, history, health, Home, Mirror cameras and the break timer), and `../docs/cli-api-v2.md` is the contract it follows. Extras and diagnostics on this PC, the safety rules and their real-PC checklist are in `docs/automation.md`.
- `src/Perch.Windows`: the tray app (WPF + WinForms tray icon): hooks, input injection, settings window.
- Every slider is also typeable: click the number beside it, type (units, `%`, thousands commas and a decimal comma are fine), Enter or clicking away applies it, Esc cancels, and a short orange note says if it was limited to the range or rounded to the step. One shared control (`Perch.Platform/Ui/TypableSlider.cs` on `EditableNumber`) and one pure rule set (`Perch.Core/Devices/NumberEntry.cs`, the same as the Mac's `NumberEntry`). See `docs/FEATURE-GUIDE.md`.
- The tray icon has the Mac's picture choices (Bird, Bird on mouse, Colour bird, Bag, Colour bag, Mouse, Trackball, Keyboard) chosen in Perch Settings next to the Keep Awake style (amber cup, cup badge, solid, coffee beans, none). One-colour pictures turn white or near-black to suit the taskbar and are drawn at the current icon size. The drawing is pure code in `src/Perch.Core/Tray` (tested), the art is `src/Perch.Windows/Assets/TrayArt` (made by `tools/make-tray-art.py`). See `docs/tray-icon.md`.
- The tray popup panel shows connected devices with battery, Mouse Assistant, New mouse found, Output/Input audio switching, Teleprompter controls, Stop all macros and break lengths (`docs/tray-icon.md`). A first run (no config yet) opens a **Welcome** window (where Perch lives near the clock, open at login, what an ELECOM mouse needs); Perch Settings can show it again, has **Open in editor**, and **Reset everything to defaults**, which asks first, saves a safety copy (`safety\config-before-reset-...json`), and offers Undo for ten seconds. Health fills its battery chart from Logitech readings and draws the key use heat map (`docs/sync.md`).
- `tests/Perch.Core.Tests`: xunit tests, including a round trip of a real Mac `config.json`.
- `tools/gen_catalog.py`: regenerates `MacCatalog.g.cs` from the Mac app's `ActionCatalog.swift`. `tools/make-tray-art.py`: redraws the tray bird art from the Mac's `scripts/make-icons.py`.
- Design: the vault note "Perch for Windows - Design Spec". Evidence and spike results: "Perch for Windows - Feasibility Assessment".

## The window

The window follows the Mac's design (`../docs/design-system.md`, `../docs/home-design.md`; the Windows side is in `docs/FEATURE-GUIDE.md`, "Look and feel"). It opens 1280 by 800 and can be as small as 640 by 520. Like the Mac, Home, the three hubs and every shared page are full width with a back button over the page (named for where it goes; `Alt+Left`);
there is no permanent sidebar. Open a device (from a Home chip, a device card in Your devices, or Search) and a sidebar comes in with the way back, the device's picture and status, and that device's pages; going back or opening a hub folds it away. Under 860 wide the device sidebar becomes a drawer behind a menu button, and rows, the Buttons page and the Macros editor stack what does not fit. The quick action tiles are as tall as their text needs (never less than 66), so the state line ("On", "Until Sun 17:00", "2 pinned") is never cut off. **Your devices** also has a **Manage** group: Logitech (receivers and what they report) and Other mice (the mice Perch has seen, to hide, show again or forget), which used to live in the sidebar.

* **Home**: one title and one live line ("3 devices connected  ·  Keep Awake until 5:00 pm"), anything that needs a look, the **Quick actions** (a grid of tiles; **Edit** chooses which ones, drags them into order and can reset them to the usual set; the choice
  is the shared `home` setting, synced and backed up like the others) and rows into **Your devices**, **Mouse & keyboard**, **Presenting**, **Desktop & windows**, **Sound & displays** and **Perch**, each with a line on what is on and chips that open a tool.
* **Presenting** groups its tiles under Screen tools (Effects, Pointer tools, Find my pointer, Zoom and Draw), Keep running (Keep Awake, Hide Desktop, Focus Dim), Camera and keys (Mirror, Keystrokes) and Windows (Always On Top, Workspaces).
* **Find my pointer** is the double-tap spotlight (Pointer tools). Only the words changed: the command ids (`spotlight.on`, `.off`, `.toggle`, `.show`), the `spotlight` state feature and the `spotlight...` keys in `global/pointerTools` keep the old name, so scripts, links and older configs work.
* **Search** (`Ctrl+K`, the magnifier in the title bar or the field on Home) finds any page, setting, safe command, workspace or device. Type any part of a name or what it does ("dpi", "zoom", "wrap", "sleep"); the arrow keys and Enter go, Esc closes. Choosing a setting opens its page, scrolls to the row and lights it for a moment; choosing a command runs it and says so.
* **Undo instead of "are you sure?"**: deleting a workspace, taking apps out of one, deleting a macro, clearing a button, forgetting a mouse and deleting a Keep Awake schedule act at once and a toast offers **Undo** for ten seconds. Writing to a mouse or keyboard, restoring a backup and the like still ask first.
* **Drag to reorder** (the handle at the left of a row): the apps in a workspace, the workspaces, the quick actions in Edit, the steps of a macro and of a keyboard macro. Without a mouse: focus the handle and press `Alt+Up` or `Alt+Down`, or open its menu with Enter.
* **Previews** under the page for the cursor ring, Keystrokes, Mirror, Find my pointer and the Draw pen change as the settings above them do.

Keyboard: `Ctrl+K` search, `Alt+Left` (or Backspace outside a text box, or the mouse's back button) back, `Alt+Home` Home, `Ctrl+1` to `Ctrl+6` the six hubs, `Esc` closes search, the drawer and the Edit sheet.

Build and test (any OS with the .NET 8 SDK):

    dotnet test tests/Perch.Core.Tests
    dotnet build src/Perch.Windows -c Release                              # compile check (Windows targeting works on macOS)
    dotnet publish src/Perch.Windows -c Release -r win-x64 --self-contained -o publish/win-x64

The Windows layer can only be run on Windows; see the README that ships in the zip for the staged bring-up.
`ElecomAgentService.dll` is ELECOM's. Perch never bundles it; `Perch.exe --diagnose` reports on the installed copy.
