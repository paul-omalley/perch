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

Where it appears: Home, Presenting hub, tiles 'Workspaces' and 'Always On Top' with their own pages; the menu bar menu (Mac) and tray menu (Windows) get a Workspaces submenu that runs one and a pin or unpin item. Automation: `workspace.run` with `id` or `name` (guarded tier, because it launches apps), `perch://workspace/run?name=...` follows the usual links rule (guarded), and `workspace.list` is not needed. The Stream Deck plugin needs no change (Perch Command covers it).

## Tests
Pure: settings round trip with missing and odd keys, workspace JSON round trip and tolerance, layout resolve (two displays, a missing display, clamping), launch plan, capture filter rules (a window list fixture), naming, automation commands and the guarded tier, sync item round trip. Services are tested by hand by the lead.
