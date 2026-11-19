# Momentum: trackball-style inertia for cursor and scrolling (design, Mac)

Status: built on branch momentum, unit-tested, NOT yet tried on hardware. Mac only. Windows follows later (the pure physics is written so it can be ported).

## Intent and why
Paul wants his trackpad to feel like a trackball, and wheels, trackballs and trackpad scrolling to keep gliding after a hard flick, then stop dead the moment he touches, clicks or spins again. The idea comes from Coast (github.com/seastwood/coast, MIT, Swift, about 400 lines of engine). Perch should absorb it as one native feature, tuned per device, and go further than Coast. Personal use; the repo stays private. Coast is MIT, so its logic may be ported; keep a credit line and a copy of its licence text in `docs/third-party/coast-LICENSE.txt`.

## Goals
1. **Cursor coast (trackpads).** Flick and lift: the pointer keeps gliding under friction. Any new finger contact stops it instantly. Re-flick must work at once. Release speed (not an average) sets the launch speed. Mice and trackballs never trigger it.
2. **Wheel flywheel (mouse wheels).** A fast spin keeps the page gliding; the glide length comes from how fast the wheel was spun. Any wheel tick, button press, or scroll in the other direction stops or reverses it at once. Replaces per-click `SmoothScroller` on mice that opt in; the old smooth scroll stays for mice that do not.
3. **Trackball scroll.** Perch's existing scroll mode (button held or toggled, ball scrolls) glides like the wheel's flywheel: stop a fast roll and the page keeps gliding, and letting go of the scroll button while the ball still rolls does the same; rolling the ball again, ball movement or a click stops it.
4. **Trackpad scroll.** Two-finger flicks coast with Paul's own friction, replacing macOS's fixed momentum; touch stops it.
5. **One engine, one feel.** A single physics module and one set of presets drive all four, so every device feels related.
6. **Settings and reach.** Per-device settings with presets; a Coast section on the Trackpad page; an Inertia section beside Smooth scroll on each mouse; config, sync, CLI/API v2 schema, search catalogue and Home demo all know about it.

## Beyond Coast (Paul asked to enhance it)
- Presets: Light ball, Heavy ball, Silky, Off (plus Custom).
- Friction model with two terms (viscous plus a small constant drag, so the tail stops cleanly instead of crawling) alongside Coast's plain per-frame multiplier. Exposed as "Glide" and "Weight" sliders, not raw numbers.
- Screen edges: coast slides along an edge or ends there (Coast's pinned-axis logic); option for a soft bounce.
- Stop options: stop on touch (always), optionally stop on click, on keypress.
- Per-app off list (reuse Perch's per-app scope machinery if present; otherwise a simple bundle id list).
- Live test strip in settings (like the Trackpad page's Test strip) showing launch speed and glide.
- Automatic handling of apps that capture the mouse (games, Moonlight): post relative deltas, as Coast does.
- Sleep/wake recovery for the trackpad reader and event tap, as Coast does.

## Non-goals
- Windows (later; keep the physics free of Apple types).
- Changing Perch's trackpad gesture recogniser (`TrackpadGestureRecognizer`) behaviour.
- A separate helper process to dodge Game Mode throttling (Coast does this). Add only if Paul reports stutter while gaming.
- Inertia for pointer motion on mice or trackballs (they have physical feel already).
- Touch-sensitive stopping on trackballs (hardware cannot report it).

## Anti-goals (would be a failure even if it works)
- Any stray glide from a mouse, or a glide that fights real input (cursor must obey a returning finger or hand instantly).
- Perch's own synthetic events (slow pointer, scroll mode, Smooth scroll output, Zoom and Draw) being measured as flicks or re-glided.
- A feature that is off the main thread's mercy: ticks must be paced by real elapsed time, not frame count.
- Trackpad pad reading running when nothing needs it (Perch already reads the pad only when wanted; keep that discipline).

## Constraints
- macOS 26 only, the Material 3 Expressive design system per `docs/design-system.md` (Perch's own SwiftUI components); each control shows its real default; choosing the default stores nothing.
- Uses the private MultitouchSupport framework already loaded by `MultitouchAPI` (dlopen, optional). If missing, trackpad coast and trackpad scroll turn off with a clear message; wheel flywheel still works.
- Perch's crash-loop guard for the pad (`startedButNotSettled`) must cover the new reader use.
- Bundle id, config folder and log folder names unchanged.
- Australian English, no em dashes in any user-facing text.
- Sync: new settings travel in the existing synced config; older Perch builds must ignore unknown keys without losing them (tolerant decoding, as other settings do).
- Defaults: everything off until Paul enables it; presets give sane starting values.

## Approaches considered
- **A. Drop Coast in as it is** (own tap, own pad reader, own settings file). Quick, but duplicates Perch's tap and reader, needs Perch's synthetic-event tagging taught to Coast, and cannot cover wheels or trackballs. Rejected.
- **B. One shared momentum engine inside Perch.** Pure physics in `RemapperCore`, four drivers in `TrackballRemapper`, reusing Perch's tap, `MultitouchMonitor` and `ActionRunner` tagging. **Chosen by Paul.**
- **C. B plus a separate helper process** to avoid Game Mode throttling. Deferred; revisit only on evidence.

## Design (decisions)
**Pure module (RemapperCore, tested, no clock, no screen):**
- `MomentumSettings` (Codable, tolerant, clamped): `enabled`, `preset`, `glide` (0 to 1), `weight` (0 to 1), `launchSensitivity`, `stopOnClick`, `edge` (slide | bounce), plus per-driver fields where needed.
- `ReleaseVelocityEstimator`: takes timestamped samples, returns release velocity from the final window, ignores stale or paused flicks, caps absurd speeds. Port of Coast's window logic, written against plain structs.
- `MomentumGlide`: given launch velocity and settings, `tick(dt)` returns the next displacement; frame-rate independent; carries sub-pixel remainders; ends below a minimum speed; `cancel()`. Handles 1D and 2D.
- Unit tests as Perch does for `SmoothScroller`: determinism across tick sizes, conservation, reversal, cancel, edge handling, estimator edge cases.

**Mac drivers (TrackballRemapper):**
1. `CursorCoastDriver`: listens to mouse moved/dragged in the existing tap (listen-only for measurement), uses `MultitouchMonitor` contact frames as the only launch authority, posts tagged `mouseMoved` events from a zero-suppression `CGEventSource` on a real-time thread, as Coast does. Tag with `ActionRunner.sourceTag` so Perch ignores its own moves.
2. `WheelFlywheelDriver`: sits where `smoothScrollIfWanted` sits in `Engine.swift`; same attribution rules (plain wheel, not continuous, no modifiers, not ours); derives spin speed from click spacing and fixed-point deltas, feeds `MomentumGlide`, posts pixel scroll events through the existing `postSmooth` path (phases still off by default).
3. `TrackballScrollDriver`: hooks Perch's scroll mode release; seeds the glide from the ball's last velocity.
4. `TrackpadScrollDriver`: reads continuous scroll events from the trackpad; swallows macOS's momentum-phase events when enabled and posts its own. **Spike first** (macOS and Chrome behave oddly with synthetic phases per existing notes); if phases prove unsafe, fall back to a velocity-only mode without phases, and report this to Paul.
- A `MomentumService` (like `TrackpadService`) owns lifecycle: starts only what is enabled, tears down on pause, sleep and wake; reads the pad only when cursor coast or trackpad scroll is on.

**Settings UI:** Trackpad page gets a "Coast" section (enable, preset, Glide, Weight, flick sensitivity, edge behaviour, stop options, test strip). Each mouse's page gets "Inertia scrolling" next to Smooth scroll with the same preset row and sliders; scroll mode on trackballs gets a "Keep gliding after release" toggle there. Search catalogue entries for every control. Home demo can show the preset glide.

**Config, sync, API:** add `momentum` to `DeviceSettings` (per device) and a shared wheel default (as `sharedWheel.smoothScroll`). Mirror in CLI/API v2 schema and the conformance and settings-registry tests so `perch` can read and set it. No new keychain items, no new permissions beyond what trackpad gestures and the event tap already need.

## Settled after review (calls made, flagged for Paul to check)
1. **Settings homes.** The trackpad is already a device in `DeviceSettings` (`trackpad` kind). Add one `momentum: MomentumSettings?` to `DeviceSettings`, holding sub-structs per driver: `cursor` (trackpad only), `scroll` (wheel flywheel, trackball scroll, trackpad scroll). The Trackpad page therefore has two sections: "Coast" (cursor) and "Inertia scrolling" (trackpad scroll). Mice get `scroll` only, with a shared-wheel default beside `sharedWheel.smoothScroll`. Presets apply per sub-struct.
2. **Flywheel baseline.** Slow and single notches behave exactly like today's Smooth scroll (distance per click, same feel), so ordinary scrolling on the MX Master does not change. Inertia only engages above a spin-speed threshold (a "Spin sensitivity" slider). Reversal: a tick against the direction of travel drops the glide and answers at once (same as `SmoothScroller`). `MomentumGlide` supports launch-then-decay and being fed new impulses while gliding.
3. **Wrong-device launches.** A launch needs fresh trackpad contact frames, the majority-vote "motion happened under contact" test (Coast's), and no mouse or trackball motion attributed in the last moment (reuse Engine's `activeDevice` and `lastDeviceActivity` attribution). Resting a palm on the pad while using a mouse therefore cannot launch. Velocity still comes from cursor events, as in Coast.
4. **Drags.** Cursor coast never launches while any mouse button is held, and a drag event ends a coast. Drag-lock and three-finger drag are left alone.
5. **Stop on keypress.** The existing tap already watches `keyDown`/`keyUp` (`EventTap.watchedTypes`), so this needs no new permission and stays in.

## Left to the builder
File and type names, exact friction constants and preset values (tune on Paul's hardware, start from Coast's defaults), tick rate, how the test strip is drawn, exact search and Home wording, test-fixture shapes, the per-app off list implementation, and the precise driver wiring inside `Engine.swift`.

## Verification
Pure tests for everything in the pure module; driver wiring covered by self-test hooks where Perch already has them (`SelfTest.swift`); hand tests on Paul's Mac: built-in trackpad flick and stop, re-flick, a mouse never coasting, MX Master wheel flywheel, a trackball scroll-mode glide, trackpad scroll in Safari, Chrome and a native app, sleep/wake, and a mouse-capture app. Nothing ships or commits until Paul says so.

## What was built
Everything below is on branch `momentum`, committed locally and unit-tested (full suite 1413 Swift Testing tests plus 21 XCTest cases, zero failures; `--selftest` not yet run). No part of it has been tried on real hardware, and every number below marked "untuned" is a starting guess. All of it is off until Paul switches it on.

### File map
Pure physics and rules (`Sources/RemapperCore/Momentum/`, tested, no clock, no screen):
- `MomentumSettings.swift`: the settings model, presets and sliders (Glide, Stop firmness, sensitivity).
- `MomentumGlide.swift`: the friction model (viscous plus constant drag), frame-rate independent, impulses while gliding.
- `MomentumEdgeRules.swift`: slide or bounce at screen edges.
- `ReleaseVelocityEstimator.swift`: release speed from the last window of samples (a port of Coast's logic).
- `CoastLaunchPolicy.swift` and `CoastDriverRules.swift`: when a cursor coast may launch, button reconciliation, contact freshness, the per-app off list, the watchdog rule, the event timestamp unit.
- `WheelFlywheel.swift` and `WheelFlywheelRules.swift`: the mouse wheel flywheel (wraps `SmoothScroller`) and which clicks it takes.
- `ScrollGlideRules.swift` and `ScrollGlideStepper.swift`: trackball scroll-mode launch rules (when the ball goes quiet in scroll mode, `quietLaunch`, and when the scroll button is let go, `launch`), the ball touch watch, and the phase bookkeeping for scroll glides.
- `TrackpadScrollRules.swift`: the two-finger scroll state machine (attribution, launch decision, native momentum dropping).
- `MomentumEditing.swift`: the one place the settings UI and the API read, change and store momentum (stores nothing at default).

Mac drivers (`Sources/TrackballRemapper/Momentum/`):
- `MomentumService.swift`: lifecycle (pause, sleep, wake, session, display change), the driver list, the pad contact feed.
- `CursorCoastDriver.swift`: trackpad cursor coast on a real-time thread.
- `WheelFlywheelDriver.swift`: mouse wheel flywheel, ticked at 120 Hz on the main run loop.
- `ScrollGlideDriver.swift`: the shared scroll glide emitter, used by the trackball and by the trackpad.
- `TrackpadScrollDriver.swift`: measures two-finger scrolls and swaps macOS's momentum for Perch's glide.
- Thin hooks in `Engine.swift`, `TrackpadService.swift`, `MultitouchMonitor.swift`, `AppDelegate.swift` (one attach line) and `SelfTest.swift` (smoke checks per driver).

Settings UI (`Sources/TrackballRemapper/Settings/`): `MomentumControls.swift` (preset menu, sliders, app list editor), `TrackpadPage.swift` (the Coast and Inertia scrolling cards), `InertiaScrollSection.swift` (per mouse and the shared Wheel & Scrolling page).

### Settings keys
- `device.momentum.cursor.*`: `enabled`, `preset`, `glide`, `firmness`, `sensitivity`, `edge`, `stopOnKey` (the trackpad only).
- `device.momentum.scroll.*`: `enabled`, `preset`, `glide`, `firmness`, `sensitivity`, `keepGlidingAfterBallRelease`, `stopOnClick`.
- `device.momentum.disabledApps`: bundle ids that never glide.
- `sharedWheel.momentum.scroll.*` and `sharedWheel.momentum.disabledApps`: the default for every mouse with a wheel (no shared cursor group).
- `sharedWheel.momentumOnTrackpad` (bool, default off, stored as absent when off): "Also use these on the trackpad". While on, the trackpad's Inertia scrolling is the shared one (see below).
- In the config file the three sliders sit under `tuning`; the CLI and API keys are flat. All are Mac only, tier `safe`. A device with no `momentum` record follows the shared default (mice) or is off (the trackpad, unless `sharedWheel.momentumOnTrackpad` is on).

### Pages
- Trackpad page: a **Coast** card (switch, preset, Glide, Stop firmness, Flick sensitivity, edge Slide or Bounce, Stop on key press, "Don't coast in these apps", a test strip with fingers and "Last coast") and an **Inertia scrolling** card (the two-finger scroll glide: switch, preset, the three sliders, Stop on click, the app list). While the shared switch is on, the card shows "Following the shared settings", where they are set and a "Use separate trackpad settings" button, and hides its own switch, preset, sliders and Stop on click; the app list stays.
- Each mouse with a wheel, and Wheel & Scrolling for the shared default: an **Inertia scrolling** section under Smooth scrolling, with the same preset row and sliders (the sensitivity reads "Spin sensitivity"), Stop on click, "Keep gliding when the ball stops" (trackballs and the shared page), the app list and a try area. The shared section alone also has the switch "Also use these on the trackpad".
- Search (Command-K): "coast" lands on the Coast card, "inertia" on the Inertia scrolling section.

### Shared Inertia on the trackpad (the 2026-11-16 follow-up)
- One switch, `sharedWheel.momentumOnTrackpad`, in the shared Inertia section only. `AppConfig.momentum(for: .trackpad)` is the one place the rule is applied, so every driver, the pad-wanted logic and the pages follow it without being touched: while the switch is on, the trackpad's `scroll` is the shared `scroll`, and its `disabledApps` is the trackpad's own list plus the shared one (case-insensitive, no duplicates). Coast (`cursor`) is always the trackpad's own.
- With the switch on and no shared Inertia record, the trackpad's Inertia scrolling is off (shared defaults), even if its own was on.
- The trackpad's stored record is never rewritten by following: its card edits `AppConfig.trackpadOwnMomentum`, and `editMomentum` for the trackpad starts from that record, not from what is shown. Turning the switch off restores the trackpad's own values exactly. `MomentumInputs` carries the flag, so flipping it re-applies the drivers.

### Flags
- `PERCH_DEBUG_MOMENTUM=1` (environment): logs every launch decision, release speed and age, brake reason, and "left to macOS (reason)" for trackpad scrolls, to `~/Library/Logs/TrackballRemapper/app.log`. Without it only lifecycle lines are logged.
- `perch.momentum.trackpadScrollPhases` (hidden UserDefaults bool, no UI, read at each launch): makes the trackpad scroll glide a phased gesture of its own. Set with `defaults write <Perch's bundle id> perch.momentum.trackpadScrollPhases -bool YES`, clear with `defaults delete`. Off by default (velocity only). Not a fair test yet: see the known issue under Known tuning items.

### What differs from the original design
- The preset **Off** is gone from the menu. The enable switch is the only off switch. A stored `off` (set through the API) shows as Custom.
- **Weight** is now **Stop firmness** (key `firmness`).
- Trackpad scroll launches only on the gesture's `ended`. If macOS momentum begins before the `ended` (momentum first), the gesture is left to macOS entirely, so a page never dies mid-flick.
- Inertia on a mouse also smooths that mouse's wheel: it replaces line scrolling on that mouse with smooth pixel scrolling (the flywheel wraps the smooth scroller, and works even if Smooth scrolling is off, with default smooth settings). A mouse that free-spins in hardware (an MX Master in free spin) is best left with Inertia off.
- A trackpad scroll is attributed to the pad from the pad's own contact feed (two or more fingers within 0.25 s and no mouse or ball report within 0.25 s), because Engine never attributes scrolls to the trackpad.
- A trackball scroll glide also launches when the ball goes quiet in scroll mode, not only when the scroll button is let go (the 2026-11-16 follow-up). The release-only design never glided in toggled scroll mode: by the time the toggle click arrived the roll was always stale (log: "ball release did not glide (0, -764 px/s, age 240 ms)"). The engine closes its scroll gesture after 0.06 s without output; just before, it asks the glide, which launches from the last 80 ms of output (age limit `quietMaximumAge` 0.12 s) and takes the gesture over. New scroll-mode output cancels a glide at once (ending its gesture before the engine begins a new one), and a launch empties the measurements, so the release that may follow cannot launch the same roll twice.
- A trackball scroll glide is cancelled by a fresh touch of the ball (a count after a 0.12 s quiet gap), not by the counts of a ball still spinning, otherwise every launch would die at once.
- No coast runs while slow-pointer mode is on, and turning it on brakes a glide. A missed button release cannot block launches (the system's button state is the authority).
- The Task 8 spike (a throwaway trackpad scroll prototype) was skipped. Trackpad scroll is velocity-only by default with the hidden phases switch, to be compared on hardware.
- Unknown keys are not preserved by older builds. The design asked that older Perch builds ignore new keys without losing them, but Perch has never preserved unknown keys for any setting (smooth scroll included), so a downgrade drops momentum settings like it drops any other newer setting. Fixing that would be a project-wide change.
- The Home demo was not extended for Momentum (the design said it could).
- A mouse that opts out of a non-default shared Inertia choice keeps an explicit all-default record so it does not silently follow the shared one again. A mouse's first momentum edit starts from the effective (shared) value.

## Hand-test checklist for Paul
Nothing has been tried on hardware. Before starting: run Perch with `PERCH_DEBUG_MOMENTUM=1` and watch `~/Library/Logs/TrackballRemapper/app.log` (menu, Open log folder). Each line is the action, then the expected result. "Tune:" names the constant to change if it feels wrong (all are in `Sources/RemapperCore/Momentum/` unless a driver is named).

### 0. First run
- [ ] Run `--selftest` (it fires real actions, so only Paul runs it): the `momentum`, `wheelFlywheel`, `scrollGlide` and `trackpadScroll` groups all pass, and Perch starts and stops cleanly with momentum on and off.
- [ ] Everything is off in a fresh profile: no glide anywhere, no trackpad lines in the log.

### 1. Trackpad cursor coast (Trackpad page, Coast on)
- [ ] Flick and lift: the pointer keeps gliding and stops on its own. Log: "coast launched".
- [ ] Land a finger mid-glide: it stops instantly. Re-flick straight away: it launches again.
- [ ] Hard flick versus gentle flick: harder travels further, a slow drag then lift does not coast. Tune: `CoastLaunchPolicy.slowestMinimumSpeed` 2400 and `fastestMinimumSpeed` 240 px/s (the Flick sensitivity slider moves between them), `maximumSpeed` 84000 px/s.
- [ ] A glide that dies at birth (log: "coast braked (real movement)" straight after "coast launched"): a trackpad straggler braked it. Fix is a short post-launch grace in `CursorCoastDriver`.
- [ ] Release speed feels right on fast decelerating flicks. Tune: `ReleaseVelocityEstimator` window 0.08 s (Coast uses 0.05 s); lower it if flicks read low.
- [ ] Presets: Light ball, Heavy ball, Silky feel distinct and sensible; moving any slider flips the menu to Custom. Tune: preset values in `MomentumSettings.swift`, glide time constants `MomentumGlide.shortestTimeConstant` 0.25 s and `longestTimeConstant` 2.5 s, `firmestDrag` 1000 px/s squared.
- [ ] Edges: Slide runs along a screen edge; Bounce sends it back at half speed. Tune: `MomentumEdgeRules.bounceRetention` 0.5. A glide crosses between two displays without a dead strip.
- [ ] Stop on key press on: a keypress stops a glide; off: it does not.
- [ ] A mouse, an ELECOM trackball or an MX Master moved hard never launches a coast. A palm resting on the pad while using one never launches.
- [ ] Dragging (click-drag on the pad, a mouse button held) never launches, and a drag ends a coast. Hold a posted click (drag-lock, three-finger drag), then flick: no launch (checks that `.combinedSessionState` counts posted presses).
- [ ] Slow-pointer mode: turn it on mid-glide and the glide stops; flick with it on and nothing launches.
- [ ] An app on "Don't coast in these apps" never coasts.
- [ ] A mouse-capturing app (a game or remote desktop such as Moonlight): the glide carries through as relative motion and the on-screen cursor stays put.
- [ ] Game Mode stutter while gaming: only then consider the helper process deferred in the design.

### 2. Wheel flywheel (Inertia scrolling on a mouse): MX Master, then a second mouse
- [ ] Slow and single clicks feel exactly like Smooth scrolling did. Slow scrolling is unchanged.
- [ ] A hard spin keeps the page gliding, and keeps building while the spin continues; the distance follows the spin speed. Tune: `WheelFlywheel.spinThresholdLeastSensitive` 30 and `spinThresholdMostSensitive` 5 clicks per second (the Spin sensitivity slider moves between them; default 0.7 is about 8.6), and `WheelFlywheel.sustainedClicks` 3.
- [ ] A sustained 12-click spin travels about 2.2 times plain smooth scroll (6 clicks about 1.4 times) in the unit tests. If that is too much: a smaller per-click distance for engaged clicks, or a higher `sustainedClicks`.
- [ ] Two quick clicks should not engage by accident (engagement is on a single click gap). Raise `sustainedClicks` if they do.
- [ ] A tick against the travel reverses at once and answers like Smooth scroll; the spin must build up again for the glide to return.
- [ ] A button press stops the glide, and does not when Stop on click is off.
- [ ] With Smooth scroll's phases on: no stuck gesture after a click-stop.
- [ ] A slow click straight after a glide: check it does not feel like a stray impulse.
- [ ] A second flywheel mouse used during the first's glide ends it (one wheel at a time).
- [ ] An MX Master in free spin: leave Inertia off for it (it already free-spins; the section's footer says so).
- [ ] A mouse with Inertia off scrolls exactly as before. The trackpad and a Magic Mouse are unaffected.
- [ ] "Don't glide in these apps": add the frontmost app, scroll there: no glide; remove it: the glide returns.
- [ ] Pausing Perch or sleeping stops a glide.

### 3. Trackball scroll-mode glide (IST Pro, "Keep gliding when the ball stops")
- [ ] Toggle mode (scroll mode toggled on, the button not held): flick the ball and take your hand off: the page keeps gliding and ends on its own. Log: "ball went quiet, glide launched at ... px/s" (or "ball went quiet, did not glide" with the speed and age). Try with Smooth scroll phases off and on.
- [ ] Toggle mode, flick and brake the ball with your hand: decide whether gliding at the speed it had just before you stopped it feels right. If braking should mean "stop", that is a new rule (a sharp drop in speed inside the 80 ms window refuses); note it. Tune: `ScrollGlideRules.quietMaximumAge` 0.12 s, `ScrollReleaseTracker.window` 0.08 s.
- [ ] Toggle mode, mid-glide roll the ball again: the glide stops at once and the ball scrolls normally, no jump or stutter, and in an app that uses phases (Safari, Maps) no stuck gesture. A slow roll that stops does not glide.
- [ ] Hold mode (button held): flick and stop the ball with the button still held: the page glides. Let go of the button while it glides: it carries on, and only one glide runs (one "glide launched" line, no "ball release did not glide" line after it).
- [ ] Hold mode: flick the ball in scroll mode, let go of the scroll button while the ball still rolls: the page keeps gliding and ends on its own. Try with Smooth scroll phases off and on. Log: "ball glide launched at ... px/s" (or "ball release did not glide" with the measured speed and age).
- [ ] Toggle mode: the click that turns scroll mode off must not brake the glide it launched. Tune: `ScrollGlideRules.buttonGrace` 0.2 s (raise it, or identify the toggle button).
- [ ] Release while the ball still spins, then touch it after it stops: the glide stops on that touch, not on the first residual counts. If residual counts after a hard flick leave gaps over 0.12 s, raise `BallTouchWatch.quietGap` (`ScrollGlideRules.swift`).
- [ ] After release the ball is back in pointer mode, so the cursor moves with the spin while the page glides; moving the pointer never cancels the page glide. Check that this feels right.
- [ ] Roll the ball again (re-entering scroll mode) mid-glide: the glide stops, no fighting, no extra `ended`.
- [ ] A slow drift on release does not glide; a stale flick (ball paused before release) does not. Tune: `ScrollGlideRules.maximumAge` 0.08 s, minimum speed 1500 to 150 px/s (`slowestMinimumSpeed`, `fastestMinimumSpeed`), maximum 84000 px/s (`maximumSpeed`, shared with the cursor and probably far too permissive for scrolling).
- [ ] A wheel tick, a real click (Stop on click on and off), pause and sleep all stop the glide. Turning the trackball's Inertia off mid-glide ends it.

### 4. Trackpad scroll (Inertia scrolling card), twice each: velocity only (default), then phased
Phased: `defaults write <bundle id> perch.momentum.trackpadScrollPhases -bool YES` (back with `-bool NO`). The phased pass is only meaningful once the phase-constant mismatch below is settled.
- [ ] Safari, a long article: a hard two-finger flick glides with Perch's feel, no double-scroll or jump at the hand-over. Log: "trackpad glide launched", then "dropped N native momentum events". A slow scroll then lift behaves exactly as stock (log: "left to macOS (too slow)"). Rubber-banding at top and bottom still works and the position after the glide matches what you saw.
- [ ] Chrome, an ordinary page, then **Threads** (infinite feed with JS scroll handlers) and **Google Photos** (virtualised grid): the same checks, the glide is not janky or ignored, and Photos does not lose its place.
- [ ] Finder, a long list view and an icon view: native momentum is gone during a glide, not doubled.
- [ ] A native app (Notes, TextEdit, Xcode with a long document): the same checks, plus horizontal scrolling (a wide Numbers sheet): the glide goes the way the fingers went on both axes.
- [ ] Rest a finger on the pad mid-glide: it stops at once (log: "pad glide braked (a finger landed)"). Start a new scroll mid-glide: no fight. A click mid-glide stops it with Stop on click on and not off. A mouse wheel tick stops it.
- [ ] Never-act cases, all exactly as before with no "trackpad glide launched" line: a Magic Mouse scroll, a plain mouse wheel, the trackball in scroll mode, flicking the pad within about 0.25 s of using a mouse (log: "not the trackpad"), an app on the trackpad's off list.
- [ ] Watch for "left to macOS (macOS momentum began before the gesture ended)". If common on Paul's Mac, revisit launching on a momentum-first gesture.
- [ ] Off means native: switch Inertia scrolling off and stock macOS momentum returns everywhere with no trackpad log lines; switch it off mid-glide and it stops.
- [ ] Pause Perch mid-glide: it stops and scrolling is native while paused. Sleep and wake, then flick: it works again after about 1.5 s.
- [ ] Dead pad reader, scroll-only: with only Inertia scrolling on (Coast off), sleep for a long while, wake, flick. If no "trackpad glide launched" appears even for hard flicks, scrolling must still be stock momentum. Note whether it recovers by itself (the watchdog only runs for cursor coast).
- [ ] Cursor coast and trackpad scroll both on: each works, and a landing finger brakes both (the shared contact feed).
- [ ] Zoom magnifier or cursor ring up (they own the wheel): a gesture then is never glided, by design.
- [ ] Launch speeds feel right. Tune: `TrackpadScrollRules.slowestMinimumSpeed` and `fastestMinimumSpeed` (currently the trackball's 1500 and 150 px/s), `maximumAge` 0.08 s, `contactWindow` 0.25 s, `mouseQuietPeriod` 0.25 s, `momentumGap` 0.3 s.

### 5. Settings pages (visual, Paul's eyes)
- [ ] Trackpad page, light and dark: the Coast and Inertia scrolling cards match the Fine tuning card's surface, text legible, captions readable.
- [ ] Narrow window (drag below 700 pt and at about 700): the cards stack under the pad; the Preset menu, the Slide or Bounce control and the finger dots do not clip or overlap.
- [ ] Wheel & Scrolling page and a mouse's page, light and dark: the Inertia scrolling section sits under Smooth scrolling, header row, switch, controls, app list and footer read well; the Preset and "Add app..." menus do not clip when narrow.
- [ ] Switch on: defaults show (Preset Custom, Glide 0.60, Stop firmness 0.50, sensitivity 0.70, Slide, stop toggles on). Switch off again and open the config file (Perch Settings, Configuration file): no `momentum` key and no empty `trackpad` device entry is left.
- [ ] Preset menu: Light ball, Heavy ball, Silky jump the sliders; nudging any slider flips to Custom; choosing Custom keeps the sliders. There is no Off entry.
- [ ] A trackball shows "Keep gliding when the ball stops"; a plain wheel mouse (MX Master) does not; the shared page does.
- [ ] Shared choice on, then one mouse switched off: it stays off, the others keep following, and its config has an explicit default `momentum`.
- [ ] The Coast test strip: dots and count follow the fingers; "Last coast: N px/s" grows with harder flicks; with Perch paused nothing launches.
- [ ] No pad present (or no MultitouchSupport): each card shows its one-line reason and no switch.
- [ ] Search (Command-K): "coast" opens the Trackpad page and lights the Coast card; "inertia" opens Wheel & Scrolling and lights the Inertia scrolling header (not Smooth scrolling).
- [ ] Smooth scrolling's sliders (Distance, Acceleration, Tag scrolls) still apply to the flywheel when Smooth is off; the two "Glide" sliders on one mouse page can confuse. Decide if a caption is wanted.
- [ ] `perch setting` reads and writes the `device.momentum.*` and `sharedWheel.momentum.*` keys; an API write of preset `off` is accepted and shows as Custom in the UI (decide whether to reject it).

### 5b. Shared Inertia on the trackpad (Wheel & Scrolling, then the Trackpad page)
- [ ] Wheel & Scrolling, Inertia scrolling on with a distinctive preset (Heavy ball, say): "Also use these on the trackpad" appears under the enable row, with its help line. Switch it on.
- [ ] Trackpad page: the Inertia scrolling card reads "Following the shared settings", says where they are set, offers "Use separate trackpad settings", and hides its own switch, preset, sliders and Stop on click. Coast's card is unchanged.
- [ ] A hard two-finger flick glides with the shared (Heavy ball) feel, even if the trackpad had its own Inertia off. Change the shared preset: the trackpad follows at once, with no relaunch.
- [ ] Switch the shared Inertia off with the trackpad following: trackpad scrolling is stock macOS (no glide). Switch it back on: it glides again.
- [ ] Add an app to the shared "Don't glide in these apps" list: the trackpad does not glide there either. Add a different app on the Trackpad page: it applies to the trackpad only (the caption mentions the shared apps are added too).
- [ ] "Use separate trackpad settings" (or the shared switch off): the card shows the trackpad's own switch and values exactly as before following. Open the config file: the trackpad's `momentum` record is unchanged by all of this, and `sharedWheel` has no `momentumOnTrackpad` key when off.
- [ ] Coast is independent: turn it on and off on the Trackpad page while following; the shared Inertia is unaffected, and Coast works as before.

### 6. Edge cases
- [ ] Unregistered mouse or Magic Mouse plus a palm lift: Perch only sees registered mice, so a Magic Mouse (or any unregistered USB or Bluetooth mouse) moving fast while a palm rests on the pad and lifts could launch a coast; only the 0.12 s freshness rule protects. Test with an unregistered mouse. Also check the watchdog does not restart the pad reader every 30 s while one drives the pointer.
- [ ] Sleep with the lid closed for a while, wake: no stray glide, and coast works on the first flick after about 1.5 s (`MomentumService.wakeSettle`). If not, the log shows a watchdog rebuild within seconds of using the pad.
- [ ] Switching display layout mid-glide brakes it.
- [ ] Tick rate and feel: 120 Hz everywhere (`frameInterval`); on a 60 Hz or ProMotion display, check smoothness and that `MomentumGlide.maxTick` 0.05 s does not visibly stall a glide after a busy moment.
- [ ] Quitting or pausing Perch mid-glide leaves no stuck scroll gesture and no hung real-time thread.
- [ ] CPU while idle with everything on: no timers or threads exist until a click or launch.

## Known tuning items
Every one is a starting guess, taken from Coast or invented, never tried on hardware. File and constant, current value, and what to watch for.
- **Wheel spin threshold** (`WheelFlywheel.spinThresholdLeastSensitive` 30 and `spinThresholdMostSensitive` 5 clicks per second; default 0.7 sensitivity is about 8.6) and **`sustainedClicks`** (3): engagement is on single click gaps, so two quick clicks may engage.
- **Sustained spins travel about 2.2 times plain smooth scroll** (6 clicks about 1.4 times): stacked impulses add as speeds and the constant drag makes the sum superadditive. Remedies: a per-click distance scale for engaged clicks, or a higher `sustainedClicks`.
- **Launch min and max speeds**: cursor `CoastLaunchPolicy.slowestMinimumSpeed` 2400, `fastestMinimumSpeed` 240, `maximumSpeed` 84000 px/s (the 84000 cap is very permissive and over-cap launches are vetoed rather than clamped); trackball and trackpad scroll `ScrollGlideRules` and `TrackpadScrollRules` 1500 to 150 px/s with the same 84000 cap, which is a cursor-sized ceiling reused for scrolling.
- **Coast window** `ReleaseVelocityEstimator` 0.08 s versus Coast's 0.05 s: may read lower on fast decelerating flicks. Related: `CoastLaunchPolicy.maximumAge` 0.12 s, `mouseQuietPeriod` 0.25 s, `captureMinDeltaSpeed` 120 px/s, `capturePositionRatio` 0.25.
- **`BallTouchWatch.quietGap`** 0.12 s (trackball fresh-touch cancel).
- **`ScrollGlideRules.buttonGrace`** 0.2 s (toggle-mode turn-off click versus the launch), `maximumAge` 0.08 s.
- **Glide feel**: `MomentumGlide.shortestTimeConstant` 0.25 s, `longestTimeConstant` 2.5 s (time constant 0.25 times 10 to the glide, about 1 s at the 0.6 default), `firmestDrag` 1000 px/s squared, `minimumSpeed` 8 px/s, `maxTick` 0.05 s, `maxSpeed` 100000 px/s; `MomentumEdgeRules.bounceRetention` 0.5; the preset values in `MomentumSettings.swift` (Light ball 0.4 / 0.6 / 0.7, Heavy ball 0.75 / 0.35 / 0.6, Silky 0.95 / 0.1 / 0.8 for glide / firmness / sensitivity).
- **Scroll speed ceiling** 84,000 px/s (shared constant, see above): probably wants a much lower scroll-specific cap.
- **Trackpad scroll** `TrackpadScrollRules`: `contactWindow` 0.25 s, `mouseQuietPeriod` 0.25 s, `maximumAge` 0.08 s, `momentumGap` 0.3 s, minimum speeds borrowed from the trackball.
- **Driver timing**: launch retry 10 ms for 0.15 s after a lift (`CursorCoastDriver`), watchdog 2 s, silent after 1 s, at most every 30 s (`CoastWatchdog`), `MomentumService.wakeSettle` 1.5 s.
- **Known issue, phase constants**: Perch's existing smooth scroll writes `NSEvent.Phase` raw values (began 1, changed 4, ended 8) into `kCGScrollWheelEventScrollPhase`, which is a `CGScrollPhase` field (began 1, changed 2, ended 4, cancelled 8). In CoreGraphics terms those post began, ended, ended, cancelled. That predates momentum and was left alone, but it means the hidden `perch.momentum.trackpadScrollPhases` experiment (and any phased wheel or trackball glide) is not a fair test until it is settled.
- **Other deferred items**: a ball glide replacing a running pad glide can brake on the pad's next native momentum (needs ball and pad used within about 1 s); a Magic Mouse is invisible to attribution (see the checklist); the SettingsTable still lets an API write set preset `off`; the glide's real-time thread, timers and posted events use `ActionRunner.sourceTag` so Perch never measures its own output.
