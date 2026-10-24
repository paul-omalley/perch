# Perch automation (the contract Mac, Windows, the `perch` tool and the Stream Deck plugin share)

Perch runs a small local control server. Everything else (the `perch` command-line tool, `perch://` links, Apple Shortcuts, Power Automate Desktop, the Stream Deck plugin) is a front door onto it. Mac and Windows speak exactly the same protocol.

## Discovery file

`automation.json`, written when Perch starts and removed when it quits (a stale one is detected with `pid`):

```json
{ "port": 47615, "token": "<64 hex characters>", "pid": 1234, "version": "1.14.0", "platform": "mac" }
```

- Mac: `~/Library/Application Support/TrackballRemapper/automation.json`, mode 0600.
- Windows: `Paths.DataDir\automation.json` (`%APPDATA%\TrackballRemapper` or wherever Perch keeps `config.json`), readable by the user only.
- The token is 32 random bytes as hex, made on first run and kept in a private file beside it (`automation.token`, same permissions) so it stays the same between runs. It is a per-machine secret: never synced, never in a backup, never logged. "Make a new token" in Settings replaces it.
- Port: 47615 if free, otherwise any free port. The file always says which.

## Server

HTTP/1.1 on `127.0.0.1` only (never another interface). JSON bodies, UTF-8.

| Request | Auth | What it does |
|:--|:--|:--|
| `GET /ping` | none | `{"app":"Perch","version":"1.14.0","platform":"mac"}` |
| `GET /v1/state` | token | the state snapshot below |
| `GET /v1/commands` | token | the list of commands (id, title, safety, args, summary) |
| `POST /v1/command` | token | run one command |

Auth is `Authorization: Bearer <token>`. No or wrong token: `401 {"ok":false,"error":"..."}`. A request whose `Host` header is not `127.0.0.1:<port>` or `localhost:<port>` is refused (`403`), and a request with an `Origin` header is refused too, so a web page cannot talk to it.

`POST /v1/command` body: `{"command":"keep-awake.on","args":{"minutes":30}}`. Reply:

```json
{ "ok": true, "message": "Keep Awake on for 30 minutes", "state": { ... } }
{ "ok": false, "error": "That is not a time Perch understands." }
```

A `setting.get` reply also carries the setting as `"value"` (a JSON string, number or boolean), for example `{"ok":true,"message":"scroll.direction is natural","value":"natural"}`. The `perch` tool prints that value alone.

HTTP status: 200 ok, 400 bad command or arguments, 401 no token, 403 refused, 404 unknown path, 500 failed. Commands run on the app's main thread; the reply is sent after they finish.

## State

```json
{
  "app": "Perch", "version": "1.14.0", "platform": "mac", "paused": false,
  "features": {
    "keepAwake":   { "on": true, "detail": "until 5:00 pm, 2:10:00 left", "endsAt": "2026-10-23T17:00:00+11:00" },
    "focusDim":    { "on": false },
    "hideDesktop": { "on": false },
    "mirror":      { "on": false },
    "keystrokes":  { "on": true },
    "cursorRing":  { "on": true },
    "cursorWrap":  { "on": false },
    "autoHideCursor": { "on": false },
    "spotlight":   { "on": false },
    "alwaysOnTop": { "on": true, "detail": "2 windows" }
  },
  "settings": { "scroll.direction": "natural", "scroll.smooth": true }
}
```

`endsAt` is an ISO 8601 time with offset, or `null` for no end. `detail` is the same words the menu shows (empty when off). Clients poll `/v1/state` about once a second.

## Commands

A command id is `<feature>.<verb>`. Arguments are a JSON object. Each command has a safety tier:

- **safe**: harmless toggles. Allowed from the server (with the token) and from `perch://` links (when links are on, which is the default).
- **guarded**: can send keystrokes, launch things or change settings that matter. Allowed from the server with the token. Refused from `perch://` links unless "Let links run any command" is switched on in Settings (off by default).

| Command | Args | Tier | Does |
|:--|:--|:--|:--|
| `keep-awake.on` | none, or one of `minutes` (number), `until` (typed time, e.g. `5pm`, `17:30`), `app` (name of an open app) | safe | turn Keep Awake on (for the usual time with no args) |
| `keep-awake.off` | | safe | turn it off |
| `keep-awake.toggle` | | safe | on (usual time) or off |
| `focus-dim.on` / `.off` / `.toggle` | | safe | Focus Dim |
| `hide-desktop.on` / `.off` / `.toggle` | | safe | Hide Desktop |
| `mirror.on` / `.off` / `.toggle` | | safe | Mirror |
| `keystrokes.on` / `.off` / `.toggle` | | safe | Keystrokes |
| `cursor-ring.on` / `.off` / `.toggle` | | safe | the cursor ring (always on) |
| `cursor-wrap.on` / `.off` / `.toggle` | | safe | Cursor Wrap (the pointer wraps around the edges of the screens) |
| `auto-hide-cursor.on` / `.off` / `.toggle` | | safe | Auto Hide Cursor (hide the pointer when it is still or while typing) |
| `spotlight.on` / `.off` / `.toggle` | | safe | the double-tap spotlight (the feature, not the spotlight itself). Shown as **Find my pointer** on screen; the command ids stay `spotlight` |
| `spotlight.show` | | safe | shine the spotlight on the pointer now (Find my pointer) |
| `mouse-jump.show` | | safe | open the Mouse Jump map of the displays |
| `zoom.show` | | safe | freeze the pointer's display and zoom in (leaves if it is showing); also `perch zoom show` |
| `draw.show` | | safe | freeze the pointer's display and draw on it (leaves if it is showing) |
| `break.start` | `minutes` (1 to 180; the setting if left out) | safe | full-screen break timer on the pointer's display; `perch break start --minutes 5` |
| `break.stop` | | safe | end the break timer |
| `always-on-top.on` | | safe | pin the front window (on the Mac, a floating live copy of it) |
| `always-on-top.off` | | safe | unpin every pinned window |
| `always-on-top.toggle` | | safe | pin the front window, or unpin it if it is pinned already |
| `perch.pause` / `.resume` / `.toggle` | | safe | pause every remap and effect |
| `setting.get` | `key` | safe | read a setting from the list below |
| `setting.set` | `key`, `value` | safe for the keys below | change a setting |
| `action.run` | `id` (an action id from the catalogue, e.g. `snapLeft`) | guarded | run any button action |
| `macro.run` | `id` (a macro id or name) | guarded | run a macro |
| `workspace.run` | `id` or `name` (a workspace's id, its name, or a part of its name that fits only one) | guarded | open a workspace's apps and put their windows in place; it runs in the background, so the reply only says it has started |

A command that is already in the asked state is not an error: `focus-dim.on` when it is on says `"message": "Focus Dim is already on"`, `ok: true`.

### Settings reachable by `setting.get` and `setting.set` (all safe)

| Key | Values | Meaning |
|:--|:--|:--|
| `scroll.direction` | `natural`, `traditional`, `system` | the shared wheel direction mice start from |
| `scroll.smooth` | `true` or `false` (also `on`/`off`) | shared smooth scrolling |
| `pointer.slowFactor` | number 0.1 to 1 | slow pointer speed |
| `keep-awake.allowScreenSaver` | bool | let the screen saver start |
| `focus-dim.mode` | `activeWindow`, `allWindows` | what Focus Dim keeps bright |
| `focus-dim.strength` | number 0.1 to 0.95 | how dark |
| `keystrokes.sound` | bool | keyboard sounds on or off |
| `keystrokes.volume` | number 0 to 1 | keyboard sound volume |

Anything not listed is refused with `ok:false` and `"error": "Unknown setting"`. Bindings, macros, passwords, sync and backup settings are never reachable.

## `perch://` links

`perch://<feature>/<verb>?<args>` is the command `<feature>.<verb>` with the query as arguments. Numbers and `true`/`false`/`on`/`off` become numbers and booleans; anything else stays text.

- `perch://keep-awake/on?minutes=30`, `perch://keep-awake/on?until=5pm`, `perch://keep-awake/on?app=Keynote`, `perch://focus-dim/toggle`
- `perch://setting/set?key=scroll.direction&value=natural`
- `perch://action/run?id=snapLeft` (guarded: refused unless links may run any command)

Links need no token (the app being asked is the proof). Settings has two switches, both kept per computer and not synced: "Allow perch:// links" (on by default; safe commands only) and "Let links run any command" (off by default). A refused link shows a short notice.

## The `perch` tool

A small program, `perch` (Mac: inside the app bundle at `Contents/Resources/bin/perch`; Windows: `perch.exe` next to Perch). It reads `automation.json`, calls the server and prints the result.

```
perch keep-awake on --minutes 30
perch keep-awake on --until 5pm
perch keep-awake on --app Keynote
perch keep-awake off
perch focus-dim toggle
perch set scroll.direction natural        # setting.set
perch get scroll.smooth                   # setting.get
perch action snapLeft                     # action.run
perch macro "Morning setup"               # macro.run
perch state                               # the state JSON
perch commands                            # the command list
perch ping
```

- `perch <feature> <verb> [--name value ...]` becomes the command `<feature>.<verb>`. Flags become arguments (typed as above). `--json` prints the raw reply.
- Output: the `message` (or the value for `get`), one line. Errors go to stderr.
- Exit codes: 0 ok, 1 refused or failed, 2 bad usage, 3 Perch is not running (no `automation.json` or nothing answered), 4 not authorised.
- `--launch` starts Perch if it is not running and waits up to 10 seconds.

## Settings (per computer, not synced)

An Automation page: "Allow automation" (the server; on by default), "Allow perch:// links" (on), "Let links run any command" (off), the port, a button to copy the token, "Make a new token", the path of the `perch` tool with a copy button, and a short list of example commands. Turning "Allow automation" off stops the server and removes `automation.json`.

## Apple Shortcuts (Mac)

Two routes, and only the first works on every build.

1. **Shell and links (works now).** *Run Shell Script* (shell zsh, input none) with the tool's full path in quotes, for example `"/Applications/Perch.app/Contents/Resources/bin/perch" keep-awake on --minutes 30`; `perch state` returns text a later action can use. To pass words in, use `"<path>" "$@"` with *Pass Input: as arguments*: the tool splits one argument that holds several words (`focus-dim toggle`). *Open URLs* with `perch://keep-awake/on?minutes=30` works for the safe commands. Settings, Automation, Apple Shortcuts has these lines ready to copy, with the real path, and an **Open Shortcuts** button.
2. **Native actions (App Intents), built but not shown yet.** `Sources/TrackballRemapper/Shortcuts/` has the actions: Run a Perch Command (a command id such as `keep-awake.on` plus `name=value` lines, or the same words as the `perch` tool), Turn Keep Awake On (minutes or until a time) and Off, Turn a Perch Tool On or Off (Mirror, Focus Dim, Hide Desktop, Keystrokes, Key Caps, Keyboard Sound, cursor ring, Cursor Wrap, Auto Hide Cursor, Spotlight, Keep Awake), Run a Perch Workspace (by name), Pin the Front Window, Zoom the Screen, Draw on the Screen, Start and End a Break Timer, Change a Perch Setting, and Get Perch State (returns text). Ten of them have Siri phrases. They run inside the app and call the same executor as the control server, so the commands and tiers are the ones above: safe commands run; `action.run`, `macro.run` and `workspace.run` are guarded and ask for a confirmation in the action unless "Let links run any command" is on; "Allow automation" off refuses everything.

The build: SwiftPM does not extract App Intents metadata, so `scripts/build-app.sh` does what Xcode does: it compiles with `-emit-const-values -const-gather-protocols-list`, runs `xcrun appintentsmetadataprocessor` on the result and puts `Metadata.appintents` into `Contents/Resources` before signing (`PERCH_APP_INTENTS=0` skips it). The metadata is byte for byte the size Xcode makes for the same intent. **The limit is the signature:** macOS's App Intents service (`linkd`) logs `Rejecting ... is not trusted` for an ad-hoc signed app, whether it was built by Xcode or by hand, and indexes none of its actions; every third-party app in the Shortcuts database on the test Mac carries an Apple team identifier. Perch builds are ad-hoc signed (this Mac has no signing identity), so the native actions do not appear until a build is signed with an Apple Development or Developer ID certificate (`CODESIGN_IDENTITY=... scripts/build-app.sh`). That last step has not been tried. Settings, Automation says which kind of build is running.

## Stream Deck plugin

A Node.js plugin (Stream Deck SDK, Node 20, version 1.1.0) that works on Mac and Windows. It reads `automation.json` (path per platform), polls `/v1/state` about every second, and sends commands to `/v1/command`. Each toggle shows on and off artwork from the state, and a button greys out and says "Perch not running" when the server cannot be reached.

| Button | Press sends | Lit from |
|:--|:--|:--|
| Keep Awake | `keep-awake.on` (usual time, `minutes`, `until` or `app`, from the button's settings) or `keep-awake.off` | `features.keepAwake` (title is the time left) |
| Focus Dim, Hide Desktop, Mirror, Keystrokes, Cursor Ring | `<feature>.toggle` | `features.focusDim`, `hideDesktop`, `mirror`, `keystrokes`, `cursorRing` |
| Key Caps, Keyboard Sound | `key-caps.toggle`, `key-sound.toggle` | `features.keystrokes` and `keystrokes.showKeys` or `keystrokes.sound` |
| Cursor Wrap | `cursor-wrap.toggle` | `features.cursorWrap` |
| Auto Hide Cursor | `auto-hide-cursor.toggle` | `features.autoHideCursor` |
| Find my pointer | `spotlight.toggle`, or `spotlight.show` when the button is set to "Find my pointer now" | `features.spotlight` |
| Always On Top | `always-on-top.toggle` | `features.alwaysOnTop` (title is the count from `detail`, "2 pinned") |
| Pause Perch | `perch.toggle` | `paused` |
| Scroll Direction, Smooth Scrolling | `setting.set` for `scroll.direction` (cycles) and `scroll.smooth` | the same settings |
| Zoom, Draw, Mouse Jump | `zoom.show`, `draw.show`, `mouse-jump.show` | not lit |
| Break Timer | `break.start` (with `minutes` 1 to 180 when the button has them), then `break.stop` while its countdown shows | not in the state: the button counts down the break it started |
| Workspace | `workspace.run` with `name` from the button's settings (guarded; allowed because the plugin has the token) | not lit |
| Run Action, Perch Command | `action.run` with `id`; any command with JSON arguments | not lit |

The state has no break timer feature, so the Break Timer button keeps its own countdown (the minutes it sent, or Perch's default of 10) and can drift from the screen if the break is ended in Perch; a client that wants the real state needs a `break` feature added to `/v1/state`. The state does not list workspaces either, so the Workspace button takes the name as text. A client that does not know a state feature should ignore it, and the plugin treats a missing feature as off.

## Independent keyboard controls (Mac)

`key-caps.on/off/toggle` controls visible key caps and `key-sound.on/off/toggle` controls keyboard sounds. Turning either on enables the Keystrokes master switch; turning either off only disables that component. The other component preference is preserved. `keystrokes.showKeys` is also available through setting.get/set and the state snapshot. The dedicated Stream Deck Key Caps and Keyboard Sound buttons show effective state (master enabled AND the corresponding component enabled). These commands are currently implemented on Mac.

## Expanded Mac window layouts

The action catalogue now includes `firstThird`, `centreThird`, `lastThird`, `firstTwoThirds`, `centreTwoThirds`, `lastTwoThirds`, `centreHalf`, `topLeft`, `topRight`, `bottomLeft`, `bottomRight`, `almostMaximise`, `maximiseHeight`, `restoreWindow`, `makeSmaller`, `makeLarger`, `moveLeft`, `moveRight`, `moveUp`, `moveDown`, and `previousDisplay`, alongside the existing halves, `maximise`, `centreWindow` and `nextDisplay`. Use the Stream Deck Run Action button or `perch action <id>`.

Layouts use the visible frame of the display containing most of the active window, excluding the menu bar and Dock. Almost Maximise is centred at 95% width and 95% height. Resize and nudge increments are 5% of the display dimensions. Restore retains the frame before a sequence of Perch layout actions; a manual reposition starts a new sequence. History is local to the running app and bounded to 50 windows. Application minimum sizes can constrain the requested geometry.

These additions were compared with the installed SuperCmd action identifiers. They do not claim exact SuperCmd behavioural parity: its distinct Fill/Zoom commands and moving a window to another Space are not newly implemented here. Existing Perch Maximise and Full Screen remain available. Windows support is unchanged.

## Pointer tools

Always On Top and Workspaces (see below) are two more shared items, `global/windowTools` and `global/workspaces`, synced and backed up the same way. `always-on-top` is a toggle command like the others, but on means "pin the front window" and off means "unpin every window", and its state feature `alwaysOnTop` is on while any window is pinned (`detail` says how many). `workspace.run` is guarded because it launches apps: from a `perch://workspace/run?name=Morning%20setup` link it needs "Let links run any command". On the command line: `perch workspace run "Morning setup"`.

Zoom and Draw and the break timer are one more shared item, `global/zoomTools` (field names in `Sources/RemapperCore/ZoomTools.swift`), synced and backed up like the others; the button actions are `zoomStill`, `zoomDraw` and `breakTimer`.

Cursor Wrap, Auto Hide Cursor, the double-tap spotlight and Mouse Jump are one shared settings item, `global/pointerTools` (JSON, field names in `Sources/RemapperCore/PointerTools.swift`), synced and backed up like the other presenting tools. All four are off by default. The on, off and toggle commands switch the feature on or off; `spotlight.show` and `mouse-jump.show` act at once. A client that does not know the three new state features (`cursorWrap`, `autoHideCursor`, `spotlight`) can ignore them.

- **Cursor Wrap:** pushing the pointer against the outer edge of all the displays brings it out on the opposite side, level with where it left. It does nothing between displays that sit side by side, and (by default) not with one display or while a button is held.
- **Auto Hide Cursor:** hides the pointer after it has been still for a set time, or as soon as you type, and shows it on the next movement or click. The hiding belongs to Perch's own connection on the Mac, so the pointer returns if Perch quits or crashes; Windows keeps a marker file and restores it at the next start.
- **Find my pointer (`spotlight` in commands, state and config):** the double-tap spotlight is called Find my pointer in the Perch windows, because "Spotlight" is also macOS search and a Logitech remote. Only the words on screen changed: the command ids (`spotlight.on`, `spotlight.off`, `spotlight.toggle`, `spotlight.show`), the `spotlight` state feature, the `PointerToolsSettings` keys (`spotlightEnabled`, `spotlightKey`, `spotlightRadius`, `spotlightDim`, `spotlightFadeSeconds`) and the `global/pointerTools` sync item keep `spotlight`, so scripts, Stream Deck buttons, links and older configs keep working. Windows should show the same name and keep the same ids. Tap a modifier (Control, Option, Shift or Command; Alt and Windows on Windows) twice and the screen dims except a circle round the pointer, which follows it until a click, Esc or another double tap. Keys are never recorded: only the modifier's own press and release are looked at.
- **Mouse Jump:** a small map of the displays opens (with a picture of each when Screen Recording is allowed); a click or a display's number moves the pointer there. Esc closes it.
