# Trackpad gestures and macros

[All docs](../README.md) · [Home](../../README.md)

Mac only for gestures. Both features are unit tested, but neither has been properly tried in the running app.

## Trackpad gestures

Choose **Trackpad** on Home and give a gesture an action, for all apps or one:

- Tap with two to five fingers
- Swipe with three or four fingers
- One-finger tap in a corner

Perch only listens. It can't stop macOS doing its own thing with the same gesture, so it warns you about overlaps and you can turn those off in System Settings.

Use the **Test** strip on the page to see what Perch is detecting. If gestures misfire, adjust them under **Fine tuning**.

This relies on an undocumented Apple framework, so a macOS update could break it. The rest of Perch would carry on working.

## Macros

A macro is a list of steps (keys, text, waits, clicks, scrolls, and Perch actions) that a button, wheel, or gesture can play.

1. Open **Macros** and choose **New**.
2. Add steps by hand, or press **Record** and type them.
3. Press **Test**. You get 3 seconds to switch to the right app.
4. Assign it to a control with **Run a macro…**.

A macro can run once, repeat while held, start and stop with each press, or repeat a set number of times. **Stop all macros** is on the Macros page and in the menu bar.

*Screenshot from the Windows app.*

![The Macros page](../images/macros.png)

> [!WARNING]
> Macro text is saved in plain text, including in backups. Don't put passwords in macros.

The [file format](../perch-macros-format.md) is shared between Mac and Windows.
