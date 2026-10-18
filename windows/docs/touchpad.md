# Touchpad gestures (Perch.Touchpad)

The Windows port of the Mac app's Trackpad gestures: taps, swipes and corner taps on a Windows Precision Touchpad, bound to Perch
actions exactly like mouse buttons (per app, per device, passthrough). Projects: `Perch.Touchpad.Core` (pure logic, tested),
`Perch.Touchpad` (Raw Input, Windows glue, the page), `Perch.Touchpad.Tests` (162 xunit tests).

## What it does

* One device on Home, **Touchpad**, with the Mac's device kind `trackpad`. Its status chip says **Watching** (a gesture is bound and
  Perch is reading the pad), **Off** (no gesture has an action, so Perch is not reading the pad at all), **Paused**, **Not found** (no
  Precision Touchpad), or **Needs attention** (a pad was found but its report could not be understood).
* The sixteen gestures appear as controls on the device's **Buttons** page, in the Mac's wording: two to five finger taps, three and
  four finger swipes (up, down, left, right), and a one finger tap in each corner. Give any of them an action as you would a mouse
  button. Because the Buttons page is the shell's standard one, it also lists the four wheel and tilt controls, which a touchpad does
  not have; ignore them.
* A **Touchpad** page (after Buttons): a live test (fingers on the pad, the last gesture, the biggest contact), a drawing of the pad
  with its corner zones (shaded when that corner has an action) and the fingers as they are read, a warning when Windows' own gestures
  overlap yours, and sliders for the recogniser's thresholds.
* Perch only **watches**. The touchpad still does everything Windows has it do, and a gesture Perch recognises does not stop Windows
  from also acting on it. That is why the overlap warning exists.

## What it stores

Nothing new. The shapes are the Mac's, so one config file serves both:

* The gestures are bindings with trigger `{"kind":"gesture","value":N}` in the profile for device `trackpad` (and in any app's profile
  for it). N is 2 to 5 (taps), 30 to 33 (three finger swipes up, down, left, right), 40 to 43 (four finger swipes), 100 to 103 (corner
  taps: bottom left, bottom right, top left, top right). These numbers never change.
* The thresholds are `deviceSettings["trackpad"]["trackpad"]` with `tapTime`, `tapTravel`, `swipeDistance`, `cornerSize`, `palmSize`,
  `tapGroupWindow`, `debounce`, `swipeAxisRatio`. When every one is at its standard value the entry is removed. Other fields in
  `deviceSettings` (other devices, other members of the `trackpad` entry, members this version does not know) are kept as they were.
  Distances are fractions of the pad, so they mean the same on any pad. `palmSize` is in units of a 10 mm contact on Windows (the
  Mac's own unit is the driver's); a pad that does not report contact size never trips it.
* All writes go to a copy of the config through `host.UpdateConfig`, saved a moment after the last slider change. Nothing is written
  to the touchpad, the registry or anywhere else. The registry is only read (see Overlap with Windows' gestures).

## How the pad is read, and its limits

Windows gives ordinary apps no direct access to a Precision Touchpad (it is not opened like a vendor HID device), but **Raw Input**
delivers its HID reports. Perch registers for usage page `0x0D`, usage `0x05` with `RIDEV_INPUTSINK` to a hidden window and reads
`WM_INPUT` of type HID (the same pattern as the key counter). The registration and the window exist only while a gesture is bound and
Perch is not paused, or while the Touchpad page is open; otherwise they are removed. They are removed on exit and put back after the PC
wakes. No administrator rights are needed.

1. **Understanding the report.** The first report from a pad makes Perch ask Windows' own HID parser what it looks like (one call per
   pad, then cached). The parser says what each field is but not where in the report it sits, so each field is found by asking the
   parser to set it in a blank report and seeing which bit changed. Every field is then checked the other way round: a value written
   there with Perch's own bit code must be read back by the parser as the same number. If anything fails, the pad is reported as
   **Needs attention** with the reason, and nothing is guessed.
2. **Reports into frames.** Per finger: tip switch, confidence (palm flag), contact id, X, Y, and width and height if the pad reports
   them. Per report: scan time (100 microsecond ticks) and contact count. Pads work in hybrid mode: a report holds only a few fingers,
   so the first report of a frame carries the total and the rest follow with count 0 and the same scan time. A frame is used only when
   complete; one cut short is dropped. Fingers the pad flags as palms are left out.
3. **Positions** are normalised to 0 to 1 with the origin at the bottom left, as on the Mac (Windows counts Y from the top, so Y is
   flipped). The pad's size in millimetres, if it says, only draws the picture and turns contact width into a size.
4. **Gestures** come from a faithful port of the Mac's recogniser (same algorithm and constants). The frame clock uses the pad's scan
   time within a touch and the PC's clock across gaps (the pad's counter wraps every 6.5 seconds).

Limits: only Precision Touchpads (an older mouse-style driver sends no fingers, so Perch says "Not found"); Perch cannot block or change
what the touchpad does; no finger data is ever logged (the log has the pad's layout summary and any problem, nothing else).

## Overlap with Windows' gestures

Windows has its own taps and swipes (Settings, Bluetooth and devices, Touchpad). Perch reads `HKEY_CURRENT_USER\Software\Microsoft\
Windows\CurrentVersion\PrecisionTouchPad` (read only): `TapsEnabled`, `TwoFingerTapEnabled`, `ThreeFingerTapEnabled`,
`ThreeFingerSlideEnabled`, `FourFingerTapEnabled`, `FourFingerSlideEnabled`, and `ThreeFingerGestureEnabled` and
`FourFingerGestureEnabled` as master switches when they exist. A missing value counts as off, and a gesture set to Nothing is stored as
0. A warning (with a button to `ms-settings:devices-touchpad`) appears only when Windows clearly uses the same number of fingers for
the same kind of gesture: two, three and four finger taps against the same taps, three and four finger swipes against the same swipes,
and any corner tap against "tap with a single finger to click" (the tap clicks under the pointer as well). Press-in-the-corner right
click is not compared because it is a click, not a tap.

## Testing it on the PC, step by step

1. Open Perch, then **Touchpad** on Home. The chip should say **Off**, and the page should say so. If it says **Not found**, see the
   unverified list.
2. Open the Touchpad page. Put a finger on the pad: the "Fingers on the pad" number should follow, a dot should appear on the drawing
   where your finger is (check left/right and up/down against where you touch), and "Biggest contact" shows a size in mm if the pad
   reports one. Try two, three, four and five fingers. Rest the side of your palm on the pad: it should not count as a finger.
3. Still on the page, do a quick three finger tap, then a three finger swipe each way, a four finger swipe, then a tap in each
   corner. "Last gesture" should name each one. Nothing runs from this page. If a tap is missed, make the **Tap speed** longer or
   **Wiggle allowed** bigger; if a swipe is missed, shorten **Swipe distance**.
4. On the **Buttons** page for the Touchpad, give "Three-finger tap" a harmless action (for example Task View, or a shortcut you can see
   happen). Leave the page. The chip should now say **Watching**. Tap with three fingers anywhere: the action runs once.
5. Windows also reacts to a three finger tap if it is set to Search or similar. Open the Touchpad page again: the overlap warning
   should name it if so. Click **Open Windows touchpad settings** and set that gesture to Nothing, then check the warning clears.
6. Bind a swipe and a corner tap the same way and try them. Try a per-app binding (a different action in one app) and a passthrough.
7. **Pause** Perch from the tray: a three finger tap should do nothing, and the chip should say **Paused**. Resume, and it works again.
8. Put the PC to sleep and wake it: gestures should still work without restarting Perch. Unplug or disable the pad if you can (or
   disable it in Device Manager) and see the chip go to **Not found** and back.
9. Look at Perch's log: you should see lines about listening being switched on and off, and the layout summary (finger slots, size).
   There must be no finger positions anywhere.

## Not verified (no Windows here, in order of risk)

1. That Raw Input delivers this pad's reports to an ordinary app for usage `0x0D`/`0x05` with `RIDEV_INPUTSINK`. It is documented
   behaviour and other tools rely on it, but it has not been run on Paul's pad.
2. The layout discovery: the structure sizes of `HIDP_VALUE_CAPS` and `HIDP_BUTTON_CAPS` (72 bytes each), that `HidP_SetUsageValue` and
   `HidP_SetUsages` work on input reports for the probe, and that the report buffer Raw Input gives starts with the report id.
   If any of it is wrong the page says **Needs attention** with a reason rather than misreading the pad.
3. Hybrid report assembly against a real pad (how many slots, whether continuation reports really carry count 0 and the same scan
   time, and that a lift is always reported with the tip switch off). If a pad stops sending reports without reporting the lift, a
   tap would not finish until the next touch.
4. Palm handling: that the pad's confidence flag marks palms, and the contact size scale (10 mm is 1.0, so the Mac's default of 3.0 is
   30 mm). Pads that report no width or height give size 0 and rely on the confidence flag alone.
5. Physical size: the unit and exponent of X and Y (a plain centimetre or inch length is understood; anything else gives "unknown",
   which only affects the drawing's shape and the finger sizes).
6. Windows' own settings: the registry value names and their meanings (0 is Nothing; 1, 2, 3 are actions). `ThreeFingerGestureEnabled`
   and `FourFingerGestureEnabled` are used only as master switches that can turn a warning off. A fresh Windows profile may have these
   values missing although the defaults are on; Perch counts missing as off, so it may stay quiet when Windows would in fact react.
7. Sleep and resume, and the pad being removed and replaced: Perch registers again and forgets the pad's state, then reads the layout
   afresh. A resume that does not deliver `SystemResumed` is not covered.
8. More than one touchpad: each has its own frame and gesture state and either can fire a gesture; the Home card shows one device.
9. High DPI and multiple monitors: nothing here uses screen coordinates. Only the page's drawing scales, with WPF.
10. A touchpad that is not Precision (an old Synaptics or ELAN driver): it will not appear at all, and the page says why.

## Files

* `Perch.Touchpad.Core`: `Gesture.cs` (the sixteen gestures and their numbers, titles and triggers), `Settings.cs` (thresholds and the
  config sections), `Recogniser.cs` (the port), `HidLayout.cs` (bit fields, the layout, report decoding and encoding),
  `LayoutBuilder.cs` (a layout from the parser's description, units), `FrameAssembler.cs` (hybrid frames, the clock),
  `SystemGestures.cs` (the overlap rules, the status and when to listen).
* `Perch.Touchpad`: `TouchpadFeature.cs` (devices, status, when to listen), `TouchpadMonitor.cs` (the hidden window, Raw Input,
  gestures to `host.Fire`), `PadParser.cs` (the HID parser, once per pad), `TouchpadNative.cs`, `SystemGestureReader.cs` (registry,
  read only), `TouchpadPage.cs`, `PadView.cs`.
