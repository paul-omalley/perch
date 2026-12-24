# Talk Timer & Haptic Pacing Coach

Talk Timer is a countdown timer designed for live talks, demos and workshops on both Windows and macOS. It pairs a private, screen-share-excluded floating pill with silent haptic pacing cues on compatible Logitech devices (Spotlight 2 and MX Master 4).

## Features

- **Quick presets and flexible duration**: choose a default length from `1` to `240` minutes (default `30`), or start immediately from presets (`5`, `10`, `15`, `20`, `30`, `45`, `60` minutes).
- **Haptic pacing cues**:
  - **Halfway cue** (default: Knock knock, waveform `12`).
  - **Warning minutes** (default: `5, 2, 1`, Timer beeps, waveform `18`). Thresholds greater than or equal to the talk length are skipped.
  - **Time's up cue** (default: Rattle, waveform `11`).
  - **Overtime repeat** (default: `0` = off, configurable `1` to `30` minutes) to nudge you periodically after zero.
  - Choose a target device (**All haptic devices**, **Spotlight 2**, **MX Master 4**, or **Off**). Use the **Test** button beside each pattern to preview it directly on hardware.
  - If no compatible haptic Logitech device is connected, the timer pill and on-screen cues continue working normally.
- **Screen-share-excluded floating pill**:
  - Stays above other windows without stealing focus (`WS_EX_NOACTIVATE` on Windows; non-activating `NSPanel` on macOS).
  - Hidden from screen shares and recordings by default (`WDA_EXCLUDEFROMCAPTURE` on Windows 10 build `19041`+; `sharingType = .none` on macOS).
  - Colour-coded urgency states: normal, halfway, warning, critical (last minute for talks over 2 minutes), and overtime.
  - Drag anywhere on the pill to reposition it, or pick a default corner or centre and adjust opacity (`40%` to `100%`).
  - Compact inline controls: Pause/Resume, `+1m`, and Stop.
  - When the pill is hidden, pacing cues briefly flash on screen instead.
- **Opt-in Teleprompter sync**: off by default. When enabled, starting, pausing or resuming the Teleprompter also starts, pauses or resumes Talk Timer, and vice versa. Only your own pause or hide pauses the timer: a script reaching its end, pausing Perch or the computer sleeping leaves it counting.
- **Home, tray and menu bar integration**:
  - Home quick action tile (`talk-timer`) shows live remaining, paused or overtime status.
  - Tray panel (Windows) and menu bar panel (macOS) include a **Talk Timer** drill-in subpage under Presenting with quick start presets and live controls.
  - Searchable from the command palette (`talk-timer.duration`, `talk-timer.haptics`, `talk-timer.capture`, `talk-timer.teleprompter`).

## Sync

Settings sync across Windows and macOS as `global/talkTimer`. Unknown fields added by newer versions are preserved on save.

## CLI and API v2

All six `talk-timer` commands are `safe` (allowed over `perch://` links and the local HTTP API):

- `perch talk-timer start [--minutes <1..240>]`
- `perch talk-timer stop`
- `perch talk-timer pause`
- `perch talk-timer resume`
- `perch talk-timer toggle [--minutes <1..240>]`
- `perch talk-timer adjust --minutes <-60..60>` (non-zero; subtracting floors at 1 minute left, and adding during overtime starts a fresh countdown)

Automation state (`GET /v2/state`) includes an optional `talkTimer` object reporting `phase`, `remainingSeconds`, `overtimeSeconds`, `totalSeconds`, `progress`, `urgency`, `clockText`, and `displayText`.
