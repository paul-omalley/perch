<div align="center">

# Perch

**One app for your mice, keyboards, and presenting tools.**

macOS 26 or later · Windows 10 (2004) or later

[Get started](docs/guide/getting-started.md) · [Docs](docs/README.md) · [Releases](https://github.com/paul-omalley/perch/releases)

</div>

[![Watch Perch in two minutes](docs/video/perch.jpg)](docs/video/perch.mp4)

<p align="center"><a href="docs/video/perch.mp4">▶ Watch Perch in two minutes</a></p>

> [!IMPORTANT]
> I built Perch for my own mice, keyboards, and remote presenting. You're welcome to look around, but it isn't really made for general use and plenty of it hasn't been tried on real hardware. [Here's what has](docs/guide/verification-status.md).

![Perch Home, with quick actions and the six groups](docs/images/home.png)

| | |
|:--|:--|
| ![Buttons on a trackball](docs/images/buttons-ist-pro.png) | ![The presenting tools](docs/images/presenting.png) |

## What it does

| | |
|:--|:--|
| **[Mice and trackballs](docs/guide/mice.md)** | ELECOM, Logitech, and others, with per-app profiles, gestures, and smooth scrolling |
| **[Keyboards](docs/guide/keyboards.md)** | Remap VIA and Vial boards, record macros, and test your typing |
| **[Trackpad and macros](docs/guide/trackpad-and-macros.md)** | Extra gestures on the Mac, and multi-step macros |
| **[Presenting](docs/guide/presenting.md)** | Zoom, draw, spotlight, teleprompter, screen covers, and more |
| **[Desktop](docs/guide/desktop.md)** | Always On Top and saved window layouts |
| **[Automation](docs/guide/automation.md)** | A `perch` command, Stream Deck, Raycast, and MCP |
| **[Backup and sync](docs/guide/configuration-and-sync.md)** | One config file shared between Mac and Windows |

It replaces most of what I used ELECOM Mouse Assistant, Logi Options+, and Scroll Reverser for.

## Install

Download it from [Releases](https://github.com/paul-omalley/perch/releases). The latest Windows build is **2.37.2** and the latest Mac build is **2.15.0**, so newer features are only in the source on the Mac side.

To build the Mac app yourself:

```bash
scripts/build-app.sh
open build/Perch.app
```

Then grant the permissions it asks for. The [getting started guide](docs/guide/getting-started.md) walks through it, and the [Windows README](windows/README.md) covers Windows.

## Worth knowing

- Perch reads and remaps your input, so it needs sensitive permissions.
- Macro text is stored in plain text. Don't put passwords in macros.
- This repo includes other companies' artwork, fonts, and sounds. They belong to their makers.
- There's no licence file, so the code isn't offered for reuse.

Inertia scrolling builds on [Coast](https://github.com/seastwood/coast) by seastwood ([MIT](docs/third-party/coast-LICENSE.txt)).
