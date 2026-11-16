# Momentum Follow-up Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** (1) Make a trackball in scroll mode glide like the wheel flywheel: roll fast, stop, and the page keeps gliding, with no button press needed. (2) Let the shared Inertia settings also drive the trackpad, through one switch.

**Architecture:** Both changes sit on the finished Momentum feature (branch `momentum`). Change 1 adds a "ball went quiet" launch to the existing scroll-mode path (`Engine.scrollTick` already notices 0.06 s of silence and closes the gesture) and keeps the release-launch. Change 2 adds one shared setting and makes the existing resolver `AppConfig.momentum(for: .trackpad)` honour it, so every driver and page that already reads that resolver follows automatically.

**Tech Stack:** Swift 6 package (`RemapperCore` in Swift 5 mode, macOS 26), Swift Testing (`swift test --filter MomentumTests`), SwiftUI settings.

**Spec:** `docs/momentum.md` (design, "Settled after review", "What was built") plus the two decisions below, agreed with Paul on 2026-11-16 and binding:
- Ball glide: "In scroll mode the ball should do inertial scrolling just as if I were scrolling with the wheel." Launch when the ball stops (about 0.06 s with no movement) after a fast roll, at the ball's recent speed with the user's friction; rolling the ball again, clicking, or leaving scroll mode ends it; slow rolls never glide (the existing sensitivity slider decides); the toggle is renamed "Keep gliding when the ball stops"; releasing the button while the ball is still turning keeps working.
- Trackpad: one switch in the shared Inertia section, "Also use these on the trackpad". On: the trackpad's Inertia scrolling uses the shared Inertia values and its own card shows "Following the shared settings" with its own sliders hidden and a button "Use separate trackpad settings". Off: unchanged. Coast stays trackpad-only. Only Inertia gets the switch (not Smooth scrolling or scroll direction).

## Global Constraints
- macOS 26 only; native SwiftUI per `docs/design-system.md`; each control shows its real default; choosing the default stores nothing (store nil, as `editMomentum` does).
- Everything off by default; nothing runs while momentum is off; Perch's own events are never measured or re-glided (`ActionRunner.isOurs`).
- Hardware cannot be exercised by implementers: build, run unit tests, and put decisions in pure `RemapperCore` code with tests; hardware checks go in the hand-test checklist in `docs/momentum.md`.
- Australian English, no em dashes in user-facing text and comments.
- Commit locally on branch `momentum` in the worktree `/Users/paul.omalley/Developer/perch-momentum` with the trailer `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`; never push, merge, tag, bump versions, package or install. Never touch `/Users/paul.omalley/Developer/trackball-remapper`.
- Older builds drop unknown keys on re-save (project-wide, ruled earlier); the new key follows that.

## Review Focus
1. A hand that brakes the ball abruptly at speed may launch a short glide: touching the ball again (any new ball output in scroll mode) must cancel it at once, and a quiet-launched glide must never fight new ball scrolling (Task 1).
2. A slow or gentle roll, and a roll that stopped long before the quiet moment, never launch; boundary at the minimum speed (Task 1).
3. Scroll gesture phases: when the quiet launch takes over the open scroll gesture there is exactly one `ended`, and phases off sets none (Task 1).
4. Shared Inertia with no shared record, trackpad following on: the trackpad's scroll is off even if its own was on; Coast is untouched (Task 2).
5. Switching the follow switch off restores the trackpad's own Inertia values exactly (they were never overwritten), and the trackpad never inherits shared values while the switch is off (Task 2).

---

### Task 1: Ball glide when the ball goes quiet

**Files:**
- Modify: `Sources/RemapperCore/Momentum/ScrollGlideRules.swift` (a pure quiet-launch rule beside `launch`)
- Modify: `Sources/TrackballRemapper/Momentum/ScrollGlideDriver.swift` (quiet launch and cancel-on-ball-output)
- Modify: `Sources/TrackballRemapper/Momentum/MomentumService.swift` (one static hook + instance method, same style as `ballReleased`)
- Modify: `Sources/TrackballRemapper/Engine.swift` (`scrollTick`, the `else if scrollPhaseOpen, now - lastScrollOutput > 0.06` branch only)
- Modify: `Sources/TrackballRemapper/Settings/InertiaScrollSection.swift` (label and help for the scroll-mode toggle), `docs/momentum.md` (design and checklist text)
- Test: `Tests/RemapperCoreTests/MomentumTests.swift`

**Interfaces:**
- Consumes: `ScrollReleaseTracker.release(now:) -> ReleaseVelocity?`, `ScrollGlideRules.launch(_:momentum:appDisabled:)`, `ScrollGlideRules.minimumSpeed(sensitivity:)`, `ScrollGlideRules.maximumAge`, `ScrollGlideDriver.launch(vx:vy:phases:gestureOpen:tuning:stopOnClick:device:) -> Bool`, `ScrollGlideDriver.ballScrolled(horizontal:vertical:)`, `MomentumService.ballReleased(device:gestureOpen:phases:from:) -> Bool`.
- Produces: `MomentumService.ballQuiet(device: DeviceKind?, gestureOpen: Bool, phases: Bool, from engine: Engine) -> Bool` (true when a glide took over the open gesture; the Engine then must not end the gesture itself); `ScrollGlideRules.quietLaunch(_ v: ReleaseVelocity?, momentum: ScrollMomentum, appDisabled: Bool) -> (vx: Double, vy: Double)?`.

- [ ] **Step 1: Write failing tests** in `MomentumTests`: `quietLaunchesAFastRollAtItsRecentSpeed` (a `ReleaseVelocity` at 2,000 px/s with `age` 0.065 launches with the same vector; sensitivity 0.7), `quietLaunchRefusesASlowRoll` (speed just under `minimumSpeed(sensitivity:)` returns nil, just over launches), `quietLaunchRefusesAStaleRoll` (age 0.2 returns nil), `quietLaunchRespectsDisabledAndTheKeepGlidingSetting` (not enabled, `keepGlidingAfterBallRelease` false, `appDisabled` each return nil), and `quietLaunchRefusesAbsurdSpeed` (above `maximumSpeed`). Assert vector equality and nil.
- [ ] **Step 2:** `swift test --filter MomentumTests` expecting compile failure (`quietLaunch` undefined).
- [ ] **Step 3: Implement `ScrollGlideRules.quietLaunch`**: same gates as `launch` but the age limit is `quietMaximumAge = 0.12` (a named constant with a comment: the silence that closes the gesture is 0.06 s plus one 8 ms tick and slack; larger than `maximumAge` 0.08 because here the age is the silence itself). Reuse `launch`'s speed gates; do not duplicate the minimum-speed code.
- [ ] **Step 4:** run the filter; expect PASS.
- [ ] **Step 5: Wire the driver, service and engine.** `ScrollGlideDriver`: add `ballQuiet(device:gestureOpen:phases:) -> Bool` mirroring `ballReleased` but using `quietLaunch` (same tracker read, same debug log style with a "ball went quiet" wording, `PERCH_DEBUG_MOMENTUM`). Do NOT reset the tracker on a refusal in a way that breaks the next flick. In `ballScrolled(horizontal:vertical:)`, FIRST end an active glide (`endMotion()`) when the glide was launched by a quiet launch or release (any new ball output in scroll mode cancels it: "touching the ball stops it"), then feed the tracker; keep the existing guards (running, ballOn). `MomentumService`: add the static `ballQuiet` hook and instance method in the exact style of `ballReleased`. `Engine.scrollTick`: in the 0.06 s-quiet branch call `MomentumService.ballQuiet(device: activeDevice, gestureOpen: scrollPhaseOpen && scrollSettings.smoothPhases, phases: scrollSettings.smoothPhases, from: self)`; when it returns true set `scrollPhaseOpen = false` (the driver owns the gesture and ends it exactly once), else call `endScrollGesture()` as today. Nothing else in Engine changes; behaviour is identical when momentum scroll is off.
- [ ] **Step 6: Copy.** In `InertiaScrollSection`, rename the scroll-mode toggle to "Keep gliding when the ball stops" with help "In scroll mode, a fast roll that you stop keeps the page gliding. Roll the ball again to stop it." Update `docs/momentum.md` (Goal 3 text, the "What was built" line, and the trackball hand-test lines: scroll mode toggled and held, flick and stop, flick and brake with the hand, roll again to cancel).
- [ ] **Step 7:** `swift build` (no new warnings; baseline 24) and the full `swift test` (zero failures; a one-off `MacroRunObserverTests` flake is known). Commit.

### Task 2: Shared Inertia can also drive the trackpad

**Files:**
- Modify: `Sources/RemapperCore/DeviceSettings.swift` (`SharedWheelSettings`, `AppConfig.momentum(for:)`)
- Modify: `Sources/RemapperCore/Momentum/MomentumConfigSlice.swift` (`MomentumInputs` must include the flag so a change re-applies the drivers)
- Modify: `docs/schemas/settings/sharedWheel.json`, regenerate `Sources/RemapperCore/AutomationV2/Generated/SettingsTable.g.swift` and the Windows `.cs` with `python3 tools/gen_settings_tables.py` (then `--check` exits 0); extend `Sources/RemapperCore/AutomationV2/Modules/Settings/ConfigSettings.swift` only if the generic path needs it
- Modify: `Sources/RemapperCore/Momentum/MomentumEditing.swift` (a pure `followsShared`/edit helper if useful), `Sources/TrackballRemapper/Settings/InertiaScrollSection.swift` (the switch, only when `kind == nil`), `Sources/TrackballRemapper/Settings/TrackpadPage.swift` (the Inertia scrolling card's following state), `Sources/RemapperCore/SearchCatalog.swift` (keywords only), `docs/momentum.md`
- Test: `Tests/RemapperCoreTests/MomentumTests.swift`, existing settings-registry tests must stay green

**Interfaces:**
- Consumes: `AppConfig.momentum(for:)`, `SharedWheelSettings.momentum`, `MomentumSettings.scroll`, `MomentumSettings.disabledApps`, `MomentumInputs`, `MomentumPadRules.momentumWantsPad`.
- Produces: `SharedWheelSettings.momentumOnTrackpad: Bool?` (nil means off; callers store nil rather than false; init parameter last, `isEmpty` honours it); `AppConfig.momentum(for: .trackpad)` semantics: when `sharedWheel.momentumOnTrackpad == true`, the trackpad's `scroll` is the shared `scroll` (shared defaults if `sharedWheel.momentum` is nil), its `disabledApps` is the union of its own and the shared list (case-insensitive de-duplication through `MomentumAppList`), and its `cursor` is always its own; the stored trackpad record is never rewritten by following; settings key `sharedWheel.momentumOnTrackpad` (bool, default false, platforms `["mac"]`, tier safe, Australian English description).

- [ ] **Step 1: Write failing tests**: `followingMakesTheTrackpadUseTheSharedScroll` (shared scroll enabled with distinctive tuning and flag on: `momentum(for: .trackpad).scroll` equals the shared scroll even when the trackpad's own scroll is off or different), `followingKeepsCoastTheTrackpadsOwn` (cursor settings equal the trackpad's own), `notFollowingNeverInheritsShared` (flag nil or false: trackpad ignores shared, as before), `followingWithNoSharedRecordTurnsTrackpadScrollOff` (flag on, `sharedWheel.momentum == nil`, trackpad own scroll enabled: effective scroll disabled), `switchingFollowOffRestoresTheTrackpadsOwnValues` (own values unchanged after toggling the flag on then off), `followingUnionsTheOffLists` (case-insensitive), `momentumInputsChangeWhenTheFlagChanges`, `momentumWantsPadWhenFollowingAnEnabledSharedScroll`, `sharedWheelSettingsRoundTripWithTheFlag` (and `{}` decodes to the default; nil stored when false), and a settings-table test that the key exists with default false.
- [ ] **Step 2:** run the filter; expect compile failure.
- [ ] **Step 3: Implement** the field, the resolver change (one place: `momentum(for:)`; do not touch drivers), `MomentumInputs` (add `sharedOnTrackpad: Bool`), the descriptor and regeneration, `isEmpty`, tolerant decoding. Keep every existing mouse behaviour byte-for-byte.
- [ ] **Step 4:** run the filter and the full suite; expect PASS (settings-registry tests need the descriptor; `tools/gen_settings_tables.py --check` exit 0).
- [ ] **Step 5: UI.** `InertiaScrollSection` for `kind == nil` only: below the enable controls add a toggle "Also use these on the trackpad" (help: "The trackpad's Inertia scrolling then uses these settings. Coast stays separate. Turn it off to give the trackpad its own settings."), bound through a pure edit that stores nil when false. `TrackpadPage` Inertia scrolling card: when `config.sharedWheel.momentumOnTrackpad == true`, show "Following the shared settings" with a short line saying where they are set and a button "Use separate trackpad settings" (sets the flag to nil); hide the card's own enable/preset/sliders/stop-on-click while following; Coast's card is unchanged; the disabled-apps editor stays (its caption already says the list is shared with Coast; mention that shared apps are added too). Search: add "trackpad" to the `momentum.scroll` entry keywords.
- [ ] **Step 6:** update `docs/momentum.md` ("What was built", the new key, the hand-test lines: switch on, trackpad scroll follows shared glide settings, switch off restores own values, Coast independent). `swift build` (baseline 24 warnings) and the full `swift test` (zero failures). Commit.
