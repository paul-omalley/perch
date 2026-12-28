# Perch for Raycast and SuperCmd

A Raycast extension that drives Perch through the `perch` command line (see `../../docs/cli.md`), so every command here works the same on the Mac and on Windows. SuperCmd runs Raycast extensions through its own shim, so the same folder imports there too.

It only runs `perch ...` and reads `--json`; it has no copy of Perch's logic, so new workspaces, macros and actions appear without changing the extension. Perch must be running with "Allow automation" on (Settings, Automation).

## Commands

| Command | What it does |
|:--|:--|
| Run Workspace | Lists your workspaces; runs one and waits for the result, or shows its plan (dry run) |
| Run Macro | Lists macros; plays one; Cmd+. stops all |
| Run Action | Every runnable Perch action, searchable, with a category filter and a Describe view |
| Windows | Open windows: focus, pin on top or unpin, tile (16 layouts), move to the next or previous display |
| Snap Window | Tiles the front window: halves, quarters, thirds, maximise, centre, move, display |
| Keep Awake | Status, then 15 min to 4 h, until turned off, until a time, or while an app is open |
| Devices | Mice, trackballs, keyboards: battery, state, what each control does, health |
| Profiles | Per-app profiles and the one in use now |
| Search Settings | Any Perch setting; the on/off ones switch from the list |
| Toggle Cursor Ring, Keystrokes, Hide Desktop, Focus Dim, Mirror, Find My Pointer, Cursor Wrap, Auto Hide Cursor; Pin Front Window On Top | No window: toggles at once and shows what Perch said |
| Zoom the Screen, Draw on the Screen, Mouse Jump | No window: starts the tool |
| Start Break Timer (optional minutes), End Break Timer | No window |
| Pause or Resume Perch, Stop All Macros, Turn Off Keep Awake | No window |
| Toggle Microphone Mute, Toggle Sound Mute, Audio Devices (choose the output or microphone) | Needs Perch 2.34 |
| Toggle Teleprompter, Play or Pause Teleprompter | No window |
| Toggle Scene (type its name), Exit Scene | No window |

Not included on purpose: a menu bar command (Perch has its own), and anything destructive (restore, delete, forget): those stay in Perch and need `--yes` at a terminal.

## Preferences

* **Perch command**: the full path to `perch`. Empty means look in `~/.local/bin`, `/usr/local/bin`, the Perch app, then (Windows) `%LOCALAPPDATA%\Programs\Perch\cli` and Program Files, then the `PATH`.
* **Automation folder**: only for testing against another copy of Perch (`PERCH_AUTOMATION_DIR`). Leave it empty.

## Install

**Raycast:** `npm install && npm run dev` in this folder (Raycast loads it as a development extension), or `npm run build` to check it.

**SuperCmd:** Settings, Extensions, **Import Extension**, and choose this folder (`raycast/perch`).

## Tests

`npm test` runs the command-line wrapper against a stub `perch` (no running Perch needed) and checks the manifest. `npm run typecheck` checks the types. The commands themselves were checked against `docs/schemas/cli/*.json`; they have not been driven against a live Perch, SuperCmd's shim or Windows yet.
