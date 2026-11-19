# Always On Top and Workspaces (design contract for Mac and Windows)

Two window tools for the Presenting hub, built the same way on both platforms. Pure logic in the shared-logic projects (Swift `RemapperCore`, C# `Perch.Pointer.Core` or a sibling Core project), tested; services and pages per platform.

## Always On Top
**Windows**: the real thing. `SetWindowPos(hwnd, HWND_TOPMOST, ...)` on the foreground window (and `HWND_NOTOPMOST` to release), toggled by a global hotkey (use `Perch.Platform/Native/GlobalHotKey.cs` and `MacKeyMap` for the synced key code), a menu or tray item, an automation command and a page. Optional thin coloured border drawn around pinned windows (a click-through topmost overlay following the window, a setting, default on). Never pin Perch's own overlay windows, the desktop, the taskbar or a window that is already topmost by itself (report that). Unpin everything when the feature is switched off and on exit. A pinned window that closes is forgotten.

**Mac**: macOS does not let another app raise a window's level (verified on 2026-10-24: `SLSSetWindowLevel` on a window owned by another process returns 0 but changes nothing). So the Mac version is a **floating live copy**: pinning the front window opens a borderless floating panel (above normal windows and over other Spaces' full-screen apps as the ring does: look at `CursorRingService`) that shows that window live, using ScreenCaptureKit with a window filter (`SCContentFilter(desktopIndependentWindow:)`, as in `Overlay/LiveCapture.swift` and `Settings/WindowSnapshot.swift`), which keeps working while the real window is covered. Perch already has Screen Recording permission for other features; when it is missing, say so on the page. The copy can be dragged, resized (keeping the window's aspect ratio) and closed; settings: opacity, click-through (default off), hide while the real window is frontmost (default on), a thin border. Clicks on the copy are passed to the real window with `CGEvent.postToPid` at the matching point when 'send clicks to the real window' is on (default off, say so in the UI); keyboard input stays with whatever has focus. Be honest in the page text: 'macOS cannot float another app's own window, so Perch shows a live copy of it on top.' Pinned copies go away when the real window closes, the app quits, or the feature is switched off.

Settings (shared JSON item `global/windowTools`, in `AppConfig.windowTools`): `{ "alwaysOnTopKeyCode": int|null, "alwaysOnTopModifiers": [string], "pinBorder": bool (default true), "pinBorderColor": RGBA-like as other settings, "pinOpacity": 0.3 to 1 (default 1), "pinClickThrough": bool (false), "pinHideWhenFront": bool (true, Mac), "pinSendClicks": bool (false, Mac) }`. Modifiers are named control, option, command, shift (option = Alt and command = Win on Windows). Defaults are off (no hotkey); nothing is pinned at start.

Automation: toggles `always-on-top` with `on` (pin the front window), `off` (unpin all) and `toggle` (pin or unpin the front window); state feature `alwaysOnTop {on: true when any window is pinned, detail: "2 windows"}`; safe tier. Button action `toggleAlwaysOnTop` in the action catalogue (Mac `ActionCatalog.swift`; the Windows catalogue is generated from it by `windows/tools/gen_catalog.py`).

## Workspaces
A workspace is a named set of apps and where their windows go, launched with one click.

```json
{ "id": "uuid", "name": "Morning setup",
  "items": [
    { "appName": "Safari", "mac": {"bundleID": "com.apple.Safari"}, "windows": {"exe": "C:\\Program Files\\...\\msedge.exe"},
      "titleContains": null,
      "display": {"index": 0, "name": "Built-in Retina Display"},
      "frame": {"x": 0.0, "y": 0.0, "w": 0.5, "h": 1.0},
      "launchIfClosed": true, "launchTimeoutSeconds": 15, "minimised": false } ],
  "createdAt": "2026-10-24T09:00:00Z" }
```
Shared JSON item `global/workspaces` (an array of workspaces, in `AppConfig.workspaces`, default empty); synced and backed up; one platform ignores the other's `mac` or `windows` entry (an item with none for this platform is skipped with a note in the result). `frame` is a fraction of the display's usable area (visible frame on the Mac, work area on Windows), top left origin, so a workspace survives a different resolution. `display` is matched by name, then index, then the main display.

Pure core (tested): the model with tolerant JSON, `WorkspaceLayout.resolve(item, displays) -> rect` (display choice and fraction to points, clamped inside the display), the plan for a launch (which items to launch, which only to move, which to skip and why), capture naming (unique names), and a result summary ('Launched 3, moved 2, skipped 1: Foo has no Mac app').

Capture: a 'Capture open windows' button lists the visible, ordinary, titled windows of regular apps (not Perch, the Dock, the menu bar, tool or helper windows, minimised or hidden ones) with a checkbox each and the display they are on; the person chooses, names the workspace and saves. Windows frames are saved as fractions. Editing: rename, reorder, remove an item, toggle launch-if-closed per item, 'Update from open windows' (recapture the frames of the apps that are open). Also (Mac): add apps from the open windows not yet in the workspace, redesign it from all open windows (items matched by bundle id and title rule, closed apps kept unless unticked, removals confirmed), add an app that is not open with a display and layout preset or 'just open it', per-item display and layout presets with an optional percent row, and duplicate.

Run: for each item in order, find the app's running window (match by bundle id or exe, and `titleContains` if set); if not running and launchIfClosed, launch it and wait up to the timeout for its first window; move and resize the window to the resolved rect (Mac: Accessibility, reuse `WindowManager.swift` and the snapping code; Windows: `SetWindowPos`, reuse the window layout runner in `Perch.Platform/Native/WindowLayoutRunner.cs`); un-minimise if needed; never block the UI thread; report progress and a final summary through the usual flash or HUD. Never close or quit anything. Needs Accessibility on the Mac (say so if missing).

Where it appears: Home, Presenting hub, tiles 'Workspaces' and 'Always On Top' with their own pages; the menu bar panel (Mac) gets a Workspaces page that runs one, and the tray menu (Windows) a Workspaces submenu; both also have a pin or unpin item. Automation: `workspace.run` with `id` or `name` (guarded tier, because it launches apps), `perch://workspace/run?name=...` follows the usual links rule (guarded), and `workspace.list` is not needed. The Stream Deck plugin needs no change (Perch Command covers it).

## Tests
Pure: settings round trip with missing and odd keys, workspace JSON round trip and tolerance, layout resolve (two displays, a missing display, clamping), launch plan, capture filter rules (a window list fixture), naming, automation commands and the guarded tier, sync item round trip. Services are tested by hand by the lead.

## Command line and API (API v2, phase 4)
Workspaces are fully scriptable on both platforms with the same ids, JSON and behaviour (contract: `docs/cli-api-v2.md` sections 9 and 10; commands: `docs/schemas/cli/workspaces.json`; cases: `docs/conformance/cases/workspaces/`, `docs/conformance/cli/workspaces/`). Everything goes through the services the pages use (`WorkspaceService`, the settings store on the Mac; `WorkspaceService` and `PerchEngine.UpdateConfig` on Windows), so validation, persistence, the `global/workspaces` sync item, Undo and `workspace.changed` events behave as for an edit in the app.

```
perch workspace list | show <ref> | plan <ref>
perch workspace create [name] [--from-file f.json]      rename <ref> <new name>      duplicate <ref> [--name N]
perch workspace update <ref> [--name N] [--from-file f.json] [--from-open]
perch workspace delete <ref> --yes                        (destructive; Undo is offered for ten seconds, as in the app)
perch workspace candidates                                 (open windows that capture can save)
perch workspace capture --name N (--window w123 ... | --app Safari ... | --all)
perch workspace item add <ref> (--app A | --window w123) [--display main|2|id|name] [--layout left-half | --frame x,y,w,h] ...
perch workspace item set|move|remove <ref> <item> ...
perch workspace export [--only ref[,ref]] [--include-sensitive] > f.json
perch workspace import --from-file f.json [--on-conflict skip|replace|rename] [--allow-redacted] [--dry-run]
perch workspace run <ref> [--wait] [--timeout 60s] [--dry-run]      status      cancel
```

* **Names.** `<ref>` is an id, an exact name or the start of a name that only one workspace has; a name that only contains the text needs `--fuzzy` (the old Mac "contains" is no longer the default, and Windows now takes a unique start too). More than one match is `ambiguous` with candidates.
* **Plan and dry run.** `plan` (and `run --dry-run`) changes nothing. Per app: `launch`, `move`, `unchanged` (open, nothing saved to place) or `skip`, with a reason code (`no-target-for-this-platform`, `app-not-running-and-launch-off`, `not-installed`, `no-displays`, `no-place-saved`), the display it would get (`requested`, `fallback`, `missing`), the exact rectangle in points (Mac) or pixels (Windows), whether the saved fractions had to be clamped, the display names the workspace uses that are not here now, and what a run needs (`accessibility` on the Mac).
* **Run** is a job (`workspace.run`, one at a time) built on the same code as the Run button: per item `{item, outcome: launched|moved|unchanged|skipped|failed|stopped, note, reason, errorCode, display, frame}`, `counts`, `summary` and `status` (`partial` when an app failed or was skipped for a problem such as not being installed; an item with no target on this platform is not a problem). `workspace status` shows the running job and the last one.
* **Cancel** (`workspace cancel` or `job cancel`) is cooperative: the run stops before its next app and while waiting for a window, the remaining apps are reported `stopped`, and the job ends `cancelled`. Limits: an app that is already launching is not stopped (it stays open, unplaced), a window that is mid-move finishes its move, and nothing is ever closed or undone. It also stops a run started from the app.
* **Export and import** use the shared `perch.export` file. Window title rules are left out (set to null and named in `_redacted`) unless `--include-sensitive`; such a file needs `--allow-redacted` to import and never overwrites a title rule on replace. Conflict means the same workspace id: `skip` leaves it, `replace` overwrites it (destructive, needs `--yes`, Undo offered), `rename` adds a copy with a new id and name. Bad items are reported and the rest import. `--dry-run` shows the plan (create, skip, replace, rename, what was repaired, and workspaces with no target on this computer).
* **Layouts** for `--layout`: whole-display, left-half, right-half, top-half, bottom-half, centre-half (a full-height centred half), first-third, centre-third, last-third, first-two-thirds, last-two-thirds, top-left, top-right, bottom-left, bottom-right, just-open (open the app, do not place it). Frames are strict fractions; files are cleaned by the tolerant decoder and the reply lists what was repaired.
* **Permissions.** Reads and `plan` are safe. Writes and `run` are guarded (a link needs "Let links run any command"; a Shortcut asks first); delete and a replacing import are destructive (token only, `--yes`). On the Mac, `run`, `capture`, `candidates` and `update --from-open` need Accessibility and say so with the pane to open.
