# The Hyper key and four-modifier shortcuts (Mac)

Two small features that go together.

1. **A shortcut can hold all four modifiers.** The shortcut editor (a button's "Keyboard shortcut", the cursor ring's toggle) has four chips, Control, Option, Shift and Command, a Hyper chip that sets all four at once, and a Key menu that sets the key alone, so a whole shortcut can be made without pressing anything. Pressing it still works: recording catches all four modifiers with the key.
2. **A Hyper key.** One physical key (Caps Lock by default) holds Command, Option, Control and Shift together while it is down. Perch does this itself, so Karabiner-Elements is not needed for it. Settings, Shared settings, Keyboard.

The settings are `hyperKey.enabled` (off), `hyperKey.source` (`capsLock`, `rightCommand`, `rightOption`, `rightControl`, `rightShift`, or `usage:<n>` for another key, set in the app) `hyperKey.tapAction` (`nothing`, `escape`, `capsLock` or `shortcut`), and `hyperKey.tapKeyCode` and `hyperKey.tapModifiers` (the shortcut a `shortcut` tap presses; control, option, shift, command, all four allowed). They are guarded for links (`enabled`, `source`, `tapKeyCode` and `tapModifiers` change what runs), sync as `global/hyperKey`, and an older Perch ignores them: the fields are additive and a missing field means off.

## Recording a shortcut

Recording uses an active event tap (session level, key down only) that swallows the key it records, so a combination another app has registered as a global hotkey is caught instead of setting that app off. A tap needs Accessibility, which Perch asks for anyway. Without it, recording falls back to a local key monitor, which only sees keys that reach Perch's own window; the chips and the Key menu need no permission at all. The tap stops as soon as it has a key, on Esc, when Perch stops being the active app, if the system disables it, and after 30 seconds, so it can never be left swallowing the keyboard.

## How Hyper works

1. **A mapping, in the HID layer.** With `/usr/bin/hidutil`, the chosen key is mapped to F19 (usage 0x6E, key code 80). F19 is used because no keyboard has it and nothing sends it, so Perch can treat it as private.
2. **The event tap.** Perch's tap (the one it already has) takes F19 first. Key down posts Left Command, Option, Control and Shift going down, as real modifier events, so mouse clicks and every app see them. Key up posts them going up. F19 is swallowed and never reaches an app. Repeats of the held key are swallowed and do nothing more.
3. **Tap.** Pressing and releasing Hyper with nothing else between does the tap action. A key or mouse button pressed while Hyper is held makes it a chord, and no tap action follows.

## When tapped on its own

The picker offers four things.

* **Does nothing** (the default).
* **Escape.**
* **Caps Lock**, offered only while the Hyper key is Caps Lock. A quick tap toggles capitals and the keyboard light, so Caps Lock still works; holding it is Hyper. Perch does this through IOKit (`IOHIDGetModifierLockState` and `IOHIDSetModifierLockState` on the HID system, with `kIOHIDCapsLockState`), which is what makes the light follow, rather than posting a Caps Lock key (the key is mapped to F19, so there is none to post). If the Hyper key is changed away from Caps Lock while this is chosen, the page says a tap does nothing until another action is chosen; the saved choice is kept, so choosing Caps Lock as the key again brings it back.
* **Keyboard shortcut.** The same editor as a button's shortcut (four modifier chips, Hyper, a Key menu, recording). A tap presses that key with those modifiers, down then up, after Hyper's own four modifiers are released, so the app sees only the shortcut. With no key set, a tap does nothing.

All three taps follow the same rule: a quick tap toggles capitals (or sends Escape or the shortcut) only when nothing else was pressed while Hyper was down. Another key, or a mouse button, makes it a chord and the tap does not happen. The Hyper modifiers always come up first.

`hidutil property --get UserKeyMapping` prints one mapping **per HID service**, not one for the Mac: each keyboard has its own, and the system puts some there itself (the Apple keyboard's brightness and function keys, for one). So Perch reads every keyboard (`--matching '{"PrimaryUsagePage":1,"PrimaryUsage":6}'`), changes each one's list on its own, and writes it back to that keyboard with `--matching` on its vendor, product and location, keeping every entry that is not Perch's. Where Perch's key was already mapped to something else on a physical keyboard, that one entry is replaced; it is not put back when Hyper is turned off.

**Karabiner-Elements' virtual keyboard is never touched.** Karabiner installs its own mapping on its "Karabiner DriverKit VirtualHIDKeyboard" service (Caps Lock to F18, and modifier fixes). Perch never reads, changes, clears or removes entries on any keyboard whose listing mentions Karabiner, in turning Hyper on, off or to another key, in the clean-up at launch, on quit, and when that keyboard appears; it is not counted in "Active on N keyboards" either.

`hidutil` only changes the keyboards attached at the moment it runs. Perch therefore maps again when the Mac wakes and when a keyboard is connected.

## Safety

Perch must never leave a keyboard broken.

* **Turning it off, or quitting,** takes Perch's entries (any entry that sends a key to F19) off every keyboard and leaves the rest as they were.
* **After a crash or force quit** the mapping stays. On the next launch with the feature off, Perch removes any of its own entries. To clear it by hand, `hidutil property --set '{"UserKeyMapping":[]}'` clears every keyboard's mapping, including the system's; logging out and in restores those.
* **Held modifiers are always let go:** when the event tap is disabled by the system (too slow, or user input), when the Mac sleeps, when the tap is stopped or Accessibility is lost, and when Hyper is turned off or Perch quits.
* **Failures say so.** The Keyboard page shows Active, Not active or "Could not apply: <reason>", read back from `hidutil` after the change, and a Try again button. A key that a button binding already uses, and F19 itself, are shown a plain warning.

## Conflicts

* **Karabiner-Elements.** While it is running it grabs the physical keyboards first, so Perch's Hyper does not take effect. Quit Karabiner-Elements first (or remove its Caps Lock rule and then quit it). The page says so while Karabiner is running.
* **F19.** While Hyper is on, a real F19 key press is swallowed too (it is the trigger). Anything else that maps a key to F19 is removed when Perch takes its own entries away.
* **Hyperkey and similar apps** that map Caps Lock to F18 on a physical keyboard are replaced on that key while Perch's Hyper is on.

## What it does not do

* While Hyper is on, holding the key never toggles capitals and the Caps Lock light stays as it was. Only a Caps Lock tap action toggles it (and the light with it).
* A built-in Apple keyboard can delay a short Caps Lock press slightly in hardware; Perch cannot change that. Check how it feels on the built-in keyboard.

## Hand-checks (the tests use a pretend `hidutil` and never touch a keyboard)

1. Turn on Use a Hyper key with Caps Lock. The page says Active. In Settings, Buttons, give a button the action Keyboard shortcut and record Hyper+R: it stores all four modifiers and R.
2. Hold Hyper and click: apps see Command, Option, Control and Shift (Keystrokes with key caps on shows them).
3. Tap Hyper alone with "When tapped on its own" set to Escape: Escape is pressed. Hold Hyper, press another key, release: no Escape.
3a. Set it to Caps Lock (Hyper key Caps Lock): a quick tap toggles capitals and the keyboard light, and a second tap turns them off. Hold Caps Lock and press another key, or click: capitals and the light do not change. Change the Hyper key to Right Shift: the page says a tap does nothing.
3b. Set it to Keyboard shortcut and record, say, Command+Shift+4 (or use the chips and Key menu): a quick tap presses it, with no extra modifiers from Hyper. Hold plus another key: nothing extra. Clear the key: a tap does nothing.
4. Quit Perch from the menu bar: Caps Lock toggles capitals again. `hidutil property --get UserKeyMapping` shows no entry whose Dst is 30064771182 (F19).
5. Turn it on, then force quit Perch (`kill -9`): Caps Lock still acts as Hyper's trigger (nothing happens). Relaunch with the setting off: Caps Lock works as normal again.
6. Built-in and an external keyboard, each. Connect a keyboard while Hyper is on: it works within a couple of seconds.
7. Hold Hyper and close the lid: after waking, no modifier is stuck down.

Run `.build/debug/TrackballRemapper --selftest-hyper` for the mapping logic against a pretend `hidutil`. `--selftest-hyper` also drives the tap actions with a fake Caps Lock and a recording key poster (nothing is toggled or posted). The accessibility check for the page is `PERCH_A11Y_ONLY=presenting PERCH_A11Y_PAGE=hyper .build/debug/TrackballRemapper --material-a11y-check`.

## Where it is

| What | Where |
|:--|:--|
| Settings, entries, `hidutil` parse and plan, key names | `Sources/RemapperCore/HyperKey.swift`, `KeyCodeNames.swift` |
| Hold, repeat, chord and tap rules | `Sources/RemapperCore/HyperKeyMachine.swift` |
| `hidutil`, the tap hook, posting the modifiers, wake and hot-plug | `Sources/TrackballRemapper/HyperKeyController.swift` (hook in `Engine.tapEvent`) |
| The page | `Sources/TrackballRemapper/Settings/KeyboardPage.swift` |
| The shortcut editor | `Settings/ShortcutRecorder.swift`, `Settings/ShortcutCapture.swift`, `RemapperCore/ShortcutModifiers.swift` |
