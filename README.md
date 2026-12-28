# Perch

A menu-bar app (and a Windows tray app) that manages your peripherals and runs your presentation tools: ELECOM trackballs (HUGE,
IST Pro), Logitech devices (MX Master 4, MX Master 3S, Spotlight 2) and any other mouse, VIA/QMK keyboards and the trackpad, each with its own
profile and per-app overrides. It adds hold-to-activate screen effects (a spotlight dim, a magnifier and a cursor ring), a gesture
button, short/long-press actions, macros, Keystrokes (key caps and keyboard sounds), Keep Awake, Hide Desktop, Focus Dim and Mirror,
and it can all be driven from a Stream Deck, Apple Shortcuts, Power Automate Desktop, scripts and links. Perch replaces ELECOM Mouse
Assistant and Logi Options+ for these devices. (It was called a mouse remapper in its first week; the notes in the vault now call it
"Perch - Peripheral and Presentation Manager".)

It began as a remapper for the ELECOM trackballs (the "walking skeleton" from the research guide,
`Obsidian_Vault/01_Projects/Personal Tech/Perch - Peripheral and Presentation Manager/2026-10-16 Custom Mouse Remapper - Research and Design Guide.md`), which is
why some internal names, the config folder and the bundle identifier still say TrackballRemapper.
Keeping the identifier is deliberate: macOS ties your Accessibility, Input Monitoring and Screen
Recording permissions to it.

Perch 2.0 reorganised Home into three hubs (Presenting, Shared settings, Your devices), on both Mac and Windows. On the Mac, Home is now a header with one live status line (devices connected, Keep Awake until when) and the Pause control, a **Needs attention** strip (conflicts, new devices, missing permissions), **Quick actions** (a grid of tiles you choose and order with **Edit**, including a tile per workspace; saved and synced as the `home` item) and the three hubs as full-width rows with chips (connected devices with their battery). It is responsive, and the window can now be as small as 640 x 520. The design and tokens are in `docs/home-design.md`. Since 1.9 Perch is also a presentation and peripheral manager: a cursor ring, Keystrokes (key caps and keyboard sounds), Keep Awake, Hide Desktop, Focus Dim and Mirror, and since 1.14 it can be controlled from a Stream Deck, Apple Shortcuts, Power Automate Desktop, scripts and `perch://` links. 2.2 added the pointer tools (Cursor Wrap, Auto Hide Cursor, Find my pointer, which is a double-tap spotlight, and Mouse Jump), 2.3 added **Vial keyboards** (such as the Ergohaven Velvet, read from the keyboard itself), a Key Tester and a Typing Test, 2.4 added Always On Top and Workspaces, 2.5 added Zoom and Draw with a break timer, and 2.6 made Workspaces editable, added a Mirror quality setting, and (on Windows) a reworked Hide Desktop and global hotkeys for the presenting tools, and 2.7 made every slider typeable (click the number and type). 2.8 is a design pass on both platforms: one navigation pattern (a back button named for where it goes), eased motion that respects Reduce Motion, press and hover feedback everywhere, undo toasts instead of confirmations, higher-contrast text, a **Search** palette (Command-K on the Mac, Ctrl+K on Windows), drag to reorder, live previews beside the ring, Keystrokes, Mirror, Find my pointer and the Draw pen, and (on the Mac) subtle haptics. 2.8 also adds native key actions for Vial-RMK keyboards such as the Velvet (not yet tried on the real keyboard). 2.8.1 adds nine Stream Deck buttons (plugin 1.1.0): Cursor Wrap, Auto Hide Cursor, Find my pointer, Always On Top, Zoom, Draw, Mouse Jump, Break Timer and Workspace. 2.8.2 (Windows) matches the Mac layout: no permanent sidebar (the device sidebar appears only inside a device), and Home tiles no longer clip their status line. 2.8.3 (Windows) closes the gaps with the Mac: the tray icon has the bird and the six pictures, pointer actions (highlighter, slow pointer, scroll mode, gestures, short and long press) can be assigned, Focus Dim can blur, per-app profiles have a picker and Remove, shortcuts are recorded by pressing keys, keyboard state is in Backup, Sync and History, Vial macros are editable, a Firmware page, battery readings and key heat map in Health, a Welcome window, Reset everything, and a fuller tray menu and Automation page. See `docs/parity-audit.md`. 2.8.4 adds the missing Command-K and Ctrl+K search entries on both platforms (blur, lens size, workspace item options, reset, firmware, heat map, automation options and more). 2.8.5 (Windows) fixes Focus Dim blur, which frosted the whole screen including the focused window: the blur is now drawn as several windows around the focused window instead of one window with a hole. 2.8.6 (Windows) makes Focus Dim smooth when you move the active window (it follows Windows' window-move events and moves a few plain windows in one batch, instead of repainting), fixes the Hide Desktop and Focus Dim page failing to open a second time, and shows the numbers beside every slider, which had been blank. There is also a remote test kit in `windows/tools/remote-test` for trying builds on a Windows PC from the Mac. 2.8.7 (Windows) fixes the green and pink Mirror picture: the camera's raw picture could not be read, and some cameras (like the one tested) send a 1920x1080 frame described as 1280x720, so the colour half of the picture was read from the wrong place. Perch now reads the frame directly, works out the real layout by scoring the possible layouts, and logs a colour check. 2.9.0 is the command-line release: the `perch` tool and the local automation API (now API v2, under `/v2`) cover most of Perch on both Mac and Windows, with the same commands and JSON on each. There are 242 commands: settings (a schema of 232 settings, each with a permission tier, secrets never returned: `perch setting ...`), workspaces (list, show, create, capture, edit, export and import, a dry-run plan, and runs as jobs you can wait for or cancel), macros (including run, stop, import and export, and a fix so a busy scheduler is reported instead of saying it started), devices, bindings and per-app profiles (read, add, edit, remove, with which binding applies and why), actions (`perch action list|describe|check|run`), displays and windows with stable ids (readable commands such as `perch window snap left` that can target a specific app, window or display), Keep Awake schedules, backup and sync, history and health, Home quick actions, an event stream (`perch events`), jobs, `perch doctor` (25 checks, with `--check` and a safe `--fix`), `perch log tail` with secrets filtered, `capabilities`, `schema`, `version` and shell completion for bash, zsh, fish and PowerShell. A new destructive permission tier needs `--yes` and can never be run from a `perch://` link, and old commands, endpoints, links and the Stream Deck plugin keep working. Start with `docs/cli.md`; the design is in `docs/cli-api-v2.md` and the gaps it closed in `docs/cli-coverage.md`. The Windows side has not been run on a real PC yet (see `windows/docs/automation.md` for the checklist). Not included: writing keyboard keys or keyboard macros through the API, and a display argument for Mouse Jump, Zoom and Draw. 2.9.1 (Mac only) moves Cursor ring, Keystrokes, Keep Awake, Hide Desktop, Focus Dim and Mirror from the Advanced submenu into the main menu; Advanced keeps status, the slow pointer trial, effect previews, probe mode and the config and log shortcuts. The Windows build is still 2.9.0. 2.9.2 (Mac only) stops test, demo and scratch runs from ever syncing: a run with any `PERCH_*` setting or `--config-file` no longer reads your saved sync settings or touches your server unless it has its own `PERCH_REGISTRY_DIR`. This closes the gap where a scratch copy pushed made-up settings to the server and your real Perch received them. 2.9.3 adds a Raycast and SuperCmd extension (`raycast/perch`, also attached to the release as `Perch-Raycast-2.9.3.zip`): 26 commands that run the `perch` CLI, covering workspaces, macros, actions, windows, Keep Awake, devices, profiles, settings and the presenting tools. The app itself is unchanged. 2.9.4 (Mac only) adds three places to the action picker under Launch & Automate: Open Finder, Open the Downloads folder and Open the Home folder. 2.10.0 (Mac only) adds **Momentum**, trackball-style inertia: Coast (flick and lift on the trackpad and the pointer keeps gliding), a wheel flywheel (a hard spin of a mouse wheel keeps the page gliding), a trackball scroll glide (in scroll mode, flick the ball and stop and the page keeps gliding) and trackpad scroll inertia with your own friction, with one switch in the shared Inertia settings to use the same values on the trackpad. It is off until you turn it on; see `docs/momentum.md`, and Coast (github.com/seastwood/coast, MIT) for the idea. 2.10.1 (Mac only) adds a **Let the display sleep** checkmark to the Keep Awake submenu in the menu bar (the same choice as Keep Awake's page, "Let the screen saver and display sleep start"), so it can be changed without opening settings; a running Keep Awake restarts itself with the new rule. There is a Windows version in `windows/` (same config, same features, same automation protocol). 2.11.0 (Mac only) brings four pieces of work together. A new **Material 3 Expressive** look for the whole app (colour from a seed colour, a Vivid or Soft palette, Roboto Flex, large active controls, an adaptive window and a Material menu bar panel; see `docs/material.md`). **Audio**: Input and Output device choices and a per-device mute in the menu bar, and an Audio page (`docs/audio.md`). **MX Master 4** support: it is recognised by its model over Bolt, Bluetooth or the USB-C cable, with SmartShift, haptics, panel press force, an Easy-Switch read-out, a written-down list of everything Perch may send to the mouse, a one-time move of the old generic record with a backup and Undo, and the **Actions Ring** (hold a button, flick towards a bubble, release; `docs/mx-master-4.md`). And a **mouse gesture** (hold a button and swipe, repeating while you keep moving, with Window navigation, Media and Application navigation presets, a speed setting, tolerance for the small shift of a click and a haptic tick on a haptic mouse). Not yet tried by hand: Bluetooth and USB-C on the MX Master 4, the Actions Ring with real actions, and the Audio and Material hand checks. Backup and Sync: update every Mac in a sync group before using a mouse gesture, because an older build drops the gesture's style and would turn it back into a trackball gesture. 2.12.0 (Mac only) adds three things. **Wave devices**: the Elgato Wave XLR (and other Wave devices) can now be muted from Perch while Wave Link is running, because macOS cannot mute them; and Perch now reads every mute and volume change back, so a device that ignores it is shown as unmutable instead of looking muted (`docs/audio.md`). **Four-modifier shortcuts**: the shortcut editor has Control, Option, Shift and Command chips, a Hyper chip and a Key menu, and recording sees a combination another app owns globally. A **Hyper key**: make Caps Lock (or another key) hold Command, Option, Control and Shift together, set on the new Keyboard page, so Karabiner-Elements is not needed for it; quit Karabiner first (`docs/hyper-key.md`). Not yet tried by hand: the Hyper key, the Wave Link write on other Wave devices, and the recording of globally owned combinations. 2.12.1 (Mac only) fixes the Hyper key: a real key pressed while Hyper is held now arrives with Command, Option, Control and Shift (the modifiers Perch posts are not carried onto keys from the keyboard itself, so Hyper+R used to arrive as plain R), also on clicks. It also gives the Hyper key's tap more options: besides nothing and Escape, a tap can toggle Caps Lock (when the Hyper key is Caps Lock) or send any keyboard shortcut. Not yet tried by hand: the fix on the MacBook and external keyboards, and the Caps Lock toggle with its LED (`docs/hyper-key.md`). 2.12.2 (Mac only) fixes a crash that closed Perch (and took the menu bar icon, shortcuts and Hyper key with it) after a minute or so of trackpad use since 2.10.1: the pad's contact callback was re-wrapped on every frame until the thread ran out of stack. Windows is still 2.9.0 and has none of this. Both are in each GitHub release, with the Stream Deck plugin. 2.13.0 (Mac only) adds a **Teleprompter** in the Presenting hub (a floating script reader that can stay out of screen share, scrolls at a pace or follows your voice, and imports Word, PDF, PowerPoint notes and HTML decks; see `docs/teleprompter.md`), calmer and shorter Home quick-action tiles, and double-clicking the empty top strip of the settings window to zoom it, as a title bar does. Not yet tried by hand: a real Zoom, Meet or Teams share (whether the window stays out of it), Voice mode on real speech, and the double-click to zoom (`docs/teleprompter-hand-checks.md`). Windows is still 2.9.0 and has none of this. 2.16.0 adds **Reversible Scenes** on both Mac and Windows (`docs/scenes.md`): named bundles of presenting tools, audio output/input devices, microphone mute state, and an optional Workspace, with three starter presets (**Live Demo**, **Recording**, **Focus**), opt-in app auto-triggers, tray/menu bar and Home quick actions, search entries, `global/scenes` sync, and CLI commands (`perch scene on|off|toggle`). Exiting a scene restores every setting it changed while leaving Workspace apps running. 2.17.0 adds **Talk Timer & Haptic Pacing Coach** on both Mac and Windows (`docs/talk-timer.md`): a countdown timer with configurable haptic pacing cues on compatible Logitech devices (Spotlight 2, MX Master 4), a screen-share-excluded draggable floating pill, opt-in bidirectional Teleprompter sync, Home and tray/menu bar quick actions, search entries, `global/talkTimer` sync, and CLI commands (`perch talk-timer start|stop|pause|resume|toggle|adjust`). 2.18.0 adds **Desk KVM Mode** on both Mac and Windows (`docs/desk-kvm.md`): external monitor brightness, contrast and input source control over DDC/CI (`dxva2.dll` on Windows, `IOAVService` on Apple Silicon), opt-in Logitech Easy-Switch host switching (`0x1814` fn1, off by default and refuses unpaired slots), named desk presets (**Switch to Mac**, **Switch to PC**, **Bright Day**, **Evening**), Home and tray/menu bar quick actions, search entries, `global/deskKvm` sync, and CLI commands (`perch desk-kvm brightness|contrast|input|host|preset|read`). 2.18.1 fixes ten problems a code review found in 2.16 to 2.18. **Scenes**: exiting puts back a microphone the scene switched to and then muted or unmuted, restores the Keep Awake session that was running (not only "on"), stays exited for a scene you turned on by hand that also auto-activates, and on the Mac survives quitting Perch with a scene on. **Talk Timer**: the script reaching its end no longer pauses a synced timer, adding time no longer announces a warning that never applied, and the Mac keeps settings added by newer versions. **Desk KVM**: `--display 2` means the second monitor, not one with a 2 in its name, and on the Mac commands report real failures and keep working after a monitor is reconnected. Not yet tried by hand, and the Mac app changes have not been compiled: build and run on the Mac before releasing.

**Version 2.37.0**: Home groups everything as Your devices, Mouse & keyboard, Presenting, Desktop & windows, Sound & displays and Perch, and pages widen with the window, setting sections side by side when there is room. Ctrl+1 to 6 (Command-Option-1 to 6 on the Mac) now open those six, in that order.

**Version 2.36.0**: Desk KVM shows whether each monitor is in HDR mode, and says so when a monitor ignores a brightness or contrast change.

**Version 2.35.1** fixes `perch mcp` giving no readings when an assistant reads the monitors.

**Version 2.35.0** adds `perch mcp`, a local Model Context Protocol server so an assistant on your computer can use Perch ([setup and permissions](docs/mcp.md)). Not yet tried with an assistant against a real Perch.

**Version 2.34.0** adds audio commands (`perch audio list`, `mute`, `unmute`, `toggle-mute`, `output`, `input`), an **Audio** button for Stream Deck, Stream Deck+ dials for Audio and the teleprompter, and Raycast commands for audio, the teleprompter and scenes. Muting, unmuting and changing device are guarded, so a `perch://` link cannot do them unless you have allowed that. The Mac side is not compiled, and nothing has been tried on a real microphone or Stream Deck.

**Version 2.33.0** brings the Stream Deck plugin up to date: it uses the `/v2` API and its event stream, adds **Scene** and **Teleprompter** buttons, and picks a workspace from a list filled by Perch. See [streamdeck/README.md](streamdeck/README.md). Tried against the pretend Perch only, not on a real Stream Deck.

**Version 2.32.0** adds translated shortcuts, off by default, for people who switch between Mac and Windows. On Windows, **Mac-style shortcuts** makes the Windows key (or left Alt) plus C, V, X, Z, A, S, F, N, O, P, T or W act as Ctrl, with Q to close, Tab to switch apps and Space for Search, and optionally the arrows for line and document start and end. You can change what any key does, add keys, or leave one to the system. These replace the Windows meanings of those keys (including Win+Shift+S for screenshots and Win+V for clipboard history). On the Mac, **Windows-style shortcuts** makes Control act as Command. Terminals keep Ctrl+C as interrupt. Windows+L still locks, and apps run as administrator are not translated. Switch it on in Perch Settings or the tray or menu bar menu. Not yet tried by hand; the Mac side has not been compiled.

**Version 2.31.1** fixes **Open Perch at login** on Windows. The switch showed on when the entry pointed to a copy of Perch that had gone, or when Windows had disabled it; an entry left behind that way is now moved to the running copy.

**Version 2.31.0** lets the Mac run shortcuts recorded on Windows: Ctrl acts as ⌘, the Windows key as ⌃ and Alt as ⌥, the reverse of what Windows already does. The stored shortcut is not changed. Print Screen and Insert have no Mac key. This changes only the Mac app, which has not been compiled. It also fixes the tray panel opening partly off the screen the first time after Perch starts.

**Version 2.30.0** can tell you when a mouse's battery is low: once at 20% and again at 10%, off until you switch it on under a device's **Health** page. It covers Logitech mice, plus Bluetooth devices macOS reports on the Mac; keyboard batteries are not included. The switch is per computer. Not yet tried by hand; the Mac code is not compiled.

**Version 2.29.0** adds button chords: hold the middle, back or forward button and press another button or turn the wheel. Add them under **Buttons**, in **With modifier keys or a held button**. A button used to start a chord does its own action when you let it go, as a single press, so push-to-talk, long press and dragging do not work on it. Not yet tried by hand; the Mac code is not compiled.

**Version 2.28.0** adds actions for a button or the wheel while Ctrl, Alt, Shift or Win (⌃⌥⇧⌘ on the Mac) is held. Add them under **Buttons**, in **With modifier keys**, for the device and app shown. They work on the middle, back and forward buttons, the wheel and tilt, and sync as their own item, so older Perch versions ignore them. They cannot be set from `perch` or the API yet. Not yet tried by hand; the Mac code is not compiled.

**Version 2.27.0**: Scroll mode's axis lock now keeps the first direction you move until you let go, and a new action switches an MX Master's wheel between ratchet and free spin. The Mac changes have not been compiled; the toggle has not been tried on a real mouse.

**Version 2.26.0** turns Hide Desktop and Focus Dim back on when Perch starts, if they were on when it closed (an option, on to start). The Mac change has not been compiled. It includes the 2.25.1 fix below.

**Version 2.25.1** (Windows) fixes **Check for Updates**, which showed nothing, and the same crash in the "Keep Awake until" box and the teleprompter's screen-share check. 2.24.0 and 2.25.0 cannot update themselves: run the new installer once.

**Version 2.25.0** adds **push-to-talk and push-to-mute** on Mac and Windows, on any button or a held shortcut, with an optional MIC LIVE / MUTED pill ([docs/audio.md](docs/audio.md)). The Mac app changes have not been compiled.

**Version 2.24.0** adds **Check for Updates** on Mac and Windows, only when you press it ([docs/updates.md](docs/updates.md)). The Mac app changes have not been compiled.

**Version 2.23.0** updates the **teleprompter** on Mac and Windows: it can follow your slides (jumping to `# Slide N`), shows `[PAUSE]`, `[DEMO]` and `[NEXT SLIDE]` as coloured badges, and has a Home quick action. The Mac changes have not been compiled.

**Version 2.22.0** adds **cover boxes** and a **privacy curtain** for screen shares on Mac and Windows ([docs/screen-cover.md](docs/screen-cover.md)): solid boxes you draw over parts of a display, and a full-screen "Back in a moment" screen, from a shortcut, the tray or menu bar, a button, `perch cover` or a Scene. The Mac app changes have not been compiled.

**Version 2.21.0** (Windows) makes the **magnifier show in screen shares** of a whole display. The live lens is now drawn by Windows' Magnification control, and leaves out the teleprompter and any other window that asks to be kept out of captures. With Live on, the sharp-pixels option no longer applies.

**Version 2.20.0** adds **live draw** on Mac and Windows: draw over the apps while they keep running, switch between drawing and clicking through, laser ink that fades, and numbered step stamps ([docs/live-draw.md](docs/live-draw.md)). Not yet tried by hand, and the Mac app changes have not been compiled.

**Version 2.19.1** fixes problems in Scenes (a mic muted by hand could come back live; putting Keep Awake back could hold a schedule off or
end too early) and Desk KVM on the Mac (a reconnected monitor is read again once it settles; "Read monitors" shows the count), and brings the
Mac tests up to date with recent features.

**Version 2.19.0** adds a hold-to-peek **cheat sheet**: hold a button or a shortcut to see what your mouse buttons and Actions Ring do in the app in front, and your keyboard's layers ([docs/cheat-sheet.md](docs/cheat-sheet.md)). Not yet tried by hand, and the Mac app changes have not been compiled.

The full build and design guide (every subsystem, the rebuild order, what is verified) is in the vault next to the research guide: `Perch - Build and Design Guide.md`.

## What works, and what is verified

| Piece | State |
|:--|:--|
| Activation gate (20 counts or >0.5 s to start, short press <=0.5 s, double press <1 s cycles effect) | **Unit tested** (17 tests) |
| HID report parsing for HUGE (report ID 1) and Bridge G1000 (report ID 2) | **Unit tested**. The G1000 (IST Pro's dongle) has been seen sending live reports and button edges in the app log; the HUGE has never been connected |
| Non-seizing HID reader | Builds, finds the G1000's 4 interfaces. **Needs Input Monitoring** (macOS refuses with `0xE00002E2` without it) |
| Active event tap, button swallowing, pointer freeze | Builds. **Untested**: needs Accessibility |
| Vignette effect | Launches and runs end to end. **Look not yet checked by eye** |
| Magnifier effect, live (default) or frozen snapshot | Renders on the real display with live, magnified content (checked from a full-display capture, ~29 fps, first frame in ~30 ms). **Confirmed working by hand with the button** |
| Both pointer modes (freeze pointer / pointer follows) | Implemented, untested |
| Slow pointer ("sniper"), hold and toggle | **Works, checked live on the IST Pro**: exactly 30% at 0.063 px/count, no jump on release, no reversal, no dead zone. Bound-button path untested (needs your button map) |
| Shortcut actions, config file, menu, probe mode, preview | Implemented |
| Settings window: diagram, action catalogue, wheel/tilt bindings, Material 3 Expressive look | Built. Checked from pictures drawn offscreen and an in-process accessibility check (`--material-a11y-check`), not yet in a real window; the hand checks still to do are listed in `docs/material.md` |
| Every action kind: shortcuts (held and arrow keys), mouse clicks (all five buttons, double click, click-and-drag), scroll steps, media keys, type text, shell, open app, tilt/wheel bindings | **Verified by the self-test** (`--selftest`): each is fired and the events the system receives are checked. Not yet pressed on the physical mouse. Media keys: events confirmed, but the effect could not be measured because the current output (a USB DAC) has no software volume |
| Per-device profiles (HUGE vs IST Pro) and per-app profiles | **Unit tested** (11 tests) and **self-tested** through the engine. The HUGE page uses Mouse Assistant's pin positions; the HUGE hardware itself has not been connected |
| Gesture button (hold, swipe, release) | **Unit tested** (16 tests) and **self-tested** with simulated ball movement. Feedback overlay checked in a real screenshot. Not yet tried on the ball |
| Macros (a control plays a list of steps) | **Unit tested** (core, with a fake runner and clock). Never run in the real app: see Macros, "What is not verified" |
| Launch at login | Registers and unregisters through the system login-item list (checked). Off until you switch it on in Settings > General |
| App icon | Layered Icon Composer icon, compiled into the bundle |
| Teleprompter (Mac only) | **Unit tested** (script cleaner, importers, pace and voice maths, settings, automation) and tried by hand on the real app. **Not yet verified**: that the window stays out of a real Zoom, Meet or Teams share (only the macOS flag is set), Voice mode's lag on real speech, and the hand checks in `docs/teleprompter-hand-checks.md` |

Not built yet: the IST Pro F13-F20 plan.

## Build and run

```bash
swift test                    # core logic tests
scripts/build-app.sh          # builds and signs build/Perch.app
open build/Perch.app
```

Perch lives in the menu bar (a bird by default; Perch Settings, Menu bar and Dock, offers six pictures) and shows a Dock icon only while one of its windows is open.

### Signing and permissions

macOS ties permissions to the app's code signature. With no signing identity the build
script signs ad-hoc and **pins the designated requirement to the bundle identifier**, so
grants should survive rebuilds. If they do not, run `scripts/make-dev-cert.sh` once (it
asks for your password) to create a local self-signed identity; the build script then
uses it automatically.

Grant these in System Settings > Privacy & Security (the menu's **Request permissions...**
opens them):

| Permission | Needed for |
|:--|:--|
| Accessibility | The event tap (swallowing buttons, freezing the pointer) and posting shortcuts |
| Input Monitoring | Reading raw HID reports (confirmed required: macOS refuses the open without it) |
| Screen Recording | The magnifier only |

Quit and reopen the app after granting Input Monitoring or Screen Recording.

**Quit ELECOM Mouse Assistant** while using this (the menu warns if it is running). Both
install an active event tap, so they would double-handle your buttons.

## First run: find your real buttons (probe mode)

1. Menu > **Probe mode**, or `open -n build/Perch.app --args --probe`.
2. Press each button once, slowly. Read `~/Library/Logs/TrackballRemapper/app.log`
   (menu > **Open log folder**).
3. Lines look like `hid button bit=5 DOWN pid=0x010D`. **Bit n is what the config's
   `hidBit` refers to.** Bits 0 to 4 are left, right, middle, back, forward; on a HUGE
   bits 5 to 7 are Fn1 to Fn3 (which macOS otherwise hides). `tap otherDown button=N`
   lines show which buttons macOS itself sees.
4. Edit the config (menu > **Open config file**) and choose **Reload config**.

## Config

`~/Library/Application Support/TrackballRemapper/config.json`. A syntax error never
overwrites your file: the app logs it and runs on defaults for that session.

```jsonc
{
  "gate":    { "startDistance": 20, "holdThreshold": 0.5, "doublePressWindow": 1.0 },
  "effects": {
    "selected": ["vignette", "magnifier"],   // double press cycles through these
    "pointerMode": "highlightFirst",         // or "cursorFirst"
    "centerOnStart": false, "freeze": false, "boxing": false,
    "onlyCurrentScreen": false,              // vignette only
    "motionScale": 1.0,                      // counts -> points, highlightFirst only
    "magnifierDiameterPercent": 40, "magnification": 2.0,
    "vignetteDiameterPercent": 40, "fadeDuration": 0.5
  },
  "bindings": [
    { "trigger": { "kind": "hidBit", "value": 5 }, "action": { "kind": "effects" } },
    { "trigger": { "kind": "hidBit", "value": 6 },
      "action": { "kind": "shortcut", "keyCode": 126, "modifiers": ["control"] } }
  ]
}
```

- **Triggers:** `hidBit` (a bit in the report's button byte) or `key` (a macOS virtual key
  code, for a button you have macro'd to a key such as F13 in Mouse Assistant).
- **Actions:** `effects` (hold to show), `shortcut` (down on press, up on release, so
  holding the button holds the shortcut), `none` (swallow the button).
  `macro` plays a macro (`target` is its id; see Macros).
- **Modifiers:** `command`, `shift`, `option`, `control`, `fn`.
- **Useful key codes:** Return 36, Space 49, Tab 48, Esc 53, Left 123, Right 124,
  Down 125, Up 126, F13 105, F14 107, F15 113, F16 106, F17 64, F18 79, F19 80, F20 90.

### Slow pointer (the "sniper" button)

Modelled on ELECOM Mouse Assistant's "Change pointer speed" function (#522), which has
hold and toggle variants. Bind any button to it:

```jsonc
{ "trigger": { "kind": "hidBit", "value": 3 },
  "action":  { "kind": "pointerSpeed", "mode": "hold" } }          // slow while held
{ "trigger": { "kind": "hidBit", "value": 4 },
  "action":  { "kind": "pointerSpeed", "mode": "toggle", "speedFactor": 0.5 } }
```

`pointerSpeed.factor` (default 0.3) sets the speed while slow; `speedFactor` overrides it
for one button. It is a multiplier on top of macOS's own acceleration, so the very slowest
movement becomes very fine. Menu > **Slow pointer (test)** tries it without a bound button
and switches itself off after 15 s.

How it works, and why (all learned from live logs on this Mac):

- **`HIDPointerResolution` does not work.** `IOHIDServiceClientSetProperty` is accepted
  for some client types but has **no effect on motion** (measured: 100 vs 1600 gave the same
  cursor-to-count ratio, 0.57 vs 0.52). The simple client rejects the write outright.
- **Scaling the tap's integer deltas does not work either.** Trackball reports usually move
  the cursor by under half a pixel, and the integer `deltaX/deltaY` fields round that to 0,
  so about 90% of the motion was thrown away.
- **What works:** scale the change in each event's exact `location`, integrate a sub-pixel
  virtual cursor in floating point (so slow movement never stalls: no dead zone), swallow the
  original move and post the scaled one. The system's internal position resets to our posted
  position a few ms later, so `SlowPointer` resyncs when its own move returns through the tap.
  Re-reading the real cursor for every event was the earlier bug: at 1 kHz it was stale and
  pulled the pointer backwards.
- It only slows movement that closely follows a raw report from an ELECOM device, so a
  trackpad or another mouse is left alone.

On the IST Pro you can also use Mouse Assistant's own on-device "Change pointer speed"
(true hardware CPI, no software involved), but the Mac never sees that button. This
software version is what the Huge needs, and it keeps one behaviour across both mice.

### The activation gate and pointer options (copied from Logi Options+)

Nothing appears when the button goes down. The effect starts once you have moved more
than 20 raw counts (root of summed squares) **or** held longer than 0.5 s. Release before
that and it was a short press: a second short press within 1 s is a **double press**,
which cycles to the next effect. Counts are per device, so `startDistance` may need
retuning for a trackball.

- **`highlightFirst`** (Logi's default): the real pointer is frozen from the moment the
  button goes down; the effect moves on its own, driven by raw counts at 1 count = 1 point.
- **`cursorFirst`**: the pointer moves normally and the effect follows it.
- **`freeze`**: the effect stays after release and is dismissed by a click, a pointer move,
  or Return/Space/Esc/Delete/arrow keys (those keys are swallowed while frozen).
- **`centerOnStart`**: warp the pointer to the centre of the screen when the effect starts.
- **`boxing`**: confine the effect to the screen it started on.
- A display configuration change dismisses the effect almost instantly.

## The settings window

Click the menu bar picture and choose **Settings…**, or right-click (or Control-click) it for a small menu with Settings… and Quit Perch (or `open -n build/Perch.app --args --settings`).

**Every slider can be typed into.** Click the number beside a slider, type a value ("95", "1,5", "2 s", "50%") and press Return; Esc leaves it as it was and clicking elsewhere applies it. It is pulled into the slider's range and moved to its step, and a short orange note says so when it had to change it ("Limited to 95", "Rounded to 0.5"). A typed value is sent to a keyboard once, like letting go of the slider. The shared view is `Settings/TypeableValue.swift` and the reading and rounding is `RemapperCore/NumberEntry.swift`. For window snapshots, `PERCH_SNAPSHOT_EDIT="<row title>"` opens a row's field and `PERCH_SNAPSHOT_TYPE="<row title>|<text>"` types into it and applies it; `--page pointertools|desktop|mirror` opens those pages.

**Material 3 Expressive (Mac).** The settings window, the menu bar panel, the dialogs, sheets and snackbars, and the Welcome window are drawn by Perch in Material 3 Expressive: a tonal colour scheme grown from one seed colour (Perch green unless you choose another, or your system accent) in light and dark, a Vivid or Soft palette, Material's shape, type and spring motion, and Roboto Flex as the default face. The window is an adaptive shell: a navigation rail at narrow widths, an expanded rail or a drawer when wider, a collapsing top app bar on every page, and a page's detail (the Buttons page's chosen control) in a supporting pane beside it or a side sheet over it. Reduce Motion removes the bounce and shape changes, and Increase Contrast switches to Material's high contrast scheme. The tokens and rules are in `docs/design-system.md`; how it is built and checked is in `docs/material.md`. The Windows app keeps its earlier look (`docs/design-system-classic.md`).

Pages: **Devices** (a gallery of your mice, like Logi Options+; choose one to see only its own settings: resolution, wheel, scroll direction, haptics, triggers, onboard profile, and for trackballs the ball's scroll mode), **Buttons** (the mouse with a pin on every control, a list of all twelve, and an
inspector for the selected one; you choose a control in the list, and its pin lights up. The pins
themselves take no clicks, so they never get in the way of the menus around them), **Effects** (spotlight, magnifier, and the slow pointer and highlighter behaviour that apply to every mouse), **General**.

- Every control shows its **real default** (Main button: Left click, Back: Back, Scroll Up:
  Scroll up). Choosing the default stores nothing, so the button is never swallowed.
- The pin for the control chosen in the list is highlighted. A tinted pin has a custom action.
  Pressing a physical button does not highlight anything (it used to, and was removed). On the HUGE the side view is too crowded to mark in place, so
  those pins sit in a column beside it, each joined to its real spot by a thin line.
- More than 100 presets grouped by category, plus a recorded shortcut, open an app/file/URL, a shell
  command, or typed text. Highlighter, slow pointer and scroll mode can each be hold or toggle.
  Wheel and tilt notches can be bound too; each notch fires once and the native scrolling for
  that direction is swallowed.

**Artwork.** The mouse image and pin positions are ELECOM Mouse Assistant's own (the pin
positions are its `button_location` values, percentages from the image centre). They are copied
from the installed Mouse Assistant into `Resources/VendorArt/` for this personal app only; that
folder is kept in this public repository (included for personal use) and bundled by `scripts/build-app.sh`. If the images are missing the app
falls back to a simple drawing.

Testing flags: `--preview magnifier --preview-menubar --snapshot-overlay <png>` shows the lens at a
fixed point and saves both the lens window and the whole display as the compositor shows it
(`<png>` and `<name>_display.png`). `--snapshot-settings <png> [--page buttons|pointer|effects|general]` opens the
window, captures it with ScreenCaptureKit, saves a PNG and quits.

## Search

Press **Command-K** (or Search at the top of the navigation) and type: Perch finds any page, setting, command, workspace or device. The arrow keys move through the results, Return goes, Esc closes it, and a small grey "in Presenting > Pointer tools" says where each one lives. Choosing a setting opens its page, scrolls to its row and lights it for a couple of seconds; choosing a command (Keep Awake on, Zoom the screen, Run Coding) runs it and says so; what you chose last shows first, with the pages, when the box is empty.

It forgives small slips ("keep awak", "pointr speed"), takes the first letters ("ptr spd") and knows other names for things: `dpi` finds Pointer Speed and the pointer resolution (DPI or CPI), `zoom` finds Zoom and Draw and the magnifier, `wrap` finds Cursor Wrap, `sleep` finds Keep Awake, `webcam` finds Mirror, `dark mode` finds Appearance, `spotlight` finds Find my pointer. Every word you type has to match something, so a longer search narrows it.

How it is built: the matching, ranking, synonyms and recents are pure and tested (`RemapperCore/Search.swift`, `SearchTests`); the hand-kept list of pages and about seventy settings is `RemapperCore/SearchCatalog.swift` (a setting's `anchor` is the id of its row, and a test checks that every anchor is attached to a row in the app); `Settings/SearchIndex.swift` adds what exists right now (the automation commands, your workspaces, your devices and their pages); `Settings/SearchPalette.swift` is the panel; `Settings/SearchFocus.swift` scrolls a page to a row and lights it (`.searchAnchor("ring.size")` on a row, `.searchScroll()` on the page). To make a new setting findable, add it to `SearchCatalog.settings` and put `.searchAnchor("its.id")` on its row (or `anchor:` on a `SliderRow`). Pictures: `PERCH_DEMO_SEARCH=1` opens the palette (with `PERCH_DEMO_SEARCH_QUERY=dpi` to type in it), and `PERCH_DEMO_JUMP=<anchor>` asks the page that opens to scroll to a row and light it, both with `PERCH_DEMO_HOME=1` and a scratch `--config-file`; nothing is saved in that mode.

## Keyboard shortcuts

| Keys | What it does |
|:--|:--|
| Command-K | Search settings, actions and devices |
| Command-[ | Back to the screen you came from |
| Command-Shift-H | Go to Home |
| Command-Option-1 to 6 (Windows: Ctrl+1 to 6) | Open Your devices, Mouse & keyboard, Presenting, Desktop & windows, Sound & displays and Perch |
| Esc | Close the search box or Home's Edit sheet (other sheets have a Cancel button); in a number field, leave the value as it was |
| Return | Go to the chosen search result; in a number field, apply what you typed |
| Up and Down | Move through the search results |
| Tab | Move through the controls; the focused one has a ring |

A list that has an order (the apps in a workspace, the workspaces themselves, the quick actions on Home, a macro's steps) is put in order by dragging the handle at the left of a row: the row follows the pointer, the others slide out of the way, and it settles into the gap with a little spring. With VoiceOver, each row has the actions "Move up" and "Move down" (and the handle's right-click menu offers them too).

Light taps on a Force Touch trackpad (Perch Settings > Feel > Haptic feedback, on by default): when a typed or dragged value snaps to a step the device has or to its default, when a quick action finishes, and when you undo. Never on every slider tick; a mouse or a Mac without a Force Touch trackpad feels nothing.

## Profiles: per mouse and per app

The Buttons page has two menus under the picture: **Device** (the ones connected right now: IST Pro,
HUGE, MX Master 4, MX Master 3S, Spotlight, Spotlight 2) and **App** (All Apps, or an app you have added). There
is no "all devices" choice, because no two devices share a button layout. Whatever you edit is
stored for that device (and app) only, and a narrower choice inherits from the wider one, so an app
profile only holds what is different from the device's own settings. Order of precedence, most
specific first: that app on that device, then that device in any app. (Settings files from before
per-device profiles are moved into the IST Pro and HUGE profiles on first launch, with the old file
kept as `config.before-per-device.json`.)

- The list shows where each control's behaviour comes from ("from Everywhere").
- Choosing a control's normal behaviour where a more general choice remaps it stores a
  *passthrough*: the control is left alone there.
- "Use What It Inherits" removes a control's own entry.
- The mouse is whichever ELECOM device last sent a report; the app is whichever is in front.
- A button released after you switch app still runs the action it started with.
- Add an app from the running apps or from disk; "Remove ... Profile" deletes all its overrides.

Stored in the config as `profiles`: `{ "device": "huge", "app": "com.apple.Safari", "appName":
"Safari", "bindings": [...] }`. Both fields are optional. Old files load unchanged, with the
existing `bindings` acting as the "everywhere" set.

## Gesture button

Choose **Gesture button (swipe the ball)** as a control's action, then hold the button and roll the
ball up, down, left or right, the way Logi's gesture button works.

- **Press without swiping** runs the tap action. Pick Back or Forward there to keep the button's
  normal job.
- A swipe counts once the ball has rolled the **distance** (default 100 counts) clearly in one
  direction (the main axis must be 1.5x the other). Diagonals do nothing.
- **Trail off: it runs straight away.** The action fires the moment the swipe is long enough, while
  the button is still held, and only the first swipe counts.
- **Trail on:** a trail and a Liquid Glass label preview the swipe, and it runs when you let go.
  Rolling out and straight back cancels. The trail disappears the instant you release.
- By default the pointer is held still during the gesture (as for scroll mode).
- Actions that are normally held (highlighter, slow pointer, scroll mode) act as toggles when a
  swipe runs them.
- ELECOM's multi-stroke patterns (such as Up then Right) were tried and removed, to keep to the four
  directions. Old config files that mention `sequences` still load; the entries are ignored.

Stored as `{"kind": "gesture", "gesture": {"threshold": 100, "freezePointer": true,
"showFeedback": true, "actions": {"tap": {...}, "up": {...}}}}`.

**On a mouse** (the MX Master 4's Haptic Sense Panel and gesture button, or any mouse that is not a trackball) the same
action is called **Gesture (hold and swipe)** and behaves like Logi Options+: **Behaves like** Mouse (hold and swipe,
repeats) or Trackball (one swipe at a time). A mouse gesture runs the moment you have moved far enough and keeps running
at a steady pace while you keep moving, so it can step through desktops. The small shift that pressing the button causes
is ignored, so a plain click only runs the tap action. A **Preset** (Window navigation, Media control, Application
navigation or Custom) fills the five actions, and **Speed** (Slow to Fast) sets how far you move for one swipe. On an
MX Master 4 with haptics on, each swipe ticks once. A mouse gesture is stored with `"style": "mouse"`; a trackball gesture
has no `style`, exactly as before. See `docs/mx-master-4.md`.

## Appearance

Perch Settings > **Appearance**: System, Light or Dark; further down **Colour** (the seed Perch's look grows from) and
**Palette style** (Vivid or Soft). System follows macOS, including its automatic switch at sunset. The window, the pins, the overlays and the gesture label all adapt.
(`--appearance dark|light` shows one mode without changing the preference, for screenshots.)

A click on the menu bar picture opens Perch's menu bar panel under it: the connected devices with their battery, Enabled, the presenting tools as switches, pages for Workspaces, Zoom and Draw, Keep Awake, the Output and Input sound devices and Advanced (the diagnostic tools), a permissions prompt only when something is missing, and Settings… (Command-Comma) and Quit Perch at the foot. The arrow keys, Tab, Space, Return and Escape work in it, and it follows changes while it is open. A right-click or Control-click on the picture shows a small menu with only Settings… and Quit Perch.

## Smooth scrolling

Most mouse wheels click line by line. Perch can turn each click into a smooth glide, so any mouse can feel like an MX Master in free spin. It is a per-mouse setting (the mouse's Settings page, under Scroll direction), off until you switch it on: `DeviceSettings.smoothScroll`.

How it works: the engine already knows which mouse was last active. For a mouse with smoothing on, a plain wheel click is swallowed and added to a distance still to travel (a click is 60 pixels at the default distance); every 1/120 of a second a timer sends a fixed share of what is left as a small pixel scroll, which eases out. `SmoothScroller` (`RemapperCore/SmoothScroll.swift`) is the pure maths: distance is conserved, a click against the direction of travel turns it round at once, the result does not depend on the frame rate, and a burst cannot queue more than 6000 pixels. Settings: Glide (the time constant, 0.04 to 0.34 seconds), Distance per click (0.4x to 3x), Acceleration (how much further a fast spin travels) and, under Advanced, trackpad-style scroll phases (off by default, for the same reason as the trackball's scroll mode: some web pages react badly). A short list on the page lets you try it with the mouse being set up.

It only touches a plain wheel. Trackpads, Magic Mouse and anything already smooth (it arrives marked continuous, as a free-spin wheel's can) are left alone, as are Perch's own scrolls and any scroll with Shift, Control, Option or Command held, so zoom and horizontal scrolling behave as before. Turn it off for a mouse that already scrolls smoothly. Verified with real system events by `--selftest` (a click becomes many pixel scrolls adding up to 60 pixels, easing out, the original swallowed, others left alone); how it *feels* across apps is for you to judge.

**Hardware writes are narrow.** A change to a setting that never leaves the Mac (smooth scrolling, the software wheel-flip switches) sends nothing to any device. For anything else, only the device that changed is written, never the others (`DeviceSettings.hardwareSettings` and `devicesNeedingHardwareUpdate`, three tests). This was a real bug: any per-device edit used to re-send every Logitech device's settings, which could make a wheel ratchet clunk or a haptic motor buzz.

## Momentum (inertia)

Perch can keep things gliding after a flick and stop them dead the moment you touch, click or spin again, so a trackpad, a mouse wheel and a trackball all feel related. It is **off by default** everywhere, and nothing about it has been tried on real hardware yet (built and unit-tested on the `momentum` branch; the checklist is in `docs/momentum.md`).

- **Trackpad cursor (Coast).** Flick and lift and the pointer keeps gliding under friction; any new finger contact stops it at once. Mice and trackballs never trigger it, and it never launches while a button is held.
- **Mouse wheel (flywheel).** A hard spin keeps the page gliding, further the faster you spun; a click against the travel reverses it, and a button press stops it. Slow and single clicks feel like Smooth scrolling. Turning Inertia on for a mouse also smooths its wheel (it replaces line scrolling on that mouse), so leave it off for a mouse that already free-spins.
- **Trackball scroll mode.** Roll the ball fast in scroll mode and stop it, or let go of the scroll button while it is still rolling, and the page carries on gliding; touching the ball, a wheel tick or a click stops it.
- **Trackpad scroll (Inertia scrolling).** A two-finger flick glides with your own friction instead of macOS's fixed momentum; a resting finger stops it. A gesture Perch cannot read cleanly is left to macOS.

One physics module drives all four, with presets (Light ball, Heavy ball, Silky, Custom) and three sliders: Glide (how long), Stop firmness (how it ends) and a sensitivity (how easily a flick launches). Settings live on the **Trackpad** page (the Coast and Inertia scrolling cards), in each mouse's page and in **Wheel & Scrolling** for the shared default (an Inertia scrolling section under Smooth scrolling, with one switch, "Also use these on the trackpad", that makes the trackpad's Inertia scrolling follow it; Coast stays separate). Each has a "don't glide in these apps" list, and Command-K finds "coast" and "inertia". The same settings are in the config file, Backup & Sync and the CLI (`perch setting` keys `device.momentum.*` and `sharedWheel.momentum.*`). `PERCH_DEBUG_MOMENTUM=1` logs every launch and brake decision to the app log.

The design is in `docs/momentum.md` (what was built, the hand-test checklist and the untuned constants). The idea and the release-velocity logic come from [Coast](https://github.com/seastwood/coast) by seastwood (MIT licence); its licence text is kept in `docs/third-party/coast-LICENSE.txt`.

## Menu bar icon, Dock icon and main menu

**Menu bar picture.** Perch Settings has a "Menu bar and Dock" section with eight choices: Bird, Bird on mouse, Colour bird, Zip bag, Zip bag (colour), Mouse, Trackball and Keyboard (`Settings/MenuBarIcon.swift`). The default is the Bird. The bird, bird on mouse and zip bag are monochrome pictures drawn as "template" images, so macOS tints them for a light or dark menu bar; the colour bird and the colour zip bag keep their colours; the last three are SF Symbols. The Zip bag is a clear bag with the bird stamped on it; while Keep Awake is on it fills with coffee beans (its own picture, `menubar-bag-beans.png`, so the Keep Awake style list for it is just "Coffee beans" and "No change"). The Zip bag (colour) is the same bag in full colour (clear film with a dark and a light edge so it reads on any menu bar, blue and yellow zip rails, the colour bird, brown beans when Keep Awake is on; `menubar-bag-colour.png` and `menubar-bag-beans-colour.png`, drawn by `scripts/icon-art/make_menubar.py`. Every other picture can also show a single bean badge when Keep Awake is on (the "Coffee beans" style). The app icon is the same bag with the bird stamped on it (`Resources/AppIcon.icon`, layers drawn by `scripts/make-icons.py`). The pictures are PNGs in `Resources/MenuBar/`, made by `scripts/make-icons.py` (drawn at 72 pixels for an 18-point icon, so they stay sharp), and copied into the app by `scripts/build-app.sh`. The choice is saved in the app's defaults (`menuBarIcon`) and applied at once through a notification. If you use a menu bar manager such as Ice or Bartender, a new item may start in its hidden section.

**Dock icon.** Perch is an agent app (`LSUIElement`), so it has no Dock icon by default. `DockPresence.swift` switches the activation policy to regular while any ordinary window (settings, welcome) is open or minimised, so the icon shows and the window behaves like any other, and back to accessory when the last one closes. Open and save panels are ignored. It can be turned off in the same section (`dockWhileOpen`). Opening Perch again while it is running shows the settings.

**Main menu.** A regular app needs one, and macOS sends Copy and Paste through the Edit menu, so Perch installs a small menu (Perch, Edit, Window) that makes Command-V work in text fields such as the sync password.

## Logitech devices (HID++)

Perch talks HID++ 2.0 to Logitech devices through a Bolt receiver (or Bluetooth), with no driver:

- **Discovery.** It finds each paired device, reads its name and its list of controls, and shows it
  in the Mouse menu when it is connected. `Perch --hidpp-probe` prints everything a device reports
  (read-only).
- **Taking controls over.** A control is only taken over ("diverted") when you bind something to it.
  Every other button is left exactly as the device normally behaves. When Perch quits, or a binding
  is removed, the control is handed back and the device confirms it. A taken-over control with no
  binding in the current app does its normal job (Back still goes back).
- **What can be remapped.** MX Master 4: middle button, top (SmartShift) button, Forward, Back, the thumb gesture button, the Haptic Sense Panel and the thumb wheel left and right (eight pins on the Developer Edition picture). MX Master 3S: middle button, SmartShift (top) button, Forward, Back and
  the thumb gesture button (left and right click cannot be taken over). **Spotlight 2** (force-sensing
  highlight button, Back and Next side by side, side Action button): the highlight button's light and
  hard press, Back and Next with their long presses, and the Action button. Its artwork is Logitech's
  product photo, and the control IDs follow Options+'s slots for this model. **Spotlight** (the
  original, 2018) is a separate device: pointer button and the long presses of Next and Back.
- **Gesture button on the MX Master.** Bound to a gesture, the device reports raw movement while it
  is held, which drives the same gesture engine as the ELECOM trackballs.
- **Short press and long press.** Any control can have two actions: "Short press and long press…".
  The long press fires as soon as the hold time is up (default 0.45 s), not on release.
- **Artwork and pin positions** come from Logitech Options+'s own data on this Mac (personal use; the
  pictures are kept in this public repository), the same way the ELECOM art does.
- `Perch --hidpp-watch [seconds]` takes over every control and prints each press, which is how to
  check a button's control ID.

### Devices page and device settings

The **Devices** page shows each connected device with its battery and, for Logitech devices, the
settings kept on the device itself. Every one starts as "leave it as the device has it": Perch
only writes a setting after you change it, applies it each time the device connects, and reads
it back to check (the log says what it read back). "Stop Managing These Settings" clears them.

- **MX Master 3S:** pointer resolution (200 to 8000 DPI), ratchet or free-spin wheel, SmartShift
  on/off and its sensitivity, scroll direction (Follow macOS / Natural / Traditional), reverse thumb-wheel direction.
- **MX Master 4** (a built-in device on the Mac, identified by its model rather than its receiver, so it should be the same over a Bolt receiver, Bluetooth or the USB-C cable; the real mouse has not been hand-checked yet): pointer resolution, ratchet or free-spin wheel with SmartShift on/off, its sensitivity and Scroll force, a grid of 16 haptic patterns with strength (Subtle, Low, Medium, High) and Battery saving, the Haptic Sense Panel's press force (Light, Medium, Hard, Firm) and a read-out of the Easy-Switch channel and host names (nothing here ever switches the mouse). An old generic "MX Master 4" record moves across once, with Undo. Guide, safety rules and the hand-check list: `docs/mx-master-4.md`.
- **Actions Ring** (any button on any device, built for the MX Master 4's panel): bind the action **Actions Ring** to a button, hold it, move towards one of up to eight bubbles and release to run that slot; releasing in the centre does nothing. On the MX Master 4 each bubble you cross ticks the haptic motor; the overlay is drawn by Perch in Material and a slot that types text or runs a script shows only its kind. Edit the slots on the Buttons page; the same action is `{kind: "ring", slots: [...]}` in the CLI and API. Mac only for now.
- **Spotlight 2:** haptic feedback on/off and strength, and a grid of all 19 vibration patterns
  (click one to feel it), grouped as taps, alerts, effects, breathing and timer, each with a
  sketch of its shape.
- **Battery** for every Logitech device, refreshed every two minutes.
- The thumb wheel can be bound (Buttons page: "Thumb wheel: left" and "right"). Each step runs
  the action once; with only one direction bound, the other still scrolls sideways, in coarser steps.
- **Haptic pulse** is an action: it buzzes the Spotlight 2 with a chosen pattern. The numbers and
  Logitech's names (0 sharp_state_change ... 18 timer) come from the capability list Logi Options+
  keeps for the device; the friendlier titles, uses and shape sketches are Perch's own, drawn from
  the names and how they feel rather than measured. `Perch --hidpp-haptic 0,1,2` plays patterns
  from the terminal.

Not built yet: the Spotlight's presentation timer and air-mouse motion, the force-sensing
thresholds of the highlight button, a ratchet-toggle action for the MX Master 4's top button, Options+-style haptic event switches, and the MX Master 4 and the Actions Ring on Windows (see `docs/parity-audit.md`, A19).

**Do not run Logi Options+ at the same time.** Its background agent (`logioptionsplus_agent`, launchd
label `com.logi.cp-dev-mgr`) keeps its own settings on the devices (it holds Middle, Forward, SmartShift
and DPI diverted on an MX Master) and receives the same button reports, so a press would run both its
action and Perch's. Perch shows a warning on the Logitech pages while the agent is running. To stop it
for now: `launchctl bootout gui/$(id -u)/com.logi.cp-dev-mgr`. To stop it at login, switch it off in
System Settings > General > Login Items & Extensions.

## Launch at login and the app icon

Settings > General > **Open Perch at login** uses the system login-item list
(`SMAppService`), so you can also manage it in System Settings > General > Login Items. For a
stable location run `scripts/install.sh`, which builds and copies the app to `~/Applications`
(permissions stay put because they are keyed to the bundle identifier).

The icon is `Resources/AppIcon.icon` (Icon Composer's layered format: a gradient background, a
socket ring and a glossy ball), compiled by `actool` in `scripts/build-app.sh` into the Liquid
Glass icon plus an `.icns`.

## The self-test

`open -n build/Perch.app --args --selftest` fires every kind of action for real with
fresh engines and made-up configs (it never touches your configuration), watches what the system
receives through a listening event tap, and writes `~/Library/Logs/TrackballRemapper/selftest.txt`. The main log, `app.log`, is set aside as `app.log.1` when Perch starts and it has passed 10 MB, so it cannot grow without limit.
It opens a small window to absorb the clicks and keys, launches and quits Calculator, and sends
volume and brightness key events (up then down). Needs the same permissions as the app.

Other test flags: `--config-file <path>` (use a different config, never write the real one),
`--scope-device istPro|huge`, `--scope-app <bundle id>` (open the Buttons page on a profile),
`--demo-gesture <png>` (show the gesture overlay and capture it), `--login-item on|off|status`. For photographing Home: `PERCH_DEMO_HOME=1` (made-up devices, tools and workspaces, and no device is opened; use it with `--config-file` and `PERCH_REGISTRY_DIR` on scratch paths), `PERCH_DEMO_ATTENTION=1`, `PERCH_DEMO_EDIT=1`, and `PERCH_SNAPSHOT_WIDTH` / `PERCH_SNAPSHOT_HEIGHT` for the window size with `--snapshot-settings`.

## Trying the effects without the button

Menu > **Preview effect (3 s)**, or `open -n build/Perch.app --args --preview vignette`.

## Layout

```
Sources/RemapperCore/        pure logic, unit tested, no AppKit
  ActivationGate.swift         the hold-to-activate state machine
  ReportParser.swift           HID report parsing + button edge detection
  Config.swift                 Codable config, defaults
  Profiles.swift               per-mouse and per-app binding profiles, resolution
  Gestures.swift               gesture model and stroke recogniser
  Geometry.swift               clamping, radius maths
  Macros.swift                 the macro file format: PerchMacro, MacroStep, limits, checks, binding lookup
  MacroPlayback.swift          planner, loop rules, and the scheduler (given a runner and a clock)
Sources/TrackballRemapper/   the app
  HIDInput.swift               non-seizing IOHIDManager reader
  EventTap.swift               active head-inserted CGEventTap
  Engine.swift                 gate + effects + pointer modes + tap decisions
  ActionRunner.swift           tagged keyboard event posting
  MacroPlayer.swift            plays macros for real: the runner that posts events, Pause/sleep/quit hooks
  MacroRecordingSession.swift  the recorder: an event tap, secure-input pause, 2 minute limit
  Overlay/                     per-screen windows, vignette, magnifier, live capture, gesture feedback
  AppDelegate.swift            status item and menu bar panel, permissions, probe, health timer
Tests/RemapperCoreTests/
scripts/build-app.sh  scripts/install.sh  scripts/make-dev-cert.sh
```

## Known risks and open questions

- **Pointer freeze.** `highlightFirst` freezes the pointer by swallowing move events in
  the tap. Not yet confirmed to hold the cursor still on macOS 26.
- **Warp suppression.** `CGSetLocalEventsSuppressionInterval` is unavailable in current
  SDKs, so after `centerOnStart` warps the pointer we call
  `CGAssociateMouseAndMouseCursorPosition(1)` instead. Untested.
- **Overlays over full-screen apps.** We set `canJoinAllSpaces` + `fullScreenAuxiliary`.
  Logi does not, so whether its overlays appear there is itself unknown.
- **Rim placement.** The two 3.75 pt rim bands are drawn inside the lens radius. That is an
  inference from the Logi decompile, not a certainty.
- **IST Pro buttons 6 to 8** default to "None" on the mouse itself, so the Mac never sees
  them until you bind them in Mouse Assistant (the plan is F13 to F20 macros, then use
  `key` triggers here).

## Look and feel

- Material 3 Expressive on the Mac (see "The settings window" above and `docs/design-system.md`): an adaptive
  shell with a navigation rail or drawer, a top app bar on every page, Material components throughout. The gesture
  label over the screen still uses the system's glass.
- The Buttons page has a soft accent-coloured stage behind the mouse, numbered badges that fill in
  when a control has been changed, a "N changed" counter, and an inspector with a header for the
  chosen control.
- A welcome window on first launch (and "Permissions…" in the menu bar panel) lists Accessibility, Input
  Monitoring and Screen Recording with live status, plus Start at login.
- The app icon is an Icon Composer layered icon with light, dark and tinted appearances.
- Appearance: System, Light or Dark, the colour and the palette style (Perch Settings).
- **Font:** General > Font offers Roboto Flex (Material), which is the default, System (San Francisco),
  Rounded, Avenir Next, Helvetica Neue and six more bundled
  sans serifs (Inter, Geist, Manrope, DM Sans, Plus Jakarta Sans and Allo; see
  `Resources/Fonts/README.txt`). It applies to the settings window, the welcome window and the menu bar
  panel. The menu bar itself and system menus are drawn by macOS and keep the system font.

## More actions

Beyond the vendors' own lists, the action picker has: screenshots of a window, the front window,
the screen under the pointer, a 5 second timer, and clipboard versions of each; copy text from the
screen (OCR); pick a colour (copies its hex code); type today's date in three formats; switch
light/dark mode; snap the front window to a half, maximise, centre or send it to the next display;
and a few everyday shortcuts (Force Quit, hide the Dock, paste without formatting, delete word or
line, next input source, look up). `Perch --system-action <name>` runs one from the terminal.

- **Scroll direction per mouse:** each wheel device chooses Follow macOS / Natural / Traditional. macOS has one natural-scrolling switch shared by the trackpad and every mouse, which Perch deliberately leaves alone; it reads the live state (`SystemScrolling`, updates within 2 s and on the system notification) and flips only that mouse's wheel when its choice differs (`ScrollDirectionPreference.needsFlip`). The MX Master flips in the mouse itself; for others Perch flips the wheel as it passes through, only for the mouse that was last active (within 1.5 s), and never for trackpads or Magic Mice. An older "reverse" switch is migrated to a stated direction on load.

## How the window works

Perch opens on **Home**. The navigation (a rail, or a drawer when the window is wide) holds Home, Your devices, Mouse & keyboard, Presenting, Desktop & windows, Sound & displays and Perch; choosing a device opens its workspace, where the navigation lists that device's **Settings**, **Buttons** and **Effects**, and the Buttons page gets its detail pane (or side sheet when the window is narrow). The back button at the top of every page, Command-[ and Command-Shift-H lead back. **Perch Settings** (the gear on Home) holds permissions, appearance, font and startup.

Effects, slow-pointer, scroll-mode and activation-timing settings are per device: a mouse uses the shared ones until you change something for it, then it has its own copy (a banner on its Effects page says which, with a button to go back to the shared settings).

- **ELECOM IST Pro resolution:** the IST Pro page has the three resolution stages (100 to 12,000 CPI in hundreds) that the button on the mouse cycles through. Perch sends them to the mouse over the same plain feature-report messages ELECOM Mouse Assistant uses (found by watching Mouse Assistant, notes and the raw capture in `docs/captures/`), by cable and through the dongle, and only counts them as set when the mouse echoes each one back. The mouse cannot be asked what it holds, so the page shows what Perch last sent (or ELECOM's defaults, 500 / 1000 / 1500). `Perch --elecom-cpi 500,1000,1500` with `PERCH_ALLOW_ELECOM_WRITE=1` tests it from the terminal.

## Any mouse (detection, registry, online lookup)

Plug in a mouse Perch was not built around and it shows up on Home as a quiet "New mouse found" card (and a dot beside the menu-bar icon). **Set Up** registers it; **Ignore** remembers it is not a mouse to manage (a keyboard with mouse keys, say); **Not Now** hides it for the session.

- **Identity:** `DeviceKind` is an open string ID (`Sources/RemapperCore/Profiles.swift`). The six built-in mice keep their old names and raw values, so old configs load unchanged. Others get `usb-<vid>-<pid>`, or `logi-<name>` for a Logitech device found over HID++ (a receiver can hold several). What Perch knows lives in `DeviceCatalog` and is saved to `devices.json` beside the config, photos in `device-art/`.
- **Detection:** `MouseWatcher` lists HID mice (skipping Apple's, virtual devices and Logitech, which `LogitechService` names over HID++; a Logitech mouse or trackball it does not know is offered too). Registered mice have their buttons read without seizing them (the Superstrike's approach), so a bound button is remapped and its click swallowed.
- **Buttons page:** drawn from the button count the mouse reports, on a generic mouse until it has a photo. ELECOM mice in Mouse Assistant's catalogue (`scripts/extract-elecom-catalog.py` makes `Resources/ElecomCatalog`, kept in this public repository, included for personal use) get their model name, real picture and pin positions.
- **Online lookup (optional):** in the set-up sheet, **Look This Up Online** runs the Claude Code (`claude -p`) you are already signed in to, with only web search and fetch allowed, strict MCP, no session saved, from an empty temp folder, so it uses your Claude plan and needs no key. It sends only the maker, product name, USB ID and button count. If Claude Code is missing or fails, an Anthropic API key (Keychain, `claude-sonnet-5-5` with web search) is the fallback. A parser (`MouseLookup.swift`, tested) keeps only https links, at most 3 images, short text and sane button numbers. You approve name, photo and button names piece by piece; previews are held in memory and a photo is only saved once you pick it and add the mouse. Try it without the UI: `TrackballRemapper --stdout --lookup M-XGx30UB ELECOM 056E 013A 5`.
- **Not available for these mice:** settings stored inside the mouse (resolution, onboard profiles). Logitech devices found over HID++ still get battery and status; anything else needs per-model reverse engineering.
- **Test aids:** `PERCH_REGISTRY_DIR` points the registry somewhere else; `--snapshot-sheet <png> --sheet setup|approval` renders the sheets.
- **Mice that send keystrokes instead of buttons (Glorious Model D wired V1, 258A:0033, "Wired Gaming Mouse"):** Perch only sees real mouse buttons. The side buttons on Paul's unit had been programmed in the mouse itself to Ctrl+W and Ctrl+Shift+R, so Perch saw nothing (and Karabiner-Elements grabbed that keyboard-style interface exclusively, error 0xE00002C5). The button map lives in the mouse: SinoWealth vendor feature reports on the keyboard-style interface (primary usage 6). `5 <cmd> 0 0 0 0` on report 5 selects a block (0x12 = buttons), then report 4 is read (88 bytes: 8-byte header + slots of 4 bytes; slot 4 `11 08 00 00` Back, slot 5 `11 10 00 00` Forward, `21 mods usage` keyboard shortcut, `41 00` DPI cycle). Writing sends report 4 with byte 3 = 0x50 (88 minus the 8-byte header). The protocol is the public gloryctl / MouseFlash work; Paul's mouse was reset to Back/Forward on 2026-10-16 (backup of the bytes in `~/Library/Application Support/TrackballRemapper/backups/glorious-model-d-readback-*.txt`). Two different HID matching criteria on one device made every event arrive twice (a "double press" switched magnifier and highlighter), so the watcher uses one criterion.
- **Photos for registered mice:** the lookup asks for up to 6 candidate image links, but Claude can only read pages, not see pictures, so Perch judges them itself (`PhotoAnalysis`): it separates objects from the background, ranks one-mouse photos first, labels ones that show several views, and offers "Use only the biggest view". A chosen or added photo is trimmed, and, if it is not already transparent, cut out of its background with macOS subject lifting (`PhotoPrep.cutOut`, Vision) so it sits on the window like the built-in mice. **Crop Photo…** in the set-up sheet is a manual fallback. Photos have no pin data, so pins are dragged onto the photo once (**Arrange Pins**).

## Trackpad gestures

The Mac's trackpad (the built-in one and any Magic Trackpad) is a device on Home, **Trackpad**, next to the mice. Its controls are gestures, and each runs any action from the same picker as a mouse button, with the same scoping: set per app (the app picker in the page's top bar), leave a gesture alone in one app (**Use What It Inherits** stores a passthrough), and Pause turns them off with everything else.

**Perch only watches.** It reads the pad and never blocks or changes what the pad sends macOS, so macOS's own gestures carry on. If you bind something macOS also uses (a three-finger swipe, a two-finger tap), both happen. The Trackpad page reads the relevant macOS settings (read only, Perch never writes them) and warns when one overlaps a gesture you have set, with a button to open System Settings > Trackpad.

| Gesture | Config value |
|:--|:--|
| Tap with 2, 3, 4 or 5 fingers | `2`, `3`, `4`, `5` |
| Three-finger swipe up, down, left, right | `30`, `31`, `32`, `33` |
| Four-finger swipe up, down, left, right | `40`, `41`, `42`, `43` |
| One-finger tap in the bottom left, bottom right, top left, top right corner | `100`, `101`, `102`, `103` |

- **How it is stored.** Bindings are ordinary bindings in the profile for the device `trackpad`, with the trigger `{"kind": "gesture", "value": 32}` (the number from the table, a `TrackpadGesture` raw value in `Sources/RemapperCore/TrackpadGestures.swift`; the numbers never change or get reused). An app's own gestures are the profile `{"device": "trackpad", "app": "<bundle id>"}`. The recogniser's thresholds are `deviceSettings.trackpad.trackpad` (only written once you change one). Old Perch builds do not know the trigger kind `gesture` and cannot read a config file that has one, so update every Mac before using this, and do not go back to an older build with trackpad gestures set. The Windows port keeps unknown trigger kinds and fields untouched.
- **How a gesture is judged** (`TrackpadGestureRecognizer`, pure and unit-tested with synthetic frames). Distances are fractions of the pad, so a Magic Trackpad and a built-in one behave alike. A **tap** needs every finger to land within 0.12 s of the first, last no longer than the **tap time** (0.25 s), none to move more than the **tap travel** (0.03), and fires when the last finger lifts. A **swipe** needs exactly three or four fingers to travel together by the **swipe distance** (0.12) mostly along one axis (2 to 1), every finger going the same way (a pinch, spread or twist is not a swipe), and fires once, as soon as it is far enough. A **corner tap** is one finger that lands in a corner zone (**corner size**, 0.18) and taps. Contacts bigger than the **palm limit** are ignored, and after a gesture nothing else counts for 0.25 s, so one gesture is one event. Two-finger scrolling and pinching never fire anything.
- **When the pad is read.** Only while at least one gesture is bound and Perch is not paused. Opening the Trackpad page also reads the pad, for the Test strip, and stops again when you leave. With nothing bound, the multitouch devices are not started and nothing runs. It stops for sleep and starts again 1.5 s after waking. A Magic Trackpad that connects later is noticed by looking again every 30 s while the pad is wanted, and on waking, because the interface has no device-change notice.
- **How it reads the pad.** `MultitouchMonitor` loads Apple's private MultitouchSupport framework with `dlopen` and looks every function up with `dlsym`: a missing framework or function leaves the feature off, never a crash. It starts the built-in trackpad and any other device wider than it is tall, registers a frame callback, and copies each frame's touches (96 bytes each: id at 16, state at 20, x and y as floats from 0 to 1 at 32 and 36, size at 48) into plain values for a serial queue, where the recogniser runs. Recognised gestures hop to the main thread, then through `Engine.trackpadGesture` and the same `ActionRunner` as a mouse button. Nothing is posted from the frame callback. `PERCH_NO_TRACKPAD=1` turns the feature off. `--selftest` checks that the framework's functions resolve, runs synthetic frames through the recogniser, and checks a gesture runs its binding, an app's own binding, a passthrough and Pause; none of it needs a trackpad. If Perch quits while it is starting the pad, the feature stays off next time until you press **Try Again** on the Trackpad page, so a macOS change that crashes it cannot cause a crash loop.
- **Probe result (2026-10-18, this Mac's built-in trackpad).** A small probe loaded the framework, listed the devices, started them and received frames with up to four fingers and touch states 1 to 7, with no extra permission (not Input Monitoring, not Accessibility). Nothing was sent to the pad.
- **It uses an undocumented interface.** A macOS update could change or remove it. If that happens, only the trackpad feature turns itself off; the mice, keyboards and everything else keep working.

### Trying it, step by step

1. Open Perch, choose **Trackpad** on Home. The page opens with the Test strip live.
2. Touch the pad. The dots show how many fingers Perch counts. Rest the side of a palm and watch **biggest contact**, then set **Ignore contacts bigger than** (under Fine tuning) above a fingertip and below a palm.
3. Give **Three-finger tap** something harmless: **Change…** and pick **Open an app, file or web page** (Calculator) or **Show desktop**. The chip on the card changes from Off to Watching. Tap the pad with three fingers: the Test strip names the gesture and the action runs.
4. Try the three- and four-finger swipes, then the corner taps, one at a time, watching the Test strip. A swipe counts once however long you carry on.
5. Make the gestures harder or easier with Fine tuning if they miss or fire by accident.
6. Look for the orange **macOS will also act on some of these** warning. If macOS has a three- or four-finger swipe (or three-finger drag, look up, secondary click) on that overlaps, turn it off in System Settings > Trackpad, and come back: the warning updates when Perch is active again.
7. Add an app (the app picker in the page's top bar), give one gesture a different action there, and check it only applies in that app. Choose **Use What It Inherits** for a gesture to make Perch leave it alone there.
8. Turn **Enabled** off in the menu bar panel: the chip goes to Off, and the Test strip says gestures are recognised but not run.

### What is not verified

Everything in the app was built and unit-tested but not tried on a real trackpad inside Perch: the frame callback and thread hand-off, the thresholds against real fingers (in particular the palm size, whose scale is a guess, and whether tap time and travel suit Paul's hands), an external Magic Trackpad (read only if it is wider than tall), the 30 s rescan, sleep and wake, the crash guard, the layout of the Trackpad page, and the System Settings link.

### Known limits

- Perch cannot stop macOS's own gesture, only add to it, so turn the overlapping macOS gesture off (see the warning above).
- A one-finger tap in a corner is also an ordinary tap or click there: with Tap to Click on, a corner tap also clicks, and a bottom corner may also be a secondary-click corner.
- Two-finger swipes, pinch, rotate, edge swipes and force touch are not recognised. Five-finger taps work, five-finger swipes do not.
- A resting thumb counts as a finger (only very large contacts are ignored), so a thumb resting while three fingers tap makes four.
- Swipes are measured by how far the group of fingers moves, not how fast, so a slow drag of three fingers is a swipe.
- If two trackpads are read, the Test strip shows whichever sent a frame last.
- Taps wait for the last finger to lift, so they run a moment after the touch, never before.
- The settings (thresholds and bindings) are per Mac only through Backup & Sync's normal items (`device/trackpad/settings`, `profile/trackpad/...`).

## Macros

A **macro** is a named list of steps (keys, typed text, waits, mouse clicks, scrolls, and any of Perch's ordinary shortcut, system, media, launch, type-text, click and scroll actions) that a control plays when you use it: a mouse button, a wheel notch, or a trackpad gesture. It is a full macro, not one shortcut. The shared file format, which Perch for Windows reads and writes too so a macro made on one is on the other, is `docs/perch-macros-format.md`; the code follows it exactly.

**Making and using one.** Home, **Macros** (next to Backup & Sync). **New** makes one; **Duplicate** and **Delete** do what they say (deleting one that a button still plays leaves that button showing **Macro not found** until you choose another). Each macro has a name, a mode, and a list of steps. Then give a control the action **Run a macro…** (under Launch & Automate in any action list: a mouse button or wheel notch on the Buttons page, or a gesture on the Trackpad page) and choose the macro. The row shows the macro's name, or **Macro not found** in orange if it has gone. A macro cannot be chosen inside a gesture button's swipes or a short/long press, so macros cannot nest.

- **Modes.** *Once per press.* *Repeat while held*: loops while the button is down and finishes the pass it is in when you let go; a wheel notch or gesture has no "held", so it plays once. *Start and stop with each press*: one press starts a loop, the next stops it, straight away. *Repeat a set number of times* (1 to 1000). The pause between repeats is 0 to 60 000 ms and never less than 10 ms in effect. **If it is already playing** (pressing again): ignore it, start again from the top, or stop it (a start-and-stop macro always stops).
- **Steps.** Press a key (tap, hold or release, by USB key usage, so `0x04` is A and `0xE0` to `0xE7` are the modifiers; choose it from the list or press **Capture** and press the key), type text, wait (10 to 60 000 ms), a mouse button (click once to three times, hold, release; at the current pointer position), scroll (lines, up and right positive), or one of Perch's actions. Rows can be dragged, moved with the arrows, added below, and removed.
- **Recording.** **Record** listens to the keyboard and **Stop** turns what you pressed into key steps with waits for the gaps (rounded to 10 ms; with **Keep my timing** off, 50 ms between every step). The page shows **Recording…** with how many keys it has heard, never what they were, and nothing is stored until Stop. It stops by itself after 2 minutes. It pauses itself, and says so, while a password field (or any app's Secure Keyboard Entry) has the keyboard, using the same secure-input check as the key-use counter, and records nothing then. It uses an event tap, so it hears keys a window would never see (Command-Space), and swallows them so nothing types into another app; without the Accessibility permission it falls back to hearing only keys pressed inside Perch's window. Mouse clicks are not recorded; add them as steps.
- **Test.** **Test** waits 3 seconds (so you can switch to the app to try it in), then plays the macro once for real; while it plays the button reads **Running… Stop**. A repeat-while-held macro plays once in a test.
- **Stop all macros.** On the Macros page and in the menu bar panel (when any macros exist). Pausing Perch (Enabled off), the Mac sleeping, a fast-user-switch, and quitting Perch also stop every macro at once, and every key and mouse button a macro was holding is let go before they return.

**Where macros live.** `config.json`, a top-level `macros` array (the key is absent until you make one), and a binding `{"kind": "macro", "target": "<macro id>"}`. The id is a lower-case UUID that is never reused; ids compare ignoring case. A step whose type Perch does not know, or whose fields it cannot read, is kept exactly as written and skipped when playing, and unknown members on a macro or a step survive a save, so a macro round-trips through Perch untouched. They are in **Backup & Sync** as the item `global/macros`, in the clear, like the plain **Type some text** action (not in a backup's sealed section, which is for a keyboard's own macros), and they are not in History, which tracks each device's own settings and not the global ones.

**Do not put passwords in macros.** Text is stored in plain text in your config and in backups, and the Macros page says so.

**Safety rules (the same on Windows).** A macro never runs the shell action or another macro, whatever a file says (checked when planning and again when posting). Playing happens on a task of its own, never on the thread that reads the mouse, and every event a macro posts is tagged so Perch's own tap ignores it. At most 8 macros play at once; one run ends after 10 minutes; nothing loops faster than every 10 ms. Anything a macro holds stays held across its repeat passes and is let go, last pressed first, only when the whole run ends or is cancelled (finished, stop, toggle off, pause, sleep, quit, the 10 minute cap). The log says only `macro started`, `macro finished` or `macro stopped` with the first 8 characters of the id, never a step, a key or any text. A system or open-an-app step is handed to the main thread and the macro carries on without waiting, so add a **Wait** after one if the next step depends on it.

**The catch: do not go back to an older build.** A build from before macros decodes the action kind strictly, so a config with a `macro` binding makes it fall back to defaults for that run (the real file is set aside, as for any config it cannot read). An older build that does read the file (no `macro` binding) ignores `macros` and drops it the next time it saves. Update every Mac before you use macros.

### Trying it, step by step

1. Open Perch, **Macros**, **New**. Name it "Calculator".
2. Press **Record**. Press Command-Space (Spotlight should not open, because the recorder swallows it), wait a second, type `calc`, press Return, then press **Stop**. The steps appear: Hold left Command, Press Space, Release left Command, waits, the letters, Return. Check the macro's problems list is empty.
3. Press **Test**, switch to the desktop within 3 seconds, and watch Spotlight open, type `calc` and launch Calculator.
4. Bind it to a mouse button: Home, a mouse, Buttons, pick a spare button, Action **Run a macro…**, choose Calculator. Press the button.
5. Bind it to a trackpad gesture: Home, Trackpad, **Three-finger tap**, **Change…**, **Run a macro…**, Calculator. Tap with three fingers.
6. Make a second macro that types a letter in TextEdit. Try each mode: **Repeat while held** (hold the button: it types again and again, and stops after the pass when you let go), **Repeat a set number of times**, and **Start and stop with each press**. Try **If it is already playing**: ignore, restart, stop.
7. While a start-and-stop macro that holds Shift is running, turn **Enabled** off in the menu bar panel: it stops, and Shift is not left down. Try **Stop all macros** in the panel too, and quit Perch while a loop is playing.
8. Delete a macro that a button plays: the button's row turns orange and says **Macro not found**.

### What is not verified

Everything is built and unit-tested (parsing and round trips of the format, validation, planning and the loop rules, the scheduler through a fake runner and clock, binding resolution, and Backup and Sync), and the engine hook has a `--selftest` section that checks the same flows through the engine with a runner that only writes things down. **None of it has run in the real app.** Specifically not tried: posting the events themselves (modifier keys sent as modifier changes with flags, a key tap with a held modifier, the Unicode text path, mouse clicks and scrolling from a background thread, the Fn and number-pad flags on arrow keys); whether macOS honours a synthetic Command-Space for Spotlight; the recorder's event tap hearing and swallowing system shortcuts, the secure-input pause, the 2 minute stop and the fallback without Accessibility; the Macros page layout and the Test countdown; the picker and the **Macro not found** row; the sleep, session-switch and quit hooks; that **Enabled** off and **Stop all macros** let go of keys in a real run; and the numbers with a real mouse (a held button loop's pace, 8 at once). The self-test section itself has not been run (running it launches the app).

## Keyboards (VIA / QMK remapping)

A keyboard that speaks VIA (QMK's remapping protocol) shows on Home with a picture drawn from its own key layout, and opens a **Keys** page and a **Macros** page. This replaces the web configurators, including QwertyKeys' CFG site (`cfg.qwertykeys.com`, a VIA fork) for the QK Alice Duo.

- **Connection:** the keyboard's raw-HID interface (usage page 0xFF60, usage 0x61, 32-byte reports). It needs no special permission, but only works over USB: Bluetooth and the 2.4 GHz receiver do not carry it. `KeyboardService` finds boards, `VIATransport` sends a request and waits for the reply that echoes the command.
- **Definition:** each board's key positions, layout options and custom keycodes come from a VIA definition JSON. Paul's is `Resources/KeyboardDefs/4f57-4110.json` (copied from CFG's `/definitions/v3/<vid<<16|pid>.json`), bundled as `via-def-4f57-4110.json`. Others can go in `~/Library/Application Support/TrackballRemapper/keyboard-definitions/`.
- **Keys page:** click a key, pick a keycode (basic keys, media, layers, macros, lighting, the board's own custom keys, Ctrl+key combos, mod-tap, or any hex code). Changes are written at once, the way VIA does. The layout switches (split backspace and so on) are stored on the keyboard and only change the picture. Keycodes follow the QMK 0.2x numbering (`QMKKeycodes.swift`, checked against the real keymap).
- **Macros page:** the board's 16 macros (1207 bytes of shared memory on the Alice). Steps are typed text, press, hold, release and wait; reorder by dragging. **Record** captures what you type in the Perch window (never sent to other apps), turns a press-and-release into a tap and plain typing into text, and with **Keep my timing** adds waits. **Save to Keyboard** writes only what changed, then reads it all back to check. Macro text is hidden in the list, as it may be a password. Encoding is QMK's: bytes are typed characters; `01 01/02/03 <key>` is tap/hold/release; `01 04 <lo+1> <hi+1>` is a wait; keycodes over 0xFF use `01 05/06/07` with two bytes (`VIAMacros.swift`, tested against bytes captured from the board).
- **Safety:** before the first change in a session Perch saves every key and the macro buffer to `~/Library/Application Support/TrackballRemapper/backups/keyboard-<vid>-<pid>-<time>.json`. **Undo Last Change**, **Save a Backup...** and **Restore from a Backup...** are on the Keys page; restoring puts keys and macros back.
- **Test aid:** `TrackballRemapper --stdout --keyboard-test` reads the board, changes one key on the spare layer 3 and puts it back, then writes a test macro into empty slot M1 and restores the whole buffer, checking each step by readback.
- **Other VIA keyboards:** any board with the raw-HID interface is found. With no definition yet it shows a "New keyboard found" card on Home with **Find Online** (looks in VIA's public repository, `github.com/the-via/keyboards`, only when pressed: it lists the repository, fetches the files whose names look like the board and keeps the one whose USB IDs match) and **Choose File...**. Definitions may be in VIA's repository form (a keyboard-layout-editor keymap, `VIADefinitionImport.swift`) or the ready-made key list CFG serves. Encoders are left out of the keymap; boards running Vial are covered in the Vial section below, and VIA versions other than 12 are untested. `TrackballRemapper --find-definition <name> <maker> <vendor hex> <product hex>` tests the lookup.
- **Keyboards are not mice:** a keyboard with mouse keys also shows a mouse interface. Anything with a VIA interface, or already registered as a keyboard, is never offered as a mouse, and an old "Ignore" for its mouse side is dropped. The one exception is a keyboard with a real trackball, the Keyball61: its pointer is a mouse with the same USB IDs (kind `usb-5957-0100`), and Perch shows it as part of the keyboard instead of a card of its own (see the Keyball61 section). Which boards have one is the table `boardsWithPointer` in `VIADefinitionImport.swift`.
- **Home:** devices are in two sections, **Connected** then **Not Connected**, and move as they are plugged in. The Alice's card is drawn in Paul's colours (Sand Gold case, KAM Playground keycaps); its name tidies "QK ALICE" to "QK Alice Duo" (`VIADefinition.displayName`).
- **Lighting & Settings page:** the keyboard's own menus (on the Alice: underglow and pod lighting; debounce, N-key rollover, SOCD, alternating trigger; firmware) are built from the definition's `menus`: sliders, switches, lists, colours and keycode choices, with each control's `showIf` honoured. A control is a channel and value number read with VIA's custom-value commands (`0x08` get, `0x07` set); changes are sent at once and stored in the keyboard (`0x09`, per channel) a moment after the last one, as VIA does. Checked on the Alice: all 24 values read, and a write read back. The keyboard rescales some values slightly (pod brightness reads about 3% lower than written), so a slider can read a step or two off what you set. Only menus written out in the definition are shown, not VIA's built-in menu names (`"qmk_lighting"` and so on).
- **Firmware group:** Restart, Update Mode (the keyboard's own DFU switch) and Erase Settings are buttons behind a confirmation; Erase Settings saves a backup first. These three are **not tested on the hardware** (each would take the keyboard away mid-session). Perch does not flash firmware: QwertyKeys' updater sends four `.uf2` files with its own transfer method over WebHID, which has not been reverse-engineered here, and a wrong guess could brick a board. Use their configurator for that (the page links their guide).
- **Card picture:** a keyboard's Home card is drawn from its key layout (Sand Gold case, KAM Playground keys for Paul's board). **Card Picture** on the Keys page lets you choose a photo instead (cut out of its background like the mice); the product photos found online were exploded promo shots that did not cut out cleanly.
- **Saved layouts (VIA's own file format):** **Save Layout…** and **Load Layout…** on the Keys page write and read `<name>.layout.json` the way VIA's configurator does (`name`, `vendorProductId`, `layers` of key names such as `KC_A` and `MO(1)`, `macros` as text such as `{KC_LSFT,KC_A}hello{250}`, and `encoders`), so a file from either app loads in the other. The names come from VIA's own keycode tables (`scripts/generate-via-keycodes.py` regenerates `VIAKeycodeTable.swift` from them); a code VIA has no name for is written as hex, which VIA's app cannot load. Every one of the 65,536 codes is tested to survive a write and a read. Macros are left out unless you tick **Include macros** (a file with them holds anything typed in them, passwords included). A file is checked against the keyboard first (same USB IDs, same layers and keys per layer, same macro count, every name readable) and changes nothing if it does not fit; a backup is made before the first change. Checked on the Alice: exported 4 layers of 80 keys, every name read back to the same code, macros read back identical, and loading the file back found nothing to change. Not offered for a board on a VIA protocol older than 12 (Perch's key numbering is for 12 and later).
- **Knobs:** a rotary encoder is one key in the definition (its push, with an `e<n>` label naming the encoder); its turns are stored apart from the matrix and read and written with VIA's `0x14` and `0x15`. The Keys page shows a **Knob** row (turn left, turn right) per layer, and backups and saved layouts include them. Built from the definition and unit-tested; **not yet tried on a real knob**.
- **Keychron:** Find Online also searches Keychron's own firmware repository (`Keychron/qmk_firmware`, each board's `via_json/`), because the newer wireless boards (Q Max, K Max and so on) are not in VIA's list. Live-checked: the Q13 Max (`3434:08D0`, 107 keys, 1 knob, 16 custom keys) and Q0 Max (`3434:0800`, 27 keys, 1 knob, 15 custom keys) definitions are found. Their lighting is the standard VIA menu; their Bluetooth, 2.4G and macOS keys come from the definition's custom keycodes. A **Keychron** tab on the Lighting page appears when the board's own feature bits (`0xA2`, then `0xA7 0x01`) say it has them: **debounce** (method and time), **snap click** (pairs of keys that cancel each other) and **wireless power saving** (backlight and sleep times), written to the packet layouts in Keychron's open firmware. Each shows Keychron's default. **Not yet tried on a real Keychron** (none was plugged in): the packets are unit-tested against the firmware's byte layouts only.
- **History (every device):** a **History** page per device keeps snapshots of everything Perch can read back: for a keyboard its keys, knobs, macros, lighting and settings and Keychron extras; for a mouse the settings and button profiles Perch holds. They are taken when Perch starts, before the first change of a session, and about 20 seconds (keyboards) or 15 seconds (mice) after changes stop, plus any you save by hand (never thinned out, and neither is the one taken before a restore). Retention keeps everything for 3 days, then one a day to 60 days, then one a week to a year. Pick one to see exactly what it differs by from now, in words (macro text and typed text are never shown, only sizes), and **Restore** it: Perch saves how it is now first, writes the differences, reads everything back, and says what still differs. Lighting values the keyboard rounds by a step or two count as restored. Checked on the Alice: saved a snapshot, changed one key on the spare layer, the page showed that one difference, restore put it back and the board read back identical. Files are plain JSON under `~/Library/Application Support/TrackballRemapper/history/<device>/`.
- **Health (every device):** battery history (Logitech devices, plus Bluetooth devices macOS reads the battery of) with a chart and a "days left" estimate once there are a few hours of readings since the last charge; a **report-rate test** for mice (listens to every mouse while you move one and reports the busiest: median rate, slowest 1%, late reports); and, only if you switch it on for a keyboard, **key use**: per-key press counts (never what you type, the order or when: a total per key per day, paused while a password field is active), a heatmap on the board's base layer, the most pressed and never-pressed keys, and a **chatter detector** that flags a key which comes back down within 30 ms of being let go and, on a Keychron, points at the debounce setting. The decoding of both keyboard report formats, the chatter logic, the battery trend and the rate maths are unit-tested; the report-rate probe saw the Mac's 5 mouse interfaces but needs a moving mouse to be proven, the key counter needs typing on the real keyboard, and the Bluetooth battery read found no Bluetooth devices here, so those three are **not yet proven on live input**. Karabiner-Elements, if it has taken a keyboard over, hides its keys from Perch.
- **Firmware:** a **Firmware** page shows what a keyboard runs (the Alice's three chips, read live as v1.0.6 each, which is above the v1.0.5 QwertyKeys' own updater needs to run from a Mac; a Keychron's version, build date and chip). For Keychron boards with STM32's bootloader it also walks an update through guarded steps. **File:** Keychron's published `.bin` from their GitHub, or one you downloaded; QMK builds carry their build date inside the file, and Perch compares that exactly with the date the keyboard reports, so it can tell newer, the same build, or older. It will not install an older file, one it cannot date exactly, or one whose name does not mention the model, unless you tick that you know what you are doing (the Keychron repository's `.bin` files date from November 2024 and may be older than what is on your keyboard). **Update mode:** Perch saves a snapshot, restarts the keyboard into its bootloader and waits for a bootloader that was not there before; it refuses if two devices are in update mode, only ever writes the internal-flash memory (never option bytes), and a keyboard you put into update mode yourself must be confirmed as yours. **Check:** writes nothing; checks the file against the chip's real memory layout and that its flash can be read. **Write:** saves the whole current firmware to `firmware-backups/` first (nothing is erased if that fails), erases only the pages the file covers, writes, reads the whole image back and compares, and only then starts the keyboard; afterwards it compares your keys with the snapshot and offers to put them back. Only one step runs at a time. Once erasing has begun the page says plainly that the keyboard has no complete firmware until a write succeeds, and stops offering to leave update mode. It speaks ST's DfuSe protocol to the chip's ROM bootloader over plain USB control transfers (no driver), so a bad flash can be fixed by entering update mode again (Esc while plugging in, or the reset button under the space bar). An independent review against dfu-util's source found and fixed: the status-code table, a retry for the STM32L4 status stall, requiring the proper state after each command, overflow in the layout parser, accepting only a DfuSe interface, and the concurrency and identity holes above. **Not yet run on a real Keychron** (none was plugged in): the protocol is tested against a simulated bootloader, and the USB layer was only proven for ordinary descriptor reads, so the first real run should be with you present, starting with Check Only. The Bluetooth module's firmware is not touched. The Alice is not flashed by Perch (QwertyKeys' updater uses four `.uf2` files through its own method), and its page links their guide.
- **Not built yet:** macros that need keycodes above 0xFF from the recorder, VIA's built-in menu names, flashing the Alice, and the Bluetooth module's firmware.

### Keyball61 (Yowkees, USB 5957:0100)

Supported the way the Alice is: through a bundled definition, `Resources/KeyboardDefs/5957-0100.json` (built from the firmware repository's own `keyball61/via.json`, with the 16 Keyball keycodes added and no lighting menu, because the board has no LEDs fitted), copied into the app as `via-def-5957-0100.json` by `scripts/build-app.sh`. It is named "Keyball61".

- **Which half:** the Keyball is split, and VIA only answers on the half that has the USB cable in it. The Keys page says so. If the keys do not load, move the cable to the other half.
- **Keys page:** the layout option "Ball availability" (None, Right, Left, Dual) changes which keys are drawn, 64, 61, 61 or 58 of them, with the thumb keys tilted as on the real board. Like the Alice's switches it is stored on the keyboard and only changes the picture. The matrix is 10 rows by 8 columns, so each layer is 160 bytes and Perch reads the whole keymap in 28-byte pieces.
- **Keyball keycodes:** the picker's "This keyboard" group has the 16 special keys (`0x7E00` to `0x7E0F`) by name: KBC_RST, KBC_SAVE, CPI_I100, CPI_D100, CPI_I1K, CPI_D1K, SCRL_TO, SCRL_MO, SCRL_DVI, SCRL_DVD, AML_TO, AML_I50, AML_D50, SSNP_VRT, SSNP_HOR and SSNP_FRE, each with a plain description. KBC_RST resets the CPI, scroll divider and automatic mouse layer settings, and KBC_SAVE keeps the current ones in the keyboard's memory. Neither is treated as a dangerous key. In a saved layout these keys are written by name (`KBC_RST`) instead of `CUSTOM(n)`, for this board only.
- **CPI and scroll divider cannot be set directly.** The firmware has no VIA setting for them. The only way to change them is to put the keycodes above on keys and press them, then press KBC_SAVE to keep the result. Remap has the same limit. The board has no LEDs fitted, so it has no Lighting & Settings menus.
- **Macros:** Perch asks the keyboard how many macros it holds and how much memory they share. If it reports none, the Macros page says so and offers no editing.
- **One device:** the keyboard and its trackball are one card on Home and one entry in the navigation, "Keyball61". Its pages are the keyboard's (Keys, Macros, Firmware, Health, History) and then a **Trackball** group with the mouse pages: **Settings** (scroll direction, smooth scrolling and the ball's scroll mode), **Buttons** (the ball's mouse buttons, with the app picker in the top bar for per-app profiles), **Effects** (slow pointer, spotlight and magnifier, hold timing), and the trackball's own **Health** and **History**. The card is connected when either half is found. Only the window is joined: the two halves stay two kinds, `kbd-5957-0100` for keys and keyboard settings and `usb-5957-0100` for mouse bindings and settings, so `config.json`, `devices.json` and sync are unchanged, and bindings made for the old separate card keep applying.
- **What applies to the ball:** it is an ordinary mouse to Perch, so everything a mouse gets works on it: any button can run any action, including gestures (hold a button and roll the ball), **Scroll mode** (the ball scrolls while a button is held, or toggled), **Slow pointer** (sniper), the effects, and per-app profiles. The engine names the ball's events after `usb-5957-0100`, so the Buttons page's choices (and an app's own) are the ones used. The ball's buttons are the mouse buttons the board reports to the Mac (the Keyball's mouse-button keycodes, such as the ones on its mouse layer), not the keyboard's keys; for what a key does, use the Keys page. Smooth scrolling is offered as for any mouse that reports a wheel, and only touches a plain wheel.
- **Setting the ball up:** a Keyball whose keyboard Perch knows has its trackball set up automatically the first time it is seen (named "Keyball61 trackball", flagged as a trackball), because there is no separate card to set it up from. If only the mouse side is found (no keyboard read), it still shows as its own mouse card, named "Keyball61 trackball", as any other mouse does, and joins the keyboard once the keyboard is found.

**First run on the real board (nothing here has been run against one yet).**

1. Plug in the half with the cable and open the Keyball61 card. Do nothing else: Perch only reads, and writes nothing at start-up. Check the key count for your Ball availability choice, and that each key's cap matches what the same layer shows in Remap or VIA (look at three or four keys on layers 0 and 1, the thumb keys especially, then the keys you know are KBC or CPI keys).
2. Note the layer count and the macro count. If Remap or VIA is open, close it first: two apps talking to one keyboard is how reads go wrong.
3. Choose a spare layer (one you do not use), pick one harmless key there, change it to something obvious (a letter), and check on the board that nothing else moved. Use Undo Last Change, or press the key again to put it back, and read the layer once more to confirm the original is back. Perch saves a backup before the first change, which you can also use for a restore.
4. Optional: put CPI_I100 on a spare-layer key, hold that layer, press it and watch the pointer speed change; press CPI_D100 to return; do not press KBC_SAVE until you know you want the new value kept.

**Unverified:** the whole page has only been checked against fixtures, because no Keyball was plugged in. In particular not yet seen on the board: that VIA answers as expected from this firmware, that the keymap reads the right number of layers, that the "Ball availability" choice is what the firmware stores (its pictures follow the firmware's own `via.json`), that macros are or are not present, and the joined device in the window: the one Home card, the Trackball group of pages, the trackball's automatic set-up and its buttons, scroll mode and per-app profiles (all built from logic checked in unit tests, none seen on the real board).

### Vial keyboards (Ergohaven Velvet and others)

A keyboard that answers Vial's `FE 00` question (Vial-QMK or Vial-RMK firmware) needs no definition file: Perch reads the definition from the keyboard itself each time it connects (a compressed JSON, unpacked with Apple's Compression framework; `Vial.swift`, `VialDefinition.swift`) and keeps a copy in `keyboard-definitions/vial-<vendor>-<product>-<keyboard id>.json` for the picture and last-known keys while it is unplugged. The keyboard's own definition wins over a file you supplied for the same USB IDs. Everything the VIA keyboard pages do (keys, layers, layout options, macros, backup and restore, layout files) works the same.

- **Lock:** Vial keeps a keyboard locked against changes. A status row on the keyboard's pages shows Locked or Unlocked, with an **Unlock** button: Perch tells the keyboard to start, shows which two keys to hold (and marks them on the drawing), and polls until it says unlocked. **Lock** puts it back. Until it is unlocked every change is refused with "Unlock the keyboard first"; nothing is ever written on connect.
- **Keyboard Settings page:** built from the definition's `settings` (switches, choices, numbers; the Velvet's trackball and auto layer). Values are read with `FE 0A`, written with `FE 0B` and read back; a switch that shares its setting with other bits changes only its own bit (`VialSettingsModel.swift`).
- **Combos & More page:** tap dance, combos, key overrides and alt repeat slots, as many as the keyboard says it has (a kind with none is hidden). Each slot shows a summary such as "A + S → Esc" with the same key names as the keymap, and an editor uses the normal key picker; **Save** writes the slot and reads it back, **Clear** zeroes it (`VialDynamic.swift`).
- **Macros:** Vial's macro bytes are the ones Perch writes for VIA, so macros work on a Vial board (protocol 4 and later; an older one is shown read only).
- **Ergohaven extras:** a board whose definition has the Entropy block shows the battery of each half (read every minute while its page is open) and its capability word (`Ergohaven.swift`).
- **RMK native key actions (Mac):** a key that holds what a 16-bit keycode cannot say (Universal Symbols, Russian letters, a key with modifiers, tap-hold with its own timing, one-shot keys, the repeat key, tap dance references) is drawn by name on the keys page, in the inspector, in the tooltip and in the Key Tester, instead of "Native" (`RMKAction.swift` decodes the firmware's own bytes, `RMKLabels.swift` names them). The key picker has a **Native** tab with Universal, Russian, Keys, Layers, Tap-hold, Special, Tap dance and Raw sections, shown only for what the keyboard's capability word allows. A combo's output and a tap dance's fields can be native too (Combos & More, with a "Works on layer" choice for combos on keyboards that support it). Changes are made only on your action and only while unlocked, are read back, can be undone, and keyboard backups, safety copies and Backup & Sync carry them in a `nativeActions` list of position and hex bytes (a VIA layout file cannot hold them, and says so when saved). The picker also gained a **Shifted symbols** group. `--vial-check` lists what it finds, decoded, and `--native-check <prefix>` runs the board code against a pretend Velvet. Details in `docs/rmk-actions.md` and `docs/vial.md`.
- **RMK native key actions (Windows):** keys that hold what a 16-bit keycode cannot say (Universal Symbols, Russian letters, a key with modifiers, tap-hold with its own timing, one-shot keys, the repeat key, tap dance references) are drawn by name instead of "Native"; the key picker has a **Native** tab (shown only for what the keyboard's capability word allows), a combo's output and a tap dance's actions can be native too, and keyboard backups carry them in a `nativeActions` field. Writes are only done on your action, only while unlocked, and read back. Details in `docs/rmk-actions.md` and `windows/docs/keyboards.md`.
- **Advanced page:** the standard QMK settings a Vial board reports (auto shift, tap-hold, combo term and so on), shown only when the keyboard lists them. The Velvet's firmware (RMK) lists none, so the page is absent there.
- **Key Tester (the keyboard's own switches):** a page in the keyboard's navigation that asks the keyboard which switches are down (VIA's read-only matrix state, about 30 times a second while the page is open) and draws them on the board: orange while down, green once tried. Keys the layout options hide are listed under "Not drawn with this layout". USB only, and a locked Vial board hides its matrix. Nothing is written.
- **Check without writing:** `open -a Perch --args --vial-check <prefix>` writes `<prefix>-report.txt` for the first keyboard that answers as Vial. It refuses every command that changes a keyboard. The protocol notes are in `docs/vial.md`.

## Key Tester and Typing Test

Both sit under **Mouse & keyboard**.

- **Key Tester** watches any keyboard through macOS: which key, when it went down and up, how many are held at once, the repeat delay and rate, and keys that bounce (come down again within a few milliseconds). Keys typed in Perch's own window always show; keys in other apps need Input Monitoring. It is shown on screen only, never saved or logged (`KeyTester.swift`, `KeyTesterPages.swift`).
- **Typing Test:** 15, 30, 60 or 120 seconds, or 10, 25, 50 or 100 words, from a list of 1,000 everyday words written for Perch (`TypingWords.swift`). Options: numbers, punctuation, a **symbols** mode for programmers (brackets, operators, snake_case and camelCase names) and an **adaptive** mode that picks more words with the keys you miss. The text shows right, wrong and untyped characters in colour with a caret, Backspace takes a character back, and an on-screen keyboard lights the next key. Scores: WPM (right characters / 5 per minute), raw WPM, accuracy, consistency, and a per-key list of what you missed. The last 50 results (date, mode, WPM, accuracy) and a count per key are kept in `~/Library/Application Support/TrackballRemapper/typing-history.json`. **Keys come only from Perch's own window while the test has focus (a local key view, no global monitor), and what you type is never logged or stored.** The scoring, seeded word choice, adaptive weights and consistency are in `TypingTest.swift` and unit tested (`TypingTestTests.swift`). Screenshot with `--page typingtest` (and `PERCH_TYPING_DEMO=ready|running|finished`, which fills it with made-up numbers and saves nothing).

## Cursor ring

A ring that follows the pointer (shapes, glow, per-button colours, a 3D click tilt, ripple, hide-at-rest and attention pulses). It is one of the effects that take turns (Spotlight, Magnifier, Cursor ring), or can be on all the time. Its magnifier opens while a chosen modifier is held, or from any button bound to "Cursor ring magnifier", and the lens takes the ring's colour and shape (circle, squircle, square, rhombus, ellipse). The magnifier only opens while the ring is on. Settings: Home, Effects.


## Pointer tools

Four small helpers for the pointer, all off until you turn them on (Home, Presenting, Pointer tools; quick switches for the first two on Home):

- **Cursor Wrap** brings the pointer out on the opposite edge when you push it against the outer edge of all your displays, level with where it left. It does nothing between displays side by side, and by default not with one display or while a button is held down.
- **Auto Hide Cursor** hides the pointer after it has been still for a set time, or as soon as you type, and shows it on the next movement. The pointer always comes back if Perch quits.
- **Find my pointer**: tap Control (or Option, Shift, Command) twice and the screen dims except a circle round the pointer, which follows it until you click, press Esc or tap again. Perch never records keys; it only sees that the modifier went down and up. The page shows a small sample screen that changes as you set the circle size and how dark it is. (This is "Spotlight" in older notes and in the technical names: the automation commands (`spotlight.on`, `spotlight.show`), the state feature, the config keys (`spotlightEnabled` and the others) and the sync item keep the word `spotlight`, so nothing written against them breaks. Only the words on screen changed, because "Spotlight" is also the Mac's search, the Logitech Spotlight remote and the button-held spotlight effect on the Effects page.)
- **Mouse Jump** opens a small map of your displays (with a live picture of each when Screen Recording is allowed). Click where you want the pointer, or press a display's number. Set its shortcut in the page.

They sync and back up as one item (`global/pointerTools`) and have automation commands (`cursor-wrap`, `auto-hide-cursor`, `spotlight` with on, off and toggle, shown as "Find my pointer" on screen; `spotlight show`; `mouse-jump show`).

## Zoom and Draw

A presenting tool in the spirit of Sysinternals ZoomIt (behaviour only; the design is `docs/zoomit.md`). Home, Presenting, Zoom and Draw has the shortcuts (none set at the start), the settings and "Try" buttons; the menu bar panel has a Zoom and Draw page; button actions are `zoomStill`, `zoomDraw` and `breakTimer`; commands are `zoom show`, `draw show`, `break start --minutes 5` and `break stop`.

- **Zoom** freezes the display under the pointer (Screen Recording is needed) and zooms in on it (2x to start, 1x to 8x in steps of 25 percent). The picture pans with the mouse, the wheel or Up and Down zoom, Command C copies it, Command S saves a PNG, and Esc, a right click or the shortcut again leaves.
- **Draw** starts with a click while zoomed (or its own shortcut, on a plain picture): drag to draw, hold Shift for a line, Command for a rectangle, Option for an ellipse, Shift and Command for an arrow; R G B O Y P pick colours (Shift for a highlighter); T types text; W and K make a whiteboard or blackboard; E erases; Command Z undoes.
- **Break timer** fills the display with a countdown (Up and Down add or remove a minute), then shows "Break over", counts up the time since and plays a sound.
- The overlay is a window that can become key, and the keys and mouse come only from it (never a global monitor). Perch comes to the front while it shows and hands the focus back when it ends. Settings are the shared item `global/zoomTools`; the pure parts (settings, zoom maths, drawing model, break timer) are in `Sources/RemapperCore/ZoomTools.swift`, `DrawingModel.swift` and `BreakTimer.swift`, and the overlays in `Sources/TrackballRemapper/ZoomTools/`. `--zoom-check <prefix>` exercises it and saves pictures.

## Always On Top

Pin a window above the rest (Home, Presenting, Always On Top; the menu bar panel has "Pin the front window on top"; a shortcut, a button action `toggleAlwaysOnTop` and the commands `always-on-top on|off|toggle` do the same). **macOS does not let one app raise another app's window** (checked: the call that sets a window's level reports success for a window owned by another process and changes nothing), so on the Mac Perch shows a **live copy** of the window on top. The copy is a borderless panel above ordinary windows (and over full-screen apps and other Spaces, like the cursor ring), fed by ScreenCaptureKit's per-window capture (`WindowLiveCapture.swift`), so it keeps updating while the real window is covered. It needs Screen Recording permission, and the page says so when it is missing.

- Drag the top strip to move it, the corner grip to resize it (the window's proportions are kept), the cross to close it; double-click to go to the real window.
- Settings: opacity (30 to 100 percent), a thin border and its colour, click-through, **hide the copy while the real window is in front** (on by default, so you never see two), and **send clicks to the real window** (off by default).
- Sending clicks posts mouse and scroll events to the real app with `CGEvent.postToPid` at the matching point, without activating it. A posted event carries no window, so Perch also sets the window number (event field 51) and the point in the window (`CGEventSetWindowLocation`, looked up by name); neither is documented, and they were found by experiment. With them a click on the copy reaches an AppKit window of the same process in the self check; whether another app takes it (some ignore clicks on a window that is not in front) depends on the app. Keys you type always go to whatever has the focus.
- A copy goes away when its window closes, when you unpin it, when the feature is switched off with `always-on-top off`, or when Perch quits. Nothing is pinned at start. Settings are the shared item `global/windowTools`; `AlwaysOnTopService.swift`, `PinPanel.swift`, and the pure rules in `WindowTools.swift` (which window to pin, the copy's size, resize with a fixed shape, where a click lands, when the copy hides).
- Self check: `--window-tools-check <prefix>` pins a window of its own for a couple of seconds, saves a picture of the copy (`<prefix>-pin.png`), tries a forwarded click and a covering window, then captures a workspace from a made-up window list and writes `<prefix>-report.txt`. It never touches another app's windows.

## Workspaces

A named set of apps and where their windows go, run with one click (Home, Presenting, Workspaces; a Workspaces page in the menu bar panel; `workspace.run`). **Capture open windows** lists the visible, ordinary, titled windows of regular apps (not Perch, the Dock, dialogs or tool windows, minimised or hidden ones), each with a checkbox and the display it is on; choose, name, save. An item is an app (by bundle id), the display (by name, then position, then the main one), the window's place as **fractions of the display's usable area** (so it survives a new resolution), whether to open the app if it is closed, how long to wait for its first window, an optional title to look for (for an app with several windows) and whether to minimise it. Rename, reorder, remove, switch "open it if closed" per item, and **Update positions from open windows** to re-read where the windows are now.

Each workspace has a menu for changing it without starting again. **Add apps to this workspace** lists the open windows it does not have yet (nothing ticked); the ticked ones are appended with their display and place, and everything already in it is left alone. **Redesign from open windows** lists every open window: those that match an item (same bundle id and title rule a run uses) are ticked and marked "In this workspace" and take the window's current display and place, apps in the workspace that are not open are listed as "Not open" and kept unless you untick them, unticking removes an item (after a confirmation), new windows are ticked or not as you choose, and the name can be changed on the same sheet; Cancel changes nothing. **Add an app that is not open** picks an app from /Applications (its bundle id is read from the app), then a display and a layout (whole display, halves, thirds, two thirds, quarters, centre half) or "just open it, do not place it". Each item's place line is a menu with the same layouts and a display choice, and **Exact position** in the item's menu shows the four numbers (left, top, width, height as percent of the display). Items can be moved up and down, and **Duplicate** copies a workspace under a free name. The menu bar panel's Workspaces page has **Edit workspaces…**, which opens this page. The rules are in `WorkspacePresets.swift` and `WorkspaceMerge.swift` (`WorkspaceEdit`, unit tested); the sheets are `WorkspaceEditSheets.swift`.

Running a workspace goes item by item off the main thread: open an app that is closed (and wait up to its timeout for a window), then move and resize its window through Accessibility (`WindowManager.set`), un-minimising it if needed. It never closes, quits or hides anything, skips a full-screen window, and says at the end what it did ("Launched 3, moved 2, skipped 1: Foo has no Mac app") in the menu bar. It needs Accessibility permission; titles in the capture list need Screen Recording. An item that came from Windows (it has only an `exe`) is kept and skipped here; fields the Mac does not know are kept when it saves. Settings are the shared item `global/workspaces`. The model, layout, plan, capture rules and wording are in `Workspaces.swift` and `WorkspaceLogic.swift` (unit tested); the service is `WorkspaceService.swift`, the page `WorkspacesPage.swift`.

## Teleprompter

A floating script reader for presenting. It is a tile in Home, Presenting with a settings page (and a Search entry), and has `teleprompter` commands. Mac only; the design is `docs/superpowers/specs/2026-12-08-teleprompter-design.md` and the commands are in `docs/teleprompter.md`.

- **The window** stays above full-screen apps and every Space, with adjustable opacity, font, line spacing, margins, a reading guide, mirror mode, click-through and progress with time remaining. It sets macOS's "not shared" flag so it is left out of screen shares and recordings; **Test capture** on the page reports whether that worked on this Mac. Whether Zoom, Meet and Teams honour it has not been checked.
- **Scrolling**: Manual (wheel, keys, clicker), Pace (a fixed speed in words a minute, adjustable live) and Voice (follows what you say, on this Mac, with WhisperKit; the speech model downloads only when you click to, and the microphone is asked for only the first time Voice starts). One key pauses everything: a global hotkey, a button action for a clicker or Stream Deck, and a button on the window.
- **Scripts** come from pasted text, plain text, Markdown, Word, RTF, OpenDocument, PDF (text layer), PowerPoint speaker notes and HTML decks, and are kept in a library. An HTML deck gives only its speaker notes, never its slide text: the session-deck skill's `data-notes`, reveal.js notes, a `notes` key in a script, or a talk track keyed by slide number such as ``const SCRIPT = { 1: `...` }`` (what a deck's P teleprompter shows). The formats are listed in `docs/teleprompter.md`.
- **Cleaning** takes out what is not spoken (front matter, comments, callouts, code and queries, wiki links, Markdown marks, stage directions, tags and tasks, related sections and, for old transcripts, repeating `Name:` speaker labels), and a "what was removed" view lists every rule that fired so nothing goes silently. Each rule has its own switch.
- **Automation**: `perch teleprompter show|hide|toggle|play|pause|toggle-play|speed|jump|open|load`, the matching `perch://` links and Apple Shortcuts actions. Script text is never written to a log or repeated in a reply.

Not yet tried by hand: the gating checks in `docs/teleprompter-hand-checks.md` (Escape with Keynote, a real screen share, Voice mode on real speech, the microphone prompt, a clicker pause, and the Show hotkey with a dead network source).

## Keystrokes

Key caps on screen (Retro, Flat or Glass; all keys or only shortcuts; any or every screen) and Klack-style keyboard sounds (several packs, each key always sounds the same, stereo spread, key-up sounds, volume). A listen-only event tap: nothing typed is kept, and nothing is shown or heard while a password field has the keyboard. The sound packs are decoded from an installed Klack by `scripts/import-klack-sounds.py` and are kept in this public repository. Turning Keystrokes on brings key caps and sounds back if both had been switched off on their own (if only one is on, the other stays off). **Typewriter bell on Return** (off by default, Klack's "ding on return key"): Return and Enter ring a typewriter bell instead of the usual key sound; the recordings are `ding-down.wav` and `ding-up.wav` in `Resources/KeyboardSounds`, shared by every pack. Settings: Home, Presenting, Keystrokes.

## Audio

The menu bar panel has Output Device and Input Device pages to switch the default speaker and microphone, a Mute row per device that Perch keeps muted (for example the MacBook speakers after you unplug your headphones), and an Audio page under Presenting to hide devices and forget remembered ones; see `docs/audio.md` (built and unit-tested, not yet tried on real hardware).

## Presenting tools

Each has a Home tile, a settings page, a row in the menu bar panel and a button action (`toggleKeepAwake`, `toggleHideDesktop`, `toggleFocusDim`, `toggleMirror`; Always On Top has `toggleAlwaysOnTop`). Hide Desktop and Focus Dim come back at the next start if they were on (**Turn back on when Perch starts**, on to begin with). Mirror never does.

- **Keep Awake** runs Apple's own `/usr/bin/caffeinate` (`-di`, or `-i` when the screen saver may start; `-t` for a timer; `-w` so it ends if Perch quits). Modes: a time (15 minutes to 12 hours), until a clock time (`5pm`, `17:30`), while an app is open, until turned off, and weekly schedules typed as "Monday to Friday from 09:00 to 17:00" (a manual start wins; a manual off pauses that day's window). It can start when Perch starts and stops on low battery. A quick restart of Perch (an update, a crash, quit and reopen within 15 minutes) puts it back the way it was, with a "Keep Awake restored" notice and the original end time; a longer gap or a reboot starts with it off. Windows has no `caffeinate`, so it uses `SetThreadExecutionState` with the same modes. The menu bar icon shows when it is on (bird on a cup, cup badge, or solid; Windows has the same three on the tray icon).
- **Hide Desktop** covers the desktop icons with your own wallpaper (captured with ScreenCaptureKit; needs Screen Recording).
- **Focus Dim** dims everything but the active window (or the active app's windows). It fades from one window to the next, waits a moment (0.15 s) before following a new window and ignores system prompts and background helpers, so something grabbing the focus for a split second does not make the screen flash. Style: Dim, Blur or Dim and blur (blur amount adjustable; the blur uses a private window-server call and falls back to dimming if it is ever missing). Windows dims only.
- **Mirror** shows your camera in a small floating window in the ring's shapes. It chooses a landscape format itself (1280x720 or the nearest) and holds the camera there, because a camera with portrait formats, such as the Insta360 Link with portrait resolution on, is otherwise flipped into portrait by a generic preset. **Quality** (Mirror page, Picture quality) sets the picture size (Auto, 480p, 720p, 1080p, 4K) and the frame rate (Auto, 24, 25, 30, 60), listing only what the selected camera supports; it applies live while Mirror is on. If the camera lacks the size asked for the nearest lower one is used (then the nearest higher), and the page says so in words ("This camera has no 4K: using 1080p"). Auto is exactly the old choice. Higher settings use more CPU and battery. The settings are `quality` (`auto`, `480p`, `720p`, `1080p`, `2160p`) and `frameRate` (`0` for auto, or 24, 25, 30, 60) in the Mirror settings, shared with Windows. `TrackballRemapper --camera-formats --table-only` prints what each choice would pick for each connected camera without starting a camera.

## Automation, the `perch` tool and Stream Deck

Perch runs a small local control server (127.0.0.1 only, a token for every call but `/ping`, a request carrying an `Origin` or a wrong `Host` is refused). The protocol, every command and the settings it can reach are in `docs/perch-automation.md`. Mac and Windows speak exactly the same protocol, and everything below sits on it:

- **Apple Shortcuts.** What works on every build: a *Run Shell Script* action with the full path of the tool (Settings, Automation, Apple Shortcuts has copy-ready lines and an Open Shortcuts button), for example `"/Applications/Perch.app/Contents/Resources/bin/perch" keep-awake on --minutes 30`, and an *Open URLs* action with a link such as `perch://keep-awake/on?minutes=30`. Perch also ships native Shortcuts actions (App Intents: Run a Perch Command, Turn Keep Awake On or Off, Turn a Perch Tool On or Off, Run a Perch Workspace, Pin the Front Window, Zoom, Draw, Start or End a Break Timer, Change a Perch Setting, Get Perch State, with Siri phrases), built into `build/Perch.app` by `scripts/build-app.sh` (it extracts the metadata by hand, since there is no Xcode project). **They only appear in Shortcuts when the app is signed with an Apple team certificate (Apple Development or Developer ID): macOS's App Intents service refuses an ad-hoc signed app ("is not trusted"), and ad-hoc is all this build has had so far.** Native actions follow the same safety tiers as links: safe commands run; button actions, macros and workspaces ask for a confirmation unless "Let links run any command" is on; "Allow automation" off stops all of them. See `docs/perch-automation.md`.
- **API v2 and the `perch` tool's new commands.** `docs/cli-api-v2.md` is the shared contract for a richer API (`/v2`: an envelope, typed errors, jobs, Server-Sent Events, a destructive tier, `perch doctor`, `perch events`, `perch job`, `perch help`, shell completion), built in phases on both platforms; the Mac server core and the tool core are in (`docs/perch-automation.md`, "API v2"), and `docs/conformance/` holds the test cases both platforms run. Everything older keeps working.
- **`perch` command-line tool** (Mac: `Perch.app/Contents/Resources/bin/perch`, with a button in Settings, Automation to link it into `~/.local/bin`; Windows: `cli\perch.exe` in the install folder, with an "Add to PATH" button). `perch keep-awake on --minutes 30`, `perch keep-awake on --until 5pm`, `perch keep-awake on --app Keynote`, `perch focus-dim toggle`, `perch set scroll.direction natural`, `perch get scroll.smooth`, `perch action snapLeft`, `perch macro "Morning setup"`, `perch state`, `perch commands`. Exit codes 0 ok, 1 refused or failed, 2 bad usage, 3 Perch not running, 4 not authorised, then 5 to 13 for validation, permission, unsupported, not found, timeout, conflict, cancelled, ambiguous and needs-confirmation (`perch help exit-codes`); `--json` for the raw reply, `--launch` to start Perch first. Apple Shortcuts uses Run Shell Script with the full path; Power Automate Desktop uses Run application. The user guide for the tool (output formats, tiers and `--yes`, jobs, events, scripting recipes, security notes, `perch doctor`) is `docs/cli.md`; since phases 8 and 9 it also covers Keep Awake schedules, `perch backup`, `perch sync`, `perch history`, `perch health`, `perch home`, `perch mirror cameras`, `perch break status`, `perch log tail` and `perch doctor --check|--fix`.
- **`perch://` links**: `perch://keep-awake/on?minutes=30`, `perch://focus-dim/toggle`, `perch://setting/set?key=scroll.direction&value=natural`. On by default for the harmless commands only (the toggles, pause and the listed settings). Button actions and macros need the tool or a Stream Deck unless "Let links run any command" is switched on, which it is not by default (web pages and documents can open links).
- **Stream Deck plugin** (`streamdeck/`, built to `Perch.streamDeckPlugin` and attached to each release; Stream Deck 6.5 or newer, Mac and Windows). Double-click the file to install; a **Perch** group appears. Keep Awake (toggle with the usual time, minutes, until a time or while an app, with a countdown), Focus Dim, Hide Desktop, Mirror, Keystrokes, Key Caps, Keyboard Sound, Cursor Ring, Pause Perch, Scroll Direction (cycles natural, traditional, system), Smooth Scrolling, Run Action (any action id) and Perch Command (any command id with JSON arguments). Toggles show on and off art from the state, polled about once a second, and grey out with "Perch not running" when Perch is off. Build it with `streamdeck/tools/package.sh`; see `streamdeck/README.md`.
- **Settings, Automation** (per computer, never synced): Allow automation (on), Allow perch:// links (on), Let links run any command (off), the port, copy token, make a new token, and the command list.

Commands: `keep-awake`, `focus-dim`, `hide-desktop`, `mirror`, `keystrokes`, `key-caps`, `key-sound`, `cursor-ring`, `cursor-wrap`, `auto-hide-cursor`, `spotlight` and `always-on-top` each take `on`, `off` or `toggle` (`keep-awake on` also takes `minutes`, `until` or `app`); `spotlight show`, `mouse-jump show`, `zoom show`, `draw show`, `break start` (with `minutes`) and `break stop`; `workspace run` (a guarded command: by `id` or `name`); `perch pause`, `resume`, `toggle`; `setting get` and `setting set` for `scroll.direction`, `scroll.smooth`, `pointer.slowFactor`, `keep-awake.allowScreenSaver`, `focus-dim.mode`, `focus-dim.strength`, `keystrokes.showKeys`, `keystrokes.sound`, `keystrokes.volume`, `keystrokes.returnBell`; and the guarded `action run` and `macro run`. `action run` also takes the window layout actions (halves, thirds, two-thirds, centred half, quarters, almost maximise, maximise height, make smaller or larger, nudge, previous and next display, restore window: ids in `Sources/RemapperCore/ActionCatalog.swift`).

## Replacing the vendor apps

Perch is meant to replace ELECOM Mouse Assistant, Logi Options+, G HUB and Scroll Reverser for the devices it supports. Do not run them together with Perch: two programs diverting the same buttons, or flipping the same wheel, fight each other (Perch warns about Mouse Assistant and Options+ in Perch Settings). Where it stands, from the app log and the tests:

| App | Replaceable? | Notes |
|:--|:--|:--|
| Scroll Reverser | Yes | Per-mouse wheel direction is built in (Settings page of each mouse). Checked with simulated wheel events only; confirm with a real wheel. |
| ELECOM Mouse Assistant | Mostly | Buttons, gesture and resolution stages work on the IST Pro. Resolution writes over the wireless dongle are unreliable (about 40% confirmed in the log; the cable is fine). The HUGE is untested on hardware and the wired IST Pro's buttons are not read. |
| Logi Options+ | For the MX Master 3S, Spotlight 2 and Superstrike | Settings confirmed by read-back in the log. No firmware updates, receiver pairing or Flow. |
| G HUB | Not yet | Reads and writes the Superstrike's stored profile, but no firmware updates and no lighting. |

Keep Options+ and G HUB installed for firmware updates, but stop them running at login. On this Mac their user-level launch agents are disabled (`launchctl disable gui/$(id -u)/com.logi.cp-dev-mgr` and `.../com.logi.ghub`; `enable` undoes it), their root-level updater daemons are left alone, and Scroll Reverser is removed from the login items. Settings kept on the devices themselves stay when an app is removed.

## Design documents

Each larger feature has a short design contract in `docs/`, written so the Mac and Windows versions behave the same: `design-system.md` (the look and feel: tokens, motion, navigation, undo, search, drag to reorder, haptics), `design-pass.md` (the review behind it), `home-design.md` (Home), `perch-automation.md` (the control protocol and every command), `vial.md` (Vial keyboards, with fixtures in `docs/fixtures/vial/`), `workspaces.md` (Always On Top and Workspaces) `zoomit.md` (Zoom, Draw and the break timer) and `teleprompter.md` (the Teleprompter's commands, HTML deck formats and hand checks, with the design in `docs/superpowers/specs/2026-12-08-teleprompter-design.md`). The Windows side has its own notes in `windows/docs/`.

## Packaging and installing elsewhere

Each release has seven files: the Mac dmg, zip and sha256, the Windows `Setup.exe`, zip and sha256, and `Perch.streamDeckPlugin`. Windows is built with `windows/tools/package.sh <version>` (needs the .NET SDK and the Velopack `vpk` tool) and the plugin with `streamdeck/tools/package.sh` (needs node and npm). `scripts/package.sh` builds a universal (Apple silicon and Intel) `Perch.app`, then makes `dist/Perch-<version>.dmg` (drag to Applications), a `.zip` and a `.sha256` file. Everything the app needs is inside the bundle: the fonts, ELECOM's artwork and catalogue, the bundled keyboard definitions and the icon. Settings live outside it, in `~/Library/Application Support/TrackballRemapper`, so they stay when the app is replaced. Needs macOS 26 or later. Keychron keyboard definitions are fetched on demand rather than bundled.

Without an Apple Developer ID the app is ad-hoc signed. It runs normally, but a Mac that downloads it (browser, AirDrop, mail) quarantines it and asks you to approve it once: System Settings, Privacy and Security, "Open Anyway", or `xattr -dr com.apple.quarantine /Applications/Perch.app`. The disk image carries a "How to open Perch" note saying so. Copying through Google Drive or a USB stick does not add the quarantine flag. Each Mac also needs Accessibility and Input Monitoring granted once (Screen Recording for the magnifier), because macOS ties those to the Mac. Then use Backup & Sync to bring your settings across.

With a Developer ID and a notarytool profile, `CODESIGN_IDENTITY="Developer ID Application: ..." NOTARY_PROFILE=<profile> scripts/package.sh` signs with the hardened runtime, notarises and staples, so it opens with no prompt anywhere. That path is written but untested, since no Developer ID is installed here.

**This repository holds other companies' images.** ELECOM's and Logitech's artwork and ELECOM's model catalogue (`Resources/VendorArt`, `Resources/ElecomCatalog`) and a product photo (`archive/insta360-link`) are committed on purpose, so that a fresh clone is the complete app. They are included for the owner's personal use and belong to their makers. The code is in the public GitHub repository `paul-omalley/perch`. Built packages (`dist/`) are not committed; the latest DMG is in Google Drive (`Apps/Perch`).

The icon source is `Resources/AppIcon.icon` (Icon Composer format: a bird layer over a mouse layer on a teal gradient). The earlier trackball icon is kept in `archive/AppIcon-trackball.icon`.

## Backup & Sync

Home, "Backup & Sync". Two separate things that share one set of "items" (global settings, the Perch macros, each device's settings, each app profile, device names, and each keyboard's keys, knobs, lighting and Keychron options).

**Backup.** A `.perch` file: plain, readable JSON (`format: perch-backup`, versioned, with the app version and the Mac it came from). The default folder is `Apps/Perch` inside the Google Drive account that has an `Apps` folder (next to the other apps' backups), otherwise `~/Documents/Perch Backups`; any folder can be chosen. File names carry the date and time and never replace an existing file. An optional automatic backup runs once a day and keeps the newest N (default 14); only automatic ones are ever pruned. **Keyboard macros** (the ones stored in a keyboard) can hold passwords, so they are left out unless "Include macros, sealed with a passphrase" is on and there is a passphrase, which seals them (AES-GCM, key from PBKDF2-SHA256, 600,000 rounds); without one they are not in the file at all. The passphrase can be saved in this Mac's Keychain (account `backup-passphrase`; never written to a file or into a backup), and then every backup, including the automatic daily one, seals the macros without asking. Unsaved, you type it for each backup by hand, and the daily backup leaves macros out and says so. Restoring a sealed backup tries the saved passphrase first, then one you type. Losing the passphrase means losing access to the macros in those backups. Restoring shows a preview first (what is added, changed or removed, and a key-by-key diff for keyboards), saves a full copy of your current settings to `safety/` (newest ten kept) and each mouse's History, then applies. The toast offers Undo.

**Keychain prompts.** The sync password and the backup passphrase are Keychain items (service `Perch`). macOS asks permission when an app it has not seen before reads an item, and an app signed ad hoc (no certificate), as Perch is on this Mac, looks like a new app after every update, so the first read after an update asks once per item (choose Always Allow). Perch keeps that to the minimum (`Keychain.swift`): "is one saved?" is answered from the item's attributes, which never prompt; nothing reads a secret at launch or to draw a page except the sync round that needs the password; a secret is read at most once per launch; if you decline, automatic syncing pauses until you press Sync now instead of asking again; and test copies of Perch (those given their own data folder) use Keychain items of their own and never touch yours. In practice that is one prompt per item per update (not per launch), so the way to keep it rare is to ship updates less often. I tried everything else that looked promising and none of it works: pinning the signing requirement, an accessibility attribute, rewriting the item, an "any application" access list, and signing with a stable self-signed certificate (`scripts/make-dev-cert.sh`, kept for Accessibility-grant stability but not used unless `USE_DEV_CERT=1`). Each build still prompted, because macOS keeps a per-item partition list that is tied to the exact build for code with no Apple Team ID. What would work, untested here: signing with an Apple Development certificate (free through Xcode with an Apple ID), which carries a Team ID; or keeping the secrets outside the Keychain.

**Sync.** Keeps several Macs the same through a WebDAV folder you run (I use `https://sync.omalley.biz/perch-sync`; the password is typed once and kept in the Keychain). It stores one file, `state.json`. How it avoids the usual traps:
- It reads before it writes, and never writes over a copy it has not read: writes are conditional on the file's ETag (`If-Match`; `If-None-Match: *` to create), retried up to four times if another Mac wrote in between. "Test connection" proves the server enforces that; a server that does not is handled by checking just before writing.
- A Mac that has never synced and finds an existing copy does nothing until you choose: merge, use the synced copy, or use this Mac.
- It merges item by item against the last state both sides agreed on. Different things changed on different Macs merge silently; the same thing changed on both is a question (this Mac or the synced copy), and nothing is sent until you answer. Deletions travel.
- Only `https` is accepted (plain `http` only to this Mac, for testing). Redirects are reported, not followed, so the password never follows one.
- Keyboards are never written to by sync or by a restore. They wait on the page as "Keyboards waiting for you", with the changes listed, and are applied through the same read-back-verified path History uses.
- Triggers: shortly after you change something (25 s), at launch, after waking, and a cheap conditional check every five minutes. After a failure automatic tries back off (1 minute doubling to 30); "Sync now" always tries.
- What stays on each Mac: a keyboard's own macros, photos and pin positions, permissions, open-at-login, window positions, battery and key-use history, History snapshots, the password. Use the same Perch version on every Mac.

Perch macros (the Macros page) are a different thing and do travel, in the clear, as the item `global/macros`, like the plain "Type some text" action: do not put passwords in them.

Marked **Experimental** in the app. Proven against a local server that enforces ETags and preconditions (first sync, second Mac asking, merge, conflict, lost file, wrong password, refused `http`), and against an in-memory server in the tests (including a write racing another Mac). Not yet run across two real Macs, or against `sync.omalley.biz` itself.

Test it without the UI: `--sync-test` runs one headless launch (`PERCH_SYNC_URL`, `PERCH_SYNC_USER`, `PERCH_SYNC_PASSWORD`, optional `PERCH_SYNC_CHOICE=merge|synced|mine`, `PERCH_SYNC_RESOLVE=mine|theirs`; backups with `PERCH_BACKUP_DIR`, `PERCH_BACKUP_NOW`, `PERCH_RESTORE_FILE`), with all state under `PERCH_REGISTRY_DIR`.

**Windows.** The two file formats (`.perch` and `state.json`) are plain JSON and carry no Mac-specific data, so another client could read and write them. Perch itself cannot run there: the app is SwiftUI, IOKit HID and CGEvent. A Windows version would be a separate app that reads the same files.

## Insta360 Link (archived)

Camera support (aim, zoom, preview, exposure, HDR, AI tracking, gestures and camera actions for mouse buttons) was built and
then taken out on 2026-10-17 to focus on peripherals. Everything is kept, unbuilt, in `archive/insta360-link/` with a README
on how to put it back; the protocol notes are in `docs/insta360-link-protocol.md`.
