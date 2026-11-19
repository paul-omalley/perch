# Mouse Gesture Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give mice (the MX Master 4 Haptic Sense Panel and gesture button first) a hold-and-swipe gesture that behaves like Logi Options+: continuous, presets, a speed setting, tolerant of the small shift a click causes, with a haptic tick. The trackball gesture stays exactly as it is.

**Architecture:** The same `gesture` action kind gets an additive `style` field (`ball` is the default and today's behaviour; `mouse` is new). A pure, time-driven `GestureStepper` in RemapperCore replaces `GestureRecognizer` in the engine only for `mouse` style without the trail. Presets are a pure table. The picker shows a device-appropriate title and the editor shows a "Behaves like" choice. No new action kind, so the Windows contract changes only by optional fields.

**Tech Stack:** Swift 6 package (RemapperCore, TrackballRemapper), swift-testing/XCTest as the repo already uses, SwiftUI Material components.

**Spec:** This is a ruled design, not a separate spec. The decisions are the "Rulings" below; the evidence is Options+'s own data in `docs/research/mx-master-4-assets/mx_master_4_depot_2334eaeb/default_configurations.json` (control 195, `nestedCards`: `window_navigation`, `media_control`, `application_navigation`, `custom_gesture`, each with `gestureInfo` and `click`/`up`/`down`/`left`/`right`) and `docs/research/2026-11-19-mx-master-4-logi-options-plus.md` (lines 92, 106, 119). Paul's own panel in Options+ is a gesture button on Window navigation.

## Rulings (recorded; do not reopen)

- Same kind `gesture`, new optional `style`; no new action kind (a new kind would reopen the codec, schema, redaction, conformance and Windows tables that the ring needed).
- v1 presets: Window navigation, Media control, Application navigation, Custom. Pan and Zoom/Rotate are out (they need continuous scroll and pinch output).
- No "direction lock" field. After a swipe fires, the same direction repeats only after the repeat pause and another full threshold of movement; another direction can fire at once.
- The haptic tick follows the existing haptics gate (`ActionsRingHaptics.ticksAllowed`); there is no new switch.
- Old files must behave exactly as before: no `style` means `ball`.

## Global Constraints

- Australian English in every doc, comment and UI string (colour, behaviour, organise).
- No em dashes in docs or UI copy.
- Commits end with `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`. Commits are signed through the 1Password SSH agent: if one fails with an agent error, retry once; never bypass signing.
- `swift build && swift test` must pass before each commit. `waitReturnsOnChange` and `MacroRunObserverTests.aRestartEndsTheOldRunStoppedAndTheNewOneCompletes` are known flaky: rerun once before treating them as failures. SourceKit "No such module" is IDE noise.
- Material rules in `docs/material.md` apply to every UI change: one Tab stop per control, accessible names contain the visible words, never swap a view under keyboard focus, 4.5:1 text contrast and 3:1 for marks. Run `--material-a11y-check` (`PERCH_A11Y_ONLY=devices` is enough for the devices block) and report the result.
- Hardware safety: nothing in this plan sends anything new to a mouse. The haptic tick uses the existing play path and `HIDPPPolicy` unchanged.
- Windows is not built. Record every contract change in `docs/parity-audit.md` and the Windows follow-up list in `docs/mx-master-4.md`.
- Work in the `~/Developer/perch-mx4` worktree on branch `mx-master-4`. Do not push or merge.

## Review Focus

- A saved `gesture` row with no `style` decodes as `ball` and its threshold, freeze, trail and actions are unchanged; re-encoding it does not add noise that older builds reject.
- Motion during the settle window after the press (the click shift) never fires a swipe, never counts towards the peak, and never turns a tap into a cancel.
- Pressing and releasing a mouse-style gesture with only that small shift fires the tap (click) action exactly once, and no swipe.
- Rolling on in one direction fires repeatedly at the repeat pace, not once per count; reversing fires the other direction after a full threshold, not instantly on the first count.
- On a mouse with no haptics, or with haptics off, a swipe logs and fires with no haptic request; on an MX Master 4 with haptics on, each fired swipe ticks once.
- Editing any direction while a preset is chosen switches the preset to Custom and keeps the edit; choosing a preset fills all five actions and every one resolves to a real catalogue or shortcut action.

---

### Task 1: Core model, presets and the stepper (RemapperCore)

**Files:**
- Modify: `Sources/RemapperCore/Gestures.swift` (add `GestureStyle`; `GestureSpec.style`, `GestureSpec.mouseDefaults`; decode/encode)
- Create: `Sources/RemapperCore/GestureStepper.swift`, `Sources/RemapperCore/GesturePresets.swift`
- Test: `Tests/RemapperCoreTests/GestureTests.swift` (extend), create `GestureStepperTests.swift`, `GesturePresetsTests.swift`

**Interfaces:**
- Produces:
  - `public enum GestureStyle: String, Codable, CaseIterable, Sendable { case ball, mouse }`, with `public static func natural(isTrackball: Bool) -> GestureStyle` (`ball` for a trackball, else `mouse`).
  - On `GestureSpec`: `public var style: GestureStyle` (decode default `.ball`; encode only when `.mouse`, so ball rows stay byte-identical) and `public static func mouseDefaults(preset: GesturePreset = .windowNavigation) -> GestureSpec` (style `.mouse`, `threshold` 120, `freezePointer` true, `showFeedback` false, `actions` from the preset).
  - `public enum GesturePreset: String, Codable, CaseIterable, Sendable { case windowNavigation, media, applicationNavigation, custom }` with `public var title: String` and `public var actions: [String: ActionSpec]` (keys `tap`, `up`, `down`, `left`, `right`; empty for `.custom`), and `public static func matching(_ actions: [String: ActionSpec]) -> GesturePreset` (the preset whose table equals `actions`, else `.custom`).
  - `public struct GestureStepper: Sendable` with: `init(threshold: Double, settle: TimeInterval = 0.12, deadZone: Double = 25, repeatPauseX: TimeInterval = 0.4, repeatPauseY: TimeInterval = 0.3)`, `mutating func begin(at: TimeInterval)`, `mutating func move(dx: Double, dy: Double, at: TimeInterval) -> GestureDirection?` (returns a direction to run now, or nil), `func isTap(at: TimeInterval) -> Bool` (true when nothing fired and the peak after settle stayed under `0.75 * threshold`), and `var hasFired: Bool`.

- [ ] **Step 1: Write the failing tests.**
  - `GestureTests`: `oldGestureRowDecodesAsBall` (JSON without `style` gives `.ball`, `threshold` kept); `ballRowEncodesWithoutStyle` (encoded JSON has no `"style"` key); `mouseRowRoundTrips`; `naturalStyleFollowsTrackball`.
  - `GestureStepperTests`: `motionInsideSettleIsIgnored` (a 200 count move at t=0.05 after `begin(at: 0)` returns nil and `isTap` stays true); `smallWobbleIsATap` (moves of 20 counts after settle, then `isTap(at:)` true); `deadZoneAbsorbsDrift` (24 counts after settle returns nil, net still under the dead zone); `swipeFiresAtThreshold` (130 right at t=0.3 returns `.right`); `diagonalDoesNotFire` (100 right, 100 down returns nil); `sameDirectionRepeatsAtThePace` (right fires at 0.3, more movement at 0.5 returns nil, at 0.75 after another 130 returns `.right`); `verticalPausesShorter` (up repeats after 0.3 s, not 0.2 s); `reversalNeedsAFullThreshold` (after `.right`, 50 left returns nil, then another 90 returns `.left`); `tapIsFalseOnceFired`.
  - `GesturePresetsTests`: `everyPresetDirectionIsFilled` (window navigation, media and application navigation have all five keys; custom is empty); `editingAnActionBecomesCustom` (`matching` of a preset with one action replaced is `.custom`); `presetsMatchThemselves`.
- [ ] **Step 2: Run** `swift test --filter 'GestureTests|GestureStepperTests|GesturePresetsTests'`. Expected: FAIL (types not defined).
- [ ] **Step 3: Implement** the types above. Preset contents come from Options+'s `nestedCards` for control 195: read `window_navigation`, `media_control` and `application_navigation` in the depot JSON and map each of `click`, `up`, `down`, `left`, `right` to an existing action: a catalogue id from `ActionCatalog` where one exists (Mission Control, App Exposé, Launchpad, Play/Pause, volume, next and previous track, switch desktop left and right), otherwise a `shortcut` `ActionSpec` for the macOS default shortcut the Options+ macro stands for. Put the mapping in a comment table in `GesturePresets.swift` (Options+ card, direction, Perch action) so it can be reviewed. The stepper is pure: no clock reads, all times are arguments. Settle drops motion entirely (it is not added to net or peak). After a fire it restarts net movement from zero and remembers the direction and time, applying the repeat pause only to the same direction.
- [ ] **Step 4: Run** the same filter. Expected: PASS.
- [ ] **Step 5: Schema and docs.** In `docs/schemas/resources.schema.json` extend the gesture description (line 858) and its property list with `style` (`ball|mouse`, default `ball`) additively; mention it in `docs/cli-api-v2.md` only if that file lists gesture fields. Check `windows/src/Perch.Core` and `windows/src/Perch.Pointer.Core/AutomationV2/Modules/Devices/BindingCodec.cs` by reading: if a Windows gesture reader rejects unknown fields, say so in `docs/parity-audit.md` as a Windows follow-up (Windows must accept and keep `style`); do not edit Windows.
- [ ] **Step 6: Run** `swift build && swift test`. **Commit** `Gesture: mouse style, presets and stepper`.

---

### Task 2: Engine wiring and the haptic tick

**Files:**
- Modify: `Sources/TrackballRemapper/Engine.swift` (the `// MARK: Gestures` section, `beginGesture`, `gestureMoved`, `endGesture`)
- Test: `Tests/RemapperCoreTests/GestureWiringSourceTests.swift` (new, a source test in the style of `ActionsRingWiringSourceTests`); pure behaviour is already covered by Task 1.

**Interfaces:**
- Consumes: `GestureStyle`, `GestureStepper`, `GestureSpec.style` (Task 1); `ActionsRingHaptics.ticksAllowed(deviceHasHaptics:deviceReports:setting:)` and the way `AppDelegate` (around line 227-233) builds the allowed set and the play call the ring ticks use.
- Produces: no new public API. Log lines (exact words): `gesture started (mouse, threshold N, continuous)` and `gesture swipe up -> <kind> (continuous)` and `gesture ended: tap <kind>` / `gesture ended: no swipe`.

- [ ] **Step 1: Write the failing source tests** (they read `Engine.swift` via `#filePath`): `mouseStyleUsesTheStepper` (the gestures section mentions `GestureStepper` and `.mouse`); `ballStyleStillUsesTheRecognizer` (it still constructs `GestureRecognizer(threshold:` for the other style); `tickIsGatedByTheHapticsRule` (the swipe path calls the same gate the ring tick uses, no new direct play call); `motionStartsFromThePressTime` (`begin(at:` appears in `beginGesture`).
- [ ] **Step 2: Run** the new tests. Expected: FAIL.
- [ ] **Step 3: Implement.** In `beginGesture`, when `spec.style == .mouse && !spec.showFeedback`, create a `GestureStepper(threshold: spec.threshold)` and `begin(at: now)`; keep the ball path untouched. In `gestureMoved`, the mouse path feeds `stepper.move(dx:dy:at: now)` and, on a returned direction, runs that direction's action with the existing `fire` and plays one haptic tick through the existing ring-tick gate and play call (device taken from the control that is held). A mouse-style gesture that has `showFeedback` on keeps the trail and release behaviour (the existing recogniser) but the settle window still applies: drop motion until `settle` has passed. In `endGesture`, a mouse-style continuous gesture that never fired and whose `stepper.isTap` is true fires the tap action once; if it fired, nothing more runs. The pointer stays frozen exactly as `refreshPointerFreeze` does today.
- [ ] **Step 4: Run** `swift build && swift test`. Expected: PASS. Then `git diff --stat` to confirm only the files above changed.
- [ ] **Step 5: Commit** `Gesture: run mouse style continuously with a haptic tick`.

---

### Task 3: Picker, editor, docs and hand-check

**Files:**
- Modify: `Sources/TrackballRemapper/Settings/ButtonsPage.swift` (`ActionPicker` title for the gesture entry; `GestureEditor`, around line 676), `Sources/RemapperCore/ActionCatalog.swift` only if the title must come from a function (keep the catalogue id `gesture` and its current title for trackballs)
- Modify: `docs/mx-master-4.md` (add hand-check items 20 and 21; feature text), `docs/material.md` (the gesture editor), `docs/parity-audit.md` (Windows: `style` and the mouse gesture), `README.md` only if it lists gesture behaviour
- Test: `Tests/RemapperCoreTests/GestureWiringSourceTests.swift` (extend) and the accessibility probe for the devices block

**Interfaces:**
- Consumes: Task 1 types; `DeviceKind.isTrackball` (`Profiles.swift:105`); the trigger and device kind the Buttons page already has for the row.
- Produces: no new public API.

- [ ] **Step 1: Write the failing source tests:** `pickerTitlesTheGestureByDevice` (ButtonsPage.swift contains the title "Gesture (hold and swipe)…" and the unchanged "Gesture button (swipe the ball)…"); `editorOffersBehavesLike` (GestureEditor mentions `GestureStyle` and the label "Behaves like"); `choosingTheGestureOnAMouseStartsMouseDefaults` (the action binding that sets `row.actionID` to the gesture sets `row.gesture = .mouseDefaults()` when the device is not a trackball and the row had no gesture before).
- [ ] **Step 2: Run** them. Expected: FAIL.
- [ ] **Step 3: Implement.** (a) The picker shows "Gesture (hold and swipe)…" for a non-trackball device and keeps today's title for a trackball; the accessibility probe reads the same list, so update whatever it expects. (b) `GestureEditor` gets, at the top, "Behaves like" with two choices, "Mouse (hold and swipe, repeats)" and "Trackball (one swipe at a time)"; for `mouse` it shows a "Preset" menu (the four presets; picking one fills the five actions, editing any action flips it to Custom through `GesturePreset.matching`), the five direction rows as today, and a "Speed" slider (Slow to Fast) that stores `threshold` (Slow 200 counts, Fast 60 counts, default 120, step 10), plus the existing switches. The trackball choice shows exactly today's editor. Switching "Behaves like" keeps the actions. Do not swap a view under keyboard focus (state changes inside a stable container). (c) Docs: `docs/mx-master-4.md` gets two hand-check items: **20** "Mouse gesture on the panel: bind the Haptic Sense Panel to Gesture (hold and swipe) with Window navigation; a plain click fires only the click action, with the small shift of the click doing nothing; holding and moving left or right keeps switching desktops at a steady pace and stops when you stop; up and down fire Mission Control and App Exposé; each fire ticks the haptic motor, and none ticks with haptics off in Perch" and **21** "Mouse gesture feel: Speed Slow to Fast changes how far you move; Preset switches fill the five rows; editing a row flips to Custom; a trackball gesture elsewhere behaves as before". `docs/parity-audit.md` and the Windows follow-up list note that Windows must keep `style` and does not have the mouse gesture.
- [ ] **Step 4: Run** `swift build && swift test`, then `PERCH_A11Y_ONLY=devices` with `--material-a11y-check` as `docs/material.md` describes, and capture a snapshot of the editor in both styles with the existing `--material-snapshot-*` mechanism (report the paths).
- [ ] **Step 5: Commit** `Gesture: picker, editor, presets and docs`.
