# Perch: how it is built

The map for anyone (person or AI agent) changing Perch. It says where things live and which rules hold everywhere; the docs it links have the detail. What Perch is for is in `docs/PRODUCT.md`.

## Two apps, one contract

| | Mac | Windows |
|:--|:--|:--|
| App | `Sources/TrackballRemapper/` (SwiftUI and AppKit, menu bar) | `windows/src/Perch.Windows/` (WPF with a WinForms tray icon) |
| Pure logic, tested anywhere | `Sources/RemapperCore/` (no AppKit or IOKit) | `windows/src/*.Core/` projects (pure C#) |
| Command-line tool | `Sources/PerchCLI/` (`perch`) | `windows/src/Perch.Cli/` |
| Tests | `Tests/RemapperCoreTests/` (`swift test`) | `windows/tests/` (`dotnet test`) |
| Build | `scripts/build-app.sh` | `dotnet build windows/src/Perch.Windows -c Release` |

They share, and must keep sharing:

- **`config.json`**: one model on both sides (`Config.swift` and `Perch.Core`). Windows tests round-trip a real Mac config. Add a field on both sides, or make sure the other side keeps it untouched.
- **Sync and backup items** (`global/...`, `device/...`, `profile/...`): the same item names and JSON on both, merged item by item (README, "Backup & Sync").
- **Automation API v2 and the `perch` tool**: the same commands, JSON and exit codes on both. The contract is `docs/cli-api-v2.md`; coverage is `docs/cli-coverage.md`.
- **The action catalogue**: `ActionCatalog.swift` is the source; `windows/tools/gen_catalog.py` generates the Windows copy. Change the Swift file, then regenerate.

## The Mac app's main parts

- **Input:** `HIDInput.swift` (non-seizing HID reader), `EventTap.swift` (active event tap), device protocols under `ELECOM/`, `Logitech/` (HID++) and `Keyboard/` (VIA, Vial, RMK, Keychron).
- **Decisions:** `Engine.swift` runs the activation gate, effects, pointer modes and tap decisions; bindings resolve through per-device and per-app profiles (`Profiles.swift` in RemapperCore).
- **Output:** `ActionRunner.swift`, `MacroPlayer.swift`, `SystemActions.swift`, and the overlays in `Overlay/`, `Presenting/`, `PointerTools/`, `ZoomTools/`, `Teleprompter/`.
- **Settings window:** `Settings/` (shell and pages) on the Material kit in `Material/`.
- **Services:** `Sync/`, `Automation/`, `Audio/`, `HealthService.swift`, `ConfigHistory.swift`.

The README's "Layout" section has the file-by-file list.

## Rules that hold everywhere

- **Keep logic out of the UI.** Anything that can be decided without AppKit, IOKit or Win32 goes in RemapperCore or a `.Core` project with tests. The app layers read input, call the core and draw.
- **Hardware writes are verified.** Read back after writing to a device, write only to the device that changed, and keep a list of everything Perch may send to a device (for example the MX Master 4's in `docs/mx-master-4.md`).
- **Every movement can be interrupted; undo beats confirmation.** See `docs/design-system.md`.
- **The API has permission tiers.** Destructive commands need `--yes` and can never run from a `perch://` link. Secrets are never returned.
- **Test and demo runs never touch real data.** Any `PERCH_*` setting or `--config-file` keeps sync off unless the run has its own `PERCH_REGISTRY_DIR`.
- **Two agents work here.** Claude Code and Gemini (through Antigravity) both commit to this repo. Check `git status` before starting, stage only your own files, and read the other's recent commits before changing the same area.

## Design references

| Area | Doc |
|:--|:--|
| Visual system (Mac) | `docs/design-system.md`, `docs/material.md`, `docs/home-design.md` |
| Visual system (Windows) | `docs/design-system-classic.md`, `windows/docs/FEATURE-GUIDE.md` |
| Mac and Windows gaps | `docs/parity-audit.md` |
| Automation | `docs/perch-automation.md`, `docs/cli.md`, `docs/cli-api-v2.md` |
| Devices | `docs/mx-master-4.md`, `docs/vial.md`, `docs/rmk-actions.md`, `docs/hyper-key.md` |
| Features | `docs/scenes.md`, `docs/talk-timer.md`, `docs/desk-kvm.md`, `docs/cheat-sheet.md`, `docs/teleprompter.md`, `docs/momentum.md`, `docs/audio.md`, `docs/workspaces.md` |
| Specs and plans | `docs/superpowers/` |

## Checking a change

Follow `.claude/skills/verify/SKILL.md`: build and test both sides as needed, leave Paul's real setup alone, and review the diff before it merges.
