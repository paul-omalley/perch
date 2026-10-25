# Automation on Windows

Perch for Windows can be controlled from scripts, links, Power Automate Desktop and the Stream Deck. The full contract (the same on Mac and Windows) is `docs/perch-automation.md` in the repository; this is the Windows side.

## What runs

- A small control server inside Perch.exe, listening on `127.0.0.1` only (port 47615, or another free port). It needs a token on every request except `/ping`, refuses any request with an `Origin` header (a web page) and any `Host` that is not this PC.
- `%APPDATA%\Perch\automation.json` (port, token, process id) is there while Perch runs. `%APPDATA%\Perch\automation.token` keeps the token between runs; only your Windows account can read both. Make a new token from Settings, Automation.
- `perch.exe` is the command-line tool. It is in the `cli` folder inside Perch's install folder (`%LOCALAPPDATA%\Perch\current\cli\perch.exe` for the installer), not beside Perch.exe: Windows file names are not case sensitive, so the two would be one file. Settings, Automation can add the `cli` folder to your PATH.
- `perch://` links: Perch registers the protocol for your account only (`HKCU\Software\Classes\perch`). A link starts `Perch.exe --link "perch://..."`, which hands the link to the running Perch through a private named pipe and exits without a window. If Perch was not running it starts and then runs the link.

## The switches (this PC only, never synced)

| Switch | Default | |
|:--|:--|:--|
| Allow automation | on | the server and the files above |
| Allow perch:// links | on | safe commands only |
| Let links run any command | off | also button actions and macros |

## Examples

```
perch keep-awake on --minutes 30
perch keep-awake on --until 5pm
perch keep-awake on --app Teams
perch focus-dim toggle
perch set scroll.direction natural
perch get scroll.smooth
perch action snapLeft
perch macro "Morning setup"
perch state
```

Exit codes: 0 done, 1 refused or failed, 2 bad usage, 3 Perch is not running, 4 not authorised. `--launch` starts Perch first (it finds Perch.exe one folder above the tool, or the program `perch://` links run); `--json` prints the raw reply.

Power Automate Desktop: a "Run application" step with `perch.exe` and the arguments above, or "Run PowerShell script" with `Start-Process "perch://focus-dim/toggle"`.

Stream Deck: install the Perch plugin (`streamdeck/` in the repository); it reads `automation.json` by itself.

## The Automation page

Settings, Automation lists what the Mac page lists. **Switches** (allow automation, allow links, let links run any command), **Links** (copy-ready `perch://` lines), **The perch tool** (its path, a Copy button, Add to PATH, and copy-ready command lines), **Power Automate** (an **Open Power Automate** button, the tool's path for the "Application path" field, whole command lines, a pass-through batch line, and the PowerShell link form), **Stream Deck**, **Connection** (the address, the **Port** with a Copy button, the token), and **Commands**: every command in `Automation.Commands` with its id, a "guarded" marker for the ones a link may not run unless "Let links run any command" is on, and what it does. Each copy-ready line has a Copy button. The lines come from `Perch.Pointer.Core/AutomationExamples.cs`, and a test runs every one through the same parser the server uses, so a line that does not work fails the build. **Open Power Automate** uses the `ms-powerautomate:` link and says where to get it if that fails; it is unverified on a PC.

## Not run on a real PC yet

The server, the registry registration, the named pipe, the Settings page and the PATH button have only been built and tested on a Mac (the server, the tool and the link rules are unit-tested there, and the trimmed single-file tool was run against a live server). Try `perch ping`, a `perch://` link from the Run box (Win+R), and the Stream Deck buttons on the PC.

## Key caps and keyboard sounds on their own

`key-caps.on/off/toggle` and `key-sound.on/off/toggle` control the on-screen key caps and the keyboard sounds separately (the Stream Deck plugin has a key for each). Turning either on also turns the Keystrokes master switch on; turning either off switches off only that part. A part counts as "on" when the master switch is on and that part is on. The settings `keystrokes.showKeys` (key caps) and `keystrokes.sound` can be read and changed with `perch get` and `perch set`. The Mac also has extra window-layout actions (thirds, quarters, nudge and resize) that Windows does not.

## Turning Keystrokes on, and the typewriter bell

- Turning **Keystrokes** on (Home switch, tray, the Keystrokes page, a button, `keystrokes.on` or `keystrokes.toggle`) brings key caps and keyboard sounds back if both had been switched off on their own, so it always shows or plays something. If only one is off, the other is left alone (silent key caps stay silent).
- `keystrokes.returnBell` (on or off) is the typewriter bell: Return and Enter ring a bell instead of the usual key sound. It is a safe setting, so `perch set keystrokes.returnBell on`, a `perch://setting/set?key=keystrokes.returnBell&value=on` link and the Stream Deck can all change it. It only sounds while Keystrokes sounds are on.
- Numbers 0 and 1 count as off and on for any on-or-off setting (`perch set scroll.smooth 0`), and `perch get` prints on-or-off settings as `true` or `false`.

## Window layouts (Windows)

The Mac's extra window actions also work on Windows, through `action.run` and any button: `firstThird`, `centreThird`, `lastThird`, `firstTwoThirds`, `centreTwoThirds`, `lastTwoThirds`, `centreHalf`, `topLeft`, `topRight`, `bottomLeft`, `bottomRight`, `almostMaximise`, `maximiseHeight`, `makeSmaller`, `makeLarger`, `moveLeft`, `moveRight`, `moveUp`, `moveDown`, `previousDisplay` and `restoreWindow`. Perch places the foreground window in the usable area (without the taskbar) of the display it is mostly on, restores a maximised window first, ignores the invisible resize borders so the edges you see line up, and `restoreWindow` goes back to where the window was before a run of layout actions. The older `snapLeft`, `snapRight`, `snapTop`, `snapBottom`, `maximise` and `nextDisplay` stay on the Windows snap keys.

## Pointer tools

Cursor Wrap, Auto Hide Cursor and the double-tap spotlight have the usual commands, and the spotlight and Mouse Jump can be shown on demand. They are the same ids as on the Mac.

| Command | Does |
|:--|:--|
| `cursor-wrap.on` / `.off` / `.toggle` | Cursor Wrap (switches the setting, so it is saved and synced) |
| `auto-hide-cursor.on` / `.off` / `.toggle` | Auto Hide Cursor |
| `spotlight.on` / `.off` / `.toggle` | the double-tap spotlight (the setting). Shown as **Find my pointer** on screen; the ids stay `spotlight` |
| `spotlight.show` | shine the spotlight (Find my pointer) on the pointer now, whether or not the double tap is on |
| `mouse-jump.show` | show the Mouse Jump map now |

All are safe, so `perch://` links may run them: `perch://cursor-wrap/toggle`, `perch://spotlight/show`, `perch://mouse-jump/show`. From the command line: `perch cursor-wrap toggle`, `perch spotlight show`, `perch mouse-jump show`. The state (`perch state`, `GET /v1/state`) has three more features, `cursorWrap`, `autoHideCursor` and `spotlight`, each `{ "on": true }`; they are `true` when the setting is on (not while the spotlight is showing). An older Perch that does not send them is read as off. The Stream Deck plugin does not use these yet.

Always On Top and Workspaces (see `window-tools.md`): `always-on-top.on` pins the front window, `.off` unpins every pinned window and `.toggle` pins or unpins the front window (all safe: `perch always-on-top toggle`, `perch://always-on-top/toggle`). `workspace.run` with `id` or `name` opens a workspace's apps and puts their windows in place; it is **guarded** (it launches programs), so a link may only run it when links may run any command: `perch workspace run "Morning setup"`, `perch://workspace/run?name=Morning%20setup`. It returns at once and the result shows on screen. The state has one more feature, `alwaysOnTop` (`on` while any window is pinned, `detail` such as `"2 windows"`).

Zoom, Draw and the break timer (see `zoom-draw.md`), all safe: `zoom.show` and `draw.show` (the still zoom and drawing; again to leave), `break.start` with `minutes` (1 to 180; the setting's default without it) and `break.stop`. `perch zoom show`, `perch draw show`, `perch break start --minutes 5`, `perch://break/start?minutes=5`. No state feature is added.
