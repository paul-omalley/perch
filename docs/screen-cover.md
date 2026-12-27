# Cover boxes and the privacy curtain

Hide part of a screen, or all of one, while you share it. Mac and Windows.

* **Cover boxes:** solid rectangles over parts of a display. **Edit cover boxes** (tray or menu bar, Zoom and Draw page, a button, `perch cover edit`) dims the display under the pointer: drag to draw, drag a box to move it or its corner to resize, right click or Delete to remove, Esc or Enter when done. The covers stay on afterwards. Then show or hide them all with the shortcut, the tray, a button (`coverBoxes`) or `perch cover toggle`. Clicks pass through them.
* **Privacy curtain:** covers the whole display under the pointer with your text ("Back in a moment"). It takes the mouse. Esc, a double click, the shortcut, the tray or `perch cover curtain` takes it down.
* **Scenes:** a Scene's **Cover boxes** choice turns them on or off and puts them back when the Scene ends. If there are no boxes yet, the Scene says so.
* **Links:** the `perch://` links for these are guarded, so a web page cannot uncover your screen unless you have let links run any command.
* **Paused Perch** leaves covers and the curtain up, so nothing is uncovered by accident. Quitting Perch removes them.

## Limits

* You see the covers too: viewers get what is on your screen.
* Only a share of a **whole display** includes them. A share of one window or tab does not.
* Boxes stay where they are drawn; they do not follow a window.
* Boxes belong to one computer and are not synced (`cover-boxes.json` in Perch's data folder, as fractions of each display). If displays are rearranged, boxes follow a display of the same size; if none fits, Perch says nothing is covered.

Shortcuts and the curtain text are in `global/zoomTools`: `coverKeyCode`, `coverModifiers`, `curtainKeyCode`, `curtainModifiers`, `curtainText`. No shortcut is set to begin with. A Mac build older than 2.22.0 drops these keys, and a Scene's cover choice is kept.

## Not yet tried by hand

The Windows windows have been checked on their own on two displays. Not tried: drawing with a real mouse, the shortcuts, tray, page and Scenes inside Perch, and what a viewer sees in a call. Nothing on the Mac has been compiled.
