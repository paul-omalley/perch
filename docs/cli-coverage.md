# Perch CLI and automation coverage matrix

Audit date: 2026-10-27. Read-only audit of the working tree: nothing was built, run or changed except this file. Every claim comes from reading code; file paths are given so each can be checked. Nothing here was run against a live Perch, and the Windows server, tool and `perch://` handler are described by `windows/docs/automation.md` as "not run on a real PC yet", so Windows behaviour below is what the code says, not what a PC was seen to do.

Purpose: this is the contract for the build that fills the gaps. It says what the `perch` tool and the local control server can do today, what the app can do that they cannot, and what to build, in what order.

How to read the tables:

* **Mac** and **Windows** columns say whether the underlying *app feature* exists on that platform (`Y`, `N`, or `Y*` with a note). The proposed CLI is meant to cover both.
* **Kind** is one of: `lacks CLI` (the app already does this through a service or model; it only needs a command and a server route) or `new feature` (the app cannot do this today, so product code is needed first).
* Paths are relative to the repository root (`~/Developer/trackball-remapper`). `win/` means `windows/src/`.

---

## 1. What exists today

### 1.1 Pieces

| Piece | Mac | Windows |
|:--|:--|:--|
| The `perch` tool | `Sources/PerchCLI/main.swift` (96 lines, own SwiftPM target, imports `RemapperCore`). Copied to `Contents/Resources/bin/perch` by `scripts/build-app.sh` line 45 to 47. | `win/Perch.Cli/Program.cs` (37 lines) plus all logic in `win/Perch.Pointer.Core/AutomationCli.cs`. Ships as `perch.exe` in the `cli` folder under the install folder (not beside `Perch.exe`: case-insensitive file names). |
| Shared command catalogue and parsing | `Sources/RemapperCore/Automation.swift`, `AutomationShortcuts.swift` | `win/Perch.Pointer.Core/Automation.cs` (mirror, kept in step by hand), `AutomationExamples.cs` |
| Server | `Sources/TrackballRemapper/Automation/AutomationService.swift` (NWListener, hand-written HTTP/1.1) | `win/Perch.Pointer.Core/AutomationServer.cs` (Route, RunCommand) plus `win/Perch.Windows/Control/AutomationService.cs` (link pipe, files) |
| Command executor | `Sources/TrackballRemapper/Automation/AutomationExecutor.swift` | `win/Perch.Windows/Control/WindowsAutomationHost.cs` (`IAutomationHost`) |
| `perch://` links | `AppDelegate.application(_:open:)` (line 594) then `AutomationExecutor.open(link:)` | `Perch.exe --link "perch://..."` handed over a private named pipe (`Program.cs` line 51) |
| Apple Shortcuts | `Sources/TrackballRemapper/Shortcuts/PerchIntents.swift`, `PerchIntentSupport.swift` (12 intents; built but not indexed by macOS on ad-hoc signed builds, per `docs/perch-automation.md`) | none (Power Automate Desktop runs `perch.exe` or a link) |
| Stream Deck plugin | `streamdeck/com.paulomalley.perch.sdPlugin` (Node, one plugin for both platforms, 22 actions in `manifest.json`) | same plugin |
| Protocol docs | `docs/perch-automation.md` (the shared contract) | `windows/docs/automation.md` |

### 1.2 Discovery and auth

* `automation.json` holds `{port, token, pid, version, platform}`. Mac: `~/Library/Application Support/TrackballRemapper/automation.json` (mode 0600). Windows: `%APPDATA%\Perch\automation.json`. The tool deletes nothing; it treats a file whose `pid` is dead as "not running" (Mac `kill(pid,0)`, Windows `Process.GetProcessById`).
* Token: 32 random bytes as 64 hex characters, kept in `automation.token` beside it, per computer, never synced. Compared in constant time (Mac `AutomationService.matches`, Windows `CryptographicOperations.FixedTimeEquals`). A new token can be made in Settings.
* Port 47615, or any free port; the discovery file is the source of truth.
* Listener binds `127.0.0.1` only. Any request with an `Origin` header gets 403; any `Host` other than `127.0.0.1:<port>` or `localhost:<port>` gets 403.
* The tool can only be pointed at a different data folder on Windows (`PERCH_AUTOMATION_DIR`, `Program.cs` line 12). The Mac tool has no override.

### 1.3 Endpoints (identical on both)

| Request | Auth | Reply |
|:--|:--|:--|
| `GET /ping` | none | `{"app","version","platform"}` (no API version, no capabilities) |
| `GET /v1/state` | token | features (11 booleans with optional `detail` and `endsAt`), `paused`, and `settings` (10 keys) |
| `GET /v1/commands` | token | array of `{id,title,safety,args,summary}`. `args` is a list of names only: no types, no required flag, no allowed values |
| `POST /v1/command` | token | body `{"command","args"}`; reply `{ok,message,value?,state}` or `{ok:false,error}` |

Differences: a wrong method on a known path is 405 on Windows and 404 on Mac. Body limit on Mac is 64 KB (413 above that, `AutomationService.receive`); the Windows limit was not found in the code read. There is no pagination, no ETag, no request id, no long poll, no event stream, no job resource.

### 1.4 Permission tiers

Only two exist (`AutomationSafety` in `Automation.swift` and `Automation.cs`):

* `safe` (all toggles, `zoom.show`, `draw.show`, `break.*`, `perch.*`, `setting.get`, `setting.set`, `spotlight.show`, `mouse-jump.show`, `always-on-top.*`, and on the Mac every `teleprompter.*` but `teleprompter.load`). Allowed from the server with the token, and from `perch://` links when "Allow perch:// links" is on (default on).
* `guarded` (`action.run`, `macro.run`, `workspace.run`, and on the Mac `teleprompter.load`). Server with token; links only if "Let links run any command" is on (default off). Apple Shortcuts asks for confirmation per action unless that switch is on (`Automation.shortcutDecision`).

There is no read-only tier, no destructive tier, and no per-setting tier. `setting.set` is `safe`, so a `perch://setting/set` link can change any key in the settings list without a confirmation. Today that is ten harmless keys; extending the list to the rest of the config would let a web page open a link that changes, for example, a sync folder. See section 4.6.

### 1.5 Commands today (36 toggle ids plus 14 others = 50 ids)

Source: `Automation.commands` (identical ids in `Automation.cs`). 12 toggle features each give `.on`, `.off`, `.toggle`: `keep-awake`, `focus-dim`, `hide-desktop`, `mirror`, `keystrokes`, `cursor-ring`, `key-caps`, `key-sound`, `cursor-wrap`, `auto-hide-cursor`, `spotlight` ("Find my pointer"), `always-on-top` (36 ids). Plus `spotlight.show`, `mouse-jump.show`, `zoom.show`, `draw.show`, `break.start`, `break.stop`, `perch.pause`, `perch.resume`, `perch.toggle`, `setting.get`, `setting.set`, `action.run`, `workspace.run`, `macro.run` (14 ids). 50 ids in all.

Added later, Mac only (docs/teleprompter.md): `teleprompter.show`, `.hide`, `.toggle`, `.play`, `.pause`, `.toggle-play`, `.speed`, `.jump`, `.open` (safe) and `.load` (guarded), so the Mac has 60 ids and Windows keeps 50.

Arguments the server understands: `keep-awake.on` takes one of `minutes` (1 to 10080), `until` (typed time such as `5pm`), `app` (an open app name); `break.start` takes `minutes` 1 to 180; `setting.*` takes `key` and `value`; `action.run` and `macro.run` take `id`; `workspace.run` takes `id` or `name`. **Unknown argument names are silently ignored** (`Automation.problem(with:)` only checks the arguments it knows), so `perch keep-awake on --minuts 30` turns Keep Awake on for the default time and reports success.

### 1.6 The `perch` tool: grammar

| Form | Becomes | Notes |
|:--|:--|:--|
| `perch <feature> <verb> [--name value ...]` | `<feature>.<verb>` with args | `--flag` alone is `true`; `--name=value` works; numbers and on/off/yes/no are coerced to numbers and booleans (`Automation.fromArguments`) |
| `perch set <key> <value>` / `perch get <key>` | `setting.set` / `setting.get` | |
| `perch action <id>` | `action.run` | |
| `perch macro <name...>` | `macro.run` | words after `macro` are joined into one name |
| `perch workspace run <name...>` | `workspace.run` | the only `workspace` verb; `--id` and `--name` also work |
| `perch state` / `perch commands` / `perch ping` | the GET endpoints | |
| `--json` | raw reply | `--launch` starts Perch first and waits up to 10 seconds |

A single argument holding several words (`"focus-dim toggle"`, as Shortcuts passes text) is split like a shell would.

### 1.7 Output, exit codes, errors, help

| Aspect | Mac tool | Windows tool |
|:--|:--|:--|
| Success output | the reply `message`, one line; `get` prints the value alone; `state` always pretty-printed | same; `state` pretty-printed unless `--json` (then compact) |
| `--json` | prints the reply (pretty); exit 0 only when `ok` is true | prints the body as sent (compact); exit 0 when HTTP 200 |
| Exit codes | 0 ok, 1 refused or failed, 2 bad usage, 3 not running, 4 not authorised | same five |
| Server 400 | exit 2 (`status == 400`) | exit 1 (any non-200); exit 2 only for a mistake caught locally before sending |
| Server 500 | exit 1. The executor returns a failure for user mistakes too (unknown action id, missing workspace, paused), so these are 500s | 400 for a mistake in the request (`AutomationResult.Bad`), 500 only for `Failed` |
| Error text | plain text on stderr, no prefix | `perch: ` prefix, stderr |
| Help | `perch help`, `--help`, `-h` print a 5-line usage to **stdout**, exit 0; no arguments prints the same to stdout and exits 2 | `--help` prints a 17-line usage to **stderr** and exits 2 (should be 0); better text, lists every feature |
| Per-command help | none | none |
| `--version` | none | none |
| 401 handling | exits 4 | re-reads `automation.json` once and retries (token changed on restart), then exits 4 |
| Timeout | 15 s | 10 s |
| Completion | none | none |

Help quality: both are a flat list of examples. Neither says which arguments each command takes, what values are allowed, which commands are guarded, or what the exit codes mean. `perch commands` is the only discovery route and shows a one-line summary.

### 1.8 Other front doors (what they use)

* **`perch://<feature>/<verb>?<args>`**: the same command ids and coercion. Needs no token. Allowed by tier (see 1.4). Gives no output, only an on-screen notice.
* **Stream Deck plugin** (`streamdeck/.../bin/plugin.js`, `core.js`): polls `GET /v1/state` about once a second and posts `/v1/command`. It needs the state and command shapes to stay as they are. It cannot light the Break Timer (no break in state) or list workspaces (state has none), so the Workspace button takes a typed name. `streamdeck/tools/mock-perch.js` is a mock server and is where the contract tests for the plugin run.
* **App Intents** (`PerchIntents.swift`): `RunPerchCommandIntent` takes any command id plus `name=value` lines or tool words, so every new command is automatically reachable from Shortcuts. The other 11 intents are fixed wrappers. A workspace-name provider exists (`AutomationService.workspaceNames`), the only list API the app has today, and it is internal.
* **Home quick actions** (`Sources/RemapperCore/Home.swift`, `HomeCatalog.actions`): 17 fixed ids that map to command ids, plus `workspace:<id>` tiles. Order and selection live in `config.home.quickActions`. Not reachable from the CLI.
* **Action catalogue** (`Sources/RemapperCore/ActionCatalog.swift`): 143 entries when this audit was made (the MX Master 4 branch adds `ring`, the Actions Ring, so 144 on the Mac). 132 have a runnable spec; 11 (12 with `ring`) need a parameter or a held button (`highlighter`, `slowPointer`, `scrollMode`, `gesture`, `press`, `haptic`, `shortcut`, `launch`, `shell`, `text`, `macro`; lines 97 to 102 and 254 to 258). Windows generates the same list: `win/Perch.Core/Catalog/MacCatalog.g.cs` from `windows/tools/gen_catalog.py` (143 entries). `perch action <id>` runs a runnable entry through `Engine.runCatalogAction(id:)` (Mac, `Engine.swift` ~line 455) or `RunAction` (Windows host), but nothing lists the ids.

### 1.9 State shape today

`app, version, platform, paused, features{keepAwake, focusDim, hideDesktop, mirror, keystrokes, cursorRing, cursorWrap, autoHideCursor, spotlight, alwaysOnTop}, settings{10 keys}`. There is no `workspaceRunning`, `macrosRunning`, `breakTimer`, displays, devices, permissions or jobs.

### 1.10 Existing inconsistencies worth fixing in the build

1. Mac server returns 500 for user mistakes; Windows returns 400. The Mac tool's `status == 400` exit-2 branch is therefore reached only by `Automation.problem` failures.
2. Workspace lookup differs: Mac `WorkspaceNames.find` (`WorkspaceLogic.swift` line 222) takes an id, an exact name, or a name that exactly one workspace contains. Windows `WorkspaceStore.FindByIdOrName` (`WorkspaceModel.cs` line 355) takes an id or an exact name only. `docs/perch-automation.md` documents the Mac behaviour for both. The same `perch workspace run "Morning"` can run on Mac and fail on Windows.
3. `docs/perch-automation.md` says `key-caps` and `key-sound` "are currently implemented on Mac". `WindowsAutomationHost.cs` lines 96 and 97 implement both; the doc is stale.
4. Help to stdout vs stderr and exit codes differ (1.7).
5. `macro.run` replies "Started the macro X" (`AutomationExecutor` line 69) even when `MacroPlayer.start` returns `.busy` (too many macros running); the busy case is only a flash on screen (`Engine.runMacro`, line 316).
6. Windows `--help` exits 2.

---

## 2. Coverage matrix

Counts of missing operations per area: (a) 21, (b) 19, (c) 17, (d) 13, (e) 15, (f) 14. That is 99, plus about 30 smaller ones in (g).

### (a) Workspaces

Workspaces are shared JSON (`global/workspaces`, `config.workspaces`). Model: Mac `Sources/RemapperCore/Workspaces.swift`, Windows `win/Perch.Pointer.Core/WorkspaceModel.cs`. Today only `workspace.run` (guarded, fire-and-forget, `perch workspace run`) is reachable.

| App feature | Where it lives | Existing CLI/API | Missing operation | Proposed command(s) | Mac | Win | Kind |
|:--|:--|:--|:--|:--|:--|:--|:--|
| List workspaces | `config.workspaces`; Mac `AppConfig.workspaces`; Win `WorkspaceService.List()` (`WorkspaceStore.Read`) | none (internal `workspaceNames` for Shortcuts) | list (id, name, item count, displays, created, runnable on this platform) | `perch workspace list [--json]` | Y | Y | lacks CLI |
| Show one | `Workspace.items`, `WorkspaceItem`; `Workspace.summary` (Mac) | none | show (items with app, bundle id or exe, display ref, frame as fractions and words, launchIfClosed, titleContains, whether each item has a target for this platform) | `perch workspace show <ref>` | Y | Y | lacks CLI |
| Create (empty or from JSON) | Mac page "New" in `WorkspacesPage.swift`; Win `WorkspaceService.Create` | none | create | `perch workspace create <name> [--from-file f.json]` | Y | Y | lacks CLI |
| Capture open windows | Mac `WorkspaceService.captureCandidates()`, `WorkspaceCapture.candidates/makeItems` (`WorkspaceLogic.swift` 164 to 197); Win `WorkspaceService.CaptureCandidates()`, `WorkspaceCapture.cs` | none | list candidates; save a chosen subset | `perch workspace capture --list`; `perch workspace capture --name N [--app A]... [--all]` | Y (needs Accessibility) | Y | lacks CLI |
| Update frames from open windows | Mac `WorkspaceService.updatedFromOpenWindows`; Win `UpdateFromOpen(id)` | none | update | `perch workspace update <ref> --from-open` | Y | Y | lacks CLI |
| Rename | Mac `WorkspaceNames.unique`, rename sheet; Win `WorkspaceService.Rename`, `WorkspaceStore.Rename` | none | rename (with unique-name rule) | `perch workspace rename <ref> <new name>` | Y | Y | lacks CLI |
| Duplicate | Mac `WorkspacePresets.duplicate` (`WorkspacePresets.swift` 148); Win `WorkspaceEdit.Duplicate` | none | duplicate | `perch workspace duplicate <ref> [--name N]` | Y | Y | lacks CLI |
| Delete | Mac page delete with undo (`ConfigUndo.capture([.workspaces])`); Win `WorkspaceService.Delete` | none | delete (needs `--yes`) | `perch workspace delete <ref> --yes` | Y | Y | lacks CLI |
| Edit an item: add app | Mac `WorkspaceMerge.adding/newItems`, `WorkspacePresets.item(...)`; Win `AddWindows`, `AddExe` | none | item add (from an open window, a bundle id, or an exe) | `perch workspace item add <ref> --app <name\|bundle\|exe> [--display N] [--layout leftHalf\|--frame x,y,w,h]` | Y | Y | lacks CLI |
| Edit an item: remove | Mac `WorkspaceMerge.removals`; Win `WorkspaceStore.RemoveItem` | none | item remove | `perch workspace item remove <ref> <item>` | Y | Y | lacks CLI |
| Edit an item: place, launch rules | Mac `WorkspacePresets.placing/moving/notPlacing`; Win `PlaceItem`, `SetLaunch` | none | item edit (display, frame, launchIfClosed, launchTimeoutSeconds, minimised, titleContains) | `perch workspace item set <ref> <item> --display ... --frame ... --launch yes` | Y | Y | lacks CLI |
| Reorder items | Mac `WorkspacePresets.moved`; Win `WorkspaceStore.MoveItem` | none | item move | `perch workspace item move <ref> <item> --to N` | Y | Y | lacks CLI |
| Export one workspace as JSON | model is `Codable` with tolerant round trip; whole-config `.perch` bundle only (`PerchBundle.swift`, `Perch.Sync.Core/PerchBundle.cs`) | none (only inside a full backup) | export | `perch workspace export <ref> [--out f.json]` | Y | Y | lacks CLI |
| Import workspace JSON | tolerant decode exists; `WorkspaceNames.unique`, new item ids in `duplicate` | none | import with id and name collision handling, platform-target report | `perch workspace import f.json [--replace]` | Y | Y | lacks CLI |
| Run | Mac `WorkspaceService.run` (background `Task.detached`); Win `WorkspaceService.Start` then `RunCore` (`Task.Run`) | `workspace.run` (guarded). Replies "Running X" immediately; refuses if one is running; Mac refuses without Accessibility | run `--wait` (completion), run `--timeout`, run `--dry-run`, status, cancel, per-item results | `perch workspace run <ref> [--wait] [--timeout 60s] [--dry-run]` | Y | Y | wait, status, results: new feature (needs job registry); dry-run: lacks CLI |
| Dry run with placements and missing displays | Mac `WorkspacePlan.make` and `WorkspaceLayout.resolve` (`display(for:in:)` returns a `fallback` flag); Win `WorkspacePlan.Build` and `WorkspacePlan` counts ("Will launch 2, move 1") | none | dry-run report: per item the action (launch, move, skip and why), resolved display, resolved rectangle, whether the named display is missing and a fallback was used | `perch workspace plan <ref>` (same as `run --dry-run`) | Y | Y | lacks CLI (pure functions already tested) |
| Status | Mac `WorkspaceService.runningID`, `progress`, `lastResult` (strings); Win `IsRunning`, `RunningName` | none in `/v1/state` | status: running workspace, current item and index, last result | `perch workspace status` | Y | Y | lacks CLI (strings) / new feature (structured) |
| Cancel | neither service has a cancellation token | none | cancel a run | `perch workspace cancel` | N | N | new feature (both) |
| Per-app and per-window results | Mac `WorkspaceOutcome` (kind, note) per item is collapsed to `WorkspaceSummary.text`; Win `StepResult`/`WorkspaceResult.Results` collapsed to `Summary()` | none | structured per-item results: item, outcome (launched, moved, skipped, failed), note, window found, final frame | in `job` and `status` output | Y | Y | lacks CLI (data exists, kept in a local variable) |

Missing operations (21): list, show, create, capture-list, capture-save, update-from-open, rename, duplicate, delete, item-add, item-remove, item-edit, item-move, export, import, run `--wait`, run `--timeout`, run `--dry-run`, status, cancel, per-item results.

Notes: cancel needs the Mac `perform` loop (`WorkspaceService.swift` line 81) and the Windows `RunCore` loop to check a token between items; a launched app cannot be un-launched, so cancel stops further steps only, and Perch never closes anything (the rule in `docs/workspaces.md`).

### (b) Macros

Perch macros are mouse and gesture macros stored in `config.macros` (`docs/perch-macros-format.md`): Mac `Sources/RemapperCore/Macros.swift`, `MacroPlayback.swift`, `Sources/TrackballRemapper/MacroPlayer.swift`; Windows `win/Perch.Macros.Core/*` and `win/Perch.Macros/*`. Keyboard macros are the hardware macros of VIA and Vial keyboards (bytes in the keyboard): Mac `VIAMacros.swift`, `KeyboardMacrosPage.swift`; Windows `Perch.Keyboards.Core/ViaMacros.cs`, `Perch.Keyboards/MacrosPage.cs`.

| App feature | Where it lives | Existing CLI/API | Missing operation | Proposed command(s) | Mac | Win | Kind |
|:--|:--|:--|:--|:--|:--|:--|:--|
| List Perch macros | Mac `AppConfig.macroList`; Win `MacroStore.Read(config)` | none | list (id, name, mode, step count, bindings using it) | `perch macro list` | Y | Y | lacks CLI |
| Inspect steps | `PerchMacro.steps`, `MacroStep`; `PerchMacro.summary`; Win `MacroModels.cs` | none | show with typed steps, problems | `perch macro show <ref>` | Y | Y | lacks CLI |
| Create | Mac `MacrosPage.newMacro`; Win `MacrosPage` | none | create from JSON or step shorthand | `perch macro create <name> [--from-file f.json]` | Y | Y | lacks CLI |
| Update | Mac `PerchMacro.sanitised()`; Win `MacroValidator` | none | replace fields or steps (limits: 500 steps, `MacroLimits`) | `perch macro update <ref> --from-file f.json` | Y | Y | lacks CLI |
| Rename | page title field | none | rename (unique name) | `perch macro rename <ref> <name>` | Y | Y | lacks CLI |
| Duplicate | Mac `MacrosPage.duplicateSelected` (line 119); Win `MacroStore.Duplicate` | none | duplicate | `perch macro duplicate <ref>` | Y | Y | lacks CLI |
| Delete | Mac `AppConfig.removeMacro(withID:)` clears bindings; `bindingCount(forMacro:)` | none | delete, saying how many bindings will be cleared (`--yes`) | `perch macro delete <ref> --yes` | Y | Y | lacks CLI |
| Validate | Mac `PerchMacro.problems`; Win `MacroValidator` | none | validate a file without saving | `perch macro validate f.json` | Y | Y | lacks CLI |
| Import / export one macro | none per macro (whole-config backup seals macros with a passphrase: `PerchBundle.macros(passphrase:)`) | none | import and export a single macro file (format already documented) | `perch macro export <ref> [--out f.json]`, `perch macro import f.json` | Y | Y | lacks CLI (format exists; per-file path new) |
| Run with wait | Mac `Engine.runMacro(named:)` then `MacroPlayer.start`; Win `RunMacro` then `engine.RunOnce` | `macro.run` (guarded). Name match is case-insensitive first hit; no ambiguity report; busy not reported | `--wait` until finished (runs are capped at 10 minutes, `maxRunMilliseconds`), busy result, structured outcome | `perch macro run <ref> [--wait] [--timeout 30s]` | Y | Y | lacks CLI for the data; wait needs job registry |
| Status | Mac `MacroPlayer.running` (set of ids); Win `MacroRuntime` | none | which macros are running | `perch macro status` | Y | Y | lacks CLI |
| Stop one / stop all | Mac `MacroPlayer.stop(_:)`, `stopAll()` (menu has "Stop all macros"); Win `MacroRuntime.Stop`, page button | none | stop, stop-all | `perch macro stop <ref>`, `perch macro stop --all` | Y | Y | lacks CLI |
| Record | Mac `MacroRecordingSession.swift` (needs Input Monitoring; pauses in password fields); Win `MacroRecorderLogic.cs` | none | record from the CLI | not recommended: interactive, needs an OS permission and a focused window; keep it in the UI | Y | Y | defer |
| Keyboard macros: list per board, show | Mac `KeyboardService.macros` (`[[MacroAction]]`), `macroCount`, `macroBufferSize`; Win `KeyboardBoard.State.cs` | none | list boards, list slots, show actions | `perch keyboard macro list [--board id]`, `show <slot>` | Y | Y | lacks CLI |
| Keyboard macros: set, export, import | Mac `KeyboardService` save (`macrosSaving`); Win `MacrosPage` (VIA yes; Vial macros read-only, see parity audit) | none | set a slot, export, import (`.json`) | `perch keyboard macro set <slot> --from-file f.json`, `export`, `import` | Y | VIA Y, Vial N | lacks CLI (Mac, VIA); new feature (Windows Vial) |
| Run a keyboard macro | firmware runs it when a key is pressed | none | cannot be triggered from the host | not possible | N | N | out of scope |

Missing operations (19): Perch macros (14): list, show, create, update, rename, duplicate, delete, validate, import, export, run `--wait`, status, stop, stop-all. Keyboard macros (5): list, show, set, export, import. (Record and run-on-keyboard are deliberately not counted.)

### (c) Devices, profiles and bindings

Identity today: a device is a `DeviceKind` raw string (`istPro`, `huge`, `mxMaster3S`, `spotlight1`, `spotlight2`, `proX2Superstrike`, `trackpad`, `kbd-<vid>-<pid>`, `custom-<vid>-<pid>`), `Sources/RemapperCore/Profiles.swift` lines 10 to 60; the same strings are used on Windows (`DeviceKinds`, `Perch.Core.Config.AppConfig`). These are stable and fit for CLI ids. A per-app scope is a bundle id on Mac and a lower-case process name (`chrome.exe`) on Windows (`BindingProfile.App`), so app scopes are platform-specific.

| App feature | Where it lives | Existing CLI/API | Missing operation | Proposed command(s) | Mac | Win | Kind |
|:--|:--|:--|:--|:--|:--|:--|:--|
| Device list, connected vs configured vs registered | Mac `SettingsStore.connectedDevices`, `isConnected`, `knownDevices`, `offeredDevices`, `DeviceCatalog.shared.registeredKinds`, `DeviceRegistryStore` (`devices.json`); Win `MouseRegistry`, `DevicePlanner`, `DevicesFeature` | none (`/v1/state` has no devices) | list with id, name, family, connected, registered, has own settings, has own bindings, battery where known | `perch device list [--connected]` | Y | Y | lacks CLI |
| Device detail | `DeviceTraits`; Mac `HealthService` batteries; Win `HealthService` | none | show (vendor and product id, family, controls, firmware where known, battery) | `perch device show <id>` | Y | Y | lacks CLI |
| Rename, hide, forget, register a detected device | Mac `SettingsStore.register/update/forget/ignore`; Win `KnownMicePage`, `MouseRegistry` | none | rename, forget, ignore, register | `perch device rename|forget|ignore|register <id>` | Y | Y | lacks CLI (forget needs `--yes`) |
| Per-device settings | Mac `AppConfig.deviceSettings[kind]` (`DeviceSettings.swift`, 22 fields, plus `smoothScroll`, `trackpad`); `deviceOverrides` (effects, pointer speed, scroll, gate); Win same JSON via `deviceSettings` section | none | get, set, reset one device's settings (hardware writes can take seconds and can fail) | `perch device settings get|set|reset <id> <key> [value]` (keys come from the schema, section (d)) | Y | Y | lacks CLI |
| Enumerate a device's controls (triggers) | Mac `DeviceLayout`, `Trigger` (`hidBit`, `key`, `wheel`, `control`, `gesture`); Win `ControlCatalog.cs`, `Trigger.cs` | none | list triggers with stable ids and friendly names (Logitech CIDs, HID bits, gestures) | `perch device controls <id>` | Y | Y | lacks CLI |
| Bindings: list for a scope | Mac `AppConfig.ownBindings(in:)`, `effectiveBinding`, `bindingSource` (`Profiles.swift`); Win `AppConfig.Bindings`, `BindingProfile.Bindings` | none | list bindings, including inherited ones and where each comes from | `perch binding list [--device D] [--app A] [--effective]` | Y | Y | lacks CLI |
| Bindings: get one | `effectiveBinding(for:in:)` | none | get | `perch binding get <trigger> [--device D] [--app A]` | Y | Y | lacks CLI |
| Bindings: set | Mac `setOwnBindings`; `ActionSpec` kinds; `ActionCatalog.entry(id).spec`, `preset` | none | set trigger to a catalogue action, a shortcut, a launch target, a macro, passthrough; validate that the action runs on this platform | `perch binding set <trigger> --action <catalogue id> [--device D] [--app A]` | Y | Y* (pointer actions such as highlighter and gesture cannot be created on Windows) | lacks CLI; Windows creation of hold actions is a product gap in the UI too |
| Bindings: clear / leave alone | Buttons page Clear, "Leave alone" (`ActionSpec.passthrough`) | none | clear, passthrough | `perch binding clear|passthrough <trigger> ...` | Y | Y | lacks CLI |
| Profiles: list | `AppConfig.profiles` (`BindingProfile` device and app) | none | list scopes that have bindings | `perch profile list` | Y | Y | lacks CLI |
| Per-app profiles: create, remove | Mac `SettingsStore.addApp(id:name:)`, `removeAppProfiles`, `profiledApps`; Win ButtonsPage "Use the app in front" (no remove, per parity audit) | none | create, remove (with count of bindings lost) | `perch profile add|remove --app <bundle\|exe>` | Y | add Y, remove N (UI gap) | lacks CLI |
| Profile switching | there is no switchable profile concept: scopes resolve by device and front app automatically (`AppConfig.resolved(device:app:)`); the only global switch is Pause | none | switch to a named profile set | `perch profile use <name>` | N | N | new feature (a product decision first; do not add until wanted) |

Missing operations (17): device list, show, rename, forget or ignore, register (5); device-settings get, set, reset (3); controls list (1); bindings list, get-effective, set, clear (4); profiles list, add, remove (3); profile switching (1).

### (d) Settings

Coverage today: 10 keys (`Automation.settings`, identical in `Automation.cs`): `scroll.direction`, `scroll.smooth`, `pointer.slowFactor`, `keep-awake.allowScreenSaver`, `focus-dim.mode`, `focus-dim.strength`, `keystrokes.showKeys`, `keystrokes.sound`, `keystrokes.volume`, `keystrokes.returnBell`. They have kind (choice, bool, number with range) and a one-line summary, but no default, no scope, and no way to see them except `perch commands` (they are not listed there; only `state` shows their values).

The config model, counted from the public stored properties of each struct (so approximate, within a few):

| Section (`config.json` key) | Struct (Mac) | Fields | Page (Mac `Settings/`, Windows) | Reachable today |
|:--|:--|:--|:--|:--|
| `gate`, `effects`, `pointerSpeed`, `scroll` | `GateConfig` 4, `EffectSettings` 20, `PointerSpeedSettings` 1, `ScrollSettings` 6 | 31 | `ButtonsPage`, `CursorPage`, pointer speed page (`pointer`); `PointerPage.cs` | 1 (`pointer.slowFactor`) |
| `ring` | `RingSettings` (`CursorEffects.swift`) | 31 | `CursorPage`, `EffectsPage.cs` | 0 |
| `sharedWheel` | `SharedWheelSettings` | 3 (+ nested `smoothScroll` 6) | wheel page | 2 |
| `keystrokes` | `KeystrokeSettings` (`Keystrokes.swift`) | 26 | `KeystrokesPage` | 4 |
| `keepAwake` (incl. `schedules`) | `KeepAwakeSettings` (`Presenting.swift`) | 10 | `PresentingPages` | 1 |
| `desktop` | `DesktopSettings` | 14 | `PresentingPages` | 2 |
| `mirror` | `MirrorSettings` | 22 | `PresentingPages` | 0 |
| `hyperKey` | `HyperKeySettings` (`HyperKey.swift`) | 5 | `KeyboardPage` | 5 (`hyperKey.enabled`, `hyperKey.source`, `hyperKey.tapAction`, `hyperKey.tapKeyCode`, `hyperKey.tapModifiers`; Mac only) |
| `pointerTools` | `PointerToolsSettings` (`PointerTools.swift`) | 19 | `PointerToolsPage` | 0 (toggles via commands only) |
| `windowTools` | `WindowToolsSettings` | 9 | `AlwaysOnTopPage` | 0 |
| `zoomTools` | `ZoomToolsSettings` | 18 | `ZoomDrawPage` | 0 |
| `home` | `HomeSettings` | 1 (list) | `HomePage` | 0 |
| `deviceSettings[kind]` | `DeviceSettings` 22, `TrackpadGestureSettings` 8, `DeviceOverrides` 5 | 35 per device | `DevicesPage`, `TrackpadPage` | 0 |
| per-computer (not in `config.json`): UserDefaults on Mac | automation switches (3), appearance, menu bar picture, interface font, Dock icon, login item, welcome flag, haptic rule, key activity per device, typing test, backup (folder, automatic, keep, includeMacros), sync (enabled, folder, username, headers, conditional writes) | about 20 | `AutomationPage`, `BackupSyncPage`, Perch Settings | 0 |
| secrets | sync password, backup passphrase (Mac Keychain: `Sync/Keychain.swift`); sync `headers` (free text, may hold auth tokens); the automation token | n/a | `BackupSyncPage`, `AutomationPage` | must stay 0 |

Total about 225 typed fields reachable through the UI, of which 10 are reachable today (about 4 percent). **Per-app scope carries bindings only**; there are no per-app non-binding settings. A hand-kept catalogue of about 70 of these exists for Search (`Sources/RemapperCore/SearchCatalog.swift`, `win/Perch.Pointer.Core/SearchCatalog.cs`) with ids and page anchors; it is a good seed for the setting ids but is deliberately not complete.

| App feature | Where it lives | Existing CLI/API | Missing operation | Proposed command(s) | Mac | Win | Kind |
|:--|:--|:--|:--|:--|:--|:--|:--|
| List and describe settings (id, type, allowed values or range, default, scope, unit, description, platform, tier, restart or hardware-write flag) | each struct above; `.clamped` on some; defaults are the struct initialisers | `Automation.settings` (10), kind and summary only | list, describe | `perch setting list [--section S] [--scope global\|device\|computer]`, `perch setting describe <key>` | Y | Y | lacks CLI to expose; the descriptor registry is new work |
| Read any setting | `AutomationExecutor.value(of:)` (a hand-written `switch`), Windows `ReadSetting` | `setting.get` for 10 keys | get for all, plus `--device`, `--default` | `perch get <key> [--device D]` | Y | Y | lacks CLI |
| Set any setting, validated | `Automation.checkedSetting` plus the executor `switch`; sub-struct `.clamped` | `setting.set` for 10 keys | set with type, range, enum checks and reporting of what was clamped | `perch set <key> <value> [--device D]` | Y | Y | lacks CLI |
| Reset to default | struct initialisers (`KeepAwakeSettings()`, ...); Mac "reset everything" in Perch Settings; Windows only reload | none | reset a key, reset a section | `perch setting reset <key\|--section S> [--device D]` | Y | key Y; whole-config reset N on Windows | lacks CLI (Mac); new feature (Windows whole-config reset) |
| Batch validate and apply | `ConfigUndo.capture`, `SettingsStore.config` single assignment | none | apply several keys atomically; `--dry-run` that reports every problem | `perch setting apply f.json [--dry-run]` | Y | Y | lacks CLI |
| Diff against defaults | `ConfigSnapshot.swift` (`SnapshotDiff`), `SyncMerge.swift` | none | show non-default settings | `perch setting diff` | Y | Y | lacks CLI |
| Export settings without secrets | `PerchItems.current(store:)`, `SyncItems.items(config:...)` already produce the shared items | none | export one section or all, secret-free | `perch setting export [--section S]` | Y | Y | lacks CLI |
| Per-device scope | `deviceSettings`, `deviceOverrides` | none | `--device` on get, set, reset | see device rows | Y | Y | lacks CLI |
| Per-computer scope (automation switches, appearance, backup folder, sync server) | Mac `UserDefaults` via `AutomationService.enabled/linksAllowed/linksMayRunAnything`, `BackupService.settings`, `SyncService.settings`; Win `Perch.Sync/Settings.cs` | none | get and set a safe subset; **never** the sync password, the backup passphrase, sync headers, or the automation token | `perch setting get|set computer.<key>` | Y | Y | lacks CLI |
| Write a secret | Keychain (Mac); Windows secret store (not read here) | none | set the sync password or backup passphrase | `perch sync set-password --stdin` only (never an argument, never an environment variable) | Y | Y | new feature; consider out of scope |

Missing operations (13): list, describe, get (any key), set (any key), reset key, reset section, batch apply, validate (`--dry-run`), diff, export (secret-free), per-device scope, per-computer scope, secret write (stdin only).

Proposed key naming: keep the ten existing keys as aliases (`scroll.direction`, ...). New keys follow `<config section>.<field>` taken from the JSON names (`ring.size`, `keepAwake.lowBatteryPercent`, `device.<id>.dpi`), with the legacy dotted names kept as aliases. Never expose: automation token, Keychain items, sync `headers`, passwords of any kind, `macros[].steps[].text` through the settings API (macros have their own commands).

### (e) Actions and window control

| App feature | Where it lives | Existing CLI/API | Missing operation | Proposed command(s) | Mac | Win | Kind |
|:--|:--|:--|:--|:--|:--|:--|:--|
| Action list | `ActionCatalog.entries` (143; categories: pointer, mouse, scroll, windows, editing, browser, capture, tools, media, system, launch, other); Win `MacCatalog.g.cs`, `ActionCatalog.Entries` | none | list with id, title, category, runnable standalone, needs parameter, available on this platform (Windows lacks 8, and 9 once `ring` is in its table: App Expose, next and previous window, hide app, hide others, Dock, Look Up, screenshot timer; see `win/Perch.Core/Actions/WindowsTable.cs`) | `perch action list [--category windows] [--runnable]` | Y | Y | lacks CLI (platform availability flag needs adding to the table) |
| Action describe | `CatalogEntry.spec` (`ActionSpec`), `ActionCatalog.title(for:)`; `Engine.runCatalogAction` messages | none | describe (spec kind, parameters, what it does, why it cannot run: "needs a button to hold") | `perch action describe <id>` | Y | Y | lacks CLI |
| Preflight "can this run now" | Mac `isActive` (paused), Accessibility; Win `engine.RunOnce` returns a reason | `action.run` error strings only | can-run check without running | `perch action check <id>` | Y | Y | lacks CLI |
| Run an action | `Engine.runCatalogAction` (Mac); `RunAction` (Win) | `action.run` (guarded) | structured result, `--dry-run` | `perch action run <id>` (alias of `perch action <id>`) | Y | Y | lacks CLI |
| Action targeting a specific app, window or display | Mac `WindowManager.apply(_:)` (`WindowManager.swift` line 19) works on `frontWindow()` only; `SystemActions.snap(...)`; Win `WindowLayoutRunner` (`Perch.Platform/Native`) acts on the foreground window | none | run a window action on a chosen window or display, not "whatever is in front" | `perch action run <id> --window <id>\|--app <name> [--display N]` | N | N | new feature (both) |
| Displays enumeration | Mac `WindowList.displays()` -> `DisplayInfo` (name, index, frame, usable, isMain); `PointerToolsService.refreshDisplays`; Win `WindowNative.Displays()`, `NativeDisplays.cs` | none | list with a stable id (name plus index today is not stable: two identical monitors share a name; add `CGDirectDisplayID` or display UUID on Mac, the monitor device path on Windows), frame, usable area, scale, main flag | `perch display list` | Y | Y | lacks CLI; stable id is new work |
| Windows enumeration | Mac `WindowList.current()` -> `OpenWindow` (id, pid, app, bundle id, title, layer, frame, minimised, hidden, regular, standard); Win `WindowNative.OpenWindows()` | none | list ordinary windows with ids, display, state | `perch window list [--app A] [--display N] [--all]` | Y (needs Screen Recording for titles on newer macOS: not verified) | Y | lacks CLI |
| Named layouts | Mac `WindowLayout` enum (29 cases, `WindowLayout.swift`); Win `win/Perch.Core/Actions/WindowLayout.cs` | reachable only as action ids (`snapLeft`, `firstThird`, `almostMaximise`, ...) | list layouts with a description and the rectangle they give for a given display | `perch window layouts [--display N]` | Y | Y | lacks CLI |
| Place or resize a window (layout or exact frame) | `WindowManager.set(_:to:)`, `WindowLayout.target(in:current:)`; Win `WindowLayoutRunner` | via `action.run` on the front window only | place a given window by layout or frame, with the history for `restoreWindow` | `perch window place <window> --layout leftHalf\|--frame x,y,w,h [--display N]` | Y | Y | lacks CLI for the front window; targeting is new feature |
| Focus and raise a window | Mac AX raise; Win `SetForegroundWindow` | none | focus | `perch window focus <window>` | N (not exposed) | N (not exposed) | new feature (small) |
| Always On Top by window | Mac `AlwaysOnTopService.pin(_ window: OpenWindow)`, `unpin(id:)`, `unpinAll()`, `count`, `detail`; Win `AlwaysOnTopService` | `always-on-top.on/off/toggle` on the front window; `detail` "2 windows" in state | pin a chosen window, list pinned windows, unpin one | `perch window pin <window>`, `perch window pinned`, `perch window unpin <window>` | Y (live copy) | Y (real topmost) | lacks CLI |
| Zoom and Draw on a chosen display | `ZoomToolsService.toggleZoom/toggleDraw` (pointer's display only) | `zoom.show`, `draw.show` | choose the display, state of the session | `perch zoom show --display N` | Y | Y | new feature (small) |
| Mouse Jump | `PointerToolsService.showJump()` (opens the map) | `mouse-jump.show` | jump the pointer to a display from the CLI, without the map | `perch pointer jump --display N` | Y | Y | new feature (small) |
| Break timer state | Mac `ZoomToolsService.isBreakRunning`; Win `PointerFeature.StopBreak` | `break.start`, `break.stop` | status and time left (not in state; Stream Deck keeps its own countdown) | `perch break status` | Y | Y | lacks CLI |
| Find my pointer, cursor ring, wrap, auto hide | toggles exist | Y | settings only (section (d)) | n/a | Y | Y | covered |

Missing operations (15): action list, action describe, action can-run, targeted action run, display list, window list, layout list, window place, window focus, pin by id, pinned list, unpin by id, zoom or draw on a display, jump to a display, break status.

### (f) Scripting and diagnostics

| Capability | Today | Missing | Proposed | Kind |
|:--|:--|:--|:--|:--|
| Per-command `--help`, a usable top-level `--help` | flat usage (1.7) | per-command help with arguments, allowed values, tier, examples; `--help` exit 0 on stdout | generated from a shared command table | lacks CLI |
| `--version` | none | tool version, app version, API version | `perch --version` (and `apiVersion` in `/ping`) | lacks CLI |
| Consistent `--json` | raw reply, shape varies, `state` ignores it on Mac | every command accepts `--json` and prints one JSON document (an envelope); list commands use JSON arrays under a key; `--ndjson` for streams | envelope in 5.3 | lacks CLI |
| Structured errors | `{ok:false, error:"text"}` | `code` (machine), `details`, `hint`, `candidates` | `{ok:false, error, code, details}`; `error` stays for old clients | lacks CLI |
| Exit codes | 0 to 4 | add 5 not found, 6 ambiguous, 7 permission or switch off, 8 busy or conflict, 9 timeout, 10 unsupported here, 11 confirmation needed | see 5.3; existing commands keep 1 so scripts do not break | lacks CLI |
| Reject unknown arguments | silently ignored | strict argument checking per command from the table (`--minuts` should be exit 2) | table-driven validation, `--lenient` to restore the old behaviour | lacks CLI |
| Stable ids vs names; ambiguity | ids (uuid) and names; Mac partial match, Windows exact | one rule on both, plus an ambiguity error that lists candidates; reply says how it matched | `--id`, `--exact`; error `ambiguous` with `candidates[]` | lacks CLI |
| Accepted, started, completed | one synchronous reply; async work says "Running X" | job resource with state transitions | `202` plus `job`; `perch job status <id>`; `--wait` | new feature (server) |
| Wait and timeout | none | `--wait`, `--timeout`, exit 9 on timeout | | new feature |
| Event stream | none; clients poll `/v1/state` at 1 Hz | device connect and disconnect, display changes, feature state, job updates, config changes | `GET /v1/events` (SSE), `perch events [--type ...] [--ndjson]` | new feature (both; sources in 4.4) |
| `doctor` | none for the CLI. Mac: `Permissions.accessibility/inputMonitoring/screenRecording`, hidden `--*-check` flags on the app binary (about 48 in `main.swift`), `HealthService`. Windows: `Diagnose.Build` (`Perch.exe --diagnose`, plain text) | connectivity (discovery file, pid, ping, token), permissions, automation switches, config readable and its problems (`ConfigHealth.cs`, `ConfigSnapshot`), devices, display count | `perch doctor [--json]` | lacks CLI (sources exist) |
| Capabilities per platform | none; Windows records unsupported actions in `WindowsTable.cs` and `SearchCatalog.MacOnlySettings` | features present on this platform and build (floating copy vs real topmost, Vial macros editable, permissions model) | `perch capabilities` | lacks CLI |
| Command and schema discovery | `/v1/commands`: id, title, tier, arg names | typed arguments, required flags, enums, examples | extend `/v1/commands`; add `GET /v1/schema/<name>` | lacks CLI |
| Shell completion | none | bash, zsh, fish, PowerShell | `perch completion <shell>`, generated from the same table | lacks CLI |

Missing operations (14): per-command help, version, uniform `--json`, structured errors, extended exit codes, strict arguments, ambiguity reporting, job reporting (accepted, started, completed), `--wait` and `--timeout`, events, doctor, capabilities, typed command schema, completion.

### (g) Other features that may deserve CLI coverage

| Feature | Where it lives | Existing support | Verdict | What to add |
|:--|:--|:--|:--|:--|
| Keep Awake schedules | `KeepAwakeSettings.schedules` (`KeepAwakeSchedule`: days, from, to, enabled); `KeepAwakeService.checkSchedules` | `keep-awake.on/off`, `minutes`, `until`, `app` | **Yes, small** | `keep-awake schedule list|add|remove|enable|disable`, `keep-awake status` (time left, why it is on) |
| Backup | `BackupService.backUp/inspect/restore/runAutomaticIfDue` (`Sync/BackupService.swift`), `PerchBundle` (`.perch`); Win `Perch.Sync/BackupService.cs` | none | **Yes** | `backup create [--out dir]`, `backup list`, `backup inspect <file>`; `backup restore <file> --yes` is destructive. Passphrase from stdin only |
| Sync | `SyncService.syncNow`, `setEnabled`, `test`; Win `Perch.Sync/SyncService.cs`; `SyncEngine` | none | **Partly** | `sync now [--wait]`, `sync status` (last result, conflicts). Not connection set-up (that has secrets and a first-sync choice that needs a person) |
| History snapshots | Mac `ConfigHistory` (`snapshots(for:)`, `record`, `restore`, `saveByHand`); Win `HistoryService.cs` | none | **Yes** | `history list <device>`, `history save <device> [--note]`, `history restore <id> --yes` (restore writes hardware: slow, can fail, needs a job) |
| Health | Mac `HealthService` (batteries, key activity, `testKeyCounting`); Win `HealthService.cs` | none | **Yes, read-only** | `device health [id]` (battery, charging, polling). Skip key logs (privacy: they record keys, `KeyActivityLog`) |
| Keyboards and Vial | Mac `KeyboardService` (keymap, layers, `vial`, unlock, backup); Win `Perch.Keyboards` | none | **Read-only first** | `keyboard list`, `keyboard keymap <board>`, `keyboard backup <board>`. No writes in the first pass. Vial unlock needs a person to hold keys, so never automate it. Firmware flashing: never |
| Mirror | `MirrorService`; `MirrorSettings` (22) | `mirror.on/off/toggle` | **Settings via schema; add camera list** | `mirror cameras` (small, new on both) |
| Keystrokes | `KeystrokeSettings` (26) | toggles; 4 settings | **Settings via schema** | none beyond (d) |
| Focus Dim, Hide Desktop | `DesktopSettings` (14) | toggles; 2 settings | **Settings via schema** | none beyond (d) |
| Home quick actions | `HomeSettings.quickActions`, `HomeCatalog.actions` | none | **Yes, small** | `home list`, `home add|remove|move <id>`, `home reset`; ids already shared with Windows |
| Zoom, Draw, break timer | `ZoomToolsSettings` (18), `ZoomToolsService` | `zoom.show`, `draw.show`, `break.*` | **Status plus settings** | `break status`, display choice (section (e)), settings via (d) |
| Teleprompter (Mac only, added later) | `TeleprompterSettings` (44 keys), `TeleprompterService` | `teleprompter.*` (docs/teleprompter.md) | **Done** | `perch teleprompter ...`, settings via (d), `teleprompter` in `/v2/state` |
| Tray or menu bar pictures | Mac menu bar picture (6 choices, `Settings/MenuBarIcon.swift`), Windows single icon plus Keep Awake style (`Perch.Core/Tray`) | none | **Low value** | settings only, per-computer scope |
| Always On Top, Pointer tools | covered in (e) and (d) | toggles | covered | |
| Trackpad gestures | `TrackpadGestureSettings` (8), gesture bindings | none | **via (c) and (d)** | no separate command |
| Logitech onboard profile, haptic patterns, firmware | `LogitechService`, `OnboardProfile`, `HapticPatterns` | none | **No** | hardware writes with risk; keep in the UI |
| Typing test, key tester, welcome, permissions requests | UI-only flows | none | **No** | `doctor` reports permission state but never requests it |

About 30 smaller operations in this table (schedules 5, backup 3 plus restore, sync 2, history 3, health 1, keyboards 3, mirror 1, home 4, break 1, plus the settings reached by (d)).

---

## 3. Platform differences

What only exists, or behaves differently, on one platform, and the reason:

| Area | Mac | Windows | Why | CLI consequence |
|:--|:--|:--|:--|:--|
| Always On Top | floating live copy (ScreenCaptureKit), window id of the *source* window | real `HWND_TOPMOST` | macOS does not let another app raise a window's level (`docs/workspaces.md`, tested 2026-10-24) | `window pin` replies with `mode: "liveCopy"` or `"topmost"`; Mac needs Screen Recording |
| Permissions | Accessibility, Input Monitoring, Screen Recording (`Permissions.swift`) | none; UAC: cannot move or inject into elevated windows (`Diagnose` reports `elevated`) | OS models | `doctor` and `capabilities` carry a `permissions` block; errors use exit 7 |
| Workspace items | `mac.bundleID` | `windows.exe` (path) | different app identity | `show` and `import` report items with no target for this platform; run skips them with a note |
| Workspace name matching | id, exact name, or unique partial | id or exact name | doc says Mac behaviour for both; Windows code is stricter | align (4.5) |
| Per-app profile id | bundle id | process name (`chrome.exe`) | | profile export from one platform needs mapping; `profile add --app` accepts either, `--platform` is not needed because the value tells |
| Window actions | 29 layouts via AX (`WindowLayout`), history for `restoreWindow` (50 windows) | same ids; older `snap*` and `maximise`, `nextDisplay` use Windows snap keys, others use `WindowLayoutRunner`; ignores invisible resize borders | different window APIs | `window layouts` marks which are native snap vs computed |
| Action catalogue | 143 all runnable | 143 listed, 8 not runnable (`WindowsTable.cs`; 9 with the Mac's new `ring`, Actions Ring); OCR and colour picker depend on PowerToys keys | OS features | `action list` has a `platforms` flag |
| Devices | ELECOM direct HID; Logitech HID++; trackpad (any Mac trackpad) | ELECOM through Mouse Assistant's `ElecomAgentService.dll`; Logitech HID++; Precision Touchpad only | driver access | `device show` includes `route` (direct or via Mouse Assistant) |
| Vial keyboard macros | editable | read-only (`VialMacrosEditable = false` per parity audit) | Windows has not verified the byte writer | `keyboard macro set` returns exit 10 on Windows for Vial |
| Haptics (Force Touch), menu bar picture, Dock icon, interface font, welcome permissions, reset everything | Y | N (Windows has a Welcome button and reload only) | | those settings are `platforms:["mac"]` in the schema |
| Apple Shortcuts / App Intents | Y (needs a signed build to index) | N (Power Automate Desktop runs `perch.exe` or a link) | | none |
| Tool location | `.../Contents/Resources/bin/perch` | `cli\perch.exe` (PATH button in Settings) | case-insensitive file names | none |
| `perch://` transport | `NSApplication open urls` | `Perch.exe --link` over a named pipe | | same grammar |
| Data folder and override | `~/Library/Application Support/TrackballRemapper`, no override | `%APPDATA%\Perch`, `PERCH_AUTOMATION_DIR` | | add `PERCH_AUTOMATION_DIR` to the Mac tool (tests, portable setups) |
| `key-caps`, `key-sound` | implemented | implemented (doc says Mac only: stale) | | fix the doc |

---

## 4. Implementation notes for the next step

### 4.1 The services the UI already uses (call these, do not re-implement)

All state changes go through the same store the UI binds to, so the CLI never writes `config.json` itself. Mac: assign to `SettingsStore.config` on the main actor; `AppDelegate`'s `store.onChange` (line 918) applies it to the engine and writes `config.json` atomically (line 943). Windows: `PerchEngine.UpdateConfig(newConfig, save)` (`win/Perch.Windows/Engine/PerchEngine.cs` line 180), or the feature service wrapping it (`WorkspaceService.EditAll` calls `host.UpdateConfig`). Editing the file while Perch runs would race with the UI; an offline mode (Perch not running) is out of scope.

| Area | Mac | Windows |
|:--|:--|:--|
| Workspaces | model `RemapperCore/Workspaces.swift`; pure logic `WorkspaceLogic.swift` (`WorkspaceLayout.resolve/display(for:)`, `WorkspacePlan.make`, `WorkspaceSummary.text`, `WorkspaceCapture.candidates/makeItems`, `WorkspaceNames.unique/suggested/find`), `WorkspaceMerge.swift` (`adding`, `removals`, `redesign`), `WorkspacePresets.swift` (`duplicate`, `placing`, `moving`, `moved`); service `TrackballRemapper/Presenting/WorkspaceService.swift` (`run`, `captureCandidates`, `perform`, `updatedFromOpenWindows`, `findWindow`); UI `Settings/WorkspacesPage.swift`, `WorkspaceEditSheets.swift`; list of windows `Presenting/WindowList.swift` | model `Perch.Pointer.Core/WorkspaceModel.cs` (`WorkspaceStore.Read/Write/Edit/FindByIdOrName/UniqueName/Rename/MoveItem/RemoveItem/SetLaunch/Parse/ToJson`); `WorkspaceLayout.cs` (`WorkspacePlan.Build`, `WorkspaceResult`, `StepResult`); `WorkspaceCapture.cs`; `WorkspaceEditing.cs` (`WorkspaceEdit.Duplicate`); service `Perch.Pointer/WindowTools/WorkspaceService.cs` (`List`, `Find`, `Create`, `Edit`, `EditAll`, `Rename`, `Delete`, `UpdateFromOpen`, `AddWindows`, `Redesign`, `AddExe`, `PlaceItem`, `Start`, `RunCore`); facade `PointerFeature.WorkspaceList/RunWorkspace/WorkspaceRunning` |
| Macros | `RemapperCore/Macros.swift` (`PerchMacro`, `problems`, `sanitised`, `AppConfig.macroList/macro(withID:)/removeMacro/bindingCount`), `MacroPlayback.swift` (`MacroScheduler.press/stop/stopAll`, `MacroStart`), `MacroPlayer.swift` (`start`, `stop`, `stopAll`, `running`), `Engine.runMacro(named:)` (line 465); keyboard: `VIAMacros.swift`, `KeyboardService.macros/macrosSaving` | `Perch.Macros.Core/MacroStore.cs` (`Read`, `Find`, `Duplicate`), `MacroValidator.cs`, `MacroModels.cs`, `MacroOps.cs`; runtime `Perch.Macros/MacroRuntime.cs`; keyboard `Perch.Keyboards.Core/ViaMacros.cs` |
| Devices, profiles, bindings | `RemapperCore/Profiles.swift` (`DeviceKind`, `BindingScope`, `BindingProfile`, `ownBindings`, `setOwnBindings`, `effectiveBinding`, `bindingSource`, `resolved`), `DeviceSettings.swift`, `DeviceCatalog.swift`, `LinkedDevices.swift`; `TrackballRemapper/Settings/SettingsStore.swift` (`connectedDevices`, `isConnected`, `knownDevices`, `register`, `update`, `forget`, `ignore`, `addApp`, `removeAppProfiles`), `DeviceRegistryStore.swift`, `ConfigHistory.swift`, `HealthService.swift` | `Perch.Core/Config/AppConfig.cs` (`Bindings`, `Profiles`, `GetSection/SetSection`), `ControlCatalog.cs`, `Trigger.cs`; `Perch.Devices.Core/MouseRegistry.cs`, `DevicePlanner.cs`; `Perch.Devices/DevicesFeature.cs`; `Perch.Sync/HistoryService.cs`, `HealthService.cs` |
| Settings | `Config.swift` (`AppConfig`), section structs listed in (d); existing automation path `Automation.checkedSetting`, `AutomationExecutor.value(of:)`, `setSetting`, `state()` | `PointerConfig.cs` (`UpdateKeepAwake`, `UpdateDesktop`, `UpdateKeystrokes`, ...), `Settings.cs`, `RingSettings.cs`; host `ReadSetting`, `SetSetting` |
| Actions, windows, displays | `ActionCatalog.swift` (`entries`, `entry`), `Engine.runCatalogAction`, `SystemActions.swift` (`snap`), `WindowManager.swift` (`apply`, `frame(of:)`, `set(_:to:)`), `WindowLayout.swift`, `WindowThirds.swift`, `WindowTools.swift` (`OpenWindow`, `PinTarget`), `Presenting/WindowList.swift`, `AlwaysOnTopService.swift`, `PointerToolsService.showJump` | `Perch.Core/Catalog/ActionCatalog.cs`, `MacCatalog.g.cs`, `Actions/WindowLayout.cs`, `WindowsTable.cs`; `Perch.Platform/Native/WindowLayoutRunner.cs`; `Perch.Pointer/WindowTools/WindowNative.cs` (`Displays`, `OpenWindows`), `AlwaysOnTopService.cs`; engine `RunOnce(spec)` |
| Backup, sync, history, health, keep awake | `Sync/BackupService.swift`, `SyncService.swift`, `PerchItems.swift` (`current`, `apply`, `saveSafetyCopy`, `undo`), `RemapperCore/PerchBundle.swift`, `SyncEngine.swift`, `ConfigSnapshot.swift`, `KeepAwakeService.swift` | `Perch.Sync/BackupService.cs`, `SyncService.cs`, `Applier.cs`, `HistoryService.cs`, `HealthService.cs`; `Perch.Sync.Core/PerchBundle.cs`, `ConfigHealth.cs`; `Perch.Pointer/Presenting/KeepAwakeService.cs` |

### 4.2 Where validation, persistence and permission checks live

* **Argument checking before the main thread**: `Automation.problem(with:)` (Swift and C#). It is the only place that checks arguments; it must become table-driven (strict, typed) and stay pure and tested.
* **Value checking**: `Automation.checkedSetting` plus each struct's `.clamped` (`KeepAwakeSettings.clamped` at `Presenting.swift` line 46; also `DesktopSettings`, `MirrorSettings`). Not every struct has a `.clamped`; the registry must carry range and enum metadata so validation does not depend on each executor `switch`.
* **Macro validity**: `PerchMacro.problems` and `sanitised()` (Mac), `MacroValidator` (Windows). Limits in `MacroLimits` (500 steps, wait 10 to 60000 ms, 8 concurrent, 10 minute cap).
* **Workspace validity**: tolerant decoders already clamp (`WorkspaceFrame.clamped`, `launchTimeoutSeconds` 1 to 120). Import must run the decoder and then report what was repaired.
* **Permission checks**: Mac executor (`runWorkspace` line 110: `Permissions.accessibility`), `WorkspaceService.run`; Screen Recording is checked inside the services. Windows has none. A command that cannot work without a permission should fail with a distinct code (exit 7) and say which pane to open.
* **Tier checks**: `Automation.linkMayRun` and `shortcutDecision` (links and Shortcuts), the server does not check tier at all (any token holder can run guarded commands, by design).
* **Main-thread rule**: every command runs on the UI thread (`DispatchQueue.main.async` on Mac, `OnUi` on Windows). A long list or a capture that waits on Accessibility will block the UI; use background work with a hop back for the model change.

### 4.3 Asynchronous operations that need a job id

| Operation | Today | Needs |
|:--|:--|:--|
| `workspace.run` | background task, flash messages, `lastResult` string | structured step results, cancellation token checked between steps, a job |
| `macro.run` | scheduler tasks, up to 10 minutes | job that ends when the scheduler reports done (`MacroStart` and the runner's completion); `busy` result |
| `break.start` | timer in `ZoomToolsService` | a job or a `breakTimer` state feature with `endsAt` |
| `keep-awake.on` | state has `endsAt` | no job needed (already observable) |
| `backup create`, `backup restore`, `sync now` | `async` functions, results in published properties | job |
| `history restore`, `device settings set`, keyboard writes | hardware writes that can take seconds | job |
| `workspace capture --list` on a busy desktop | fast, but needs Accessibility | synchronous |

### 4.4 What the server must grow

Both servers are small and hand-written, so the growth below should be done once in a shared design and then twice in code.

1. **Module registration.** Today a new command means editing `Automation.commands`, `Automation.problem`, `Automation.fromArguments` (both languages), the executor `switch` and the server route list. Introduce an `AutomationModule` (Swift protocol, C# interface) that contributes command descriptors (typed args), routes and an executor. Each area then adds one file and one registry line. This is what makes parallel work in section 5 safe.
2. **Resource routes** next to the RPC: `GET/POST /v1/workspaces`, `GET/PATCH/DELETE /v1/workspaces/{id}`, `POST /v1/workspaces/{id}/run`, `/v1/macros...`, `/v1/devices...`, `/v1/settings...`, `/v1/actions...`, `/v1/displays`, `/v1/windows`, `/v1/jobs/{id}`, `/v1/events`, `/v1/capabilities`, `/v1/doctor`, `/v1/schema/{name}`. `/v1/command` stays for everything that exists, and the Stream Deck plugin, Shortcuts and `perch://` keep working unchanged.
3. **Job registry**: in-memory ring of the last 50 jobs `{id, kind, state, startedAt, finishedAt, steps[], result, error}`; states `accepted, running, succeeded, failed, cancelled, timed-out`; `POST /v1/jobs/{id}/cancel`; `202 Accepted` with a `Location`. One owner per area (workspace runner, macro scheduler, backup).
4. **Event stream**: `GET /v1/events` as Server-Sent Events with a 500-event ring buffer, `Last-Event-ID` resume, a heartbeat comment every 15 s. Event types: `state` (a feature changed), `job` (updated), `device` (connected or disconnected), `display` (changed), `config` (section names and a revision), `macro` (started, finished). Sources that exist: Mac `SettingsStore.connectedDevices` (`didSet`), `NSApplication.didChangeScreenParametersNotification` (already observed in `Engine.swift` 173, `PointerToolsService.swift` 57, `DesktopService.swift` 335), `store.onChange`; Windows config updates in `PerchEngine.UpdateConfig`, `DevicePlanner`; a Windows display-change observer was not found in the code read and is new work.
5. **Revision and `If-Match`**: expose a monotonically increasing `config.revision` and accept `If-Match` on writes, so a script that read, edited and wrote back cannot overwrite a change made in the UI between its read and write.
6. **Schema and describe endpoints**: command descriptors with typed arguments (`name, type, required, enum, min, max, default, description`), setting descriptors, and JSON Schema for workspace, macro, binding, job, event, error, state.
7. **Error envelope and status mapping** (shared, tested on both): 400 invalid, 401, 403, 404 not found, 405, 409 busy or conflict, 413 too large, 422 semantic (for example "no target for this platform"), 500 failure. Replace the Mac behaviour of returning 500 for user mistakes (1.10).
8. **Limits**: the 64 KB body limit on Mac is too small for macro or workspace imports (500 steps) and for `setting apply`. Raise to 4 MB for the import routes (`PerchBundle.maximumBytes` is 8 MB) and keep 64 KB elsewhere.
9. **State additions** (additive, so the Stream Deck plugin ignores them): `workspace {running, name, step, of}`, `macros {running: []}`, `breakTimer {on, endsAt}`, `jobs {active}`, `apiVersion`, `config.revision`.
10. **`/ping` additions**: `apiVersion`, `capabilities` hash. A tool older than its app should say so.

### 4.5 Keeping Mac and Windows aligned

* **One contract in `docs/schemas/`**: JSON Schema files for `workspace`, `macro`, `binding`, `setting-descriptor`, `device`, `display`, `window`, `job`, `event`, `error`, `state`, `command-descriptor`. Both servers are tested against them.
* **One source for tables**: a single `docs/schemas/commands.json` and `settings.json` that generate the Swift and C# tables, the CLI help, the completion scripts and `perch commands`. The pattern exists: `windows/tools/gen_catalog.py` generates `MacCatalog.g.cs` from `ActionCatalog.swift`. The Windows test that runs every example line through the real parser (`AutomationExamples.cs`) is the model for a shared **golden fixture set** (`docs/automation-fixtures/*.json`: request, expected reply shape) executed by both a Swift test and a C# test, and by `streamdeck/tools/mock-perch.js`.
* **One lookup rule for names**: id (case-insensitive) first, then exact name (case-insensitive), then a name that exactly one item contains. Windows adopts the partial rule (a behaviour change for Windows scripts, which currently fail) and both report `matched: "id"|"name"|"partial"`; `--exact` turns partial off. If that is thought too loose for scripts, flip the default on both and keep `--fuzzy`; either way the two must agree.
* **One status and exit mapping** (5.3). **One help text**, generated.
* Doc fix: update `docs/perch-automation.md` (Windows `key-caps`, workspace lookup) and `windows/docs/automation.md` in the same pass.

### 4.6 Risks

| Risk | Detail | Mitigation |
|:--|:--|:--|
| Secrets in exports | macro `text` steps are stored in the clear and may hold passwords (`docs/perch-macros-format.md`); `typeText` and `launch` actions; workspace `titleContains` can carry window-title fragments; sync `headers` may hold auth tokens; the automation token itself | exports carry `"containsSensitive"` when a macro has text or launch steps; `--redact` replaces them; `setting export` never includes `headers`, passwords, passphrase, token; `backup create` follows the existing sealing rule (`PerchBundle` seals macros with a passphrase, taken from stdin or the Keychain, never `argv`) |
| Destructive operations | delete workspace, macro or profile; reset; restore backup; history restore; forget device; import with `--replace` | new `destructive` tier plus `--yes` (exit 11 without it); reuse the app's own undo (`ConfigUndo`, `PerchItems.saveSafetyCopy`, `PerchItems.undo`) and say in the reply how to undo; never reachable from `perch://` links even when "run any command" is on |
| Guarded tier creep | today `safe` includes `setting.set`; widening settings makes links powerful | tier per setting key (`safe`, `guarded`, `local-only`); `setting.set` becomes guarded for everything outside the original ten; links only run `safe` keys; reads are a new `read` tier (token required, no link) |
| Config races | CLI and UI editing together | all writes through the store on the main actor; `If-Match` revision (4.4.5); no direct file edits |
| Name collisions | partial match could run the wrong workspace in a script | ambiguity error with candidates; the reply names the match type |
| Platform skew | a CLI feature working on one platform only | `capabilities` and `platforms` flags; exit 10; a conformance test that lists commands per platform |
| Permissions and elevation | Mac Accessibility missing; Windows elevated windows cannot be moved | `doctor`, exit 7, result notes ("skipped: window is elevated") |
| Hardware writes from a script | device settings, history restore, keyboard writes | job plus `--yes`, keep Vial unlock and firmware out of the CLI |
| Event stream load | slow client | bounded ring buffer, drop with a `lost` event |
| Behaviour change for scripts | strict argument checking would reject typos that used to pass | ship strictness on by default for new commands; for the existing 50 ids warn first (stderr) for one release, then reject |
| Windows server never run on a PC | the whole Windows automation stack is untested on hardware | add a Windows conformance run on a real PC as part of phase 10 |

---

## 5. Recommended phases

### 5.1 Principles

* Interfaces first (phases 0 and 1), then areas in parallel. After phase 1 each area adds new files (a `*Automation.swift` and `*Automation.cs` module, a docs page and tests) and touches only the single registry line in `AutomationExecutor.swift` and `WindowsAutomationHost.cs`.
* Mac and Windows halves of each phase can be done by different agents against the same schema and fixtures.
* Sizes: S under a day, M two or three days, L four days or more (per agent).

### 5.2 Phases

| # | Phase | Size | Depends on | Files touched (mostly) |
|:--|:--|:--|:--|:--|
| 0 | **Contract**: error envelope and codes, exit codes, tiers (`read`, `safe`, `guarded`, `destructive`), id and name rules, job and event shapes, JSON Schemas, fixture format | S | none | `docs/schemas/*`, `docs/perch-automation.md`, `windows/docs/automation.md` (docs only) |
| 1 | **Server and protocol core**: module registration, typed command descriptors, strict argument validation, resource routing, job registry, SSE event bus, `/ping` and `/v1/capabilities`, status mapping fix, revision and `If-Match`, state additions, body limits | L | 0 | `AutomationService.swift`, `Automation.swift`, `AutomationShortcuts.swift`, `AutomationExecutor.swift` (registry line), new `AutomationJobs.swift`, `AutomationEvents.swift`; Windows `AutomationServer.cs`, `Automation.cs`, `WindowsAutomationHost.cs`, new `AutomationJobs.cs`, `AutomationEvents.cs` |
| 2 | **CLI core**: table-driven parser and help, per-command help, `--version`, uniform `--json`, structured errors, exit codes, `--wait`, `--timeout`, `job` and `events` commands, completion, `PERCH_AUTOMATION_DIR` on Mac, help to stdout and `--help` exit 0 | M | 0 (fixtures), 1 for `--wait` and `events` | `Sources/PerchCLI/*` (split the 96-line file), `AutomationCli.cs`, `Perch.Cli/Program.cs`, generated command table |
| 3 | **Settings schema and settings commands**: descriptor registry (JSON source, generated Swift and C# tables), list, describe, get, set, reset, apply, validate, diff, export, per-device and per-computer scopes, per-key tiers, secrets excluded | L | 0, 1 | new `AutomationSettings.swift` and `.cs`, `docs/schemas/settings.json`, generator script beside `windows/tools/gen_catalog.py`; reads the config structs, edits none |
| 4 | **Workspaces**: CRUD, capture, item edit, import and export, dry-run plan, run as a job with structured results and cancellation, status, ambiguity rule | L | 0, 1 | new `WorkspaceAutomation.swift` and `.cs`; small edits to both `WorkspaceService` files (cancellation token, structured result) |
| 5 | **Macros**: list, show, create, update, rename, duplicate, delete, validate, import, export, run as a job, status, stop; keyboard macros read-only list and show | M | 0, 1 | new `MacroAutomation.swift` and `.cs`; small edit to `MacroPlayer.swift` and `MacroRuntime.cs` for completion callbacks |
| 6 | **Devices, profiles, bindings**: device list and show, rename, forget, ignore, register; per-device settings (uses phase 3 registry); controls list; bindings list, get, set, clear; app profiles | L | 0, 1, 3 (for device settings), 7 (soft, for action validation) | new `DeviceAutomation.swift` and `.cs`; reads `SettingsStore`, `MouseRegistry` |
| 7 | **Actions and window control**: action list, describe, check, run result; displays with stable ids; windows list; layouts; place by target; focus; pin by id; zoom and draw display choice; jump to display; break status | L | 0, 1 | new `WindowAutomation.swift` and `.cs`; edits to `WindowManager.swift` (act on a given window) and `WindowLayoutRunner.cs`, display id helpers in `WindowList.swift` and `WindowNative.cs`; `WindowsTable.cs` platform flag |
| 8 | **Diagnostics, events sources, doctor, capabilities**: doctor on both, capabilities, device and display change events, feature-state events | M | 1 (bus), 3 (config check), 6/7 for the sources | new `AutomationDoctor.swift` and `.cs`; hooks in `SettingsStore`, `Engine.swift` (screen change), `PerchEngine.cs` |
| 9 | **Other features**: Keep Awake schedules and status, backup, sync now and status, history, health read-only, Home quick actions, mirror cameras, keyboard read-only dump | M | 1, 2, 3 | new `ExtrasAutomation.swift` and `.cs`, one area per file |
| 10 | **Docs and tests**: rewrite `docs/perch-automation.md`, the Windows page, the Automation pages' examples (`AutomationPage.swift`, `AutomationPage.cs`, `AutomationExamples.cs`), Stream Deck mock and tests, Shortcuts intent notes, golden fixtures run by both platforms, conformance checklist for a real Windows PC | M, continuous | all | `docs/*`, `Tests/RemapperCoreTests/Automation*`, `windows/tests/Perch.Pointer.Tests`, `streamdeck/test`, `streamdeck/tools/mock-perch.js` |

### 5.3 Order and parallelism

```
0 ──> 1 ──┬──> 2
          ├──> 3 ──> 6
          ├──> 4
          ├──> 5
          ├──> 7 ──> (soft) 6
          └──> 8 (after 6 and 7 sources exist) ──> 9
10 runs alongside everything and closes the work.
```

* Run 0 and the descriptor part of 1 first; they set interfaces for everyone.
* After 1: 2, 3, 4, 5 and 7 can proceed in parallel (separate files). 6 follows 3 because per-device settings come from the settings registry. 8 and 9 come last because they read from the others.
* Hand the Windows halves to a separate agent per phase so a Mac-only agent never edits C#. Both halves of a phase meet at the fixtures from phase 0.

Proposed exit codes (additive; existing commands keep 1 for compatibility, and their `--json` reply carries the new `code`):

| Code | Meaning |
|:--|:--|
| 0 | done |
| 1 | refused or failed (unchanged) |
| 2 | bad usage |
| 3 | Perch not running |
| 4 | not authorised |
| 5 | not found |
| 6 | ambiguous (candidates listed) |
| 7 | permission or switch missing (OS permission, "Allow automation") |
| 8 | busy or conflict (a job is already running, revision mismatch) |
| 9 | timed out waiting (`--wait`) |
| 10 | not supported on this platform, device or build |
| 11 | confirmation needed (`--yes`) |

Proposed error envelope (the `error` string is kept for old clients):

```json
{ "ok": false, "error": "More than one workspace is called \"Morning\". Use its id.",
  "code": "workspace.ambiguous",
  "details": { "candidates": [ { "id": "3F2A...", "name": "Morning" }, { "id": "9B1C...", "name": "Morning" } ] } }
```

Proposed job reply (`202`):

```json
{ "ok": true, "accepted": true,
  "job": { "id": "j_8f3a", "kind": "workspace.run", "state": "running", "startedAt": "2026-10-27T09:00:00+11:00",
           "steps": [ { "item": "Safari", "outcome": "moved", "note": "" } ] } }
```
