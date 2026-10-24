# Macros (Perch.Macros)

A macro is a named list of steps (keys, typed text, waits, mouse clicks, scrolls, and ordinary Perch actions) that plays when a control
bound to it is used: a mouse button, a wheel notch, a trackpad or touchpad gesture. The Mac app builds the same feature to the same
format, so a macro made on one is there on the other. Projects: `Perch.Macros.Core` (pure logic, tested), `Perch.Macros` (SendInput,
the runtime, the page), `Perch.Macros.Tests` (xunit).

The format is `../../docs/perch-macros-format.md` (shared with the Mac). This page does not repeat it; read that file for the fields,
limits and rules. In short: `config.json` gets a top-level `macros` array, and a binding runs one with `{"kind":"macro","target":"<id>"}`.

## What it does

* Registers the action kind `macro` with the planner (`ActionPlanner.RegisterKind`, in the feature's static constructor, so it exists
  before any binding is resolved) and a handler with the host. The engine calls the handler on its worker thread: **Down** starts the
  macro according to its mode, **Up** ends a `repeatWhileHeld` loop (it finishes the pass it is in). A wheel notch or gesture is an
  "instant" (the engine presses and releases in one go), so `repeatWhileHeld` plays once for those.
* Every run has its own background thread, so nothing waits on the input hooks. A run is a `MacroCursor` (pure, in `Perch.Macros.Core`)
  that hands out one primitive operation at a time; the runtime turns each into a Windows call and sleeps through waits.
* Keys are sent by **scan code** (`KEYEVENTF_SCANCODE`, with the extended flag where the key needs it), found by reversing Perch's own
  `ScanCodeMap`, so a recorded key is the same physical key on any layout. Pause is sent by virtual key. Text is sent as Unicode
  characters, a few at a time, so a Stop is noticed part way through. Mouse buttons, back and forward included, and wheel bursts
  (one scroll line is 40 wheel units, a third of a notch) go through `SendInput` too. Everything carries `Win32.PerchMagic`, so
  Perch's own hooks ignore it.
* `action` steps run through the shared planner, then through `MacroActions.Runner` if the app set one, or a built-in copy of the
  app's runner if not (see "What the lead must wire").
* The page **Macros** (global, under Perch, just before Backup and Sync): the list (New, Duplicate, Delete, Edit, Test with a
  "Running... Stop" state, Stop all macros), and an editor for the selected macro.

## The editor

* Name, "When the button is pressed" (play once, repeat while held, toggle, repeat a set number of times), the number of times and the
  pause between repeats (shown only when they matter), and "If it is pressed while it is playing" (ignore, start again, stop; a toggle
  always stops).
* Steps as rows: a type picker, the fields for that type, move up and down, add a step below, delete. The **Add step** menu at the
  bottom offers every type. A **key** step has a capture button (click it, press the key you want; Esc is a key like any other, clicking
  elsewhere cancels) and tap, hold down, or let go. An **action** step has one chooser of the same titles as the action picker
  (`ActionCatalog`), limited to shortcut, system, media, launch, typeText, mouseClick and scrollStep that work on Windows, plus a text
  box for the ones that need one (a shortcut such as `ctrl+alt+t`, a path or address, text).
* Every change is saved as it is made (to a copy of the config, through `host.UpdateConfig`), like the other pages. Numbers outside the
  format's limits are clamped. A step Perch cannot play (an unknown type, a key Windows cannot press, an action that does nothing on
  Windows) is flagged in words under the row and skipped when playing; unknown steps and fields are kept.
* **Record** listens to every keyboard (`host.RequestKeyPresses(["*"])`, which the host withholds while a password box has the focus),
  shows a red "Recording..." notice with a Stop and a Discard button, stops by itself after 2 minutes, turns key down and up into `key`
  steps and the gaps into `wait` steps (rounded to 10 ms; with "Keep my timing" off every gap is 50 ms), lets go of any key still held at the
  end, and writes **nothing** until you press Stop and keep. Leaving the page, or choosing another macro, throws an unfinished recording away.
  Use the mouse to press Stop (a key press would be recorded). Mouse clicks are not recorded.
* A yellow notice appears when a binding runs a macro id that is not in the config ("Macro not found"), naming the device, control and
  app. A permanent notice says: Do not put passwords in macros: text is stored in plain text in your config and in backups.

## What it stores

Only the `macros` array in `config.json`, in the shared format. Unknown members of a macro or step, and unknown step types, are
kept (`[JsonExtensionData]` on both). A macro that cannot be read at all (a field of the wrong kind) is shown as unreadable and
written back exactly as it was; a `macros` section that is not an array is left alone. Nothing else is stored, nothing is written to a
device, and nothing about a macro (its steps, text or keys) is ever logged: the log only has "Macro started/finished/stopped" with the
first 8 characters of the id, and "Macro not found: <8 characters>".

## Safety rules (all enforced in `Perch.Macros.Core`, so they are tested)

* A macro never runs `shell`, never another macro (not even through a short and long press), and the editor will not offer them.
* Held keys and buttons are let go when a run finishes, is stopped, is replaced, reaches its limit, or fails; and when Perch is paused,
  Windows resumes from sleep or the session returns, or Perch quits (the runtime stops every run, waits up to 1.5 seconds, then
  releases anything still recorded as held).
* One run is capped at 10 minutes; a loop never goes faster than once every 10 ms; at most 8 macros run at once (more are ignored).
* Playing never happens on the hook thread, and the engine's own stuck-button watchdog does not apply to a macro (a macro owns its
  keys), which is why the limits above are in the macro itself.

## How to test it on your PC

1. **The basic macro.** Open Perch, go to **Macros** (under Perch, before Backup and Sync). Press **New macro**, then **Edit** it. Name it
   `Calculator`. Add steps: *Key* (click the key box, press the Windows key; choose "Hold down"), *Key* R (tap), *Key* Windows key
   ("Let go"), *Wait* 500, *Type text* `calc`, *Key* Enter (tap). Press **Test**: Run opens and the calculator starts. (The same thing in
   one step: an *Perch action* step of "Launch & automate: Keyboard shortcut" with `win+r`.)
2. **Bind it.** On the Buttons page of a mouse, pick the macro as the action of a spare button (the picker's "Run a macro", once the app
   offers it; until then put `{"kind":"macro","target":"<the macro's id>"}` in the binding in config.json). Press the button: the
   calculator opens. The id is in config.json under `macros`.
3. **Repeat modes.** Make `Clicker`: *Mouse button* left click, *Wait* 100. Set "Repeat while the button is held" and bind it to a button.
   Hold the button over something harmless (Notepad, or a click counter): it clicks about ten times a second, and when you let go it
   finishes the click it is on and stops. Change to **Toggle**: one press starts it, the next stops it. Change to **Repeat a set number
   of times** (5, pause 200): five clicks. Try a wheel notch as the control for "repeat while held": it plays once.
4. **If it is pressed again.** With the Clicker on toggle off, set a macro with a long wait to play once and press its button again
   while it waits: *Ignore* does nothing; *Start it again from the top* restarts; *Stop it* stops it.
5. **Stop.** While a loop runs, press the macro's **Stop** on the list, or **Stop all macros**. A macro that holds a key down
   (*Key* A "Hold down", *Wait* 5000, *Key* A "Let go") typing into Notepad: stop it during the wait and the A stops at once, with no
   stuck key.
6. **Pause releases keys.** Start that same macro, then Pause Perch from the tray during the wait. The key must let go at once.
   Do the same with sleep and wake (the key must not be stuck afterwards) and by quitting Perch.
7. **Recording.** Open a macro, tick or untick **Keep my timing**, press **Record**, type a few words with a pause or two, then press
   **Stop and keep** with the mouse. The key steps and waits appear at the end. Test it. Record again and press **Discard**: nothing
   changes. Record and click **Edit/Close** on the list: the recording is thrown away. Record, click into a browser password field and
   type: nothing from the password field is recorded. Leave a recording running for 2 minutes: it stops by itself and keeps the steps.
8. **Missing macro.** Bind a macro to a button, then delete the macro on the Macros page (it asks first, and says how many bindings use
   it). The Macros page shows a yellow notice naming the binding. Pressing the button does nothing, and the log has "Macro not found".
9. **Limits.** Make a macro with 500 steps, then try to add one (it says it is full). A *Wait* of 5 is saved as 10. A toggle macro left
   running stops by itself at 10 minutes. Start nine different toggle macros: the ninth does not start.
10. **Elevated windows.** `SendInput` is ignored by windows running as administrator unless Perch is too. A macro played into one does
    nothing; the log says "SendInput sent 0 of N".

## What to check (unverified, riskiest first)

1. Key replay by scan code: that `KEYEVENTF_SCANCODE` (with the extended flag for the extended keys) gives the right key in ordinary
   apps, in an elevated app, and in a game. NumLock, Pause, Print Screen and the numeric keypad's Enter and slash are the keys most likely to differ.
2. The key-capture box maps a WPF key to a usage through `MapVirtualKey(vk, MAPVK_VK_TO_VSC_EX)` and `ScanCodeMap`. Check the left
   and right Ctrl, Shift, Alt and Windows keys come out as separate keys, and that the keypad's Enter is captured as Enter.
3. `RequestKeyPresses(["*"])` while recording: that it delivers both keyboards' keys, in order, and with usable timestamps, and that it
   really is silent in a password box.
4. Typing text with `KEYEVENTF_UNICODE` into every app you care about (some games and remote desktops ignore it) and with characters
   outside the basic plane (emoji).
5. Timing: waits use a timer that is about 15 ms coarse on Windows, so a 10 ms pause can be up to 16 ms. Loops are never faster, only
   occasionally slower.
6. The scroll scale (a line is a third of a notch), and horizontal scroll direction (positive is right).
7. That the engine delivers the **Up** for a held mouse button (it does for the controls the engine reads; it should for Logitech and
   touchpad controls through `host.Fire`) so a repeat-while-held macro stops when you let go. A lost release would only be caught by the
   macro's own 10 minute limit.
8. The page's look in light and dark, and with many steps (it rebuilds the step list on every structural change).

## What the lead must wire (nothing here edits shared projects)

* **The action picker** (app project): offer "Run a macro" using `Perch.Macros.MacroCatalog`:
  `MacroCatalog.List(host)` gives `(Id, Name)` for each macro; store `MacroCatalog.SpecFor(id)` (`{"kind":"macro","target":id}`);
  title a stored macro action with `MacroCatalog.Title(config, action)` ("Run macro: Sign off", or "Macro not found").
  `ActionCatalog.Title` does not know the kind and falls back to "macro".
* **The runner** (optional): set `Perch.Macros.MacroActions.Runner = new MyRunner()` where `MyRunner : IMacroActionRunner` calls the app's
  `ActionRunner.Run(plan)`, so `action` steps use exactly the plain-binding code. If it is not set, a built-in copy is used (the same
  set of plans the Pointer feature's gesture runner handles, minus `shell`).


## Deleting and ordering (the design pass)

Deleting a macro acts at once and a toast offers Undo for ten seconds; Undo puts the whole macro list back as it was (a binding that played the macro was never changed, so it works again). A macro's steps are put in order by dragging the handle at the left of a step (or `Alt+Up` and `Alt+Down` on it); the arrow buttons are gone. The keyboard macros page (the keyboard's own macros, written on Save) does the same with its steps; nothing is sent to the keyboard until Save, which still asks when it would send other macros again. Under 780 pixels a step's fields drop under its type.
