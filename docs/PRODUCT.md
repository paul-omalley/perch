# Perch: what it is for

This is the short brief for anyone (person or AI agent) about to change Perch. The README is the full record of every feature; this page says what the app is trying to be, so new work fits.

## The one-line version

Perch is one app, on Mac (menu bar) and Windows (tray), that replaces the vendor software for Paul's mice, keyboards and trackpad and gives a presenter the screen tools they need, all scriptable.

## Who it's for

Paul, first. He runs enablement and training sessions, records tutorial videos and presents a lot, on a Mac and a Windows PC, with ELECOM trackballs (HUGE, IST Pro), Logitech devices (MX Master 4, MX Master 3S, Spotlight 2), VIA, Vial and RMK keyboards (Keyball61, Ergohaven Velvet, Keychron), a QK Alice, a Stream Deck and an Elgato Wave XLR. Every feature exists because one of those needed it. It is not built for a general audience; ad-hoc signing and the fixed bundle id follow from that.

## What it does (the three hubs)

- **Presenting:** hold-to-activate effects (spotlight dim, magnifier, cursor ring), Find my pointer, Zoom and Draw with a break timer, Keystrokes, Keep Awake, Hide Desktop, Focus Dim, Mirror, Teleprompter, Talk Timer, Scenes, Always On Top and Workspaces.
- **Shared settings:** profiles per device and per app, gestures, macros, Momentum, the Hyper key, audio devices, Desk KVM, appearance, Backup & Sync.
- **Your devices:** each mouse, keyboard and trackpad with its own pages (buttons, DPI, haptics, keys, firmware read-out, health, history).

Everything can also be driven from outside: the `perch` command-line tool and local automation API v2, `perch://` links, Apple Shortcuts, Power Automate Desktop, the Stream Deck plugin and the Raycast extension.

## What good looks like

- **It replaces the vendor app completely** for a device it supports, so ELECOM Mouse Assistant and Logi Options+ can stay closed.
- **Mac and Windows match.** Same config file, same sync items, same commands and JSON. A feature on one side is either on the other or listed as a gap (`docs/parity-audit.md`).
- **Nothing surprising happens to real hardware or real data.** Writes to a device are read back and verified; keyboards from sync or a restore wait for Apply; firmware is never flashed by Perch.
- **Honest about what's verified.** Each feature says what is unit tested, self-tested and still "not yet tried by hand".
- **Undo over "are you sure?"** wherever the change can really be put back.

## Not goals

- Being a general-purpose product for other people, or the App Store.
- Flashing firmware, or writing keyboard keys and keyboard macros through the automation API.
- Copying code from GPL projects (Absorb, Entropy): ideas only.
- Cloud services. Sync is Paul's own WebDAV folder; everything else is local.

## Fixed rules

- The bundle id `com.paulomalley.TrackballRemapper` never changes: macOS ties Accessibility, Input Monitoring and Screen Recording to it. Internal names that say TrackballRemapper stay for the same reason.
- Secrets (sync password, backup passphrase, automation token) are kept in the system's secure store (the Keychain on the Mac) and are never returned by the API or written to logs.
- Before calling a change done, follow `.claude/skills/verify/SKILL.md`.

## Where to read more

- Architecture and where code lives: `docs/DESIGN.md`.
- Every feature and its state: `README.md` (Mac) and `windows/README.md`.
- The look: `docs/design-system.md` (Mac, Material 3 Expressive), `docs/design-system-classic.md` (Windows), `docs/home-design.md`.
