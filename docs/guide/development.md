# Development

[All docs](../README.md) · [Home](../../README.md)

## Requirements

- **Mac:** macOS 26 or later and a Swift 6 toolchain
- **Windows:** .NET 8 SDK (and Velopack's `vpk` to build an installer)
- **Stream Deck plugin:** Node and npm

## Build and test

```bash
swift test
scripts/build-app.sh
sh streamdeck/tools/package.sh

# from windows/
dotnet test tests/Perch.Core.Tests
dotnet build src/Perch.Windows -c Release
```

`Perch.app --args --selftest` fires every action for real and writes the results to the log folder. It doesn't touch your config, but it does open Calculator and nudge volume and brightness.

## Layout

| Path | Contents |
|:--|:--|
| `Sources/RemapperCore/` | Core logic, unit tested, no AppKit |
| `Sources/TrackballRemapper/` | The Mac app |
| `Sources/PerchCLI/` | The `perch` tool |
| `windows/` | Windows app, CLI, and tests |
| `streamdeck/`, `raycast/` | Integrations |
| `docs/` | Guides and design documents |
| `archive/` | Removed features |

## Releasing

`scripts/package.sh` builds the Mac `.dmg`, `.zip`, and checksum. `windows/tools/package.sh <version>` builds the Windows packages. See [updates](../updates.md) for what the in-app updater expects.

## Third-party assets

The repo includes ELECOM and Logitech artwork, ELECOM's catalogue, fonts, and keyboard sounds so a fresh clone builds the full app. They belong to their makers. Don't reuse them elsewhere.

The pictures in the guides are made with `Perch.exe --screenshots <folder>` on Windows, with `PERCH_REGISTRY_DIR` set to an empty folder so none of your own setup is in them.
