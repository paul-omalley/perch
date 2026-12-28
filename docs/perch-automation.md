# Perch automation (the contract Mac, Windows, the `perch` tool and the Stream Deck plugin share)

> **API v2.** This page describes API v1, which does not change. The v2 API (a `/v2` prefix with an envelope, typed errors, jobs, events, a third `destructive` tier, `perch doctor` and a table-driven `perch` tool) is the contract in `docs/cli-api-v2.md`; the section "API v2 (phases 0 to 2)" at the end of this page says what the Mac has built so far. Everything below keeps working byte for byte, with the fixes listed there (400 not 500 for a caller's mistake, 405 for the wrong method, two extra fields in `/ping`).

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
| `GET /ping` | none | `{"app":"Perch","version":"1.14.0","platform":"mac","apiVersion":"2.0","apis":["v1","v2"]}` (the last two are new and additive) |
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

HTTP status: 200 ok, 400 bad command or arguments (also: an unknown action, a missing workspace, Perch paused, any mistake by the caller; the Mac used to say 500 for these), 401 no token, 403 refused, 404 unknown path, 405 the wrong method for a known path (with an `Allow` header), 409 something is already running, 413 body over 64 KiB, 500 a real failure. Commands run on the app's main thread; the reply is sent after they finish.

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
| `teleprompter.show` / `.hide` / `.toggle` | | safe | show the teleprompter on the pointer's display (Mac only; docs/teleprompter.md), or hide it |
| `teleprompter.play` / `.pause` / `.toggle-play` | | safe | play or pause the open script; `perch teleprompter toggle-play` |
| `teleprompter.speed` | `wpm` (held to 60 to 300) | safe | the Pace mode speed |
| `teleprompter.jump` | one of `sentences` or `sections` (whole numbers, negative goes back) | safe | move the open script |
| `teleprompter.open` | `name` or `id` | safe | open a script from the teleprompter's library; `perch://teleprompter/open?name=Team%20update` |
| `teleprompter.load` | `file` (a full path) or `text`, and `title` | guarded | read a file or take text as a new script; from a link only with "Let links run any command" |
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

Anything not listed is refused with `ok:false` and `"error": "Unknown setting"`. Bindings, macros, passwords, sync and backup settings are never reachable through `setting.get` and `setting.set`. The wider registry (`perch setting ...`, `/v2/settings`) is described under API v2 below.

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
- Exit codes: 0 ok, 1 refused or failed, 2 bad usage, 3 Perch is not running (no `automation.json` or nothing answered), 4 not authorised, and (new, from the v2 tool) 5 validation failed, 6 permission or tier denied, 7 not available on this platform, 8 not found, 9 timed out, 10 conflict or busy, 11 cancelled, 12 ambiguous, 13 needs confirmation. `perch help exit-codes` prints the table. A caller's mistake that used to exit 1 (an unknown action, say) now exits with the code that names it (8 for not found).
- `--launch` starts Perch if it is not running and waits up to 10 seconds.

`perch mcp` serves the same things to an assistant over the Model Context Protocol: [mcp.md](mcp.md).

## Settings (per computer, not synced)

An Automation page: "Allow automation" (the server; on by default), "Allow perch:// links" (on), "Let links run any command" (off), the port, a button to copy the token, "Make a new token", the path of the `perch` tool with a copy button, and a short list of example commands. Turning "Allow automation" off stops the server and removes `automation.json`.

## Apple Shortcuts (Mac)

Two routes, and only the first works on every build.

1. **Shell and links (works now).** *Run Shell Script* (shell zsh, input none) with the tool's full path in quotes, for example `"/Applications/Perch.app/Contents/Resources/bin/perch" keep-awake on --minutes 30`; `perch state` returns text a later action can use. To pass words in, use `"<path>" "$@"` with *Pass Input: as arguments*: the tool splits one argument that holds several words (`focus-dim toggle`). *Open URLs* with `perch://keep-awake/on?minutes=30` works for the safe commands. Settings, Automation, Apple Shortcuts has these lines ready to copy, with the real path, and an **Open Shortcuts** button.
2. **Native actions (App Intents), built but not shown yet.** `Sources/TrackballRemapper/Shortcuts/` has the actions: Run a Perch Command (a command id such as `keep-awake.on` plus `name=value` lines, or the same words as the `perch` tool), Turn Keep Awake On (minutes or until a time) and Off, Turn a Perch Tool On or Off (Mirror, Focus Dim, Hide Desktop, Keystrokes, Key Caps, Keyboard Sound, cursor ring, Cursor Wrap, Auto Hide Cursor, Spotlight, Keep Awake), Run a Perch Workspace (by name), Pin the Front Window, Zoom the Screen, Draw on the Screen, Start and End a Break Timer, Change a Perch Setting, and Get Perch State (returns text). Ten of them have Siri phrases. They run inside the app and call the same executor as the control server, so the commands and tiers are the ones above: safe commands run; `action.run`, `macro.run` and `workspace.run` are guarded and ask for a confirmation in the action unless "Let links run any command" is on; "Allow automation" off refuses everything.

The build: SwiftPM does not extract App Intents metadata, so `scripts/build-app.sh` does what Xcode does: it compiles with `-emit-const-values -const-gather-protocols-list`, runs `xcrun appintentsmetadataprocessor` on the result and puts `Metadata.appintents` into `Contents/Resources` before signing (`PERCH_APP_INTENTS=0` skips it). The metadata is byte for byte the size Xcode makes for the same intent. **The limit is the signature:** macOS's App Intents service (`linkd`) logs `Rejecting ... is not trusted` for an ad-hoc signed app, whether it was built by Xcode or by hand, and indexes none of its actions; every third-party app in the Shortcuts database on the test Mac carries an Apple team identifier. Perch builds are ad-hoc signed (this Mac has no signing identity), so the native actions do not appear until a build is signed with an Apple Development or Developer ID certificate (`CODESIGN_IDENTITY=... scripts/build-app.sh`). That last step has not been tried. Settings, Automation says which kind of build is running.

## Stream Deck plugin

A Node.js plugin (Stream Deck SDK, Node 20, version 1.3.0) that works on Mac and Windows. It reads `automation.json` (path per platform), reads `/v2/state` about every second and at once when `/v2/events` says something changed, and sends commands to `/v2/command` (the Perch Command button stays on `/v1/command`, which is lenient about argument types). See docs/cli-api-v2.md.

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
| Teleprompter | `teleprompter.toggle`, `teleprompter.toggle-play` or `teleprompter.jump` by a section, from the button's settings | not lit |
| Scene | `scene.toggle` with `name` | `scene` |
| Audio | `audio.toggle-mute`, `audio.output` or `audio.input` | `audio.list` |
| Break Timer | `break.start` (with `minutes` 1 to 180 when the button has them), then `break.stop` while its countdown shows | not in the state: the button counts down the break it started |
| Workspace | `workspace.run` with `name` from the button's settings (guarded; allowed because the plugin has the token) | not lit |
| Run Action, Perch Command | `action.run` with `id`; any command with JSON arguments | not lit |

The state has no break timer feature, so the Break Timer button keeps its own countdown (the minutes it sent, or Perch's default of 10) and can drift from the screen if the break is ended in Perch; a client that wants the real state needs a `break` feature added to `/v1/state`. The state does not list workspaces either, so the Workspace button takes the name as text. A client that does not know a state feature should ignore it, and the plugin treats a missing feature as off.

## Independent keyboard controls (Mac)

`key-caps.on/off/toggle` controls visible key caps and `key-sound.on/off/toggle` controls keyboard sounds. Turning either on enables the Keystrokes master switch; turning either off only disables that component. The other component preference is preserved. `keystrokes.showKeys` is also available through setting.get/set and the state snapshot. The dedicated Stream Deck Key Caps and Keyboard Sound buttons show effective state (master enabled AND the corresponding component enabled). Both are implemented on Mac and on Windows (an earlier version of this page said Mac only; that was stale).

## Expanded Mac window layouts

The action catalogue now includes `firstThird`, `centreThird`, `lastThird`, `firstTwoThirds`, `centreTwoThirds`, `lastTwoThirds`, `centreHalf`, `topLeft`, `topRight`, `bottomLeft`, `bottomRight`, `almostMaximise`, `maximiseHeight`, `restoreWindow`, `makeSmaller`, `makeLarger`, `moveLeft`, `moveRight`, `moveUp`, `moveDown`, and `previousDisplay`, alongside the existing halves, `maximise`, `centreWindow` and `nextDisplay`. Use the Stream Deck Run Action button or `perch action <id>`.

Layouts use the visible frame of the display containing most of the active window, excluding the menu bar and Dock. Almost Maximise is centred at 95% width and 95% height. Resize and nudge increments are 5% of the display dimensions. Restore retains the frame before a sequence of Perch layout actions; a manual reposition starts a new sequence. History is local to the running app and bounded to 50 windows. Application minimum sizes can constrain the requested geometry.

These additions were compared with the installed SuperCmd action identifiers. They do not claim exact SuperCmd behavioural parity: its distinct Fill/Zoom commands and moving a window to another Space are not newly implemented here. Existing Perch Maximise and Full Screen remain available. Windows support is unchanged.

## Pointer tools

Always On Top and Workspaces (see below) are two more shared items, `global/windowTools` and `global/workspaces`, synced and backed up the same way. `always-on-top` is a toggle command like the others, but on means "pin the front window" and off means "unpin every window", and its state feature `alwaysOnTop` is on while any window is pinned (`detail` says how many). `workspace.run` is guarded because it launches apps: from a `perch://workspace/run?name=Morning%20setup` link it needs "Let links run any command". On the command line: `perch workspace run "Morning setup"`.

Zoom and Draw and the break timer are one more shared item, `global/zoomTools` (field names in `Sources/RemapperCore/ZoomTools.swift`), synced and backed up like the others; the button actions are `zoomStill`, `zoomDraw` and `breakTimer`.

The teleprompter (Mac only) is the shared item `global/teleprompter` (field names in `Sources/RemapperCore/Teleprompter/TeleprompterSettings.swift`); Windows carries it through untouched. Its button actions are `teleprompterToggle`, `teleprompterPlayPause`, `teleprompterFaster`, `teleprompterSlower`, `teleprompterBack`, `teleprompterForward` (a sentence or a paragraph, as "A clicker press moves" says), `teleprompterPrevSection` and `teleprompterNextSection`, and `/v2/state` has `teleprompter {showing, running, mode, script}` (the title, never the text). The contract is `docs/teleprompter.md`.

Cursor Wrap, Auto Hide Cursor, the double-tap spotlight and Mouse Jump are one shared settings item, `global/pointerTools` (JSON, field names in `Sources/RemapperCore/PointerTools.swift`), synced and backed up like the other presenting tools. All four are off by default. The on, off and toggle commands switch the feature on or off; `spotlight.show` and `mouse-jump.show` act at once. A client that does not know the three new state features (`cursorWrap`, `autoHideCursor`, `spotlight`) can ignore them.

- **Cursor Wrap:** pushing the pointer against the outer edge of all the displays brings it out on the opposite side, level with where it left. It does nothing between displays that sit side by side, and (by default) not with one display or while a button is held.
- **Auto Hide Cursor:** hides the pointer after it has been still for a set time, or as soon as you type, and shows it on the next movement or click. The hiding belongs to Perch's own connection on the Mac, so the pointer returns if Perch quits or crashes; Windows keeps a marker file and restores it at the next start.
- **Find my pointer (`spotlight` in commands, state and config):** the double-tap spotlight is called Find my pointer in the Perch windows, because "Spotlight" is also macOS search and a Logitech remote. Only the words on screen changed: the command ids (`spotlight.on`, `spotlight.off`, `spotlight.toggle`, `spotlight.show`), the `spotlight` state feature, the `PointerToolsSettings` keys (`spotlightEnabled`, `spotlightKey`, `spotlightRadius`, `spotlightDim`, `spotlightFadeSeconds`) and the `global/pointerTools` sync item keep `spotlight`, so scripts, Stream Deck buttons, links and older configs keep working. Windows should show the same name and keep the same ids. Tap a modifier (Control, Option, Shift or Command; Alt and Windows on Windows) twice and the screen dims except a circle round the pointer, which follows it until a click, Esc or another double tap. Keys are never recorded: only the modifier's own press and release are looked at.
- **Mouse Jump:** a small map of the displays opens (with a picture of each when Screen Recording is allowed); a click or a display's number moves the pointer there. Esc closes it.

## API v2 (phases 0 to 2): server core and CLI core on the Mac

The full contract is `docs/cli-api-v2.md` (schemas in `docs/schemas/`, language-neutral test cases in `docs/conformance/`). This section is what exists in the Mac app now.

### What is built

- **`/v2` router** (`Sources/RemapperCore/AutomationV2/Core/Router.swift`, pure and tested): `Authorization: Bearer` on every route including the event stream; `Host` must be `127.0.0.1:<port>` or `localhost:<port>` and any `Origin` or non-`none` `Sec-Fetch-Site` is refused (403, `details.reason` host or origin); a failed token waits 250 ms before the 401; bodies up to 5 MiB, `application/json; charset=utf-8` only, unknown top-level members refused; every reply is the envelope `{ok, data | error, meta}` with `meta.apiVersion`, `platform`, `requestId` (`X-Request-Id` is honoured) and the config `revision`; 405 with `Allow`; no CORS headers, ever.
- **Transport** (`Sources/TrackballRemapper/Automation/V2/AutomationHTTP.swift`): the hand-written HTTP server keeps one request per connection but now has header (10 s) and body (15 s) timeouts, a 30 s handler timeout (`timeout`, 504; long-polls are exempt), at most 32 connections and 8 event streams (503 `busy`, `Retry-After: 1`), `Expect: 100-continue`, and holds a connection open only for `GET /v2/events`.
- **Error codes** (section 3.2): `invalid-argument` 400, `validation-failed` 422, `unauthorized` 401, `permission-denied` and `tier-denied` 403, `needs-confirmation` 428, `not-found` 404, `ambiguous` 409, `conflict` 412, `busy` 409 or 503, `unsupported-on-platform` 501, `timeout` 504, `not-running` 503, `internal` 500.
- **Three tiers**, enforced in one place (`TierPolicy`): `safe`, `guarded`, and the new `destructive`. A `perch://` link may run safe commands only (guarded too with "Let links run any command"; destructive never). A shortcut runs safe commands, guarded ones with a confirmation unless that switch is on, destructive never. A destructive request over the token needs `confirm: true` (body member or `?confirm=true`; the tool sends it for `--yes`) and otherwise gets `needs-confirmation` with `details.effects`, `plan` and `undo`; a dry run needs no confirm. The existing 50 command ids keep their tiers (only `action.run`, `macro.run` and `workspace.run` are guarded); the ten Mac-only `teleprompter.*` ids added since are safe but for the guarded `teleprompter.load`.
- **Jobs** (`Jobs.swift`): accepted, running, succeeded, failed, cancelled; ids are `j_` plus 32 random hex digits; the registry keeps active jobs and the last 100 finished ones (nothing finished lives past an hour); `GET /v2/jobs`, `/v2/jobs/{id}`, `/v2/jobs/{id}/wait?timeout=&since=` (long-poll), `POST /v2/jobs/{id}/cancel` (cooperative; a runner checks `cancelRequested` between steps); singleton kinds answer `busy` with the id of the job in the way; `Idempotency-Key` replays the same job for ten minutes. No area starts a job yet: the areas that do (workspaces, macros and so on) register themselves.
- **Events** (`EventBus.swift`): `GET /v2/events` is Server-Sent Events with `since` (or `Last-Event-ID`), `types` (globs such as `device.*`) and `heartbeat`; the first event is `stream.hello`; the last 500 events are replayed; an old or foreign `since` says `stream.lost`; a client that cannot keep up gets `stream.lost slow-client` and is dropped. Raised today: `feature.changed` (any feature switching, whoever did it: a command, the menu, a link, a shortcut), `setting.changed` (any config write, one event for a burst), `device.connected` and `device.disconnected` (with `family`), `device.changed`, `binding.changed`, `workspace.changed`, `macro.changed`, `display.changed`, `home.changed`, `sync.changed`, `backup.created` and `job.updated`; each has one publisher.
- **Config revision**: one counter for the whole shared config, `<epoch>-<n>`, bumped on every config change whatever its source; in `meta.revision` and the `ETag` of config-backed reads; a route that takes `If-Match` answers `conflict` (412, `details.expected` and `current`) when it is stale.
- **Modules** (`docs/cli-api-v2.md` section 15): every area is registered already in `Sources/TrackballRemapper/Automation/V2/AutomationModules.swift`, as a stub that reports `available: false` in `GET /v2/capabilities`. An area adds its own files and changes its one line.
- **`GET /v2/state`, `/v2/capabilities`, `/v2/doctor`, `/v2/commands`, `POST /v2/command`, `/v2/schema/{name}`**: `state` is the v1 state plus `apiVersion`, `revision`, `workspace`, `macros`, `breakTimer`, `jobs`; `commands` has typed argument descriptors; `command` is the legacy engine with strict typed arguments (an unknown argument is `invalid-argument`, a value out of range `validation-failed`); `doctor` runs the server checks (automation switches, the three macOS permissions with the System Settings pane to open, displays, devices; the config check is a hook that is skipped until the diagnostics area fills it in); `schema` serves the contract's JSON Schemas (the app bundle carries them in `Contents/Resources/schemas`).

### The `perch` tool

It is now table driven (`docs/schemas/cli/core.json`, merged into `Sources/RemapperCore/AutomationV2/Generated/CliTable.g.swift` by `tools/gen_automation_tables.py`; the parser, help, rendering and exit codes are in `Sources/RemapperCore/AutomationV2/Cli/` and tested without a server). Every existing command and spelling is unchanged (`perch focus-dim toggle`, `perch keep-awake on --minutes 30`, `perch set`, `perch get`, `perch action`, `perch macro`, `perch workspace run`, `perch state`, `perch commands`, `perch ping`, `--json`, `--launch`), with these differences: an unknown option on one of them (`--minuts`) prints a warning with a suggestion on stderr for one release and then becomes an error (`--lenient` or `PERCH_LENIENT=1` keeps the old behaviour); on a new command it is an error at once (exit 2). `--json` on the old forms keeps the v1 reply shape (`{ok, message, value, state}`, or `{ok:false, error, code}` with the added `code`); `--envelope` prints the whole v2 envelope on any command.

New commands: `perch help [command or topic]` (topics: `ids`, `tiers`, `jobs`, `json`, `exit-codes`, `automation`, `settings`), `perch version`, `perch doctor [--strict]`, `perch capabilities`, `perch schema` (the command tree as JSON), `perch completion bash|zsh|fish|powershell`, `perch events [--filter job.updated,device.*] [--since N] [--count N] [--timeout 30s] [--json]`, and `perch job list|show|wait|cancel`. `--help` works at every level, prints to stdout and exits 0. Global flags: `--json --envelope -q/--quiet --timeout --yes -y --wait -w --dry-run --include-sensitive --port --host-file --launch --fuzzy --exact --lenient --no-color`. `PERCH_AUTOMATION_DIR` (and `--host-file`) point the tool at another `automation.json`; the app honours the same variable for where it writes the file and the token.

Since the parity pass with Windows the two tools print the same text (usage errors, doctor, capabilities, jobs, events, JSON layout, `--quiet`); the exact output is pinned by `docs/conformance/cli/core/cli-output-*.json` and the completion, topic and help goldens. Visible changes on the Mac: `--dry-run` on a command that cannot preview is a usage error (it used to run for real), an unknown option before the verb of an old form (`perch focus-dim --bogus on`) warns and goes on, `perch doctor` always lists the six client checks (`skip` when Perch could not be reached), `perch ping` prints compact JSON, and `perch workspace run --name X` and `--id X` work again as hidden options of the shared table. `perch doctor` checks the config file for real: a file that does not read, a `version` newer than this Perch knows, or a value out of range (ring, keystrokes, keep awake, desktop, mirror, pointer tools, window tools, zoom tools) fails `config.valid` with the file path; `config.staleAutomationFile` warns when this run replaced an `automation.json` left by a Perch that had quit. `/v1` error texts are unchanged ("Not authorised.", "Not found.", "Refused.").

The tool reads `/ping` first. An older Perch (no `apiVersion`) is spoken to over `/v1` and only the old forms work (anything else exits 7 with "Update Perch"); a newer major API exits 7 with "Update the perch tool".

### Exit codes

| Code | Meaning |
|:--|:--|
| 0 | done |
| 1 | general failure (`internal`), or a job that finished partly |
| 2 | usage: bad flags or missing arguments (`invalid-argument`) |
| 3 | Perch is not running |
| 4 | not authorised (the token was refused, after one re-read of `automation.json`) |
| 5 | `validation-failed` |
| 6 | `permission-denied`, `tier-denied` |
| 7 | `unsupported-on-platform` |
| 8 | `not-found` |
| 9 | timed out (a job keeps running) |
| 10 | `conflict`, `busy` |
| 11 | the job was cancelled |
| 12 | `ambiguous` |
| 13 | `needs-confirmation` (run again with `--yes`) |

### Settings (API v2, phase 3)

Every setting the Perch windows have is in one registry (`docs/schemas/settings/<section>.json`, merged into `SettingsTable.g.swift` and `SettingsTable.g.cs` by `tools/gen_settings_tables.py`, 232 entries: 146 shared, 63 per device (38 of them in the sections a mouse can keep its own copy of) and 23 per computer; 180 safe and 52 guarded; 223 on both platforms, 5 Mac only and 4 Windows only), with the same key on the Mac and Windows. The ten original keys (`scroll.direction` and the rest above) are aliases of canonical keys (`sharedWheel.scrollDirection`, `sharedWheel.smoothScroll.enabled`, `pointerSpeed.factor`, `keepAwake.allowScreenSaver`, `desktop.dimMode`, `desktop.dimStrength`, `keystrokes.soundEnabled`, `keystrokes.soundVolume`; `keystrokes.showKeys` and `keystrokes.returnBell` are their own names) and stay safe. `/v1` and `perch set` and `perch get` are unchanged and still reach only those ten.

**Keys.** `<config.json section>.<field>` (`ring.diameter`, `keepAwake.lowBatteryPercent`, `effects.magnifierColor`), `device.<field>` for a value kept per device (`device.dpi`, `device.trackpad.tapTime`, `device.smoothScroll.enabled`), `computer.<group>.<field>` for this computer only and never synced (`computer.appearance.mode`, `computer.sync.folder`, `computer.backup.keep`). The gate, effects, pointerSpeed and scroll sections can be read and written for one mouse with `?device=<id>`: the first write gives the mouse its own copy, a reset gives it the shared value back.

**Values.** Typed strictly: `bool`, `int`, `number`, `string`, `enum` (one of the listed members), `color` (a hex string, `#RRGGBB` or `#RRGGBBAA`), `list` (of enum members or numbers, with a length). `null` unsets a setting that can be unset (a Keep Awake time, a shortcut key, a device value). A value outside `min` and `max` is `validation-failed`, never trimmed. `step` is only enforced where a device quantises (`device.dpi`, `device.cpiStages`); elsewhere it is the slider's step. The range is the model's own limit (what its `clamped` leaves alone) where there is one, otherwise the slider's range.

**Tiers.** Presentation and behaviour values are `safe`. Always `guarded`: every shortcut key and modifier list (they run commands), everything that writes a device (`effects: hardware-write`), and every `computer.sync.*`, `computer.backup.*` and `computer.automation.*`. Only the reset of everything is `destructive`. The automation switches and token can be read but not set. Secrets (`computer.sync.password`, `computer.sync.headers`, `computer.backup.passphrase`, `computer.automation.token`) answer `isSet` only; a write is `tier-denied` with `details.reason: "secret"` and the hint "Change this in the Perch app.". They are never in a reply, an event, an export or a log.

| Route | Does |
|:--|:--|
| `GET /v2/settings?prefix=&section=&scope=&tier=&platform=&q=&values=true&device=` | descriptors (this platform's by default), with current values on request |
| `GET /v2/settings/{key}?device=` | `{descriptor, value, default, isDefault, scope}` (a secret: `isSet`) |
| `PUT /v2/settings/{key}` `{value, scope?}` | set; `?coerce=true` reads text by type (the CLI uses it); `If-Match`; `?dryRun=true`. A key that writes a device returns a job |
| `DELETE /v2/settings/{key}?device=` | back to the default |
| `POST /v2/settings:validate` | per-change results and what would change; nothing is written |
| `POST /v2/settings:apply` `{changes, ifMatch?}` | all or nothing, one undo step; no device-writing keys; `?dryRun=true` |
| `POST /v2/settings:reset` `{keys\|key\|section\|all, device?}` | `all` is destructive (Mac only, with a safety copy) |
| `GET /v2/settings:diff`, `:export?section=` | what is not at its default; the settings as a Perch export file (secrets and, unless asked for, per-computer values left out) |
| `POST /v2/settings:import` `{file, onConflict}` | creates what is at its default; `replace` overwrites what you changed and is destructive |

The slash spelling (`/v2/settings/validate`, `/apply`, `/reset`, `/diff`, `/export`, `/import`) also works. Writes go through the same store the settings window edits (`SettingsStore.config` on the Mac, `PerchEngine.UpdateConfig` on Windows), so the engine, the config file, undo, sync, the revision and `setting.changed` (with the keys that moved and the source `cli` or `api`) happen as for a click.

CLI: `perch setting list|describe|get|set|reset|reset-section|reset-all|validate|apply|diff|export|import` (`perch settings ...` works too).

```
perch setting list --section ring --values
perch setting set ring.diameter 64
perch setting set effects.freeze on --device istPro
perch setting apply --from-file changes.json --dry-run
perch setting export --section ring > ring.json
```

Keeping the registry honest: `SettingsRegistryTests` (Swift) and `SettingsRegistryTests` (C#) fail when a field of the config model has no descriptor and no reason in `docs/schemas/settings/_excluded.json`, when a table default is not the model's default, when a range is wider than the model's `clamped`, when a tier rule is broken, or when the embedded table is not the merge of the fragments (run `tools/gen_settings_tables.py`).

### Tests

`swift test` runs the pure tests (parser, help goldens, error mapping, tiers, job state machine, event buffer, revision logic, router) and `AutomationV2ConformanceTests`, which loads every case in `docs/conformance/cases` (against the router) and `docs/conformance/cli` (against the CLI with a scripted transport). The same cases are run by the Windows tests. Regenerate the table with `tools/gen_automation_tables.py` and the help goldens with `tools/gen_automation_tables.py --golden` after building `perch`.

## API v2: actions, displays and windows (phase 7)

What the `windows` area adds (contract `docs/cli-api-v2.md` section 9; shapes in `docs/schemas/resources.schema.json` (display, window, actionDescriptor, target, layout, windowPlaceRequest, actionRunResult, actionCheckResult, displayChanged); cases in `docs/conformance/cases/windows/` and `docs/conformance/cli/windows/`). The pure part (selection, ids, descriptors, layout geometry, every route) is in `Sources/RemapperCore/AutomationV2/Modules/Windows/` and is shared in spirit with Windows (`windows/src/Perch.Pointer.Core/AutomationV2/Modules/Windows/`); the Mac binding is `Sources/TrackballRemapper/Automation/V2/HostBridge+Windows.swift`.

### Routes

| Route | Tier | What |
|:--|:--|:--|
| `GET /v2/actions[?category=&platform=&targetable=&runnable=&q=]`, `GET /v2/actions/{id}` | safe | the catalogue (143 ids, 144 on the Mac with `ring`) with category, `runnable` (and `notRunnableReason`), `targetable`, `platforms {mac, windows}`, `needs`, `parameters`, the readable `cli` command; `{id}` takes the lookup rule |
| `POST /v2/actions/{id}/check` | safe | `{canRun, reasons[]}`: paused, missing permission, no such target, not runnable here; runs nothing |
| `POST /v2/actions/{id}/run` | guarded | `{target?, dryRun?}`; window actions act on the target, others run as `action.run` does |
| `GET /v2/displays[/{ref}]` | safe | id, index, name, `main`, `scale`, `frame` and `usable` (points), `pixels`, `windows` (ids) |
| `GET /v2/windows[?app=&display=&title=&all=true]`, `GET /v2/windows/{id}`, `GET /v2/windows:pinned` | safe | ordinary windows front to back; `all` adds panels and other layers |
| `GET /v2/layouts[?display=&window=]` | safe | the 28 named layouts and the rectangle each gives |
| `POST /v2/windows/{id}/place`, `POST /v2/windows:place` | guarded | `{layout \| frame \| x,y,w,h, toDisplay?, target?}` |
| `POST /v2/windows/{id}/focus`, `POST /v2/windows:focus` | guarded | raise the window and its app (restores a minimised one) |
| `POST /v2/windows/{id}/pin`, `/unpin`, `POST /v2/windows:pin`, `:unpin` | safe | Always On Top by window (on the Mac a floating live copy, `mode: "liveCopy"`) |

The `windows:` routes take the same `target` as actions (as body `target` or as the query `app`, `window`, `title`, `display`, which is how the `perch` tool sends it).

### Ids and units

A display id is the lower-case CGDisplay UUID (it survives restarts and re-plugging; a display with none gets `m-` plus vendor, model and serial). `index` is 1-based, left to right then top to bottom, for people only. A window id is `w` plus the CGWindowID; it lasts while the window exists. Frames are points in global desktop coordinates, y down from the top left of the main display (the accessibility API's coordinates), rounded to two decimals in JSON. A window belongs to the display holding most of it.

### Targeting

`target` is `{window?, app?, title?, display?}`: `window` (an id such as `w4182`, or `4182`; text that is not an id is read as a title) beats everything; else `app` (bundle id, or the lookup rule over running app names) gives its front ordinary window, narrowed by `title` (a window whose title contains the text; more than one is `ambiguous`, never silently the first); else `display` gives the front window on it (with `app` it narrows the app's windows to that display); no target is the front window as before (the front app's front window, never one of Perch's own). A minimised window is found only when it is all the app has. The result says how it matched: `front`, `window`, `title`, `app-front`, `app-title` or `display-front`.

Actions that take a target: the layout actions (`snapLeft` ... `restoreWindow`, `nextDisplay`, `previousDisplay`), `minimise` and `toggleAlwaysOnTop`. A target on any other action is `invalid-argument` (`reason: not-targetable`); actions that cannot run on their own (`highlighter`, `shortcut`, `macro` and the rest) are `invalid-argument` with `notRunnableReason`.

### The Mac specifics

- **Accessibility** is needed to move, minimise or focus a window (`permission-denied`, `details.permission: accessibility`, pane `macos:Privacy_Accessibility`; `perch doctor` and `perch action check` say so first). Reading windows and displays works without it, but without it `canMove` is false, a window's minimised state is not known and titles come from the window server only.
- **Titles** come from the window server (Screen Recording) or, failing that, from the accessibility API. Window titles can be sensitive: the list returns them to the token holder only, they never appear in events (`display.changed` carries displays, not windows), and the reply carries a warning when the platform cannot read them.
- **Placement** is `WindowManager`: position, size, position again, then a read-back and up to three more tries, because macOS clamps a window to the display it was on. The reply is the window as read back, so a window the system made smaller shows its real frame. Layout actions and exact frames share the restore history (`restoreWindow` after `window place`). A window on another Space cannot be reached through the accessibility API and is not in the default list.
- **Pin** needs Screen Recording (`details.permission: screenRecording`).
- **`display.changed`** is raised from `NSApplication.didChangeScreenParametersNotification`, once for a burst: `{count, displays[]}`.

### The `perch` tool

`perch action list|describe|check|run`, `perch display list|show`, `perch window list|show|layouts|pinned|place|focus|pin|unpin` and the readable commands that run a catalogue action: `perch window snap left|right|top|bottom|first-third|centre-third|last-third|first-two-thirds|centre-two-thirds|last-two-thirds|top-left|top-right|bottom-left|bottom-right|centre-half`, `window move left|right|up|down`, `window resize smaller|larger`, `window maximise|almost-maximise|maximise-height|centre|restore|next-display|previous-display|minimise`; `window move --x --y` and `window resize --w --h` set an exact position or size; `window tile <layout> [--to-display D]` takes any layout. Every one of them takes `--app`, `--window`, `--title` and `--display` (and `--dry-run`); with none it acts on the front window, which in a terminal is the terminal itself. `perch zoom show`, `perch draw show`, `perch mouse-jump show`, `perch break start|stop` already exist. The old `perch action <id>` still works (a subcommand name such as `list` is the subcommand).

```
perch window snap left --app Safari
perch window place w4182 --frame 0,25,960,1055 --display 2
perch action run toggleAlwaysOnTop --window w4182
perch display list
```

Not done: `perch pointer jump --display` (section 9 lists it; it needs a small service change outside this area), a display argument on `zoom show`, `draw show` and `break start`. `perch break status` arrived with the extras area (below).
### Macros (phase 5)

The macros area (`Sources/RemapperCore/AutomationV2/Modules/Macros/`, bound to the app in `Sources/TrackballRemapper/Automation/V2/Modules/MacrosHostModule.swift`) adds `perch macro list|show|create|update|rename|duplicate|delete|validate|export|import|run|status|stop|stop-all` and `perch keyboard list` and `perch keyboard macro list|show|export` (the user-facing description is in `docs/perch-macros-format.md`; the shapes are `docs/schemas/macros.schema.json`, served at `GET /v2/schema/macros`). Routes: `GET, POST /v2/macros`; `GET, PATCH, DELETE /v2/macros/{ref}`; `POST /v2/macros/{ref}/duplicate`, `/run` (a job, kind `macro.run`), `/stop`; `POST /v2/macros:validate`, `:import`, `:stop-all`; `GET /v2/macros:status`, `:export`; `GET /v2/keyboards`, `/v2/keyboards/{board}/macros[/{slot}]`, `/macros:export`; `PUT .../macros/{slot}` and `POST .../macros:import` answer 501.

How it is built. The module is pure and works on the macro file format's JSON (`MacroApi`, `KeyboardMacroApi`, `MacrosModule`), through `MacrosHost`; the app's `MacrosHostAdapter` reads and writes `config.macros` on the main thread through `SettingsStore.config` (so the revision, `setting.changed`, sync and Undo are the UI's own: a delete or a replacing import offers the same Undo toast as the page, `ConfigUndo.capture([.macros])`), plays through `MacroPlayer`, and reads keyboards from `KeyboardService`. `MacroScheduler.press` takes an optional `MacroRunObserver` (the step playing, and how the run ended: `completed`, `stopped`, `timeLimit`, told after everything is let go); the API's job uses it. `macro.changed {action: create|update|rename|delete|import, id, name, revision, source}` is published by the module for what the API does (source `api` or `cli`) and by `MacroEventTracker` for what anything else does (source `ui`), debounced for a burst of edits.

The bug fixed here: `macro.run` (the old command, `perch macro <name>`, links, Stream Deck, Shortcuts) said "Started the macro X" even when eight macros were already playing. It now answers `ok:false, error:"Too many macros are running."` with HTTP 409 on `/v1` and `busy` on `/v2` (and "Perch is paused." as before, also `busy`); nothing else about it changed.

`GET /v2/macros/{ref}` returns `bindingCount`, `running`, `containsSensitive` and `problems` next to the macro; a delete asks for confirmation (`428`) and says what it would do (`effects`, `plan`, `undo`); `If-Match` guards every write against the config revision. A macro whose steps the app cannot read is shown with `problems` and is never rewritten by a write to another macro.

**What does not exist yet.** Recording from the CLI (it needs a person and an OS permission), and writing keyboard macros.

### Devices, bindings and profiles (phase 6)

The devices area (`Sources/RemapperCore/AutomationV2/Modules/Devices/`, bound to the app in `Sources/TrackballRemapper/Automation/V2/Modules/DevicesHostModule.swift`) adds `perch device list|show|controls|rename|forget`, `perch binding list|show|add|set|remove|move|clear|export|import`, `perch profile list|show|add|remove|active` and `perch keyboard keymap show`. The contract is `docs/cli-api-v2.md` sections 5.1, 9 and 13 (the binding id is `<device>~<app>~<trigger id>`, derived from the scope and control, never stored); the tests are `Tests/RemapperCoreTests/DevicesApiTests.swift` (pure parts), the `cases/devices` and `cli/devices` conformance cases over `hosts/devices.json` (`DevicesTestSupport.swift` is the fake host).

```
perch device list --connected
perch device show istPro                      # every control, with its trigger id and the binding on it
perch binding list --device istPro --app com.apple.Safari --effective     # what the IST Pro does in Safari, and where each came from
perch binding add --device istPro --trigger hidBit-6 --action missionControl
perch binding add --device istPro --app com.apple.Safari --trigger hidBit-5 --action shortcut:cmd+t
perch binding set istPro~~hidBit-6 --action snapLeft
perch binding remove istPro~~hidBit-6          # Undo is offered in the Perch window for ten seconds
perch binding clear --device istPro --yes
perch binding export --device istPro --out istpro.json    # private text is taken out unless --include-sensitive
perch profile add --app com.apple.Notes --device istPro --name Notes
perch profile active                           # the device last used and the app in front: which profiles apply, and why
perch keyboard keymap show Velvet --layer 0     # read only
```

How it is built. The pure module works on the config's JSON (`BindingCodec` for ids and the action both ways, `BindingTable` for the scope rules of `Profiles.swift`, `BindingPorts` for export, import and the `binding.changed` diff, `DeviceRecords`) through `DevicesHost`. The app's `DevicesHostAdapter` reads and writes `SettingsStore.config.bindings` and `.profiles` on the main thread (one config change, so the file, sync, the config revision and `setting.changed` follow, exactly as for a click), and offers Undo with the Perch window's own toast for a removal, a clear and a replacing import. Rename and forget call `SettingsStore.update` and `SettingsStore.forgetWithUndo`, the services the Devices page uses (the same registry, photo, settings, overrides and app profiles, and the same Undo). A shortcut given as text becomes the stored macOS key code and modifier names through `MacChord`, which uses the key words the Windows chord text uses. `BindingEventTracker` diffs the bindings on every config change and raises `binding.changed` for what the Buttons page, sync or Undo did; `DeviceChangeTracker` raises `device.changed` for the Devices page; `device.connected` and `device.disconnected` now carry `family` too.

What it does not do. Hardware is never written (mouse onboard memory, DPI and so on are settings with `--device`, as before). Keyboard keys are read only (`keyboard keymap show`): the keys live in the keyboard (VIA or Vial) and are edited on the Keys page. There is no `profile use`: Perch picks by device and front app. `device ignore`, `register` and `health` are not built.

Tiers. Reads are safe. `device rename`, `binding add|set|remove|move`, `profile add` and a non-replacing import are guarded; `device forget`, `binding clear`, `profile remove` and an import that replaces are destructive (token only, `--yes`). Actions that run commands or type text (launch, shell, typed text) are private: exports take them out unless `--include-sensitive`, which is guarded.

## Workspaces over the API (v2)
The workspace commands (`perch workspace list|show|create|capture|candidates|update|rename|duplicate|delete|export|import|run|plan|status|cancel` and `perch workspace item add|set|move|remove`) and the `/v2/workspaces...` routes are described in `docs/workspaces.md` ("Command line and API"). Notes for scripts: `perch workspace run <name>` now starts a `workspace.run` job and prints `Accepted job ...` (add `--wait` for the per-app results; exit 1 means some apps failed); `--name` and `--id` still work as hidden spellings; the `workspace.run` command, `perch://workspace/run` links and the Shortcuts action are unchanged and still reply "Running X". Name lookup is now id, exact name, unique start of a name (`--fuzzy` for "contains"). Mac only: capture and run need Accessibility.

### Extras, diagnostics and events (phases 8 and 9)

The user guide is `docs/cli.md`; the contract is `docs/cli-api-v2.md` section 9.1. The extras area (`Sources/RemapperCore/AutomationV2/Modules/Extras/`, bound to the app in `Sources/TrackballRemapper/Automation/V2/HostBridge+Extras.swift` and `Modules/ExtrasHostModule.swift`) adds `perch keep-awake status` and `schedule list|add|remove|enable|disable`, `perch backup list|inspect|now|restore`, `perch sync status|now`, `perch history list|snapshots|show|save|restore`, `perch health list|show`, `perch home list|set|reset`, `perch mirror cameras` and `perch break status`. Routes: `/v2/keep-awake[/schedules[/{id}]]`, `/v2/backups[/{ref}[/restore]]`, `/v2/sync`, `/v2/sync:now`, `/v2/history[/{device}[/{snapshot}[/restore]]]`, `/v2/health[/{device}]`, `/v2/home/quick-actions[:reset]`, `/v2/mirror/cameras`, `/v2/break`. Jobs: `backup.create`, `backup.restore`, `sync.now`, `history.restore`. `GET /v2/state` gains `details` and `firstRun` (additive). The doctor gained seven checks (`token.file`, `engine.eventTap`, `device.access`, `display.layout`, `sync.reachable`, `backup.folder`, `disk.logs`), `GET /v2/doctor?check=` and `GET /v2/log` (secrets filtered by `SecretFilter`); `perch doctor --check <id>`, `--fix` and `perch log tail` use them. New events: `home.changed`, `sync.changed`, `backup.created` (schemas in `docs/schemas/event.schema.json`). Tests: `ExtrasApiTests.swift`, the cases in `docs/conformance/cases/extras`, `cases/diagnostics` and `cli/extras`, host fixture `docs/conformance/hosts/extras.json`.
