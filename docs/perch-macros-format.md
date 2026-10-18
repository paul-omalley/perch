# Perch macros: shared file format and behaviour (Mac and Windows)

A **macro** is a named list of steps that Perch plays when a control it is bound to is used: a mouse button, a wheel notch, a trackpad or touchpad gesture. It is a full macro (several keys, text, waits, clicks), not one shortcut. Both apps read and write the same shapes in `config.json`, so a macro made on one is there on the other.

## Where it lives

* `config.json`, a new top-level key `macros`: an array of macros. Apps that do not know it keep it (Windows keeps unknown members; the Mac now knows it).
* A binding runs a macro with a new action kind: `{"kind": "macro", "target": "<macro id>"}`. `target` is the macro's `id`. An unknown id does nothing and is shown as "Macro not found".
* Compatibility: Mac builds before this one decode `ActionSpec.Kind` strictly, so a config that uses the `macro` kind makes them fall back to defaults for that run (the real file is set aside). Do not downgrade after you start using macros.

## Macro

```json
{
  "id": "5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11",     // lower-case UUID, never reused
  "name": "Sign off",                                // shown in pickers
  "mode": "once",                                    // once | repeatWhileHeld | toggle | repeatCount
  "repeatCount": 3,                                  // only for repeatCount, 1 to 1000
  "gapMs": 0,                                        // pause between repeats, 0 to 60000 (never less than 10 in effect)
  "ifRunning": "ignore",                             // ignore | restart | stop: what pressing it again does while it plays (toggle always means stop)
  "steps": [ ... ]                                   // 1 to 500 steps
}
```

Playing: `once` plays the steps once per press. `repeatWhileHeld` loops while the control is held, finishing the current pass when it is let go. `toggle` starts a loop on one press and stops it on the next. `repeatCount` plays that many times. Wheel notches and gestures have no "held", so for them `repeatWhileHeld` plays once.

## Steps

Each step is an object with a `type`:

| type | fields | meaning |
|:--|:--|:--|
| `key` | `usage` (USB HID keyboard usage, so `0x04` = A, `0xE0` to `0xE7` are the modifiers), `action`: `tap` / `down` / `up` | A raw key. `down` holds it until an `up` (or the end of the macro, which lets go of everything still held). |
| `text` | `text` | Types the text as characters. |
| `wait` | `ms` (10 to 60000) | Pauses. |
| `mouse` | `button`: `left` / `right` / `middle` / `back` / `forward`; `action`: `click` / `down` / `up`; `count` 1 to 3 for click | A mouse button at the current pointer position. |
| `scroll` | `x`, `y` (lines, positive y is up, positive x is right) | One burst of scrolling. |
| `action` | `action`: an ordinary Perch `ActionSpec` whose `kind` is `shortcut`, `system`, `media`, `launch`, `typeText`, `mouseClick` or `scrollStep` | Any of those existing actions as one step; this is the cross-platform way to do a shortcut (the Mac's Command shortcuts become Control on Windows through the same mapping the plain shortcut action uses). |

`key` steps are literal: they replay the keys that were recorded, so a macro of raw keys recorded on a Mac uses the Command key and on Windows the same modifier is the Windows key. Use `action` steps with a `shortcut` for things that should translate.

Unknown step types and unknown members survive a save and are skipped when playing.

## Safety rules (both apps)

* A macro never runs the `shell` action or another macro (no nesting), so a macro cannot start a loop of macros.
* Everything held (keys, mouse buttons) is let go when a run ends, is cancelled, or Perch pauses, quits, sleeps or loses the session. Pause stops all running macros at once.
* A single run is capped at 10 minutes; a loop cannot spin faster than once every 10 ms; at most 8 macros run at the same time.
* Playing happens off the input thread and never blocks the hooks. Nothing about a macro's steps (keys, text, targets) is ever written to a log: only "macro started/finished/stopped" with the id's first 8 characters.
* Text in a macro is stored in the clear in `config.json`, like the plain "Type some text" action, and travels in backups and sync. Do not put passwords in macros. The editor says so.

## Recording

A **Record** button in the macro editor listens to key presses (and optionally mouse clicks) and turns them into `key` steps with `wait` steps for the gaps (rounded to 10 ms; an option to drop the timing and use a fixed gap). It shows that it is recording, stops after 2 minutes or on Stop, pauses itself while a password field has the focus, and keeps nothing once stopped except the steps the person then sees and can edit.
