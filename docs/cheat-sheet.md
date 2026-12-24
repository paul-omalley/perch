# Cheat sheet (hold to peek)

A read-only panel over the screen that shows, for the app in front:

- what each remapped control on every connected mouse does, marking the ones that app has its own setting for;
- the Actions Rings, with their bubbles where the ring would put them;
- each connected keyboard's layers: the base layer, then up to three more that change something.

It takes no clicks or keys and changes nothing on any device. It asks to be left out of screen shares (`sharingType = .none` on the Mac, `WDA_EXCLUDEFROMCAPTURE` on Windows 10 2004 and later). That has not been checked, and newer macOS capture is reported to ignore the Mac setting, so do not rely on it to hide anything.

## Opening it

- **A button:** set it to *Pointer & Effects > Cheat sheet of this app's controls (hold)*, or the press-to-open, press-to-close version. A wheel notch cannot be held, so it opens and closes.
- **A shortcut:** record one on the Keystrokes page and hold it. There is none by default. It syncs as `global/cheatSheet`.

Another app coming forward closes it on the Mac.

## What it leaves out

- Typed text and shell commands are never shown, only "Type text" and "Run a command".
- The keyboard does not tell Perch which layer is active, so the sheet shows the layers side by side.
- Knob turns are not drawn (a knob's push is). Trackpad gestures are not listed.
- A keyboard Perch has not read yet shows a note instead of its keys. On Windows it is read then, so opening the sheet again shows it.

## Not yet tried by hand

The Mac panel, its shortcut and its setting have not been compiled. On neither platform has the sheet been seen on a real screen. Try: hold a button and the shortcut in two apps; let go after switching apps; share the screen with it open; a large keyboard on a small display; sleep while holding it.
