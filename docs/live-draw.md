# Live draw

Draw over the apps while they keep running. (Still Zoom and Draw, `docs/zoomit.md`, freeze the screen first.) Mac and Windows.

* **Start and end:** the Live draw shortcut, the tray or menu bar panel, a button action (`liveDraw`), or `perch draw live`. It covers the display under the pointer. Esc or a right click ends it.
* **Draw or click through:** while drawing, Space switches to click-through: the ink stays and every click goes to the app underneath. The keys then belong to that app, so come back with the click-through shortcut, the tray or menu, a button action (`liveDrawThrough`) or `perch draw through`. A thin frame in the pen colour shows while Perch has the mouse. Switching to another app while drawing also clicks through.
* **Pens:** drag to draw. R G B O Y P pick a colour (Shift for a highlighter), `[` `]` or Alt/Option with the wheel change the width. Shapes use the same held keys as Draw. E erases, Ctrl/Command+Z undoes.
* **Laser ink:** L. New strokes fade and go after 1.5 to 4 seconds (default 2.5), counted from when the stroke is finished. Ink drawn before stays.
* **Step stamps:** N. Each click puts down the next numbered circle. Stamps never fade; undo and erase give the numbers back.
* **Screen sharing:** the overlay is deliberately visible in shares and recordings.

Settings are in `global/zoomTools`: `liveKeyCode`, `liveModifiers`, `liveThroughKeyCode`, `liveThroughModifiers`, `liveLaser` (false), `laserSeconds` (2.5). No shortcut is set to begin with. A build older than 2.20.0 on the Mac drops these keys if it saves the item, so update every Mac in a sync group.

Not in live draw: text, whiteboard or blackboard, copy and save (still Draw has them), and more than one display at once. Still zoom, Draw and the break timer end it.

## Not yet tried by hand

Checked on a Windows PC by opening the overlay window on its own: it takes the mouse while drawing, passes clicks through in click-through, and draws shapes and stamps. Not tried: drawing with a real mouse, the keys, the fade, the shortcuts, tray and page inside Perch, a second or scaled display, and a real screen share. Nothing on the Mac has been compiled or tried.
