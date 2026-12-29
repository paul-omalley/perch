PERCH FOR WINDOWS 2.37.1  (IST Pro buttons 6 to 8 no longer use ELECOM's filter driver)
============================================

What it is
----------
The Windows side of Perch. A tray app (zip bag or bird near the clock, with an optional coffee beans Keep Awake mark) with a Material 3 Expressive window and a WPF popup tray panel that works
like the Mac app: Home with a calm layout, quick switches (Keep Awake, Focus Dim, Hide Desktop, Mirror, Keystrokes, Cursor Ring), a small Pause control and
six cards (Your devices, Mouse & keyboard, Presenting, Desktop & windows, Sound & displays, Perch), each opening a page of tiles or device cards, then a device's own pages. A page opened from a
hub has a back button that says which hub it came from.

What is in this build
---------------------
  Desk KVM: external monitor brightness, contrast and input source control over DDC/CI (dxva2.dll), opt-in Logitech Easy-Switch host switching
            (0x1814 fn1, off by default and refuses unpaired slots), named desk presets (Switch to Mac, Switch to PC, Bright Day, Evening), Home and tray panel quick actions, and CLI commands (perch desk-kvm ...).
  Talk Timer: countdown timer for live talks with haptic pacing cues on compatible Logitech devices (Spotlight 2, MX Master 4), a screen-share-excluded
              floating pill, opt-in Teleprompter sync, tray panel and Home quick actions, and CLI commands (perch talk-timer start|stop|pause|resume|toggle|adjust).
  Scenes: reversible bundles of presenting tools, audio devices and an optional workspace, with starter presets (Live Demo, Recording, Focus),
          opt-in app auto-triggers, tray panel and Home quick actions, and CLI commands (perch scene on/off/toggle). Exiting restores every setting changed.
  Mice: ELECOM IST Pro without ELECOM's driver (buttons 4 to 8, wheel, tilt; see Before you start), middle/Back/Forward/wheel/tilt of any mouse,
        per-mouse and per-app profiles, scroll mode, slow pointer, smooth scrolling, momentum inertia scrolling and cursor coast, wheel direction,
        Ball and Mouse gestures, the Actions Ring radial menu, the spotlight and magnifier effects, ELECOM CPI settings,
        Logitech MX Master 4 / MX Master 3S / Spotlight 2 / G PRO X2 Superstrike over HID++ (DPI, SmartShift, haptics, controls), other mice by name.
  Keyboards: VIA and Vial keyboards (keys per layer, macros, lighting, firmware info) and a Hyper Key with four-modifier shortcuts.
  Audio: Output and Input switching in the tray panel, persistent mute, and Elgato Wave Link support.
  Teleprompter: floating script overlay with PDF/Word/PPTX/ODT/HTML/RTF/Markdown import, clicker support, screen-share exclusion and optional local Whisper.net voice follow.
  Keystrokes: key caps on screen and keyboard sounds, with an optional typewriter bell on Return (Keystrokes page, Sound section).
  Perch: History, Health, Backup and Sync (the same .perch bundles and sync server as the Mac), General settings.
Everything reads and writes the same config.json as the Mac app.

Before you start
----------------
1. Keep ELECOM Mouse Assistant NOT RUNNING and not starting with Windows
   (Task Manager > Startup apps > disable it, then Exit it from its tray icon).
2. Quit Logitech Options+ and G HUB if they are running (Perch warns you about them on the Logitech pages).
   IST Pro buttons 6 to 8 need one-time setup: connect the mouse by USB cable, and in Mouse Assistant choose Hardware Mode,
   then set button 6 to numpad *, button 7 to Pause and button 8 to Scroll Lock (Keyboard Input). Quit Mouse Assistant
   afterwards. Leave buttons 4 and 5 and the tilts at their defaults.
3. Install it (easiest): double-click  Perch-Windows-2.37.1-Setup.exe . It installs for your user only (no administrator needed), adds
   Start menu and desktop shortcuts, starts Perch, and can be removed later from Settings > Apps. Windows may say "Windows protected
   your PC" because the installer is not signed: click More info, then Run anyway.
   Or, without installing: copy the whole "Perch for Windows" folder from the zip to your PC, for example to  C:\Perch  .
   Do not run it from Google Drive. (If an older Perch is running, right-click its tray icon and choose Quit first.)
   After installing, the helper scripts below live in  %LOCALAPPDATA%\Perch\current  .

Step A: the safe checks (5 minutes, no device is changed)
---------------------------------------------------------
1. Double-click  "Perch - UI self-test.cmd" . It builds every page once and reports any that fail. Then
   "Perch - copy logs to Drive.cmd" so Claude can read it. If anything failed, stop and tell Claude.
2. Double-click  "Perch - diagnose.cmd"  for the device and driver report.

Step B: run it, look, and press things one at a time
----------------------------------------------------
1. Double-click  Perch.exe  (More info > Run anyway if Windows warns). Click the teal "P" to open the window.
2. Home has three cards. Click Your devices (or one of the device names on it) to pick a device it found.
3. Test in this order, and stop at the first thing that looks wrong:
   a) IST Pro buttons, wheel and tilt (as in 0.1.2).
   b) Pointer page: scroll mode, slow pointer (bind a button on the Buttons page first), smooth scrolling.
   c) Effects page: bind a button to the highlighter and hold it.
   d) Logitech pages (read-only first: the Logitech overview page lists what it found).
   e) Keyboard pages: READ-ONLY first. Follow the step list in docs\keyboards.md (it starts with looking only).
   f) Backup & Sync: make a local backup first; do not turn on sync until the backup works.
   h) Macros (new in 0.6.0): open Macros under Perch, make a small macro (Win+R, wait, type calc, Enter), bind it to a mouse button with "Run macro" on the Buttons page, and follow docs\macros.md. Do not put passwords in macros.
   g) Touchpad (new in 0.4.0): pick the Touchpad card on Home, bind a three-finger tap to something harmless, then follow docs\touchpad.md.
The test steps for each part are in the  docs  folder: pointer.md, logitech.md, keyboards.md, sync.md, devices.md, touchpad.md, macros.md.
4. When you have tried things, double-click "Perch - copy logs to Drive.cmd" and tell Claude what worked and what did not.

If anything goes wrong
----------------------
- Tray > Pause Perch (releases the mouse hooks, hands every Logitech control back). Quit Perch does the same.
- Left and right click are never touched.
- A keyboard change that looks wrong: Keys page > Undo, or restore the backup Perch made before the first change.
- "Perch - reset driver.cmd" clears an ELECOM filter that Perch 2.37.0 or older set up, if a button still seems dead.
  Unplugging and replugging the dongle also works.
- Logs: %APPDATA%\Perch\logs\perch.log  (tray > Open logs folder).

Automation (Stream Deck, scripts, links)
----------------------------------------
- perch.exe is in the cli folder (cli\perch.exe), next to the app's other files but not beside Perch.exe: "perch keep-awake on --minutes 30", "perch focus-dim toggle", "perch set scroll.direction natural", "perch state".
- perch:// links work too, for example perch://keep-awake/on?minutes=30. Only the safe commands run from a link unless you allow more.
- Settings > Automation has the switches, the token, the tool's path and an "Add perch to my PATH" button. docs\automation.md has the details.

Uninstall
---------
Tray > Quit. Delete the folder and %APPDATA%\Perch. If you turned automation on, "perch://" is registered under HKCU\Software\Classes\perch (the installer's uninstall removes it, and the "Add perch to my PATH" entry); with the zip, switch "Allow perch:// links" off in Settings > Automation first. Nothing else was installed or changed.
