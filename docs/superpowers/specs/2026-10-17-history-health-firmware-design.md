# History, health and firmware (2026-10-17)

Built after the research round in `docs/research/2026-10-17-peripheral-software-research.md` (ideas 1 and 4, then the Keychron firmware step). Paul asked for these directly, so this records the decisions rather than gating them.

## History (idea 1)
- One `DeviceSnapshot` per moment, holding either a `KeyboardState` (keys, knobs, macro buffer, layout options, menu values, Keychron extras) or a `MouseState` (device settings, overrides, profiles for that device). Files in `Application Support/TrackballRemapper/history/<device>/`.
- Diffs are words, never content: macros show as "Macro 4 changed (12 to 18 bytes)", typed-text and shell actions are not repeated.
- A restore always saves the current state first, then writes, then reads back. Lighting values the keyboard rounds (up to 4 steps) are reported as rounded, not as failures.
- Retention is a pure function (`SnapshotRetention`): all for 3 days, one a day to 60 days, one a week to 400 days; hand-saved and before-restore snapshots are kept for ever.
- Not done: labelling each setting by where it lives (on the device, applied by Perch on connect, session only), and moving a configuration to a replacement device.

## Health (idea 4)
- Local only, no account. Key counting is opt-in per keyboard, counts by HID usage per day, never keeps order or timing, and does nothing while macOS secure input is on.
- Chatter = a key-down within 30 ms of the same key's release; auto-repeat never lets go, so it is not counted. The threshold is a judgement: published thresholds range from under 10 ms to 80 ms.
- Heat is drawn on the base layer only; a usage on several keys is split between them.
- Unproven on live input: the polling probe (needs a moving mouse), the key monitor (needs typing; macOS will not let an unsigned tool make a virtual keyboard), and the Bluetooth battery read (no Bluetooth devices here).

## Firmware (Keychron)
- STM32 ROM bootloader, DfuSe: SET_ADDRESS (0x21) and ERASE (0x41) as block-0 downloads, data as block 2 after setting the address each chunk, read-back with UPLOAD, leave by zero-length download after setting the address. Modelled on dfu-util.
- Guards: image checks against the bootloader's own memory layout (UF2/HEX/ELF refused, RAM stack pointer, Thumb reset vector inside flash, fits in writable erasable pages); a dry run reads flash and writes nothing; writing needs a passed check for the current file; the image is read back and compared before the chip is told to start it; an older, undatable or wrongly named file needs an explicit tick.
- Keychron's GitHub `.bin` files are dated November 2024 and are not their release channel, so the date comparison is the only thing standing between the user and a downgrade.
- Never run on hardware. First real run: with Paul present, Check Only first.
- The Alice is read (three chip versions through custom value 66/100) but not flashed.
