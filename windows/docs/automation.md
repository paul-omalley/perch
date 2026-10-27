# Automation on Windows

Perch for Windows can be controlled from scripts, links, Power Automate Desktop and the Stream Deck. The full contract (the same on Mac and Windows) is `docs/perch-automation.md` (API v1, unchanged) and `docs/cli-api-v2.md` (API v2, the shared contract) in the repository; this is the Windows side.

## What runs

- A small control server inside Perch.exe, listening on `127.0.0.1` only (port 47615, or another free port). It needs a token on every request except `/ping`, refuses any request with an `Origin` header or a cross-site `Sec-Fetch-Site` (a web page) and any `Host` that is not this PC. It answers the frozen `/v1` routes and the new `/v2` routes.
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

Exit codes: 0 done, 1 failed, 2 bad usage, 3 Perch is not running, 4 not authorised, then 5 to 13 for the newer errors (table below). `--launch` starts Perch first (it finds Perch.exe one folder above the tool, or the program `perch://` links run); `--json` prints the reply (the old shape for the old commands, the data for the new ones; see "API v2" below).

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

## API v2 (new)

`/v2` is additive: `/ping`, `/v1/state`, `/v1/commands`, `/v1/command`, `perch://` links, the Stream Deck plugin and every `perch` command above work exactly as before. `/v2` replies are always an envelope, `{"ok":true,"data":{...},"meta":{...}}` or `{"ok":false,"error":{"code","message","details","hint"},"meta":{...}}`, with the API version, the platform, a request id (also in `X-Request-Id`) and the config revision in `meta`. Every `/v2` route needs the token (`Authorization: Bearer <token>`, never in a URL); `/ping` now also says `apiVersion` (`"2.0"`) and `apis` (`["v1","v2"]`).

What is there in this build (`perch capabilities` or `GET /v2/capabilities` says which areas are built):

| Route | What |
|:--|:--|
| `GET /v2/state`, `/v2/capabilities`, `/v2/doctor` | the v1 state plus `apiVersion`, `revision`, `workspace`, `macros`, `breakTimer` and `jobs`; what exists (with the versions); the health checks |
| `GET /v2/commands`, `POST /v2/command` | the 50 old commands with typed arguments, strict (an unknown or mistyped argument is refused, not ignored) |
| `GET /v2/jobs`, `/v2/jobs/{id}`, `/v2/jobs/{id}/wait`, `POST /v2/jobs/{id}/cancel` | background jobs: accepted, running, succeeded, failed, cancelled; long poll; cooperative cancel |
| `GET /v2/events` | Server-Sent Events: replay with `since` or `Last-Event-ID`, `types=` filter, a heartbeat every 15 s, 500 events kept, at most 8 streams |
| `GET /v2/schema/{name}` | the JSON Schemas of the contract (`envelope`, `job`, `event`, `resources`, ...) |

Events raised today: `stream.hello`, `stream.lost`, `job.updated`, `feature.changed` (any feature in the state switching, whoever did it: Perch checks about once a second and straight after any command or link), and `setting.changed` (any change to the shared config, with the new revision; with the keys that changed, the scope and where the change came from). `device.*`, `display.changed`, `workspace.changed` and `macro.changed` arrive with their areas.

Limits and rules: 5 MiB request bodies on `/v2` (`/v1` keeps 1 MiB); 15 s to send headers and body; 30 s for any ordinary handler (then `timeout`, 504), except the event stream and `/v2/jobs/{id}/wait` which are exempt; at most 32 connections (the 33rd gets 503 `busy` with `Retry-After`); a failed token check waits 250 ms; one log line per request in `perch.log` (method, route template, status, time, request id; never a body, query, header or token). `PUT`/`POST` routes of config-backed resources take `If-Match: "<revision>"`; the revision is one counter for the whole config, bumped by every change whoever makes it (the settings window, a command, sync, an import). A job route can take `?wait=<seconds>` (up to 60) and an `Idempotency-Key` header.

### Tiers

| Tier | Who may call | |
|:--|:--|:--|
| `safe` | the token, links, shortcuts | harmless toggles and reads |
| `guarded` | the token; links only when "Let links run any command" is on; shortcuts after confirming (or when that switch is on) | runs things, launches things, sends keystrokes, writes hardware |
| `destructive` | the token only, never a link or shortcut | deletes, resets, forgets, restores, an import that replaces. Needs `confirm: true` (the tool sends it for `--yes`); without it the reply is `needs-confirmation` (428) listing what would happen, and nothing changes |

The old commands keep today's tiers (only `action.run`, `macro.run` and `workspace.run` are guarded). The router checks the tier, the channel and the switches in one place for every route.

### Exit codes of the perch tool

| Code | Meaning |
|:--|:--|
| 0 | done |
| 1 | general failure (`internal`, a job that finished `partial`, anything unmapped) |
| 2 | usage: bad flags, missing arguments |
| 3 | Perch is not running (no `automation.json`, dead process, nothing answering) |
| 4 | not authorised (the token was refused, after one re-read of `automation.json`) |
| 5 | `validation-failed` |
| 6 | `permission-denied` or `tier-denied` |
| 7 | `unsupported-on-platform` (also: Perch is older, or newer, than the tool) |
| 8 | `not-found` |
| 9 | timed out (`timeout`, or `--wait` or `--timeout` ran out; the job keeps running) |
| 10 | `conflict` or `busy` |
| 11 | the job was cancelled |
| 12 | `ambiguous` (a name or prefix matched more than one item; the candidates are listed) |
| 13 | `needs-confirmation` (run it again with `--yes`) |

The old commands now follow this table too: a command Perch refuses (`perch action nosuchaction`) exits 8 (not found) or 5 (refused) where it used to exit 1, and a value out of range (`perch keep-awake on --minutes 0`) is checked by Perch and exits 5 where the tool used to exit 2 itself. `perch ping` prints `Perch is running ({...})`. `perch help exit-codes` prints the table.

### The perch tool, new commands

`perch --help` (and `perch <command> --help` at every level, and `perch help <command or topic>`) print to stdout and exit 0. Unknown options are usage errors (exit 2, with a "did you mean"), except on the old commands, which warn on stderr for one release and then fail (`--lenient` or `PERCH_LENIENT=1` keeps the old behaviour).

```
perch version                        perch capabilities
perch doctor [--strict]              perch schema
perch events [--filter job.updated,device.*] [--since N] [--count N] [--timeout 30s] [--json]
perch job list | show <id> | wait <id> | cancel <id>
perch completion bash|zsh|fish|powershell        # the same scripts as the Mac tool (docs/conformance/golden/completion)
```

Global flags, before or after the command words: `--json`, `--envelope` (the whole envelope), `-q/--quiet`, `--timeout <30 | 30s | 2m>`, `-y/--yes`, `-w/--wait`, `--dry-run`, `--include-sensitive`, `--port <n>`, `--host-file <path to automation.json>`, `--launch`, `--fuzzy`, `--exact`, `--lenient`, `--no-color`. Names (workspaces, macros, devices, jobs) are looked up as an exact id, then an exact name, then a unique name prefix (`--fuzzy` adds "contains"); more than one match is `ambiguous` (exit 12).

`--json` on the old commands (`perch focus-dim toggle --json`, `set`, `get`, `action`, `macro`, `workspace run`, `state`, `commands`) prints the old v1 shape (`{"ok":true,"message":...,"value":...,"state":{...}}`; an error is `{"ok":false,"error":"...","code":"..."}`); with `--envelope`, `--wait` or `--dry-run` it prints the envelope instead. JSON is printed the way the Mac tool prints it (keys sorted, two-space indent, `"key" : value`; one line per event for `perch events --json`), so output from the two tools matches. On the new commands `--json` prints the reply's `data`, and on an error the `error` object, with the exit code set as usual.

`perch doctor` checks, in the tool: `connect.discovery` (the file), `connect.process` (a left-over file from a Perch that quit is reported with its path), `connect.ping`, `connect.token`, `version.api`, `version.tool`; and in Perch: `automation.switches`, `perm.*` (shown as skipped here: the Mac permissions do not exist on Windows), `win.elevation` (an elevated window cannot be moved by an unelevated Perch), `win.logiOptions` (Logi Options+ fights for the same buttons), `win.mouseAssistant`, `config.valid`, `display.count`, `device.connected`, `settings.registry`, `config.staleAutomationFile`, and then the seven checks that read facts from Perch (`token.file`, `engine.eventTap`, `device.access`, `display.layout`, `sync.reachable`, `backup.folder`, `disk.logs`: the table under "The host facts" below). That is 19 in Perch and 6 in the tool, in the same order and words as on the Mac. It never changes anything.

Parity with the Mac tool (done in the API v2 reconciliation): the two tools print the same bytes for the same replies. Usage errors are `perch: <message>`, `usage: <usage line>` and `Run "perch <command> --help" for details.`; `--dry-run` on a command that cannot preview is a usage error; enum words are matched exactly; `perch workspace run --name X` and `--id X` are hidden options of the shared table (`standsFor`), no longer a special case in the tool; `perch completion powershell` is in the shared enum; the not-running messages, doctor layout, capabilities, job text, event lines and `-q` rules are those of the Mac tool, pinned by `docs/conformance/cli/core/cli-output-*.json` and the help, topic and completion goldens. `config.valid` now runs `ConfigHealth` (a file that does not read, a `version` above 2, or a value out of range in the ring, keystrokes, keep awake, desktop, mirror, pointer tools, window tools or zoom tools settings); the server checks list and word the same as the Mac's. `GET /v2/version` is gone (the version is in `/ping` and `/v2/capabilities`, as on the Mac). The `/v1` error texts stay as they are.

### Macros (phase 5)

`perch macro list|show|create|update|rename|duplicate|delete|validate|export|import|run|status|stop|stop-all` and `perch keyboard list`, `perch keyboard macro list|show|export` are in the shared table (`docs/schemas/cli/macros.json`); the description, rules and examples are in `docs/perch-macros-format.md`, the shapes in `docs/schemas/macros.schema.json`. The module is `src/Perch.Pointer.Core/AutomationV2/Modules/Macros/` (`MacroApi`, `KeyboardMacroApi`, `MacrosModule`, pure, over the macro file JSON) and the app side is `src/Perch.Windows/Control/AutomationV2/HostBridge.Macros.cs` (`MacrosHostPart`): it reads and writes the macros through `PerchEngine.UpdateConfig` (what the Macros page does), a delete or a replacing import offers the page's Undo toast (`ConfigUndo` slice `Macros`, `UndoableEdit.Offer`), a run goes through `MacrosFeature.StartApi` and the `MacroRuntime` the buttons use, and the keyboard macros come from `KeyboardSync.Source` (so a keyboard shows macros once its pages have been opened and read). A macro job's progress is the step playing; its cancel (`perch job cancel`, `perch macro stop`) calls `MacroRuntime.StopAndWait`, which waits (at most 1.5 s) until the run has let go of every key and button before it answers. `macro.changed` for edits made in the page comes from a config watcher (`source: ui`, debounced).

The `/v1` bug is fixed on Windows too: `macro.run` said "Ran the macro X" when eight macros were already playing; it now answers `ok:false, error:"Too many macros are running."` (409) and `busy` on `/v2` (`MacroDispatcher.LastOutcome`, `MacrosFeature.RunLegacy`). Perch paused is "Perch is paused." (`busy`) as on the Mac. Unit tests: `Perch.Macros.Tests/ApiRunTests.cs` (starting once, busy, steps, stop and release), `Perch.Pointer.Tests/V2/MacroApiTests.cs` (the pure module) and the conformance cases `cases/macros/*`, `cli/macros/*`.
### Settings (API v2)

The settings area describes and changes the whole config model, not only the original ten keys. The descriptors are `docs/schemas/settings/<section>.json` (one entry per setting: key, type, range or allowed values, default, scope, tier, description, platforms), embedded in the app by `tools/gen_settings_tables.py`. A key is `<config section>.<field>` (`ring.diameter`, `keepAwake.lowBatteryPercent`, `desktop.dimStrength`), the same on the Mac and Windows; `device.<field>` is a field of one device's record and `computer.<field>` is a value of this PC that is never synced. The 232 descriptors are the same table on both platforms; `platforms` marks a key that exists on one only.

| Route | What it does |
|:--|:--|
| `GET /v2/settings` | the descriptors for this platform; filters `prefix`, `section`, `scope`, `tier`, `platform` (`mac`, `windows`, `all`), `q`; `values=true` adds the current value and `isDefault`; `limit` and `cursor` page it |
| `GET /v2/settings/{key}` | descriptor, current value, default, `isDefault` and scope. `?device=<id>` for a per-device key (and for the keys a mouse can override: `gate`, `effects`, `pointerSpeed`, `scroll`, where `scope.inherited` says whether the mouse has its own copy). A secret returns only `isSet` |
| `PUT /v2/settings/{key}` | body `{value, scope?}`. Types are strict (no `"on"` for a bool; add `?coerce=true` for text from a terminal), a value out of range is `validation-failed` and is never clamped, `null` unsets a key that can be unset. `If-Match` and `?dryRun=true` work |
| `DELETE /v2/settings/{key}` | puts the key back to its default (a mouse's own copy goes back to following the shared value) |
| `POST /v2/settings:validate` | `{changes:[{key, value, scope?}]}`: a dry run with a result per change and `wouldChange` |
| `POST /v2/settings:apply` | the same body (plus `ifMatch`): all or none, in one config update (one undo step), one `setting.changed` event |
| `POST /v2/settings:reset` | `{keys}`, `{key}`, `{section, device?}` or `{all:true}` |
| `GET /v2/settings:diff`, `GET /v2/settings:export?section=`, `POST /v2/settings:import` | settings that differ from their defaults; an export file (`kind: settings`, secrets never in it); an import (`onConflict` skip or replace; replace that overwrites anything is destructive and needs `confirm`) |

Every collection verb also answers with a slash instead of the colon (`/v2/settings/validate`). A legacy name (`scroll.direction`, `scroll.smooth`, `pointer.slowFactor`, `keep-awake.allowScreenSaver`, `focus-dim.mode`, `focus-dim.strength`, `keystrokes.sound`, `keystrokes.volume`; `keystrokes.showKeys` and `keystrokes.returnBell` are canonical already) is an alias of its canonical key and is accepted everywhere a key is, with its old value spellings (`system`, `allWindows`). `perch set` and `perch get` and `/v1` `setting.get` and `setting.set` keep working for the original ten, unchanged.

Tiers are per key. Presentation and behaviour values are `safe`; anything under `computer.sync` or `computer.backup`, every shortcut (`...KeyCode`, `...Modifiers`) and every key that writes a device is `guarded`; resetting everything is `destructive`. Secrets (`computer.sync.password`, `computer.sync.headers`, `computer.backup.passphrase`, `computer.automation.token`) are never returned (only `isSet`), exported, logged or written through the API. The automation switches (`computer.automation.enabled`, `.links`, `.linksAny`) can be read but not changed over the API.

A key that writes the device itself (`device.dpi`, `device.hapticLevel`, `device.cpiStages` and the rest of the `hardware-write` keys) returns a job: the change is stored and handed to Perch's own device writer, and the job finishes when that is done (it does not wait for the device). It cannot be in a batch. Per-device values need `?device=<id>` or a body `scope`.

On Windows: `sharedWheel.smoothScroll.quantum` and `device.smoothScroll.quantum` (the smallest scroll step) exist only here, as do `computer.appearance.trayPicture` and `computer.appearance.trayAwakeStyle`; the Mac's menu bar, font, Dock and haptics keys are not available (they answer `unsupported-on-platform`). Resetting the whole config is not built on Windows yet: `capabilities.features.wholeConfigReset` is `available: false` and `POST /v2/settings:reset {all:true}` answers `unsupported-on-platform`. No safety copy is saved before an import that replaces values.

The Windows host (`HostBridge.Settings.cs`) writes the config with one `PerchEngine.UpdateConfig` per request, exactly as the settings window does; the module (not the engine hook) raises `setting.changed`, with the keys, the scope and the source (`api`, or `cli` when the tool sent `X-Perch-Client: cli`). Per-computer values raise the event without changing the revision.

### How an area adds itself

Each area (settings, workspaces, macros, devices, windows, diagnostics, extras) is one `IAutomationModule` in `src/Perch.Pointer.Core/AutomationV2/Modules/<Area>/`, listed on one line of `AutomationV2/AutomationModules.cs`. It gives the core its routes, commands, job kinds, event types, capabilities, doctor checks and schemas from its own file; the core does auth, limits, tiers, the envelope, revision, idempotency and logging. The Windows host (`src/Perch.Windows/Control/AutomationV2/HostBridge.cs`) hands the module the app through a narrow interface of its own (`host.Service<IWorkspacesHost>()`), registered in `AutomationHostParts.Attach`. The tool's commands are entries in `docs/schemas/cli/<area>.json` (embedded in the tool), so a command is one JSON entry; help, `perch schema` and completion come from the same table.

```csharp
public sealed class WorkspacesModule : IAutomationModule
{
    public string Id => "workspaces";
    public void Register(ModuleBuilder b)
    {
        b.Area(() => new Capability(true));
        b.JobKind("workspace.run"); b.EventType("workspace.changed");
        b.Get("/v2/workspaces/{ref}", ctx => { var w = ctx.Resolve(Items(ctx), ctx.Param("ref"), "workspace", x => x.Id, x => x.Name); return RouteResult.Ok(ToJson(w)); }, revisioned: true);
        b.Post("/v2/workspaces/{ref}/run", Tier.Guarded, ctx => RouteResult.Accepted(ctx.Jobs.Launch("workspace.run", target, h => Run(h, ctx))), async: true, dryRun: true, body: new[] { "target" });
        b.Delete("/v2/workspaces/{ref}", Tier.Destructive, ctx => { ctx.Effects.Add("Deletes the workspace."); ctx.UndoNote = "Settings, Undo"; return ctx.DryRun ? RouteResult.Ok(plan) : Delete(ctx); });
    }
}
```

## API v2: actions, displays and windows

The same routes, ids, targets, errors and `perch` commands as the Mac (see `docs/perch-automation.md`, "API v2: actions, displays and windows", and `docs/cli-api-v2.md` section 9); the cases in `docs/conformance/cases/windows/` run on both. The pure module is `src/Perch.Pointer.Core/AutomationV2/Modules/Windows/`; the Win32 host is `src/Perch.Pointer/WindowTools/WindowsAreaHost.cs`, attached in `src/Perch.Windows/Control/AutomationV2/HostBridge.Windows.cs`.

What differs from the Mac:

- **Ids.** A display id is `d-` plus the first 12 hex digits of the SHA-256 of the monitor's device path (the EDD interface path, which names the monitor itself and so survives restarts and moving it to another port); a window id is `w` plus the HWND as a decimal, which lasts while the window exists. Frames are physical pixels in virtual-screen coordinates (per-monitor DPI aware, as the layout runner is), y down; `scale` is the monitor's DPI over 96 and `pixels` is its size in pixels. `usable` is the work area (without the taskbar).
- **Ordinary windows.** Visible, not cloaked, not a tool window, not the shell, no owner; the same test Workspaces capture uses. `layer` and `fullscreen` are heuristics. All UWP windows share the `applicationframehost.exe` app key, so `--app` by name groups them.
- **Layouts on a chosen window.** The front-window path is unchanged (`WindowLayoutRunner.Run(actionId)`, the Win+arrow keys for the halves). With a target, every layout is worked out by `WindowLayouts.Target` and the window is placed by handle, read back and said again once (Windows resizes a window for the new monitor's scale when it changes monitor). A maximised window is restored first, as for the front window.
- **Elevated windows.** An elevated window cannot be moved by an unelevated Perch: `canMove` is false, `elevated` is true, and place, layout and minimise answer `permission-denied` with `details.permission: "unelevated-window"` (`capabilities.features.elevatedWindowMove` says whether Perch could). Run Perch as administrator to move them.
- **Focus.** Windows may refuse to give another process the foreground; Perch attaches to the foreground thread to ask, and when Windows still refuses the call succeeds with `frontmost: false`.
- **Always On Top** is a real topmost window (`mode: "topmost"`); no permission is needed. Titles are always available.
- **`display.changed`** is raised from `SystemEvents.DisplaySettingsChanged` (debounced 300 ms): `{count, displays[]}`, no windows or titles.
- **Not on Windows:** App Expose, next and previous window of an app, hide app, hide others, the Dock and Look Up, and the screenshot timer (`platforms.windows: false` in `perch action list`; running one is `unsupported-on-platform`).

## Conformance and tests

The unit tests (`tests/Perch.Pointer.Tests`) cover the router, jobs, events, tiers, lookup, revision, the tool's parser and help, the tool against a real loopback server, and the HTTP transport (limits, streaming, long poll, connection cap). `AutomationV2ConformanceTests` runs every case in `docs/conformance/cases` against the same router the app uses (no sockets), so a rule that the Mac and Windows must share is checked once, in JSON. `tools/remote-test/api-v2-smoke.ps1` runs the new routes and commands on a real PC.

### Real-PC checklist (not done yet; the server has never run on a PC)

1. `perch version`, `perch doctor`, `perch capabilities`: doctor should pass, with `win.elevation`, `win.logiOptions` and `win.mouseAssistant` telling the truth about this PC.
2. `perch events` in one window, then switch Focus Dim from the tray, from `perch focus-dim toggle` and from a `perch://` link: each should print a `feature.changed` line within about a second.
3. Leave `perch events --timeout 60s` running while the Stream Deck polls: the heartbeat should keep it alive and `perch.log` should not fill with `/v1/state` lines.
4. Change a slider in Settings: `perch events --filter setting.changed` shows an event with a new revision.
5. `curl.exe -i -H "Origin: http://x" http://127.0.0.1:47615/ping` is 403; the same with a wrong `Host` is 403; a 6 MB body to any `/v2` POST is 413.
6. Quit Perch while `perch events` runs: it exits 3.
7. Known gaps on Windows today: the Windows `/v1` error texts differ from the Mac's (they are frozen, and the conformance cases accept either with `$string`).
8. Windows area (never run on a PC): `perch display list` shows each monitor once with its real name, work area and scale; unplug a monitor and `perch events --filter display.changed` prints an event within a second; `perch window list` shows your windows front to back (an elevated window has `canMove: false`).
9. `perch window snap left --app notepad` moves Notepad's front window even when another window is in front; then `perch window restore --app notepad` puts it back. Do the same with a window on a second monitor with a different scale and check the result is not the wrong size.
10. `perch window pin --app notepad`, then open something over it: it stays on top; `perch window pinned` lists it; `perch window unpin --app notepad` releases it. `perch window focus --app notepad` raises a minimised window.
11. Run an elevated Command Prompt, then `perch window snap left --app cmd`: exit 6, "unelevated-window". Start Perch as administrator and it moves.
12. Macros (phase 5), with a harmless macro only (a wait, no keys, no text): `perch macro create "Pause" --steps-file -` with `[{"type":"wait","ms":2000}]`, then `perch macro run Pause --wait` (exit 0, result `finished`); `perch macro run Pause` then `perch macro status` then `perch macro stop Pause` (the job ends `cancelled`); `perch macro run Pause` twice quickly (the second is exit 10, "already playing"); `perch macro delete Pause --yes` and the Undo toast in the Macros page for ten seconds. Open the Macros page while `perch events --filter macro.*` runs and rename a macro: a `macro.changed ... update` or `rename` line follows about half a second later (source `ui`). Make a macro with a **Hold Shift** step and a long wait and check, with the On-Screen Keyboard or a text box, that `perch macro stop` and `perch job cancel` let Shift go at once. `perch macro export --out m.json`, then `perch macro import --from-file m.json --on-conflict replace --yes` (Undo toast).
13. Keyboard macros: with a VIA or Vial keyboard plugged in and its Macros page opened once, `perch keyboard list` shows it with `macrosRead: true` and `perch keyboard macro show <board> 0` shows slot 0. Not yet opened: `macrosRead: false` and no slots. `perch keyboard macro set ...` exits 7 (not available in this release).

### Devices, bindings and profiles (phase 6)

The devices area (`windows/src/Perch.Pointer.Core/AutomationV2/Modules/Devices/`, bound to the app in `windows/src/Perch.Windows/Control/AutomationV2/HostBridge.Devices.cs`) adds `perch device list|show|controls|rename|forget`, `perch binding list|show|add|set|remove|move|clear|export|import`, `perch profile list|show|add|remove|active` and `perch keyboard keymap show`, with the same ids, JSON and exit codes as the Mac (`docs/cli-api-v2.md` sections 5.1, 9 and 13; the binding id is `<device>~<app>~<trigger id>`, for example `istPro~~hidBit-6` or `istPro~chrome.exe~hidBit-6`). The tests are `windows/tests/Perch.Pointer.Tests/V2/DevicesApiTests.cs` (the same cases as the Mac's `DevicesApiTests.swift`), the shared `cases/devices` and `cli/devices` conformance cases over `hosts/devices.json` (`V2/DevicesTestSupport.cs` is the fake host).

```
perch device list --connected
perch binding list --device istPro --app chrome.exe --effective
perch binding add --device istPro --trigger hidBit-6 --action missionControl
perch binding add --device istPro --app chrome.exe --trigger hidBit-5 --action shortcut:ctrl+t
perch profile add --app notepad.exe --device istPro
perch profile active
```

How it is built. `DevicesHostPart` reads and writes `AppConfig.Bindings` and `.Profiles` through `PerchEngine.UpdateConfig` (one config change: the file, sync, the revision and `setting.changed` follow) and offers Undo with `UndoableEdit` for a removal, a clear and a replacing import. Devices come from every feature's `Devices()` through `FeatureHost.AllDevices()` (so Logitech mice, keyboards and the touchpad are there), with the Other mice registry's name, maker and USB ids; battery, firmware and how a Logitech device connects are read from the status line the feature shows (`DeviceSubtitle`, tested), and are `null` where a device does not say. Controls are `ControlCatalog.For(device)`, so a Logitech mouse lists its own controls. A shortcut given as text is stored as the Windows chord text (`WinChord`; `cmd` acts as Ctrl, as a shortcut recorded on a Mac does, and `alt` is Alt); a shortcut recorded on a Mac (a key code and modifiers) is kept as it is and shown as the Windows chord. Whether an action runs here is the engine's own `ActionPlanner.WhyNot`. **An app is a lower-case program name** (`chrome.exe`, `AppProfiles.IdFor`): a Mac bundle id is `validation-failed` with `not-an-app-here`. Rename and forget use the Other mice page's `DevicesFeature` services; forget also removes the device's settings, overrides and app profiles from the config (`ConfigEdits.ForgetDevice`), which that page does not do today, with one Undo for both. `device.connected`, `device.disconnected` (with `family`), `device.changed` and `binding.changed` are raised from `FeatureHost.DevicesChanged` and `PerchEngine.ConfigChanged`.

`keyboard keymap show` reads the keymap the keyboards feature already holds (`KeyboardSync`): a keyboard that is not connected, or whose keys have not been read, answers `unsupported-on-platform`.

Not done: hardware writes, keyboard key writes, `device ignore|register|health`, profile switching (there is none: see `perch help profile`).

## Workspaces over the API (v2)
Same commands, routes, JSON and ids as the Mac (`docs/workspaces.md`, "Command line and API"). Windows specifics: an item's target is its `windows.exe`; plan and run rectangles are physical pixels (`unit: "pixels"`); display ids are `d-` plus 12 hex of the SHA-256 of the monitor device path; window ids are `w` plus the HWND in decimal; a window of an elevated program is reported `skipped` (`elevated-window`) because an unelevated Perch cannot move it; `candidates` and `capture` need no permission. `perch workspace run <name>` starts a job (`--wait` follows it); the `workspace.run` command and `perch://` link still reply at once. The API's `centre-half` layout is the full-height centred half (the page's own "Centre half" preset is a smaller centred box). Not yet checked on a real PC: display ids, Undo toasts for API deletes, run/cancel against real windows, and `workspace.changed` events from edits in the page.

## Extras and diagnostics (phases 8 and 9)

The same routes, JSON, ids and messages as the Mac (`docs/cli-api-v2.md` section 9.1; the user guide is `../docs/cli.md`). The pure rules are `src/Perch.Pointer.Core/AutomationV2/Modules/Extras` (the area) and `.../Diagnostics` (the extra doctor checks, `GET /v2/log`, the secret filter); the 40 shared cases in `docs/conformance/cases/extras` and `.../diagnostics` run against them with a fake host (`tests/Perch.Pointer.Tests/V2/FakeExtrasHost.cs`). The Windows host is `src/Perch.Windows/Control/AutomationV2/HostBridge.Extras.cs`; Backup, Sync, History and Health are answered by `src/Perch.Sync/SyncExtras.cs`, next to the services the pages use, so the safety copies, History snapshots, revisions, Undo and events are the app's own.

### Routes

| Route | Tier | What it does here |
|:--|:--|:--|
| `GET /v2/keep-awake`, `GET/POST /v2/keep-awake/schedules`, `PATCH/DELETE /v2/keep-awake/schedules/{id}` | safe, guarded | The Keep Awake service and the `keepAwake.schedules` list. Writes go through `UndoableEdit` and `PointerConfig.UpdateKeepAwake` (one undo step, the revision bump, sync); a delete offers the page's own Undo toast. `mode` is `manual`, `app` or `schedule`. |
| `GET /v2/backups`, `GET /v2/backups/{ref}`, `POST /v2/backups` (job `backup.create`), `POST /v2/backups/{ref}/restore` (job `backup.restore`) | safe, guarded, destructive | `BackupService`. A backup is found by its file name in the backup folder (a request never names a path). Restore is the Restore button: a History snapshot of each device and a whole safety copy first, keyboards set aside (never written), sealed macros opened only with the passphrase saved on this PC. |
| `GET /v2/sync`, `POST /v2/sync:now` (job `sync.now`) | safe, guarded | `SyncService`. One round, as Sync now. |
| `GET /v2/history`, `/v2/history/{device}`, `/v2/history/{device}/{snapshot}`, `POST /v2/history/{device}`, `POST .../restore` (job `history.restore`) | safe, guarded, destructive | `HistoryService`. A keyboard snapshot is restorable only while the keyboard is on a cable and Perch has read it this session; the restore is the keyboards feature's checked, read-back path. |
| `GET /v2/health`, `GET /v2/health/{device}` | safe | Battery readings and the Health page's estimate; key use for a keyboard whose key counting is switched on. |
| `GET /v2/home/quick-actions`, `PUT` (and `POST ...:reset`) | safe, guarded | The `global/home` list, through the same update path as the Home page. |
| `GET /v2/mirror/cameras`, `GET /v2/break` | safe | Camera list (never opened) and the break timer. |
| `GET /v2/log?lines=&grep=` | safe | The tail of `perch.log`, filtered. |

`GET /v2/doctor?check=a,b` runs only the checks whose id is `a` or starts with `a.`; an id nobody has is `not-found` (kind `check`). `GET /v2/state` gains `details` and `firstRun`, and `breakTimer.on` is now true while a break is showing.

### Safety rules

- **Backups.** The API never takes or returns a passphrase. A backup is sealed with the passphrase saved on this PC (Backup and Sync) and only when "include macros" is on; with none saved the macros are left out and the job's `notes` say so. A restore that had to leave sealed macros out finishes as `partial`.
- **Sync.** `GET /v2/sync` shows the server's host name only (a port if one was typed): never the user name, password, headers, path or query. `detail` and `error` pass through the secret filter. Setting up the server and the password stay in the app (`computer.sync.*` settings; the password and headers are write-only).
- **History and Health.** Key use is totals only (days, presses, suspected double types) and only for a keyboard whose owner switched counting on; a keyboard with it off shows `{counting: false}`. Never a per-key count, never what was typed.
- **The log.** `perch.log` lines go through `SecretFilter` (the same expressions as the Mac) with the running automation token added, then `grep` is matched against the filtered text.
- **No fakes.** A feature this build cannot do answers `unsupported-on-platform` and says why in `capabilities.features.extras.<name>`. On Windows that is `backup`, `sync`, `history` and `health` until Backup and Sync has started ("Backup and Sync has not started yet."), and `mirror` when this build has no camera source. Everything else is available.

### The host facts (what the extra doctor checks read)

| Check | Fact on Windows |
|:--|:--|
| `token.file` | `automation.token` in the data folder: exists, and its text equals the token the server uses. `ownerOnly` is unknown (Windows keeps it in the person's own AppData folder), so the "readable by others" warning never shows. |
| `engine.eventTap` | The input hook is installed. Unknown (`skip`) while Perch is paused. |
| `device.access` | Refused device opens found in this run's `perch.log` (the IST Pro channel, a keyboard's VIA channel, a Logitech HID++ channel), with the Windows error, and the device's id (the one `perch device list` shows) when the name in the log matches exactly one device Perch lists. `skip` when there is no log. |
| `display.layout` | The displays of the windows area; two with the same frame warn. |
| `sync.reachable` | A TCP connection to the sync server's host, up to 3 seconds. Nothing is sent: no request, no credentials. Only the host name is shown. |
| `backup.folder` | The folder exists, is not read-only and its drive is ready. Nothing is written to find out (a probe file would sync from a cloud folder), so a folder that refuses writes for another reason is not caught. |
| `disk.logs` | `perch.log` size (Perch keeps 2 MB per file, so the 50 MB warning is for a folder somebody grew by hand) and free space on the config volume. |

### Events

`home.changed` (also for a Home edit made in the app, source `ui`; the API's own edits publish it once, from the module), `sync.changed` (`{state, lastSynced?, detail?}`, on each state change: off, idle, syncing, error, conflicts, needs-choice; detail filtered) and `backup.created` (`{id, name, size, automatic, source}`: `ui`, `api`, `cli` or `automatic`; raised for any backup file Perch writes, the daily one included). `device.connected`, `device.disconnected` (with `family`), `device.changed` and `binding.changed` come from the devices area (`DevicesHostPart`, watching the shell's device list and `PerchEngine.ConfigChanged`), and from nothing else, so each event is published once. The `id` in a device event is the same id `perch device list` and the `device.access` doctor check use.

### Real-PC checklist (extras and diagnostics; none of it has run on a PC)

1. `perch doctor`: the seven new checks appear after `config.staleAutomationFile`. `token.file` passes; `engine.eventTap` passes (and is `skip` while Perch is paused from the tray); `display.layout` lists each monitor; with sync off `sync.reachable` is `skip`; `disk.logs` shows the log size and free space. Run Logi Options+ (or the ELECOM Mouse Assistant) so Perch cannot open a device's channel, then restart Perch: `device.access` names the device. `perch doctor --check sync` prints only the two sync checks; `perch doctor --check nope` exits 2 and lists the ids. `perch doctor --fix` with Perch quit removes `automation.json` and `automation.token` and says so.
2. `perch log tail --lines 20` and `--grep sync` while Perch is writing the log (the file is open for append: it must not fail or stall). Put a fake `password=hunter2` into a line (a sync test with a wrong password logs one): it shows `password=***`.
3. `perch backup list` shows the backup folder and files newest first; `perch backup now` writes a file and a `backup.created` event (`perch events --filter backup.*`) with source `api` or `cli`; the Backup and Sync page's own button and the daily backup raise the same event with source `ui` or `automatic`. `perch backup inspect <name>` matches what the page's restore preview says.
4. `perch backup restore <name> --dry-run`, then `--yes` on a scratch config: the safety copy path is printed, each mouse gets a "Before a restore" snapshot, keyboards are listed under `keyboardsWaiting` and nothing is written to a keyboard. With "include macros" on and no passphrase saved the result is `partial` and `macros` is `left-out`.
5. With a WebDAV server set up: `perch sync status` (host only), `perch sync now --wait`, and `perch events --filter sync.*` prints `syncing` then `idle`. Make a conflict (change the same item on two PCs): the job finishes `partial`, state `conflicts`. Turn sync off: `perch sync now` is exit 5, "Sync is off.". Point it at an address that does not answer: `perch doctor --check sync.reachable` warns after about 3 seconds and never shows the user name.
6. `perch history list` and `perch history snapshots <device>`; `perch history show <device> <snapshot>` matches the History page's "Restoring this would change" list; `perch history save <device> --note "before"`; `perch history restore <device> <snapshot> --yes --wait` puts it back and leaves a "Before a restore" snapshot. A keyboard that is not on a cable: `restorable: false`. A keyboard on a cable that Perch has read: the restore reads it back, and a mismatch makes the job `partial`.
7. `perch health list`: a Logitech mouse with readings shows percent, readings and an estimate (after a few hours of readings); a keyboard shows `counting: false` until key counting is switched on in its Health page, then totals only.
8. `perch home list`, `perch home set mirror keep-awake`, then open the Home page: the tiles follow. Edit the list in the app while `perch events --filter home.*` runs: a `home.changed` line with source `ui`. `perch home reset`.
9. `perch keep-awake status`; `perch keep-awake schedule add "weekdays 09:00 to 17:00"`, `... disable 1`, `... remove 1` (the Keep Awake page shows the Undo toast, and Undo puts the schedule back in its place). `mode` reads `manual`, `app` or `schedule` to match how it was turned on.
10. `perch mirror cameras` lists cameras without turning one on (no camera light, no permission prompt); with Windows camera access off for desktop apps it still lists them (`permission` is `unknown` on Windows). `perch break status` while a break is showing: `running`, then `expired` with `overSeconds`.
11. `perch state --json` has `details` and `firstRun`, and `breakTimer.on` is true during a break.

