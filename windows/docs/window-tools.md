# Always On Top and Workspaces

Two window tools in the Presenting hub, built to the shared contract in `../../docs/workspaces.md`. Both live in the Pointer feature
(`Perch.Pointer.Core` for the logic, `Perch.Pointer` for the Windows parts), and both share their settings with the Mac.

## Always On Top

The real thing: `SetWindowPos(hwnd, HWND_TOPMOST, ...)` on the window in front, and `HWND_NOTOPMOST` to let it go (the Mac cannot do
this to another app's window, so it shows a floating live copy instead).

* **How to pin.** A global shortcut (set on the Always On Top page; stored as a Mac key code and modifier names, so it syncs), the
  tray menu (Always On Top), the Home switch, any button bound to the action "Keep the front window on top (pin or unpin it)"
  (`toggleAlwaysOnTop`), or automation. From Perch's own window, or the tray, the target is the last ordinary window that was in front.
* **What is never pinned.** Perch's own windows (anything in Perch's process, including the border), the desktop, the taskbar and the
  shell's surfaces, minimised or hidden windows, and a window that already stays on top by itself (Task Manager, for example): that is
  reported in words, not pinned. Windows may also refuse for a window that runs as an administrator when Perch does not; Perch checks the
  result and says so.
* **The border.** A thin coloured ring (default on, colour is a setting) drawn by a click-through, non-activating, topmost window that is
  kept directly above the pinned window in the stack and follows it (50 ms timer, only touches Windows when the window moved, was resized or the
  stack changed). Thickness follows the window's display scale.
* **See-through and click-through.** Settings `pinOpacity` (0.3 to 1) and `pinClickThrough`. Perch adds `WS_EX_LAYERED` (and
  `WS_EX_TRANSPARENT`) to the pinned window and puts the style back when it is let go. A window that is already layered, and Store apps
  (`ApplicationFrameWindow`), are left alone.
* **Let go.** `always-on-top.off`, the Unpin all item, or the per-window Unpin button; every pinned window is also let go when Perch
  quits. A pinned window that closes (or that the app takes off topmost) is forgotten within a quarter of a second.
* **State.** `alwaysOnTop: { on: true, detail: "2 windows" }` while any window is pinned.

Settings (`global/windowTools`): `alwaysOnTopKeyCode`, `alwaysOnTopModifiers`, `pinBorder`, `pinBorderColor` (`{r,g,b,a}`), `pinOpacity`,
`pinClickThrough`, `pinHideWhenFront` and `pinSendClicks` (the last two are the Mac's; kept and written back). Reading is forgiving one
key at a time, and keys this version does not know survive a save.

## Workspaces

A named set of apps and where their windows go (`global/workspaces`, an array). The JSON is the Mac's exactly: this PC reads and writes
the `windows: { exe }` half of each item and keeps the Mac's `mac` half (and any key it does not know) untouched, so a save here never
loses what the Mac wrote.

* **Capture.** "Capture open windows" lists the windows that are visible, ordinary, titled and not minimised or cloaked, with a checkbox
  and the display each is on. Left out: Perch itself, the desktop and taskbar, tool windows, owned dialogs, helpers such as the input
  panel and Start, anything under 100 x 60 pixels, and a window whose program cannot be read. Windows are saved as a fraction of the
  display's usable area (taskbar excluded), using the visible frame (without Windows' invisible resize borders), so a workspace survives a
  different resolution. A Store app is saved with "open it if it is closed" off, because starting its frame host does nothing.
* **Edit.** Rename (names stay unique), reorder, remove an item, switch "open it if it is closed" per item, Duplicate, Delete, and
  "Update from open windows" (recaptures the place of every app that is open; the others are named and left as they were).
* **Run.** On a worker thread, in order: an item whose app is open is moved; one that is closed and set to open is started with
  `Process.Start` on its saved program and Perch waits up to its timeout (1 to 120 s, default 15) for its first window, takes what is
  there 0.7 s later (splash screens), and moves it; one with no Windows program, or not open and not to be opened, or whose program is
  not on this PC, is skipped with the reason. A minimised or maximised window is brought back to its normal size first, a window that
  moves itself again after opening is placed once more, and `minimised: true` minimises it afterwards. Perch **never closes, quits or
  kills anything**. Windows that run as an administrator cannot be moved by a normal Perch and are reported. The display is chosen by
  name, then index, then the main display; positions are physical pixels from the display's work area, so mixed scaling is correct.
* **Result.** A message on screen ("Morning setup: Launched 3, moved 2, skipped 1: Foo has no Windows app"). One run at a time.
* **Editing.** Each workspace on the page has an Edit menu and each item a place menu (core: `WorkspaceEditing.cs`). *Add apps from open windows* lists
  only the windows not already in the workspace (matched by program and title rule, as a run does), none ticked, and appends the ticked ones. *Redesign
  from open windows* lists every open window plus the workspace's apps that are not open ("Not open", ticked): a ticked app keeps its item and takes the
  window's screen and place now, unticking removes it (after a confirmation), new windows are added only if ticked, and the name can change there too;
  Cancel changes nothing. *Add an app that is not open* takes a program (the Open dialog starts in the Start menu, so shortcuts work), a screen and a
  layout preset (whole display, halves, thirds, two thirds, quarters, centre half) or "just open it, do not place it", and adds it with launch-if-closed on.
  An item's place menu changes its screen and preset, or an exact place in percent, without capturing. Items can be moved up and down, and a workspace
  duplicated (new ids, name "Name copy"). Every edit changes only what it is about: order, title filters, launch and minimise settings stay, and the
  Mac's `mac` entry and any key this version does not know are kept. The tray's Workspaces submenu has "Edit workspaces..." to open the page.
* **Per-app options on an item.** The "More" button on an item (the three dots) has *Only a window with a title...* (a box appears under the item: only a
  window whose title has that text in it, in any case, counts as the item's window, so a run and "Update from open windows" pick the right Chrome
  window; *Any window of the app* clears it, and a blank box is no rule, as on the Mac) and *Minimise it after placing* (a tick; the item's line then
  ends "then minimised"). Core: `WorkspaceEdit.SetTitleContains` and `SetMinimised`. Check on a PC: with two Chrome windows, a title rule moves only the
  matching one; a minimise tick leaves the window minimised after the run.
* **Where.** Presenting hub, tiles Always On Top and Workspaces; tray menu: Workspaces submenu (click one to run it) and the Always On
  Top submenu.

## Automation

| Command | Tier | What it does |
|:--|:--|:--|
| `always-on-top.on` | safe | pin the front window |
| `always-on-top.off` | safe | unpin every window |
| `always-on-top.toggle` | safe | pin or unpin the front window |
| `workspace.run` (`id` or `name`) | guarded | run a workspace; returns at once, the result shows on screen |

`perch always-on-top toggle`, `perch workspace run "Morning setup"`, `perch://always-on-top/toggle`,
`perch://workspace/run?name=Morning%20setup` (guarded: only when links may run any command). A name shared by two workspaces is refused
with a message; use the id.

## Sync and backup

Both are shared items registered in `Perch.Sync.Core/ConfigItems.cs` (`global/windowTools`, `global/workspaces`), so they sync and are in
a backup with no other change.

## Checking it

`Perch.exe --window-tools-check C:\temp\wt` writes `C:\temp\wt-report.txt` (add `--quiet` for no message box). It runs the pure parts
(settings and workspace JSON, layout, plan, capture rules, naming, summary, shortcut, automation) on built-in fixtures and adds a
read-only look at this PC's displays and how many windows capture would offer (a count, never titles). It does not move, pin, open or
close anything. Exit code 0: all passed; 1: a check failed; 2: the report could not be written.

Not tested automatically (needs a real Windows desktop): the `SetWindowPos` calls, the border overlay following a window, see-through
and click-through, launching and waiting for windows, and the dialog and pages.


## Workspaces and the design pass

Deleting a workspace, taking an app out of one (the cross on its row, or unticking in Redesign) and the like act at once and offer Undo for ten seconds (`ConfigEdits` and `ConfigUndo` in `Perch.Pointer.Core`; Undo puts the whole `workspaces` list back as it was). Apps and workspaces are put in order by dragging the handle at the left of a row (a "Change the order" group at the top lists the workspaces); there are no arrow buttons, and `Alt+Up` / `Alt+Down` on a handle move it. While a workspace runs its Run button is a spinner. Home's quick actions can include one tile per workspace (`workspace:<id>`; a tile whose workspace has been deleted stops showing).
Check on a PC: drag an app in a workspace and Run it: the order is the new one; delete a workspace and Undo from the toast within ten seconds, then check Home's tile came back; drop a row with a flick and see it settle with a small overshoot.
