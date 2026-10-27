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

## Command line and automation API (both apps)

Everything a person does in the Macros page can be done from `perch macro ...` (API v2, `docs/cli-api-v2.md` section 9). Both apps give the same ids, JSON and errors; the commands go through the same store the page binds to, so a change shows in the page at once, is saved and synced like any other, and raises `macro.changed`.

| Command | What it does | Tier |
|:--|:--|:--|
| `perch macro list`, `show <ref>` | Every macro with its mode, step count and how many bindings use it; one macro with every step (type, parameters, delays) and any warning | safe |
| `perch macro create [name] [--mode] [--repeat-count] [--gap-ms] [--if-running] [--steps-file f]` | Make a macro. With no steps it starts empty, as New does. Steps are a JSON list (the shapes above) | guarded |
| `perch macro update <ref> [--name ...] [--steps-file f] [--ops-file f]` | Change fields, replace every step, or edit steps in place (`add`, `remove`, `move`, `edit`; steps are numbered from 0) | guarded |
| `perch macro rename <ref> <name>`, `duplicate <ref> [--name]` | Rename (the name must be unused); copy right after the original ("Sign off copy") | guarded |
| `perch macro delete <ref>` | Delete and stop it. Bindings that run it stay and show "Macro not found" (the answer says how many). Perch offers Undo for ten seconds, as the page does | destructive (`--yes`) |
| `perch macro validate --from-file f` | Check a macro without saving it | safe |
| `perch macro export [--only a,b] [--out f] [--include-sensitive]`, `import --from-file f [--on-conflict skip\|replace\|rename] [--allow-redacted] [--dry-run]` | One file format for every export (`docs/cli-api-v2.md` section 10) | export safe (`--include-sensitive` guarded); import guarded, destructive when it replaces |
| `perch macro run <ref> [--wait]`, `status`, `stop <ref>` (also `cancel`), `stop-all` | Run as a background job; see what is playing; stop | guarded |
| `perch keyboard list`, `keyboard macro list\|show\|export` | The macros inside a VIA or Vial keyboard, read only | safe |

A name that is also a command word (a macro called `list` or `show`) is run with `perch macro run list`; `perch macro <name>` (the old form, which links, the Stream Deck and Shortcuts keep using) still runs any other name.

**Strictness.** A write is checked strictly: an unknown member or step type, a number out of range (a wait outside 10 to 60000 ms, a key outside usages 4 to 231, a click count outside 1 to 3, a scroll over 100 lines, more than 500 steps), a name another macro has, an action that is `shell` or `macro`: all are refused with `validation-failed` and the path of each problem (`steps[3].ms`). Nothing is clamped. (An import is tolerant instead: it repairs what it can, says what it repaired in the plan, and reports a malformed macro as invalid while the others still import.) Names are compared ignoring case and spaces.

**Running.** `run` starts the macro the way a wheel notch would: once, whatever its mode (a repeat-while-held macro plays one pass; a toggle macro loops until you stop it, at most ten minutes). It never stops or restarts a macro that is playing: that is `busy` (exit 10), as is a ninth macro while eight play, and Perch paused. With `--wait` the command follows the job: progress is the step playing (its type word, never what it types), and the result is `{status, macro, state: finished|stopped|time-limit, runs, steps, durationMs}`. A job's cancel, `perch macro stop` and `stop-all` let go of every key and mouse button the macro holds before they return, exactly as Stop All Macros does; the job ends `cancelled`. A macro with only waits needs no permission; one that presses keys or clicks needs Accessibility on the Mac.

**Private text.** Typed text, the target of a launch action and typed-text actions are what an export removes by default: the field is `null` and the step says `_redacted: ["text"]`. `--include-sensitive` keeps them (and the file says `containsSensitive: true`). Raw key steps are not removed, so a macro that spells a password with keys carries it. Importing a file that was exported without them is refused unless `--allow-redacted` is given; the fields then come in empty, and a replace keeps what the macro already held. Steps are never written to a log, and `perch macro show` prints typed text in full (the token is the key to it).

**Keyboard macros** are the macros stored in a VIA or Vial keyboard's own memory. They can be listed, shown (typed text, key taps, holds, releases, waits) and exported; writing them over the API is not available in this release (the routes answer `unsupported-on-platform`, exit 7), and `capabilities` says so (`keyboardMacroWrite`, `vialMacroWrite`). The firmware runs them, so there is no run command. Perch reads a keyboard when its pages are opened; one that has not been read shows no macros yet.

