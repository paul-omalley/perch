# The tray icon picture

The icon near the clock has the same eight pictures as the Mac's menu bar (`Sources/TrackballRemapper/Settings/MenuBarIcon.swift`): **Bird** (the
default), **Bird on mouse**, **Colour bird**, **Zip bag**, **Zip bag (colour)**, **Mouse**, **Trackball** and **Keyboard**. The app icon (`Assets/Perch.ico`: the exe, the
shortcut and the window) is a different thing: since 2.10.0 it is the Mac's zip bag of coffee beans with the bird stamped on it, made by `tools/make-app-icon.py` from the
Mac's Icon Composer layers (`Resources/AppIcon.icon`) on a warm off-white rounded tile.

## Where it is set

Perch Settings (the General page), in the first card, under Appearance:

* **Tray icon picture**: which of the eight, with a small preview drawn by the code that draws the tray icon.
* **Tray icon when Keep Awake is on**: On a cup, Cup badge, Solid amber, Coffee beans or No change, with a preview of the picture that way. For a zip bag the list is just
  Coffee beans and No change, as on the Mac (the bag fills with beans), and any other saved style reads as Coffee beans there; choosing a picture never changes the saved style.

Both are a preference of this PC, like the Mac's `menuBarIcon` and `menuBarAwakeStyle` defaults: they are saved in `windows-settings.json` beside the
config (`trayPicture`, `awakeIcon`), never in the synced `config.json`. `trayPicture` holds the Mac's ids (`bird`, `birdOnMouse`, `birdColour`, `bag`, `bagColour`,
`mouse`, `trackball`, `keyboard`); an unknown or missing value is the Bird. `awakeIcon` is `OnCup`, `CupBadge`, `Solid`, `Beans` or `None`. Search finds it as "Tray icon picture" (also "menu bar icon", "bird", "keep awake mark");
its id is the Mac's `settings.menubar`.

## What is drawn

* **Bird and Bird on mouse** come from the Mac's artwork, redrawn at 256 pixels by `tools/make-tray-art.py` (it imports `scripts/make-icons.py`, so the
  bird is the same bird) into `Assets/TrayArt/*.png`, embedded in the program. They are black with the shape as alpha.
* **Colour bird, Zip bag and Zip bag (colour)** are the Mac's own menu bar pictures (`Resources/MenuBar/menubar-bird-colour.png` and `menubar-bag*.png`, 144 pixels,
  drawn by `scripts/icon-art/make_menubar.py` and rendered by VectorCraft on a Mac), trimmed and given the tray's clear space by the same script. Each bag has a second
  picture, the same bag full of coffee beans (`tray-bag-beans.png`, `tray-bag-beans-colour.png`). The one-colour bag keeps the Mac's shading as partial transparency, so the
  film reads as clear on either taskbar; the colour bag (clear film with a dark and a light edge, blue and yellow zip rails, the colour bird, brown beans) keeps its colours.
* **Mouse, Trackball and Keyboard** are drawn in code (`Perch.Core/Tray/TrayIconComposer.cs`, class `TrayArt`) as simple filled silhouettes with a few cut-outs, in the
  bird's style: a mouse with its button seam and wheel, a ball rising out of a base, a keyboard with rows of keys (fewer, bigger keys below 24 pixels).
* **One-colour pictures take the taskbar's ink.** Perch reads `HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize\SystemUsesLightTheme` (the taskbar follows
  the system theme, not the apps' one) and draws white on a dark taskbar and near-black (`#1A1A1A`) on a light one. It redraws when Windows says a preference or the
  display settings changed (`SystemEvents`), and the one-second timer that already watches Keep Awake re-reads the value, so a theme switch shows within a second.
  The colour bird and the colour bag keep their colours on both.
* **Keep Awake's mark** follows the Mac's three: the picture sitting on an **amber cup** (the bird perches with its feet in the rim; the drawn pictures stand on it), a
  **cup badge** (an amber cup bottom right with a thin clear halo round it, not the Mac's big clear circle, which would bite too much out of a full-size picture), or **Solid**
  (an amber rounded square with the picture cut out of it; the colour bird is cut out too, because coral on amber melts together at 16 pixels). No change leaves the picture alone.
  **Coffee beans** is the Mac's bean badge: one amber coffee bean bottom right, tilted, with its seam cut through it and a thin clear halo round it. A **zip bag** takes none
  of these: while Keep Awake is on it is drawn full of beans, whatever style is saved, unless the style is No change.
  The Windows tray has never had a separate paused picture (Pause shows in the tooltip and the menu), so there is none here.

## Sizes

The icon is built at the size Windows wants, `SystemInformation.SmallIconSize` (16 at 100% scaling, 20 at 125%, 24 at 150%, 32 at 200%, more above that), and the same icon
file also holds 16, 20, 24 and 32, each drawn natively at that size (not scaled from one) so Windows can pick an exact match. Pictures are averaged down from the 256 pixel
master (a box filter) or sampled from shapes at six by six points a pixel, so edges are anti-aliased and the same at every size.

The icon is made as a real `.ico` in memory (32 bit bitmap entries with alpha, written by `IcoWriter`) and loaded with `new Icon(stream, size)`, so there is no `GetHicon` handle to
destroy: the `Icon` owns its data and is disposed when it is replaced. The old icon is disposed after the new one is on the `NotifyIcon`.

## Code map

* `Perch.Core/Tray/TrayPicture.cs`: the ids, titles, the forgiving parse of the saved value, which pictures are one colour, the ink for a light or dark taskbar, the icon sizes.
* `Perch.Core/Tray/TrayRaster.cs`: `Pixmap` (premultiplied RGBA), `Mask`, shapes, the box-filter scaler. No GDI+.
* `Perch.Core/Tray/TrayIconComposer.cs`: the picture and Keep Awake's mark at any size, and the drawn pictures and the cup. `IcoWriter.cs`: the `.ico` bytes.
* `Perch.Windows/Tray/TrayIconFactory.cs`: reads the embedded art, the registry value and the small icon size, and makes the `Icon`. `TrayIcon.cs` asks for a redraw when the picture,
  Keep Awake, the theme or the size changes. `Shell/AppearanceSettings.cs` keeps the setting. `Pages/GeneralPage.cs` is the row.
* Tests: `tests/Perch.Core.Tests/TrayPictureTests.cs` (parse, ink, sizes, every picture at every style and size, the `.ico` layout).

## Trying it on a PC

1. Settings, General: pick each picture; the tray icon changes at once. Look at 100%, 125%, 150% and 200% scaling (Windows Settings, Display). Sign out and in after changing scaling, as Windows asks.
2. Windows Settings, Personalisation, Colours, "Choose your mode" Light, then Dark (and Custom with the Windows mode set differently from the app mode): one-colour pictures should flip between near-black and white
   within a second; the colour bird should not change.
3. Turn Keep Awake on from the tray menu, then try the three styles and No change.
4. Quit and start Perch: the same picture comes back. Edit `trayPicture` in `windows-settings.json` to `nonsense`: the Bird.
5. Pick Zip bag, then Zip bag (colour), with Keep Awake on: each fills with beans; the Keep Awake list offers only Coffee beans and No change. Pick the Bird again: the style
   you had before is still there. The colour bag should read on a light and a dark taskbar.

## The menu

The menu follows the Mac's menu bar menu. Right-click the icon:

* At the top: Perch's state, the ELECOM line, the app in front, then **what is connected**, one line per connected device with its battery (`MX Master 3S  80% (charging)`), or "No devices connected". Below those, only when they apply: "Warning: Logi Options+ is running" (with a Logitech device), **ELECOM Mouse Assistant is running: quit it** (asks it to close, and ends it after two seconds if it is still there), and **New mouse found: ... Set up...** for a mouse that is plugged in but not set up (opens Perch, where Home has the Set up, Ignore and Not now card). These are rebuilt each time the menu opens, because they look at the running programs.
* **Stop all macros**: only shown when you have macros, and live only while one is playing.
* **Zoom and Draw** has **Start a break for** 5, 10, 15, 20 or 30 minutes (hidden while a break runs, then "End the break" is there). Workspaces, Always On Top, Keep Awake and the toggles are as before.
* The words and rules are in `Perch.Core/Tray/TrayMenuText.cs` (tested); the menu is `Perch.Windows/Tray/TrayIcon.cs`; Quit Mouse Assistant is `Perch.Windows/Elecom/MouseAssistantControl.cs`, also used by the **Quit Mouse Assistant** button on the card Home shows when it is running.

Trying it: connect a Logitech mouse and open the menu (its battery shows); start a macro with a long wait and use Stop all macros; pick a break length and see the timer; start ELECOM Mouse Assistant with an ELECOM mouse and press the quit item; plug in an unknown mouse and look for the New mouse line. Unverified on a real PC: all of these.
