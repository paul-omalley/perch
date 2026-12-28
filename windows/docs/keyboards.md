# Keyboards (VIA and QMK) in Perch for Windows

What it does: shows a VIA keyboard (Paul's QK Alice Duo, Keychron Q13 Max and Q0 Max) on Home, and gives it three pages: **Keys** (the board drawn
from its definition, a layer selector, click a key and pick what it does, saved layouts, backups), **Macros** (the 16 macro slots: steps, record, write)
and **Lighting** (the keyboard's own menus: toggles, sliders, lists, colours, key choices, and Keychron's extras). It is a port of the Mac app's keyboard
code, and it speaks the same VIA protocol over the keyboard's vendor channel only (usage page `FF60`, usage `0061`, 32-byte reports, Windows output
length 33 with report id 0). Windows locks the ordinary keyboard interfaces, so nothing else is ever opened.

Firmware flashing (DfuSe, QwertyKeys) is **not** part of this, deliberately: see "The Firmware page" below. The "update mode" firmware control in a definition is a button behind a
confirmation, as before.

## Where the code is

| Project | What is in it |
| --- | --- |
| `src/Perch.Keyboards.Core` (pure, tested) | VIA packets and framing (`Via.cs`), the transport-independent session that reads and writes with checks (`ViaSession.cs`), definitions and the layout-editor import (`ViaDefinition.cs`, `ViaDefinitionImport.cs`), menus and their `showIf` conditions (`ViaMenu.cs`, `ViaMenuModel.cs`), keycode names and the picker (`ViaKeycodeNames.cs`, `ViaKeycodeTable.g.cs`, `QmkKeycodes.cs`), macros (`ViaMacros.cs`, `MacroRecording.cs`), VIA's saved-layout file (`ViaLayoutFile.cs`), Keychron extras and firmware versions (`Keychron.cs`), layout geometry (`KeyboardGeometry.cs`), backups, guards, colours, and where definitions are looked for (`DefinitionLocator.cs`). The Alice's definition is embedded from `KeyboardDefs/4f57-4110.json`. |
| `src/Perch.Keyboards` (Windows) | `KeyboardsFeature` (finds keyboards through `HidWatcher`), `KeyboardBoard` (one worker thread per keyboard, all the talking), `HidViaTransport`, the pages (`KeysPage`, `MacrosPage`, `LightingPage`, `DefinitionPage`), shared controls (`KeyboardUi`), the online definition finder. |
| `tests/Perch.Keyboards.Tests` | 402 xunit tests, including a simulated VIA keyboard (`FakeViaKeyboard`) that the session code is run against. |

`tools/gen_via_keycodes.py` regenerates `ViaKeycodeTable.g.cs` from the Mac app's table (which is generated from VIA's own tables), so saved layouts use VIA's names.

## Data it stores

Nothing in `config.json`. Files under `%APPDATA%\Perch`:

* `keyboard-definitions\<vendor>-<product>.json`: a definition you loaded or Perch found online (for example `3434-08d0.json`).
* `keyboard-photos\kbd-<vendor>-<product>.png`: the photo chosen for the keyboard's card on Home (see "Card picture"). Stays on this PC.
* `keyboard-state\<vendor>-<product>.layout-options`: the layout option (for example `1,0,1,0`) the keyboard reported last time, so its picture on Home is right while it is unplugged. Home and the sidebar picture is drawn from the definition in memory and never reads the keyboard.
* `keyboard-backups\keyboard-<vendor>-<product>-<date>-<time>.json`: a copy of **the keys and knobs only**, saved before the first change of a session. The same JSON the Mac writes, but **never with macros**: macros can hold passwords, so Perch keeps them only on the keyboard and in the window where you edit them.
* `logs\perch.log`: lines such as `Keyboard QK Alice Duo: VIA protocol 12, 4 layers, 16 macros (1207 bytes), 0 knob turns read` and `set layer 3 row 0, column 0 to 0x0004: read back`. **Macro text is never logged** (only sizes and "done and read back"), and nothing a macro holds is ever shown in the slot list.

A saved layout (Keys, Save layout) includes macros only if you tick "Include macros", with a warning that the file then holds anything typed in them.

Where a definition is looked for, first to last: `%APPDATA%\Perch\keyboard-definitions`, a `KeyboardDefs` folder next to `Perch.exe`, `Documents\Perch\keyboard-definitions`, then what is built in (the Alice), then `Downloads` for a file named exactly like `4f57-4110.json`. A file whose own USB ids do not match the keyboard is ignored. A VIA keyboard with no definition shows on Home as "Needs a definition", and its page can load a file or look it up online (VIA's public list and, for a Keychron, Keychron's firmware files; only when you press the button).

## Safety rules the code follows

* Starting Perch only lists devices. A keyboard is opened and read when you open one of its pages. **Nothing is written until you change something.**
* A reply is only taken as the answer to a request if it repeats what the request was about (the key's layer, row and column; the buffer offset and size; the knob and direction; the channel and value id). Anything that arrives while nothing is waiting, such as a late reply to a request that timed out, is thrown away before the next request and before any retry. So another program sharing the channel (VIA in a browser, Keychron Launcher, OpenRGB) cannot be mistaken for the keyboard's answer.
* The keys and the macro memory are each read **twice** and must agree; if not, Perch says so and does not offer to change them. After reading, a handful of keys are asked for by position and compared with the keymap, which checks that the definition's matrix really is this keyboard's. If that fails, or the keyboard does not report its layout option, the pages show the keys but **refuse every write** and say why. (The layer count is never guessed.)
* Every write is one thing you asked for, sent to that keyboard only, and read back. A write that cannot be read back is reported as a failure, never as saved. This covers a key (`0x05`, then `0x04`), a knob turn, the layout option, and a macro save (the whole macro memory read back and compared). Menu values are written, acknowledged and read again, and the value the keyboard reports is shown, because it rescales some (they are not compared for equality). They are stored with `0x09` a moment after the last change.
* A copy of the keys is saved before the first change; if it cannot be saved, the change is not made.
* A macro save writes only from the first byte that changed to the last byte that changed. Editing a macro without changing its length touches nothing else. **Editing a macro so that its length changes moves the macros after it, and they are written again**: before the save, Perch names (by number only, never contents) any macro you did not edit whose bytes will be written again, and asks, with Cancel as the default. A macro that did not change keeps exactly its old bytes. If what is written does not read back the same, the old bytes are written back; if that also fails, Perch forgets the macro memory and reads the keyboard again before it will offer another save. The old macro memory is kept in memory only, for "Undo the last save".
* Loading a layout or a backup shows what would change first (per layer, naming layer 0 when it is touched). A layout, backup or macro that would put **Boot, Reboot, Clear EEPROM or Debug** on a key (or send one from a macro) is refused outright. Changes to the Alice's protected key, **layer 0's top-right key (and any layer 0 Grave key)**, need you to type `change layer 0`. A load stops at the first key the keyboard will not take and **puts back the keys it had already changed**; "Restore the copy saved this session" on the Keys page puts back the copy saved before the first change in one step.
* Putting Boot, Reboot, Clear EEPROM or Debug on a key from the key list asks first. "Restart" and "Erase settings" on the Lighting page ask first; erase says plainly that macros are not backed up. Firmware actions are recognised by their address (channel 16, value ids 1 to 3) as well as their name, so a definition cannot present one as an ordinary toggle; they are never read as settings. After a restart or erase, everything read is forgotten and the keyboard is read again after a few seconds.
* A definition with no USB ids is not used unless you confirm it is the right file (and is then saved with the ids written in). A definition beyond sane limits (matrix over 32 by 64, over 512 keys, over 8 knobs, over 64 custom keys, over 400 menu controls) is refused with a message.
* All talking to a keyboard is on its own worker thread with a 700 ms timeout and one retry, so a keyboard that does not answer cannot block the window. If the keyboard goes away, its pages say "The keyboard is not connected" and nothing is left showing "busy". At exit Perch waits a few seconds at most for the keyboards.
* Layer 0's top-right key on the Alice is deliberately a backtick (Grave). Perch never writes layer 0 by itself, and never restores it without the typed confirmation above.

## How to test it on the PC (safest first)

Before you start: plug the Alice in by **cable** (not Bluetooth or the 2.4 GHz receiver), and close VIA, QMK Toolbox and QwertyKeys' configurator, in case one holds the channel.

**A. Read only (writes nothing)**

1. Start Perch. Home should show **QK Alice Duo** with a green "Connected". In `perch.log`: `Keyboards: found QK Alice Duo (4f57:4110) with its built in definition`. Nothing else about the keyboard yet.
2. Open **Keys**. A bar says it is reading, then the board appears drawn from its definition (the two halves, with the pod between). Log: `VIA protocol 12, 4 layers, 16 macros (1207 bytes)`. Click through Layer 0 to 3: layer 3 should be all transparent (▽); layer 0's top-right key should be a backtick. Click a key: the inspector says what it does. **Do not pick anything yet.**
3. Open **Macros**. 16 slots M0 to M15, each "Empty", "Types N characters" or "N steps". Typed text is hidden. (Leave "Show typed text" off; M4 holds a password.)
4. Open **Lighting**. Underglow and pod lighting, SOCD, debounce and the rest, with the values the keyboard reports. Log: `read 24 of 24 menu values`. Under "About this keyboard": `VIA 12` and `Host v1.0.6 · Left half v1.0.6 · Right half v1.0.6` (as on the Mac). Do not move anything.
5. On **Keys**, with "Include macros" off, press **Save layout...** and save the file. Then **Load layout...** with that same file: it should say "The keyboard already matches that layout" and write nothing. (This proves the key names round trip.)

**B. One harmless key change, on the spare layer 3**

6. Layer 3, click keys until the inspector says "Layer 3, row 0, column 0". Press **Change...**, search `A`, choose it. The cap shows A. Log: `set layer 3 row 0, column 0 to 0x0004: read back` and `saved a copy of the keys to ...\keyboard-backups\keyboard-4f57-4110-....json`.
7. Put it back: press **Undo last change** (or Change... and choose ▽ from "Special"). The cap shows ▽ again and the log says `read back` again. Confirm layer 3 row 0, column 0 is transparent (▽), as before.

**C. Optional: a macro in an empty slot (never M4)**

8. On **Macros**, pick an empty slot **after M4**, for example M15 (a slot before M4 would move M4 in the keyboard's memory and send it again; Perch would then name M4 in a question, and the safe answer is Cancel). Add step "Type text", turn on "Show typed text", type `perch macro test`, **Save to keyboard**. No question should appear. It should say it was saved and read back; log: `macro save done and read back`. Then **Undo the last save**, which writes the earlier macro memory back from Perch's memory. Slot summary returns to "Empty".

**D. Optional: lighting**

9. On **Lighting**, move one pod brightness slider by one step and put it back by hand. The keyboard rescales some values a little (the Mac saw about 3% on pod brightness), so it may read a step or two off; that is the firmware, not a failed write.

**E. Plug and unplug**

10. Unplug the cable: the card goes. Plug it back in: the card returns within a couple of seconds and the pages read again.

Things not to do while testing: write layer 0; touch macro M4; press "Erase settings...".

## What to check if something is wrong

* "Windows would not let Perch open the keyboard's configuration channel (error 5 or 32)": another program has the channel. Close it. Anything else: unplug and replug by cable.
* "The keyboard did not answer": protocol request unanswered after two tries. Check it is on USB, not wireless. The log has the matching line; nothing was written.
* A key that reads back differently, or macros that do not read back the same: the page says so and Perch reads the keyboard again (macros: the old bytes are written back first). Report the log lines.
* Keys drawn in the wrong place, or colours hard to read in dark or light mode: the drawing uses theme brushes (`ControlFillColorDefaultBrush`, `ControlStrokeColorDefaultBrush`, `AccentFillColorDefaultBrush`); tell me which.
* **Keychron Q13 Max and Q0 Max**: no definition is bundled (only the Alice's was in the Mac app's resources). Use **Look it up online** on the board's page (VIA's list, then Keychron's firmware repository), or save its definition as `3434-08d0.json` or `3434-0800.json` in `%APPDATA%\Perch\keyboard-definitions`. First run: open Keys and Lighting and look; Keychron's own extras (debounce, snap click, wireless power saving) appear only if the board says it has them. Not yet run on real Keychron hardware.

## Keyball61 (Yowkees firmware, USB 5957:0100)

Works the same way as the Alice, from the definition built into Perch (`KeyboardDefs/5957-0100.json`, made from the firmware's own `via.json`): it shows on Home as "Keyball61" and has the Keys, Macros and Lighting pages.

* **Matrix:** 10 rows by 8 columns (five rows per half), so Perch reads layers x 10 x 8 x 2 bytes for the keymap. One layout option, **Ball availability** (None, Right, Left, Dual), changes which keys are drawn: 64, 61, 61 and 58 keys. The product "Keyball61" is the Right or Left choice. The thumb keys are drawn rotated, as on the board. Keys where the ball sits have no switch and are left out of the drawing.
* **Its own keys:** the sixteen Keyball keycodes (0x7E00 to 0x7E0F) are in a **Keyball** group when you pick a key, with their names (KBC_RST, KBC_SAVE, CPI+100 and so on) and a line saying what each does. KBC_RST resets the CPI, scroll divider and automatic mouse layer settings. They are not treated as dangerous.
* **CPI and scroll divider cannot be set directly.** VIA has no setting for them. The only way is to put the Keyball keys (CPI+100, CPI-100, Scrl+, Scrl- and so on) on keys, press them on the keyboard, and then press KBSave to keep the result in the keyboard's memory. Perch cannot read their current values.
* **Split:** VIA talks only to the half with the USB cable. If the other half is not connected to it, its keys may read as empty. The Keys page says so.
* **Macros:** if the board reports no macro memory (common for this firmware), the Macros page says so and offers nothing to edit.
* **Alice rules do not apply:** the typed "change layer 0" confirmation and the Grave-key protection are only for the Alice (4f57:4110). The general rules stay: read first, a copy of the keys before the first change, read back after every write, never write at start-up, never write a key that is unchanged, and the Boot, Reboot, Clear EEPROM and Debug keys ask first. Its chip (ATmega32u4) has little EEPROM, so Perch also never sends a lighting value that already matches.

**First run on the Keyball61** (plug the half with the cable into the PC, and close Remap and VIA in the browser):

1. Start Perch. Home shows "Keyball61". Open **Keys**. Choose the Ball availability that matches your board (look under "Layout"; it is read from the keyboard, so it should already be right). Check the drawing looks like the board. Nothing has been written yet.
2. Compare the keys on each layer with what Remap shows for the same layer (same layer number, same key). Note any layer that differs. Open **Macros** and read the notice.
3. Change one harmless key on a layer you do not use (the last layer is usually spare): pick a key that is transparent there, set it to a letter, check it reads back (the log says `read back`), then press **Undo last change**. Check the key is transparent again and that the backup file was saved under `%APPDATA%\Perch\keyboard-backups`.
4. Only then, if you want to, put a Keyball key such as CPI+100 on a spare key of that layer. Do not press KBC_RST or KBC_SAVE unless you mean to.

**Unverified (no Keyball was available):** that the firmware echoes the bytes Perch checks in replies (as the Alice does); that the keymap and macro reads work with this matrix size and layer count; how many layers it has (read from the board, not assumed); the drawing of the thumb keys beyond what the geometry tests check; and that the other half's keys are readable only when the halves are connected.

## Build and test

    dotnet build src/Perch.Keyboards.Core --no-dependencies
    dotnet test tests/Perch.Keyboards.Tests -p:BuildProjectReferences=false     # --no-dependencies is not accepted by dotnet test
    dotnet build src/Perch.Keyboards --no-dependencies

## The Keyball61's trackball is part of the keyboard (0.5.0)

The ball is a USB mouse with the keyboard's own ids (`usb-5957-0100`), and used to show up as a second device. It is now one device: pick "Keyball61" on Home and the device sidebar lists the keyboard's pages (Keys, Macros, History, Health) and then a small **Trackball** group (Buttons, Pointer, Effects, Settings) for the ball. Bindings and settings are still stored under each kind (`kbd-5957-0100` for keys, `usb-5957-0100` for the ball), so the config file does not change and Mac bindings keep applying. The ball is no longer listed on its own while its keyboard is connected; if only the mouse part is found it appears as before.

To check: open the Keyball61, see the Trackball group, bind a mouse button on the Buttons page there (a key on the board sends it), and confirm it runs in the right app. Hold-and-roll features (scroll mode, slow pointer, gestures) work for the ball's mouse buttons the same as for any mouse.


## The Windows / macOS switch (QK Alice Duo dongle)

Read with a read-only probe (2026-10-19): moving the switch changes exactly one firmware setting, "swap Alt and GUI" (VIA custom value channel 19, id 3). The
stored keymap, the other Magic flags and the layers do not change. So Perch reads that one value every 3 seconds (`KeyboardBoard.PollSwap`) and draws the Keys page
as the keyboard behaves at the switch's position: with the swap on, `QmkKeycode.SwappingAltGui` turns each stored code into the code that is sent, and the caps are
named for the Mac (Option, Command); with it off they are named for Windows (Alt, Win). The key picker works in the same terms: choosing Command at macOS stores the
swapped code, so what you pick is what that key does at the position you are looking at. A code typed in hex on the Mac is stored exactly as typed. "Use the same layout at both switch positions" (off until chosen, a `.keep-layout-on-mac` file) makes Perch write the swap back to off (one value, then a save of that channel) each time the
switch turns it on, so the keys are identical at both positions and are named for the computer Perch runs on. It only works while Perch is running. The Mac app does the same (`KeyboardService.pollSwap`). Keychron boards switch base layers instead of this setting and are not covered.

## Keychron's physical Mac/Windows switch (written 2026-10-19 from Keychron's open firmware, NOT yet tried on a board)

The switch is a DIP switch the firmware reads at start-up and whenever it moves: `default_layer_set(1 << (active ? 2 : 0))` (a few boards invert it with
`INVERT_OS_SWITCH_STATE`). So a Keychron holds two sets of layers, 0 and 1 (Mac, Mac Fn) and 2 and 3 (Windows, Windows Fn), and nothing in software can hold the switch
in a position. A board that has `FEATURE_DEFAULT_LAYER` (bit 0 of the 0xA2 answer) also answers `KC_GET_DEFAULT_LAYER` (0xA3) with the highest layer of its default layer
state: 0 or 2. Perch asks that every 3 seconds (`KeyboardBoard.PollDefaultLayer`, read only), marks the live layer with a dot, opens the Keys page on it, and names the keys
per layer (Mac layers: ⌘ Cmd and ⌥ Opt; Windows layers: Win and Alt). "Edit the Mac and Windows layers together" makes a change on one layer also on its twin (0 with 2, 1 with 3):
`KeychronOs.Mirrored` points layer keys (MO, TG, TO, OSL, DF, TT, LT, LM) at the other system's layers, turns Keychron's custom Option and Command keycodes (found by name in the
definition) into standard Alt and GUI, and leaves other custom keys (Mission Control, Task View) alone. "Make Windows match Mac" (and the reverse) previews the number of keys, then
copies base and Fn layers. One Undo takes back a pair or a whole copy. The Mac app does the same (`KeychronOS.swift`, `KeyboardService`).
To try the page without a Keychron, set PERCH_FAKE_KEYCHRON_OS=1 (any four-layer board then acts like one, live layer 2); the copy and edit-together actions do write to that board.

To check on the first real board: the answer to 0xA2 has bit 0; 0xA3 gives 0 or 2 and follows the switch; the definition's custom keycode names for Option and Command are
matched (log the found indexes); the stock Windows layer has Win before Alt, so "Make Windows match Mac" should swap them; MO(1) on layer 0 and MO(3) on layer 2.

### What the Q13 Pro showed (2026-10-20, tried on a real board)

Its shipped firmware answers VIA (protocol 12, 4 layers) but replies "unhandled" (0xFF) to every Keychron command from 0xA0 to 0xBF, so the live layer cannot be read, and
its keymap, lighting values and other VIA answers are identical at both switch positions (only the uptime counter differs). The Keychron layer tools therefore also switch on for a
Keychron with four layers and Keychron's custom Option and Command keycodes in its definition, whether or not the board answers 0xA2. The live-layer dot only appears on a board that does answer.
On that board the Mac and Windows layers differ in more than modifiers (macros, the function row, the bottom row), so "Make Windows match Mac" lists every key it will change before it writes.

### Looking at a keyboard that is on Bluetooth or unplugged (1.8.1)

Most boards (the Q13 Pro tested 2026-10-20: over Bluetooth it exposes only the standard keyboard interface, no 0xFF60 channel) do not carry VIA's channel wirelessly, so nothing can be read
or changed until a cable is in. Perch keeps the keys as last read (`keyboard-state/<id>.last-keys`: layers, rows, columns, layout option, time, then the keymap in base64; updated after each load and
change) and lists a remembered keyboard that is not on a cable, with a read-only Keys page drawn from the definition and those keys (`LastKnownKeysPage`), named for the Mac or Windows layers on a Keychron.
The Mac app does the same from the keyboard snapshots it already keeps in history. Keychron's Max range, which relays the channel over its wireless link in firmware, is untried.

## Vial keyboards (Ergohaven Velvet and others)

Design contract: `docs/vial.md` in the repository root. A raw-HID keyboard that answers `FE 00` is a **Vial** keyboard. Perch reads its own definition from it (no file needed; `FE 01`, `FE 02`; xz inside, decoded by `Xz.cs`) every time it connects and keeps a copy as `%APPDATA%\Perch\keyboard-definitions\vial-<vendor>-<product>-<keyboard id>.json` for when the read fails or the keyboard is unplugged. A definition file you supplied for the same vendor and product never overrides it. If anything about the Vial read fails, the keyboard is handled exactly as a plain VIA keyboard.

* **Keys page**: a Vial row (protocol, firmware, Locked or Unlocked, Unlock and Lock, the keys to hold shown as row and column and marked orange on the drawing). The lock state is read when the page opens and every 5 seconds. For an Ergohaven board, a battery bar for each half (read when the page opens, then every 60 seconds) and the firmware features. A key that holds an RMK native action shows what it does (see the native key actions section below).
* **Settings page**: drawn from the definition's `settings` groups (switches, choices, numbers). **Tap dance, Combos, Key overrides and Alt repeat pages** appear only when the keyboard has slots of that kind (none for a count of 0). Changes are written when you act (a slider a moment after it stops), read back, and refused with "Unlock the keyboard first" while the keyboard is locked.
* **Macros** are editable on a Vial keyboard of protocol 4 and later, as on the Mac (`Vial.MacroEditingBlock`, used by `KeyboardBoard.MacroEditingBlock`): Vial reads the same macro bytes Perch writes for VIA (a typed character is its own byte, `01 01/02/03 <key>` tap, down, up, `01 05/06/07 <lo> <hi>` the 16-bit forms, `01 04` a delay, a zero ends each macro; `docs/vial.md`). Saving is the VIA path unchanged: only while the keyboard is **unlocked**, the whole macro memory read back and compared, the old bytes written back if it differs, "Undo the last save" (in memory only), and the question about other slots that would be sent again. A Vial protocol below 4 shows its macros and refuses to change them, with a sentence. Unconfirmed on a real Velvet: the macro memory size (`--vial-check` reports it) and a save on the Velvet's RMK firmware; save into an empty slot after M4 first.
* **Native key actions** (RMK, the Velvet's firmware): see the next section.
* **Never on connect**: starting Perch and opening a page only read. Unlock, Lock, a setting, an entry or a key is only sent because you pressed or changed it.

Check from a PC with a Vial keyboard: `Perch.exe --vial-check C:\temp\vial` writes `C:\temp\vial-report.txt` (add `--quiet` for no message box). It reads the definition, lock state, entry counts, settings, Ergohaven extras and the whole keymap, and every packet passes a filter that refuses anything that could change the keyboard (the report ends with how many packets were sent and how many were refused: 0). It works whether or not Perch is running; if Perch is running the report says its own reads can mix in, so quit Perch for a clean report. Exit code 0: read; 1: no Vial keyboard answered; 2: a problem.

Unconfirmed on a real Windows PC and keyboard (as of writing): the whole app side (HID open, pages, unlock round trip), the battery layout `08 E8 01`, every native key action write (see below), and whether the Velvet's `layoutOption` on "Trackball enabled" should also move the layout option.

## RMK native key actions (Ergohaven Velvet)

Design contract: `docs/rmk-actions.md` (root). A Vial-RMK keyboard can hold actions a 16-bit QMK keycode cannot say: Universal Symbols (the same character on any layout), Russian letters, a key with modifiers, tap-hold with its own timing, one-shot keys, the repeat key, tap dance references. They are RMK's own `KeyAction`, written with postcard. Code: `Perch.Keyboards.Core/RmkKeyAction.cs` (the codec, `RmkCodec`), `RmkKeyTables.g.cs` (the wire numbers of every key, generated from the public `rmk-types` crate by `tools/rmkvec/gen_csharp_tables.py`), `RmkLabels.cs` (the words, the same as the Mac), `RmkUniversal.cs`, `RmkProfile.cs` (the morse timing profile), `RmkBackup.cs`, `RmkCapabilities.cs`, and the frames in `VialErgohaven.cs` and `VialSession.cs`. The tests read the golden file `docs/fixtures/rmk/keyaction-golden.tsv` (bytes printed by the real crate with `tools/rmkvec`): every line is built from its name and compared byte for byte, and every line is decoded and printed back.

* **Reading**: the keys page scans the keyboard for native actions on load (`08 E8 04`, a read) and draws each by name instead of "Native" (a Universal symbol shows its character with "Universal" under it; a mod-tap shows the key with the modifier under it). The inspector gives the name, a sentence and the bytes; key tooltips and the matrix tester's tooltips name it too. Bytes Perch does not know exactly (a variant it has no name for, extra bytes, a number written longer than needed) stay "Native" with their size and are never decoded or rewritten.
* **Editing**: the key picker has a **Native** tab on a keyboard with capability bit 0x01 (a knob turn has none). Universal Symbols (a grid and the five layout switches) need bit 0x02, Russian letters 0x04, the repeat key 0x80, a tap dance reference 0x10; what the keyboard lacks is not shown. A builder makes a key with modifiers, a tap and hold (tap action, hold action, timing: decision mode, hold ms, gap ms, same-hand and flow tap), a one-shot key, a layer with modifiers, or a tap dance slot. Choosing writes `07 E8 03` (only while unlocked), reads it back and compares the bytes; Undo puts back the native action or the plain key the position held. A plain key over a native key asks first and is checked with the scan, because only the keyboard can say whether the native action is gone. An action that restarts or erases the keyboard (bootloader, reboot, clear EEPROM) asks first.
* **Combos & More**: a combo's output and a tap dance's tap, hold, double tap and tap then hold can be native (`08 E8 05` get, `07 E8 05` set, `08 E8 06` scan; shown in the slot summaries, set with a **Native...** button, read back), and a combo can be limited to a layer (`08 E8 07`, a combo layer row). Saving a slot keeps a native field the person did not change.
* **Backup**: keyboard backups, the copy saved before the first change and "Save keys to a file" carry native actions in the extra `nativeActions` field (a list of `{layer, row, col, hex}`, the same as the Mac); a backup without it loads as before. A restore writes plain keys first, then native actions, checks each, puts everything back if one fails, and refuses an unreadable or unsupported backup, or one that would put a restart or erase key on the keyboard. A VIA layout file cannot hold a native action: saving one says so and leaves them out (the file stays valid); loading a layout over a native key says it will replace it.
* **`--vial-check`** lists the native key actions it finds by name with their bytes, then the dynamic ones and combos limited to a layer. Reads only.

Unconfirmed on a real Velvet: whether a VIA keycode write replaces a native action (Perch checks and says so if not), what `08 E8 03` answers for a plain key (Perch uses the scan, not the get, to tell), whether saving a Vial combo or tap dance entry keeps a native field (Perch writes it again and checks), the set and dynamic frames and combo layers (taken from Entropy's published source, never tried here), and the 24-byte limit of a frame. The Velvet has no native actions assigned at the moment.

## Hidden keys, Advanced settings, testers and the typing test

* **Hidden keys**: a layout option can hide a key (the Velvet's "Right trackball instead of key" hides key 7,1). The Keys page still lets you change it: the trackball's own key is drawn in place labelled "Trackball tap"; any other hidden key appears in a "Not drawn with this layout" strip under the drawing. Same editor, layers, backups and layout files as any key (`ViaHiddenKeys.cs`).
* **Advanced page** (Vial keyboards that report any of Vial's standard QMK settings, found with `FE 09`): auto shift, tap-hold timings, combo term, one-shot, mouse keys, grave escape, magic and so on, with Vial's own names and ranges. Rows have the label on the left and the control in one fixed-width column on the right. Disabled while locked; writes are read back. The tap dance, combos, key overrides and alt repeat pages show eight slots a tab and read only the slots on the tab being looked at, as they arrive.
* **Key tester (a keyboard's own page)**: asks the board for its switch matrix about 30 times a second **only while the page is open** (VIA get keyboard value `0x03`, a read), lights pressed keys (hidden keys too), keeps keys that have been down green, counts keys down, and has a Reset. A switch for the reply layout is there in case a keyboard puts its first row at a different byte.
* **Key Tester (Home, Mouse & keyboard)**: for any keyboard. While the page is on screen Perch listens with a low-level keyboard hook that never blocks or changes a key, ignores keys sent by programs, and shows keys **only while Perch's own window is in front**, so nothing typed elsewhere (a password) is displayed. It shows each key's name, scan code, virtual key, modifiers and down and up times, the keys held, the most held at once (rollover), the repeat delay and rate, and chatter (the same key going down again within 20 to 80 ms of coming up, with the gap). Nothing is written to disk or the log, and the page forgets everything when you leave it.
* **Typing Test (Home, Mouse & keyboard)**: 15, 30, 60 and 120 second tests and 10, 25, 50 and 100 word tests, from a built-in list of about 1,100 common words written for Perch; options for numbers, punctuation, symbols (for programmers) and an adaptive mode that leans towards the keys you miss. Characters are coloured correct, wrong and untyped with a caret. Results: WPM (correct characters over five, per minute), raw WPM, accuracy, consistency and the keys you missed. It reads keys only from its own focused box in Perch's window (no global hook). `%APPDATA%\Perch\typing-test.json` keeps the last 50 scores and per-key stroke and miss counts, never text; the page has a button to forget the key counts.

## The whole keyboard in History, Backup and Sync (2.9)

A keyboard's **state** is everything Perch can read back from it, never its macros: keys, knobs, the layout choices, the lighting and settings values, a Keychron's own settings (debounce, snap clicks, wireless power saving) and an RMK board's native key actions. It is the same JSON the Mac keeps (`KeyboardState`, `KeyboardSyncState`), in `Perch.Keyboards.Core/KeyboardState.cs`. The words for what differs between two are `KeyboardStateDiff` (key names, knob turns, lighting titles, native actions); what a restore writes is `KeyboardRestorePlan`; the lighting and Keychron writes are `KeyboardRestoreWriter` (each value read back, a range nudged until it reads back as asked, firmware actions never written); and `KeyboardBoard.RestoreStateAsync` runs it all. The keyboards feature gives the others a `KeyboardSync.Source` (`IKeyboardSyncSource`), so Backup and Sync and History never reference this project.

* **When it is read.** Still only when you open one of the keyboard's pages (or press **Read the keyboard now** on its History page). A read of the keys now also reads the lighting and settings values and a Keychron's extras (reads only, so History and a backup hold the whole keyboard). Nothing is read at start-up.
* **History** (the keyboard's History page): a snapshot a few seconds after it is read ("When it connected"), one just before the first change of a session ("Before a change": this is the safety copy of keys, knobs, lighting, Keychron and native actions), and one 20 seconds after the last change. **Restore this...** writes to the keyboard itself: it has to be on a cable and unlocked, only what differs is written, a snapshot of how it is now is saved first (so the restore can be undone from the same page), a boot, restart, erase or debug key is refused outright, a protected key (the Alice's layer 0 top-right) needs the typed `change layer 0`, a load that fails part-way puts back the keys it had changed, every write is read back, and then the whole keyboard is read again and what still differs is listed. A lighting value the keyboard rounds by up to 4 steps counts as restored. The setting the keyboard's own Windows/macOS switch changes (`id_cp_magic_alt_gui`) is never written and never counted as a difference.
* **Macros are not in a snapshot.** The Mac's History keeps the raw macro buffer on disk; this PC's does not, because macros can hold passwords. The macro count is there, nothing else. A History restore leaves macros alone.
* **Safety copy file** (`keyboard-backups\*.json`) is unchanged (keys, knobs, native actions, never macros). The History snapshot above is the full copy.
* **Card picture.** The Keys page ends with **Card picture**: choose a photo (any picture Windows reads, scaled to 900 pixels and kept as a PNG in `keyboard-photos`), or go back to the drawing. It shows on the keyboard's card on Home and in the sidebar. The Mac also cuts the board out of its background; Windows has nothing to do that, so the photo is used as it is. Photos never sync.

## The Firmware page (read only, on purpose)

Each keyboard has a **Firmware** page. It shows what the keyboard reports (VIA protocol, the firmware version, a Keychron's build date and chip and bootloader, the Alice's three chip versions, a Vial keyboard's protocol and firmware text) and, for a Keychron, **Check a firmware file**: choose a `.bin` and it shows the size, a SHA-256 fingerprint, the build date inside it and whether that is newer than the keyboard's (the Mac's `FirmwareBuild` and `FirmwareAge`, ported to `Perch.Keyboards.Core/FirmwareInfo.cs`). It writes nothing, anywhere.

It does **not** flash. The Mac flashes a Keychron over the STM32 bootloader's DFU with USB access macOS gives for free and a sequence tried on a real board. On Windows that bootloader has no driver until someone installs ST's DFU driver or WinUSB (Zadig), which is a system change Perch will not make, the transfer is the one write that cannot be read back and undone, and nothing here has been tried on a Windows PC. The page says so in a paragraph and points at Keychron's firmware pages, Keychron Launcher, QMK Toolbox and (for the Alice) QwertyKeys' guide. If flashing is wanted later it should be its own piece of work, started from `Sources/TrackballRemapper/Keyboard/USBDFUDevice.swift` and `DfuSe.swift`, with a WinUSB transport and the same confirmations the Mac asks for.

## Typing Test: on-screen keyboard

**Show keyboard** (on by default, kept in `typing-test.json`) draws a QWERTY under the text with the next key lit, Shift lit when the next character needs it, and after a test the keys that were missed shaded red in proportion to the worst. The layout is `TypingKeyboardLayout` (tested); the drawing is `TypingKeyboardView`. It is only a picture: no keys are read from it.

## Key picker additions

* **Shifted symbols** group (the 21 characters Shift gives on a US layout, `0x02xx`), after Numbers and symbols, as on the Mac.
* **Native tab, Build an action, "Bytes in hex"**: type the firmware's bytes for an action (`02 04 01`), see them decoded, and use them. Bytes that are exactly an action Perch knows become that action (so it is named, checked against the keyboard's capabilities and caught if it restarts or erases the keyboard); other bytes (up to 24) are sent as they are, after a confirmation, and read back like any native write (`RmkKeyAction.FromBytes`).
