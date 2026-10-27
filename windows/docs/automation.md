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

Events raised today: `stream.hello`, `stream.lost`, `job.updated`, `feature.changed` (any feature in the state switching, whoever did it: Perch checks about once a second and straight after any command or link), and `setting.changed` (any change to the shared config, with the new revision; the keys are empty until the settings area names them). `device.*`, `display.changed`, `workspace.changed` and `macro.changed` arrive with their areas.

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

`perch doctor` checks, in the tool: `connect.discovery` (the file), `connect.process` (a left-over file from a Perch that quit is reported with its path), `connect.ping`, `connect.token`, `version.api`, `version.tool`; and in Perch: `automation.switches`, `perm.*` (shown as skipped here: the Mac permissions do not exist on Windows), `win.elevation` (an elevated window cannot be moved by an unelevated Perch), `win.logiOptions` (Logi Options+ fights for the same buttons), `win.mouseAssistant`, `config.valid`, `display.count`, `device.connected`, `settings.registry`, `config.staleAutomationFile`. It never changes anything.

Parity with the Mac tool (done in the API v2 reconciliation): the two tools print the same bytes for the same replies. Usage errors are `perch: <message>`, `usage: <usage line>` and `Run "perch <command> --help" for details.`; `--dry-run` on a command that cannot preview is a usage error; enum words are matched exactly; `perch workspace run --name X` and `--id X` are hidden options of the shared table (`standsFor`), no longer a special case in the tool; `perch completion powershell` is in the shared enum; the not-running messages, doctor layout, capabilities, job text, event lines and `-q` rules are those of the Mac tool, pinned by `docs/conformance/cli/core/cli-output-*.json` and the help, topic and completion goldens. `config.valid` now runs `ConfigHealth` (a file that does not read, a `version` above 2, or a value out of range in the ring, keystrokes, keep awake, desktop, mirror, pointer tools, window tools or zoom tools settings); the server checks list and word the same as the Mac's. `GET /v2/version` is gone (the version is in `/ping` and `/v2/capabilities`, as on the Mac). The `/v1` error texts stay as they are.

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

## Conformance and tests

The unit tests (`tests/Perch.Pointer.Tests`) cover the router, jobs, events, tiers, lookup, revision, the tool's parser and help, the tool against a real loopback server, and the HTTP transport (limits, streaming, long poll, connection cap). `AutomationV2ConformanceTests` runs every case in `docs/conformance/cases` against the same router the app uses (no sockets), so a rule that the Mac and Windows must share is checked once, in JSON. `tools/remote-test/api-v2-smoke.ps1` runs the new routes and commands on a real PC.

### Real-PC checklist (not done yet; the server has never run on a PC)

1. `perch version`, `perch doctor`, `perch capabilities`: doctor should pass, with `win.elevation`, `win.logiOptions` and `win.mouseAssistant` telling the truth about this PC.
2. `perch events` in one window, then switch Focus Dim from the tray, from `perch focus-dim toggle` and from a `perch://` link: each should print a `feature.changed` line within about a second.
3. Leave `perch events --timeout 60s` running while the Stream Deck polls: the heartbeat should keep it alive and `perch.log` should not fill with `/v1/state` lines.
4. Change a slider in Settings: `perch events --filter setting.changed` shows an event with a new revision.
5. `curl.exe -i -H "Origin: http://x" http://127.0.0.1:47615/ping` is 403; the same with a wrong `Host` is 403; a 6 MB body to any `/v2` POST is 413.
6. Quit Perch while `perch events` runs: it exits 3.
7. Known gaps on Windows today: no display-change events, `breakTimer` in `/v2/state` is always off, a macro that is busy still replies "started" on `/v1` until the Macros area reports it, the Windows `/v1` error texts differ from the Mac's (they are frozen, and the conformance cases accept either with `$string`).
