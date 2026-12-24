---
name: verify
description: Check a Perch change end to end before calling it done, committing it, merging it or packaging a release. Use after any code change in this repo, Mac or Windows.
---

# Verify a Perch change

Perch runs on Paul's own Mac and PC and talks to his real mice, keyboards, Keychain and sync server, so "the tests pass" is only part of done. Work through the parts that apply to what you changed, then report.

## 0. Before you start

- Another agent (Gemini, through Antigravity) also works in this repo. Run `git status` and `git log -5` first. Don't revert, reformat or commit changes you didn't make, and stage only your own files.

## 1. Build and test

- **Mac:** `swift test` must pass, and `scripts/build-app.sh` must build. No new warnings in the files you touched.
- **Windows** (any OS with the .NET 8 SDK, run from `windows/`): `dotnet test` for each project under `tests/` that your change touches (at least `tests/Perch.Core.Tests`), and `dotnet build src/Perch.Windows -c Release` as the compile check. The Windows layer itself only runs on a real PC; say so rather than claim it works.
- If a test fails, fix the cause. Never skip, disable or loosen a test to get green.

## 2. Leave Paul's setup alone

- Never launch the installed Perch with arguments to probe it: it starts a second copy. The self-test (`--selftest`) fires real clicks, keys, volume and brightness, so run it only when Paul asks.
- Any test or demo run gets its own scratch data: `PERCH_REGISTRY_DIR` (and `--config-file`) on scratch paths, so sync stays off and nothing touches his settings or server. Set `PERCH_KEYCHAIN_SUFFIX` too, so his real Keychain items are never read or written.
- Quit the installed Perch first if a test copy shares its event tap or window title.
- Write hardware settings only to the device that changed. Never flash firmware; that's Paul's call.

## 3. Permission prompts

- Before anything that could raise a Keychain, TCC (Accessibility, Input Monitoring, Screen Recording) or Automation prompt, start an auto-deny watcher: poll System Events for a SecurityAgent window about every 0.5 s, click Deny, then stop the test. If a prompt slips through, tell Paul.
- Repeat a permission experiment more than once under the same conditions before trusting the result.

## 4. Fixed rules

- The bundle id `com.paulomalley.TrackballRemapper` never changes.
- Never print the Alice keyboard's macro M4.
- Absorb is GPL-3.0 and Entropy is GPL too: ideas only, no code.

## 5. Releases

- Don't package builds back to back: ad-hoc signed builds re-prompt for permissions each time, so batch fixes.
- Only when Paul asks for a release: bump `Resources/Info.plist`, `swift test`, commit only those files, `scripts/package.sh`, push, then `gh release create`. The full flow, including the Drive copy and `scripts/install.sh`, is in the vault note "Perch - Build and Design Guide".

## 6. Review before it merges

The repo has no automated checks, and two agents commit here, so a second look is the only gate.

- Before a pull request merges, or before pushing straight to `main`, run `/code-review` on the diff and fix each real finding (or say in the pull request why it stands).
- Do the same for a branch Gemini wrote before you build on it or merge it.
- Read `docs/PRODUCT.md` and `docs/DESIGN.md` first if the change adds a feature or touches the shared contract (config, sync items, the automation API, the action catalogue).
- Merging is Paul's call: don't merge unless he asks.

## 7. Report

Say in a few lines: what you ran and on which platform, what passed, and what still needs Paul's hands on real hardware (e.g. "not tried on the real Velvet" or "Windows layer not run on a PC"). Add anything not yet tried by hand to the feature's doc, in the same "Not yet tried by hand" style the README uses.
