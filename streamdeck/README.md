# Perch for Stream Deck

A Stream Deck plugin that controls Perch (Mac and Windows) through Perch's local automation server. The protocol is in `../docs/perch-automation.md`. The same plugin works on both computers: it reads Perch's `automation.json` to find the server and the token.

## Install

1. Make the plugin file (once, and again after changes): `tools/package.sh`. It needs node and npm, and a network connection for the one-off install of the Stream Deck SDK. The result is `dist/Perch.streamDeckPlugin` (about 1.2 MB).
2. Double-click `Perch.streamDeckPlugin`. Stream Deck installs it and a **Perch** group appears in the actions list.
3. Keep Perch running. Turn on "Allow automation" in Perch's Settings, Automation page (it is on by default).

The plugin needs Stream Deck 6.5 or newer, and works on Mac (12 or later) and Windows 10 or later.

## The buttons

| Button | Press | Shows |
|:--|:--|:--|
| Keep Awake | turns Keep Awake on (the way set in the button's settings: the usual time, a number of minutes, until a time such as `5pm`, or while an app is open); press again to turn it off | lit with the time left while it is on |
| Focus Dim | toggles Focus Dim | lit while on |
| Hide Desktop | toggles Hide Desktop | lit while on |
| Mirror | shows or hides the camera mirror | lit while on |
| Keystrokes | toggles Keystrokes | lit while on |
| Cursor Ring | toggles the always-on cursor ring | lit while on |
| Pause Perch | pauses or resumes every remap and effect | lit while paused |
| Scroll Direction | cycles the shared wheel direction: natural, traditional, system | the current direction |
| Smooth Scrolling | toggles shared smooth scrolling | lit while on |
| Run Action | runs any Perch action by id (for example `snapLeft`, `maximise`, `slowPointer`) | your label |
| Perch Command | sends any automation command, with JSON arguments if it needs them (for example `keep-awake.on` with `{"minutes": 30}`) | your label |

If Perch is not running, or its automation is off, every button greys out and says "Perch not running". It finds Perch again by itself when it starts (the port and the token change each time, and the plugin reads `automation.json` again whenever a request fails). A button that is not set up properly (no action id, a time that is not a time) shows the Stream Deck alert and sends nothing; a command Perch refuses also shows the alert.

Run Action, Perch Command and the guarded commands are allowed because the plugin has the token; the `perch://` link rules in Settings do not apply to it.

## Where it looks for Perch

`automation.json` in:

- Mac: `~/Library/Application Support/TrackballRemapper/automation.json`
- Windows: `%APPDATA%\Perch\automation.json` (where Perch for Windows keeps its data), then `%APPDATA%\TrackballRemapper\automation.json`, then `%LOCALAPPDATA%\Perch\automation.json`
- Anywhere you like: set `PERCH_AUTOMATION_FILE` for the Stream Deck app's environment (used by the tests and the mock).

## Try it without Perch

```
node tools/mock-perch.js          # a pretend Perch; prints the automation file it wrote
```

The mock serves the same protocol with state that changes when commands arrive. With `PERCH_AUTOMATION_FILE` set to the file it prints (and Stream Deck started from that same environment), the buttons work against the mock. Without it, the mock writes to the temp folder.

## Tests

```
npm test            # node --test
```

- `test/core.test.js`: where the file is, state to button mapping, what each press sends, talking to the mock, finding a restarted Perch (new port and token), going offline and coming back, the poller.
- `test/plugin.test.js`: starts the real plugin with the real Stream Deck SDK against a pretend Stream Deck and the mock, then plays willAppear and keyDown events and checks the state, title, image and alert messages the plugin sends and the commands the mock receives, including Perch going away and returning.

Needs `npm install` inside `com.paulomalley.perch.sdPlugin` first (the SDK; ignored by git).

## What is where

- `com.paulomalley.perch.sdPlugin/bin/core.js`: the logic with no Stream Deck in it.
- `com.paulomalley.perch.sdPlugin/bin/plugin.js`: the glue to Stream Deck (one shared poller, one redraw per second for the countdown).
- `com.paulomalley.perch.sdPlugin/bin/icons.js`: the button pictures, drawn in code.
- `tools/build.js` writes the pictures (SVG for buttons and the actions list, PNG for the plugin and category icons), `manifest.json` and the settings panels in `ui/`. Run it after changing an action; `tools/package.sh` runs it for you. Do not edit the generated files by hand.
- `tools/mock-perch.js`, `tools/package.sh`.

## Not checked on a real Stream Deck

Everything above was tested against a pretend Stream Deck. Still to check with the real thing: that Stream Deck accepts the manifest and shows the group and pictures, that the settings panels (`ui/*.html`) save, how the titles sit on the keys, and Windows.
