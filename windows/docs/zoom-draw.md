# Zoom and Draw

A presenting tool in the spirit of Sysinternals ZoomIt (behaviour only; the code is Perch's own), in the Presenting hub, built to the shared
contract in `../../docs/zoomit.md`. It lives in the Pointer feature (`Perch.Pointer.Core` for the logic, `Perch.Pointer` for the Windows parts)
and shares its settings with the Mac. Three modes, each started by a global hot key, the tray menu, a button action or automation. Nothing is
on when Perch starts, and nothing listens to the keyboard or mouse until a mode is on screen.

## The modes

* **Zoom (still).** A plain GDI copy of the display the pointer is on (no permission needed), shown in a borderless topmost window that covers
  exactly that display in physical pixels (per-monitor DPI, so mixed scaling is correct), zoomed to the start level around the pointer. The
  picture pans with the mouse: the pointer at the left edge of the display shows the left edge of the picture, at the right edge the right
  edge, so the point under the pointer is always the point that was under it before the zoom, and the picture always covers the display. The wheel or
  Up and Down zoom by a quarter at a time between 1x and 8x (eased when "Ease in and out" is on). Ctrl+C copies the picture as it is on screen,
  Ctrl+S saves a PNG (a save dialog, starting in Pictures), Esc, a right click or the hot key again leaves. The apps underneath keep running but are hidden.
* **Draw.** A left click while zoomed (or the Draw hot key, which copies the display at 1x) starts drawing; the picture then stops following the
  pointer. Drag draws freehand in the pen colour and width. With keys held it is a straight line (Shift), rectangle (Ctrl), ellipse (Tab) or arrow
  (Shift+Ctrl); the shape can change part way through a drag. R G B O Y P pick red, green, blue, orange, yellow, pink; Shift with one makes a
  translucent highlighter. `[` and `]` or Alt with the wheel change the width. E erases everything (Ctrl+Z brings it back), Ctrl+Z undoes without
  limit. W turns the picture into a whiteboard and K a blackboard (again to go back). T is text: click to place it, type, Enter or Esc to finish;
  the wheel changes the size; it uses the pen colour. Space puts the pointer in the middle of the display. Esc or a right click leaves drawing: back to
  the zoom if it started there (the drawing is dropped), else out. Ctrl+C and Ctrl+S copy and save the result. The pen width and text size are
  pixels on the screen at whatever zoom the stroke was made.
* **Break timer.** A full-screen countdown on the pointer's display in the settings' background colour, big digits (white or black, whichever reads
  better). Up and Down or plus and minus add or take off a minute (taking off never runs it out by accident: it stops at one minute), Esc or a right
  click ends it. At zero it says "Break over", counts up how long it has run over (setting) and plays a Windows system sound once (setting; the name
  is a system sound alias, and a Mac sound name is mapped to a close one). Starting it again while it runs ends it. A mode that cannot start while
  another is up says so rather than stacking windows.

All keys and mouse events come from the overlay window itself as ordinary WPF events: there is no global hook. The window leaves by itself if it
loses the keyboard focus (Alt+Tab, another window), except while its own save dialog is up.

## Settings

The Mac's `global/zoomTools`, same JSON (see the contract): `zoomKeyCode`, `zoomModifiers`, `drawKeyCode`, `drawModifiers`, `breakKeyCode`,
`breakModifiers`, `zoomStartLevel`, `zoomAnimates`, `penColor`, `penWidth`, `highlighterOpacity`, `textSize`, `breakMinutes`, `breakBackground`,
`breakShowElapsed`, `breakSound`, `breakSoundName`. Shortcuts are stored as a Mac key code and modifier names (option is Alt, command is the
Windows key), exactly like the other shortcuts; the shortcut recorder on the page does the translation. Reading is forgiving one key at a time,
values are held to their limits when used (the file keeps what was typed), and keys this version does not know survive a save. The item is in
`Perch.Sync.Core/ConfigItems.cs`, so it syncs and is in a backup.

## Where it is

Presenting hub, tile "Zoom and Draw" (three shortcut rows, the settings, "Try zoom", "Try draw", "Start a break", the in-mode keys); the tray menu
has a Zoom and Draw submenu; the button actions `zoomStill`, `zoomDraw` and `breakTimer` (Tools) work from any button. The Home page's Presenting
card also shows when a break is running.

## Automation

| Command | Tier | What it does |
|:--|:--|:--|
| `zoom.show` | safe | the still zoom (ends it if it is showing) |
| `draw.show` | safe | draw (ends it if it is showing; from the zoom it starts drawing) |
| `break.start` (`minutes`, 1 to 180) | safe | the break timer; the setting's minutes without `minutes`. Starts again if one is already running |
| `break.stop` | safe | ends the break |

`perch zoom show`, `perch draw show`, `perch break start --minutes 5`, `perch break stop`, `perch://break/start?minutes=5`.

## Checking it

`Perch.exe --zoom-check C:\temp\zd` writes `C:\temp\zd-report.txt` (add `--quiet` for no message box). It runs the pure parts (settings JSON, zoom
maths, shapes and the drawing, the keys, the break state machine, the shortcut mapping, the automation commands) on built-in fixtures, then lists this
PC's displays and says whether a screen copy of each worked (the copy is thrown away at once). It shows no overlay and registers no hot key. Exit
code 0: all passed; 1: a check failed; 2: the report could not be written.
