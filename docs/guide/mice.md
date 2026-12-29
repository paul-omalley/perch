# Mice and trackballs

[All docs](../README.md) · [Home](../../README.md)

Perch works with ELECOM HUGE and IST Pro, Logitech MX Master 4, MX Master 3S, Spotlight, and Spotlight 2, and most other mice. The HUGE hasn't been tried on real hardware yet.

*Screenshots are from the Windows app, with made-up devices. The Mac app is laid out much the same.*

## Buttons and profiles

On the **Buttons** page, pick the device, then pick **All Apps** or a specific app. An app profile only holds what's different, and everything else is inherited.

A control can run a preset action, a keyboard shortcut, an app, file or web page, a shell command, typed text, or a [macro](trackpad-and-macros.md#macros). Any control can also have separate **short press** and **long press** actions. The wheel and tilt can be bound too.

To put something back, choose **Use What It Inherits**.

![The Buttons page for the IST Pro](../images/buttons-ist-pro.png)

![The Buttons page for the MX Master 3S](../images/buttons-mx-master-3s.png)

## Gestures

Set a button to **Gesture** and you can hold it and move in one of four directions, with a separate action for a plain press.

On a mouse you can choose a preset (window navigation, media control, or application navigation) and how far you need to move. On the MX Master 4 you also get the **Actions Ring**: hold a button, move towards one of up to eight bubbles, and let go.

## Spotlight and magnifier

Hold a button set to **effects**, then move the mouse or keep holding for half a second. Press twice quickly to switch effect. You can change the size, zoom level, and whether the pointer moves or stays put.

## Pointer and scrolling

- **Slow pointer:** slows things right down while held (or toggled), for fine work.
- **Scroll mode:** turns trackball movement into scrolling.
- **Smooth scrolling:** turns wheel clicks into a glide. Set per mouse, off by default.
- **Inertia:** keeps things gliding after a flick. Off by default and not yet tried on real hardware ([details](../momentum.md)).
- **Scroll direction:** set per mouse, without changing your trackpad.

![Wheel and scrolling settings](../images/wheel-and-scrolling.png)

![Slow pointer speed](../images/pointer-speed.png)

![Pointer tools: wrap, auto hide and Find my pointer](../images/pointer-tools.png)

## Logitech settings

The **Devices** page shows battery level and, depending on the model, pointer resolution, wheel mode, SmartShift, and haptics. Perch only writes a setting after you change it. **Stop Managing These Settings** undoes that.

MX Master 4 over Bluetooth or USB-C hasn't been checked by hand. More in the [MX Master 4 guide](../mx-master-4.md).

## ELECOM IST Pro buttons on Windows

Perch on Windows doesn't use ELECOM's driver, because doing so could blue screen the PC. Buttons 6, 7, and 8 need a one-time setup instead:

1. Connect the mouse with its USB cable.
2. Open ELECOM Mouse Assistant and choose **Hardware Mode**.
3. Set button 6 to numpad `*`, button 7 to `Pause`, and button 8 to `Scroll Lock`.
4. Quit Mouse Assistant.

The mouse keeps these keys, over the cable and the dongle. Perch treats them as buttons 6 to 8, so a bound one also fires if you type that key on a keyboard. Leave buttons 4 and 5 and the tilts at their defaults.

Perch on Windows doesn't read the HUGE's extra buttons at the moment.

## ELECOM IST Pro resolution

You can set its three CPI stages from Perch. Do it with the cable plugged in, as writes over the wireless dongle are unreliable.

![The three CPI stages for the IST Pro](../images/ist-pro-settings.png)

## Other mice

Plug one in and Home shows **New mouse found**. Choose **Set Up** and Perch draws it from the buttons it reports.

**Look This Up Online** can find its name and photo using your own Claude Code sign-in (or an Anthropic API key). It sends only the maker, product name, USB ID, and button count, and you approve what it finds.

If a side button does nothing at all, the mouse may be sending keystrokes from its own memory. Change that in the maker's software first.
