# Perch for Stream Deck

A Stream Deck plugin that controls Perch (Mac and Windows) through Perch's local automation server. It uses the `/v2` API and its event stream (`../docs/cli-api-v2.md`), so a change made in Perch shows on the button at once. The same plugin works on both computers: it reads Perch's `automation.json` to find the server and the token.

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
| Cursor Wrap | toggles Cursor Wrap (the pointer comes out the opposite edge of your screens) | lit while on |
| Auto Hide Cursor | toggles Auto Hide Cursor (hides the pointer when it is still or while you type) | lit while on |
| Find my pointer | toggles the double-tap Find my pointer; or, if you set it that way in the button's settings, shines it on the pointer now (`spotlight.show`) | lit while the feature is on, whichever way it is set |
| Always On Top | pins the front window, or unpins it if it is pinned already (`always-on-top.toggle`) | lit while any window is pinned, with how many ("2 pinned") |
| Pause Perch | pauses or resumes every remap and effect | lit while paused |
| Scroll Direction | cycles the shared wheel direction: natural, traditional, system | the current direction |
| Smooth Scrolling | toggles shared smooth scrolling | lit while on |
| Zoom | freezes the screen under the pointer and zooms in (`zoom.show`; pressing it again leaves) | never lit |
| Draw | freezes the screen under the pointer and lets you draw on it (`draw.show`) | never lit |
| Mouse Jump | opens the map of your displays (`mouse-jump.show`) | never lit |
| Break Timer | starts the full-screen break timer for the minutes in the button's settings (or Perch's own length if empty); press again while it counts down to end it (`break.start`, `break.stop`) | lit with the time left, counted by the button itself |
| Workspace | runs the Perch workspace named in the button's settings (`workspace.run`) | the workspace name or your label |
| Scene | turns the scene named in the button's settings on, or off again (`scene.toggle`) | lit while that scene is on |
| Teleprompter | shows or hides it, plays or pauses, or moves a section (chosen in the button's settings) | never lit |
| Audio | mutes the microphone or sound, or makes a chosen device the default (`audio.*`); needs Perch 2.34 | lit while muted, or while that device is the default |
| Run Action | runs any Perch action by id (for example `snapLeft`, `maximise`, `slowPointer`) | your label |
| Perch Command | sends any automation command, with JSON arguments if it needs them (for example `keep-awake.on` with `{"minutes": 30}`) | your label |

If Perch is not running, or its automation is off, every button greys out and says "Perch not running". It finds Perch again by itself when it starts (the port and the token change each time, and the plugin reads `automation.json` again whenever a request fails). A button that is not set up properly (no action id, a time that is not a time) shows the Stream Deck alert and sends nothing; a command Perch refuses also shows the alert.

Run Action, Perch Command, Workspace and the other guarded commands are allowed because the plugin has the token; the `perch://` link rules in Settings do not apply to it.

Two choices worth knowing about:

- **Find my pointer** is one button, not two. The "Find my pointer now" press is a setting on it ("When pressed") because the lit state is the same either way and a second button would only duplicate the list. If you want both on one deck, put two Find my pointer buttons on it with different settings. The ids and the state feature keep the name `spotlight`.
- **Break Timer** cannot be lit from Perch's state: the state has no break timer feature. The button remembers the break it started (the minutes you set, or ten when empty, which is Perch's own default) and counts down to that time. If you end the break from Perch itself, or Perch's own break length is not ten and you left the minutes empty, the button can disagree with the screen until its countdown runs out; pressing it then sends `break.stop`, which is harmless. Set the minutes on the button to keep them in step.
- **Workspace** is a list filled from Perch, so keep Perch running while you set the button up.

On a **Stream Deck+**, Teleprompter and Audio also go on a dial: the teleprompter moves by sentences (push to play or pause); audio turns left to mute and right to unmute, or turns through the devices. The dials have not been tried on hardware.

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

- `test/core.test.js`: where the file is, state to button mapping, what each press sends, talking to the mock, finding a restarted Perch (new port and token), going offline and coming back, the poller, and every new button's state, press, refusal and settings checks (the mock now has the new features and commands).
- `test/plugin.test.js`: starts the real plugin with the real Stream Deck SDK against a pretend Stream Deck and the mock, then plays willAppear and keyDown events and checks the state, title, image and alert messages the plugin sends and the commands the mock receives, including Perch going away and returning.

Needs `npm install` inside `com.paulomalley.perch.sdPlugin` first (the SDK; ignored by git).

## What is where

- `com.paulomalley.perch.sdPlugin/bin/core.js`: the logic with no Stream Deck in it.
- `com.paulomalley.perch.sdPlugin/bin/plugin.js`: the glue to Stream Deck (one shared poller, one redraw per second for the countdown).
- `com.paulomalley.perch.sdPlugin/bin/icons.js`: the button pictures, drawn in code.
- `tools/build.js` writes the pictures (SVG for buttons and the actions list, PNG for the plugin and category icons), `manifest.json` and the settings panels in `ui/`. Run it after changing an action; `tools/package.sh` runs it for you. Do not edit the generated files by hand.
- `tools/mock-perch.js`, `tools/package.sh`.

## Not checked on a real Stream Deck

Everything above was tested against a pretend Stream Deck. Still to check with the real thing: that Stream Deck accepts the manifest and shows the group and pictures, that the settings panels (`ui/*.html`) save, how the titles sit on the keys, and Windows. Also unchecked against the real Perch: whether `spotlight.show` works while the Find my pointer feature is off, what `break.stop` answers when no break is showing, and that the break countdown matches a break length other than ten minutes.
