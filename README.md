<div align="center">

# Perch

**One menu-bar app for your mice, keyboards and presenting tools.**

macOS 26+ · Windows 10 (2004) or later

[Get started](docs/guide/getting-started.md) · [Documentation](docs/README.md) · [Releases](https://github.com/paul-omalley/perch/releases) · [What's verified](docs/guide/verification-status.md)

</div>

> [!IMPORTANT]
> Perch is a **personal tool**, built around one person's own mice, keyboards and remote presenting. It is public, but it isn't built or supported for general use, and much of it has not been tried on real hardware. Check [verification status](docs/guide/verification-status.md) before relying on a feature.

## What it does

| Area | Highlights |
|:--|:--|
| **Mice and trackballs** | ELECOM HUGE and IST Pro, Logitech MX Master 4, MX Master 3S and Spotlight, and other mice. Per-device and per-app profiles, gestures, button chords, smooth scrolling and inertia. [Guide](docs/guide/mice.md) |
| **Keyboards** | VIA, QMK, Vial and some Keychron features: remap keys and macros, lighting, history, key tester and typing test. [Guide](docs/guide/keyboards.md) |
| **Trackpad and macros** | Extra trackpad gestures (Mac) and multi-step macros. [Guide](docs/guide/trackpad-and-macros.md) |
| **Presenting** | Spotlight, magnifier, cursor ring, Zoom and Draw, teleprompter, key caps, screen covers, talk timer and scenes. [Guide](docs/guide/presenting.md) |
| **Desktop** | Always On Top, Workspaces, Keep Awake, Focus Dim and Hide Desktop. [Guide](docs/guide/desktop.md) |
| **Automation** | A `perch` command-line tool, local API, `perch://` links, MCP server, Stream Deck and Raycast. [Guide](docs/guide/automation.md) |
| **Your settings** | One readable `config.json` shared by Mac and Windows, with backup and experimental sync. [Guide](docs/guide/configuration-and-sync.md) |

Features differ between the two platforms. The guides say where.

## Status

| Platform | Newest download | Source |
|:--|:--|:--|
| macOS | **2.15.0** | 2.37.0. Later features are not in a released Mac build, and many have never been compiled for the Mac |
| Windows | **2.37.0** | 2.37.0. Several features have not been run on a real PC |

## Install

Download a build from [Releases](https://github.com/paul-omalley/perch/releases): `v<version>` for macOS, `v<version>-windows` for Windows.

To build the Mac app from source:

```bash
swift test                # core logic tests
scripts/build-app.sh      # builds and signs build/Perch.app
open build/Perch.app
```

On first run, grant **Accessibility** and **Input Monitoring** (and **Screen Recording** for the magnifier and other screen effects), then quit and reopen Perch. Quit ELECOM Mouse Assistant, Logi Options+ and G HUB while it runs. The [getting started guide](docs/guide/getting-started.md) has the details, and [`windows/README.md`](windows/README.md) covers Windows.

## Safety

* Perch reads and remaps input, so it needs sensitive permissions. Read the code before granting them.
* It can write settings and firmware to some devices. Those paths are narrow and guarded, but several are untested on hardware.
* Macro text is stored in plain text. **Don't put passwords in macros.**
* The automation server listens on `127.0.0.1` only and needs a token for every call except `/ping`. See [automation](docs/guide/automation.md).

## Third-party content

This repository includes other companies' artwork, a product catalogue, fonts and keyboard sound recordings, so that a fresh clone builds the complete app. They belong to their makers and are not covered by any licence to reuse them. The momentum feature builds on [Coast](https://github.com/seastwood/coast) by seastwood ([MIT](docs/third-party/coast-LICENSE.txt)).

The repository has no licence file, so no permission to reuse the code is granted beyond what GitHub's terms allow.

## Contributing to the code

Start with the [development guide](docs/guide/development.md).
