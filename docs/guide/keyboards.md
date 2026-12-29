# Keyboards

[All docs](../README.md) · [Home](../../README.md)

Perch can remap keyboards that support VIA or Vial, over USB only (not Bluetooth or a 2.4 GHz receiver).

## VIA and QMK boards

Open the keyboard from Home, then:

- **Keys:** click a key and pick what it should do. Changes are written straight away.
- **Macros:** edit or record the keyboard's own macros.
- **Lighting & Settings:** whatever the board's definition offers.
- **Save Layout / Load Layout:** the same file format as VIA's own app.

Perch saves a backup before the first change in each session, and **Undo Last Change** and **Restore from a Backup** are on the Keys page.

If Perch doesn't have a definition for your board, choose **Find Online** or **Choose File**.

The QK Alice Duo is the best tested board. Keyball61, rotary knobs, and the Keychron extras (debounce, snap click, wireless power) haven't been tried on real hardware.

## Vial boards

No definition file needed. Vial keyboards start locked, so choose **Unlock** and hold the two keys Perch shows you. You also get tap dance, combos, and key overrides. See [Vial](../vial.md) and [RMK key actions](../rmk-actions.md).

## History and health

**History** keeps snapshots so you can see what changed and restore it. **Health** shows battery trends, and (only if you turn it on) per-key press counts. It counts presses, never what you typed.

## Firmware

The Firmware page shows what's on the board. For STM32-based Keychron boards it can also write an update, backing up the current firmware first.

> [!CAUTION]
> Firmware writing has never been run on a real Keychron. Start with **Check Only**, which writes nothing.

## Key Tester and Typing Test

Under **Mouse & keyboard**. The Key Tester shows what each key is sending and catches bounces. The Typing Test tracks speed and accuracy, with a mode that focuses on the keys you miss.

*Screenshots are from the Windows app, with made-up devices. The Mac app is laid out much the same.*

![The Mouse & keyboard group](../images/mouse-and-keyboard.png)

![The Key Tester](../images/key-tester.png)

![The Typing Test](../images/typing-test.png)
