# Momentum: trackball-style inertia for cursor and scrolling (design, Mac)

Status: design, awaiting approval. Mac only. Windows follows later (the pure physics is written so it can be ported).

## Intent and why
Paul wants his trackpad to feel like a trackball, and wheels, trackballs and trackpad scrolling to keep gliding after a hard flick, then stop dead the moment he touches, clicks or spins again. The idea comes from Coast (github.com/seastwood/coast, MIT, Swift, about 400 lines of engine). Perch should absorb it as one native feature, tuned per device, and go further than Coast. Personal use; the repo stays private. Coast is MIT, so its logic may be ported; keep a credit line and a copy of its licence text in `docs/third-party/coast-LICENSE.txt`.

## Goals
1. **Cursor coast (trackpads).** Flick and lift: the pointer keeps gliding under friction. Any new finger contact stops it instantly. Re-flick must work at once. Release speed (not an average) sets the launch speed. Mice and trackballs never trigger it.
2. **Wheel flywheel (mouse wheels).** A fast spin keeps the page gliding; the glide length comes from how fast the wheel was spun. Any wheel tick, button press, or scroll in the other direction stops or reverses it at once. Replaces per-click `SmoothScroller` on mice that opt in; the old smooth scroll stays for mice that do not.
3. **Trackball scroll.** Perch's existing scroll mode (button held, ball scrolls): on release the page keeps gliding; ball movement or a click stops it.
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
- macOS 26 only, native SwiftUI/Liquid Glass per `docs/design-system.md`; each control shows its real default; choosing the default stores nothing.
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
