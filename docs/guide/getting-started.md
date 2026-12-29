# Getting started

[All docs](../README.md) · [Home](../../README.md)

This page is for the Mac. On Windows, start with the [Windows README](../../windows/README.md).

## Install

Grab a build from [Releases](https://github.com/paul-omalley/perch/releases). Mac releases are tagged `v<version>`, and Windows releases are tagged `v<version>-windows`.

The Mac app needs macOS 26 or later. It isn't signed with an Apple Developer ID, so the first time you open a downloaded copy you'll need to approve it in **System Settings > Privacy & Security > Open Anyway**.

Or build it yourself:

```bash
swift test
scripts/build-app.sh      # creates build/Perch.app
open build/Perch.app
```

`scripts/install.sh` builds it and copies it to `~/Applications`.

## Permissions

| Permission | Why Perch needs it |
|:--|:--|
| Accessibility | Catching buttons and sending shortcuts |
| Input Monitoring | Reading your devices directly |
| Screen Recording | The magnifier, zoom, and other screen effects |

The menu's **Request permissions...** opens the right settings pages. Quit and reopen Perch after granting Input Monitoring or Screen Recording.

If your permissions reset after every rebuild, run `scripts/make-dev-cert.sh` once.

## Before you start

Quit ELECOM Mouse Assistant, Logi Options+, and G HUB. Two apps grabbing the same buttons will fight each other.

## Finding your way around

Perch lives in the menu bar (look for the bird). Click it for connected devices and quick switches, or choose **Settings…** for everything else.

Home groups things into Your devices, Mouse & keyboard, Presenting, Desktop & windows, Sound & displays, and Perch.

*Screenshots are from the Windows app, with made-up devices. The Mac app is laid out much the same.*

![Perch Home on Windows, with quick actions and the six groups](../images/home.png)

![Your devices, showing a connected trackball](../images/your-devices.png)

| Keys | What it does |
|:--|:--|
| Command-K | Search for any page, setting, command, or device |
| Command-[ | Go back |
| Command-Shift-H | Go to Home |
| Command-Option-1 to 6 (Ctrl+1 to 6 on Windows) | Jump to a group |

**Settings** holds appearance (light, dark, colour, font), the menu bar icon, permissions, and **Open Perch at login**.

![Perch Settings on Windows](../images/settings.png)

## A button isn't showing up?

Turn on **Probe mode** from the menu, press each button once, then choose **Open log folder** and read `app.log`. Each press is logged with the button number that the [config file](configuration-and-sync.md) uses.
