# Teleprompter (design, Mac only)

Status: approved by Paul 2026-12-08; built and merged into main (not yet released or versioned). A new module in Perch, in the Presenting hub next to Zoom and Draw.

## Intent
Paul presents often (Datadog enablement sessions, screen-share calls, recorded videos). His current app (Joe Allen's Teleprompter 3.93) has a lot of hidden features and none of the ones he wants most. He wants one script window that is always on top, can be see-through, does not appear in screen share, can scroll by itself at a set pace, can follow his voice, and can be paused instantly when someone asks a question. Scripts should come from wherever they already live (pasted text, Markdown notes with properties, Word files, speaker notes in decks) without manual tidying.

## Goals
- A floating script window: always on top (over full-screen apps and every Space), adjustable opacity, resizable, snappable under the camera, optional click-through, mirror mode, font, line spacing and margins, a reading-guide band, progress and time remaining.
- Excluded from screen share and recordings where macOS allows it, with an in-app test that reports whether it actually worked (see Spike 1).
- Three scroll modes: Manual (wheel, keys, clicker), Pace (fixed speed or a words-per-minute rate, with a live speed adjust), Voice (follows what Paul says, using WhisperKit on device).
- One-key pause and resume for all modes, as a global hotkey, a button action for the Spotlight 2 clicker and Stream Deck, and a button on the window.
- Import: paste, plain text, Markdown, Word (.docx), RTF, OpenDocument (.odt), PDF (text layer), PowerPoint speaker notes (.pptx), and the speaker notes in Paul's HTML decks (session-deck output).
- Auto-clean of non-spoken material (below), with a "what was removed" view so nothing disappears silently.

## Non-goals
- Windows (later, the way Perch's other features were ported).
- A script editor beyond light edits (the source notes stay the master copy).
- Cloud speech, accounts, or anything that sends audio off the Mac.
- Apple Pages files and scanned PDFs (no text layer, no OCR).
- WhisperKit's paid Argmax Pro features (speaker labels, custom vocabulary).

## Anti-goals (a failure even if it technically works)
- Voice mode that jumps around, races ahead, or scrolls back while Paul is speaking.
- Auto-scroll that continues during Q&A because pause was hard to reach.
- Cleaning that deletes real script text.
- A microphone or speech prompt appearing for someone who only wants manual or pace scrolling.

## Constraints
- macOS 26 only, Swift 5 language mode, AppKit/SwiftUI as the rest of Perch. Pure logic (script model, cleaner, importers' text extraction, pace maths, voice aligner, settings) goes in `RemapperCore` with tests; windows and services in `Sources/TrackballRemapper/Teleprompter/`. Follow `docs/zoomit.md` and `docs/workspaces.md` for the pattern (settings item, hub tile, page, automation commands, button actions, tests).
- The bundle id and config folder names do not change. Perch is ad-hoc signed, so privacy grants may be re-asked after an update. Mitigation: ask for the microphone only when Voice mode is first started, never at launch.
- Australian English in all UI text, no em dashes.
- Adding WhisperKit is a new Swift package dependency (`argmaxinc/WhisperKit`, MIT). Models are downloaded on first use of Voice mode, by Paul's explicit click, into Application Support, never bundled.
- Secrets and script text are never written to logs.

## Approaches considered
1. **Module inside Perch (chosen).** Reuses overlay windows, global hotkeys, the Presenting hub, automation and the clicker. Cost: microphone permission may be re-asked after updates.
2. Separate small app. Own permissions, but no shared hotkeys, clicker or settings. Rejected by Paul.
3. Browser or HTML tool. Cannot stay on top or hide from capture. Rejected.

**Voice engine:** WhisperKit is the default (Paul's call: Apple's speech engine is weaker). Put it behind a small protocol (`SpeechFollower`) so Apple's on-device engine can be added as a fallback later. Not built now.

## Spike 1: capture exclusion (do first, before the window is polished)
Perch has no `sharingType` use today. The magnifier does not hide itself that way, so Paul's "we already do that" does not carry over. I believe macOS 15 and later ignore `NSWindow.sharingType = .none` for apps that capture with ScreenCaptureKit (Zoom, Meet, Teams, QuickTime). Unverified on macOS 27.
- Build a tiny test panel, set `sharingType = .none`, then capture the screen with ScreenCaptureKit (as `ScreenSnapshot.swift` does) and with `screencapture`, and check whether the panel's pixels appear. Also try excluding it through an `SCContentFilter` (not possible from our side for other apps' captures) to document what is and is not controllable.
- Outcome decides the feature. If it works, ship it as a toggle. If it does not, the toggle stays but the page says so plainly, and the fallback is a "Test capture" button plus guidance to keep the teleprompter on a display that is not being shared (a second screen or a notch-area placement). The in-app "Test capture" button ships in both cases.

## Design

### Script model (pure, tested)
`Script { id, title, source (how it was imported), raw, blocks }`. `blocks` are the cleaned, ordered pieces: `heading(level, text)`, `spoken(text)`, `direction(text)` (stage directions, shown dimmed, skipped by Voice mode and by WPM timing). Word counts and a time estimate come from the spoken blocks. Scripts are stored one file each in `~/Library/Application Support/TrackballRemapper/Teleprompter/` (not synced, can be large). A script library list on the page (open, rename, delete, recent).

### Auto-clean (pure, tested, each rule can be switched off)
- YAML front matter (`---` block at the top) removed. Optionally the `title` property becomes the script title.
- Obsidian comments `%%...%%`, HTML comments, `<!-- -->`.
- Callouts (`> [!note]`) and code or Dataview/Tasks blocks removed; a callout titled "Script" or "Say" is kept (rule: the builder picks a small, documented allow-list).
- Wiki links `[[Note|Alias]]` become `Alias`; `[[Note]]` becomes `Note`; embeds `![[...]]` removed; Markdown links keep their text; images removed.
- Markdown emphasis, lists, quotes and tables stripped to readable text; headings kept as section markers (jump list and a visible divider).
- Square-bracket stage directions (`[pause]`, `[click]`, `[show slide 3]`) become `direction` blocks.
- Task checkboxes, tags (`#tag`), footnote markers, and "Related" or "Links" sections (configurable heading names) removed.
- Speaker labels in pasted transcripts: the `Name:` at the start of a turn (also `[00:12] Name:`, `Name (00:12):`, `**Name:**`, and after a list marker) is removed, and each turn becomes its own paragraph. A name counts only when it starts at least two lines, one to four capitalised words of two letters or more, and is not a common label such as Note, Summary or Warning; a label alone on its line is also removed when the transcript puts its labels that way. Each speaker is reported once.
- The cleaning report lists each removal with counts and a toggle to show what was removed; "Use raw text" switches cleaning off for that script.

### Import
- Drag and drop onto the window or page, File > Open, paste (a "Paste" button and Cmd V), and `perch teleprompter load`.
- Text and Markdown: read as UTF-8 (fall back to detected encoding).
- Word (.docx), RTF, ODT: `NSAttributedString` document readers, keep paragraphs, drop styling. Fall back to unzipping and reading the XML if a reader fails.
- PDF: PDFKit text per page, joined into paragraphs; a message if there is no text layer.
- PowerPoint (.pptx): unzip, read `ppt/slides/_rels` and `ppt/notesSlides/*.xml` in slide order; slides with no notes are skipped. Each slide becomes a heading ("Slide 3") plus its notes.
- HTML decks: only the speaker notes, one heading per slide, from the first of these that a page has: the session-deck skill's `data-notes` on `<section class="slide">`; notes written as HTML (reveal.js `<aside class="notes">`, `speaker-notes`, `speaker-note` and `presenter-notes` classes, `data-speaker-notes`, `data-presenter-notes` and `data-notes` attributes); a talk track keyed by slide number in a script (`const SCRIPT = { 1: `...` }`, what a deck's P teleprompter shows); a `notes` key in a script (a per-slide `notes` template string, a per-scene `notes: [ 'beat', ... ]` array of beats, a JSON island); a notes map keyed by slide number (`const NOTES = { 1: ['cue'] }`). A page with none of these gives its visible text. Details in `docs/teleprompter.md`.
- Google Slides: Perch cannot reach Claude's Google connector. In the app, export to .pptx or paste. When Paul asks Claude to pull notes from a Slides link, Claude loads the text into Perch with `perch teleprompter load --text` (one line, tell Paul).
- Obsidian notes: open the file (cleaning handles the properties). `perch://teleprompter/open?file=` for links.

### Scroll modes
- **Manual:** wheel or trackpad, Up and Down, Page keys, clicker next/previous (a sentence or a paragraph per press; setting).
- **Pace:** speed in words per minute (60 to 300, default 150) or a "finish in N minutes" target that derives the WPM; live faster/slower in steps of 5 WPM; smooth scrolling by frame time, not timer ticks; directions are not counted in timing; a 3-2-1 countdown option before starting.
- **Voice:** WhisperKit streaming transcription from the default microphone (the mic chosen on the page). A pure aligner (`ScriptAligner`) matches the recent transcript against the script words near the cursor: normalise words (case, punctuation, numbers spoken as words), forward-biased search window, tolerate small skips and repeated words, require several consecutive matches before a long jump, never move backwards on its own, hold still on silence or unmatched speech, and let the window ease toward the matched line so the read-along line sits about a third from the top. WhisperKit lag (about a second or two) is hidden by looking slightly ahead. Paul can nudge position at any time with the manual controls and the aligner re-anchors there.
- Optional: bias recognition toward the upcoming script words (WhisperKit prompt tokens) if the builder finds it helps measurably.

### Pause
Pause stops scrolling in every mode. In Voice mode it also stops the microphone (macOS mic indicator goes off). A clear "PAUSED" badge appears on the window. Resume continues from the current spot; in Voice mode it re-anchors from the next matched speech. Entry points: global hotkey (play/pause), the same action in the action catalogue for the Spotlight 2 clicker, Stream Deck and macros, Space when the window is focused, the window's own button, and `perch teleprompter pause`.

### Window
A borderless, non-activating panel that does not steal focus from the presentation app. Level and collection behaviour as `CursorRingService` (above full-screen apps, all Spaces). Controls fade in on hover and out when idle. Settings: opacity (20 to 100 percent), font size, line spacing, side margins, text and background colour (presets: light on dark, dark on light), mirror horizontal, reading-guide band, click-through (with a hotkey to turn it off again), exclude from screen sharing (Spike 1), snap to top centre under the camera, remember size and position per display. Also: elapsed time, remaining time, progress bar, section list to jump.

### Settings and where it appears
Shared JSON item `global/teleprompter` (`AppConfig.teleprompter`, tolerant decoding and clamping, defaults off with no hotkeys, synced and backed up like `zoomTools`). Presenting hub tile "Teleprompter" with a page: script library and import, mode and WPM, appearance, privacy (capture exclusion and Test capture), Voice (model picker and download, microphone picker, status), hotkeys. Menu bar panel page with show/hide, play/pause, and the current script.

### Hotkeys, actions, automation
Global hotkeys (recorded like Zoom and Draw): show/hide, play/pause, faster, slower, back a sentence, next section, toggle Voice mode, toggle click-through. Button actions in `ActionCatalog.swift`: `teleprompterToggle`, `teleprompterPlayPause`, `teleprompterFaster`, `teleprompterSlower`, `teleprompterBack` and `teleprompterForward` (one sentence), `teleprompterPrevSection`, `teleprompterNextSection`. Automation commands: safe tier `teleprompter.show|hide|toggle|play|pause|toggle-play|speed|jump|open` (`open` picks a library script by name or id); guarded tier `teleprompter.load` (reads a file path or takes text). CLI form `perch teleprompter ...` and `perch://teleprompter/...` links.

### Privacy and permissions
Microphone and speech are requested only when Voice mode first starts (`NSMicrophoneUsageDescription` added to Info.plist). Audio is processed on the device and never stored or sent. The model download (a network request to the model host) happens only after an explicit "Download model" click, with progress and a size shown first. Screen Recording is needed only for the Test capture button.

## Tests (pure, in `RemapperCoreTests`)
Settings round trip with missing and odd keys and clamping; cleaner (front matter, wiki links, callouts, comments, directions, tables, a real Obsidian note fixture, and "removed nothing it should keep" cases); block building, word counts and time estimates; pace maths (WPM to points per second, finish-in-N-minutes, speed steps and limits); aligner with scripted transcripts (steady reading, skipped lines, repeated phrases, ad-libs, long silence, mis-hearings of numbers and names, never moving backwards); import text extraction from small fixture files for each format; automation commands and tiers; sync item round trip. Window, microphone and WhisperKit are tested by hand by the lead, including a read-through of a real script in Voice mode and a Zoom share test for capture exclusion.

## Behaviour rules (author's calls after the builder check; Paul can overrule)
- **State machine.** Two independent settings: the scroll mode (Manual, Pace, Voice) and the run state (Paused or Running). Manual mode has no auto-movement, so Play and Pause only change the badge and the clicker's meaning; in Manual the wheel and keys always work. In Pace and Voice, Pause freezes auto-movement but manual nudges still work (so Paul can reposition while paused). Toggling Voice off returns to the mode used before Voice (default Manual). A freshly loaded script starts Paused at the top; pressing Play starts the optional 3-2-1 countdown, then runs. The position is remembered per script across sessions and shown as "Resume from here / Start from top" when a script is reopened.
- **Source link.** A script imported from a file keeps its source path and modification time. Opening it re-reads the file when the modification time changed and re-runs the cleaner, keeping the position by nearest matching text. If the file is gone, the stored copy is used and the page says so. Text loaded with `teleprompter.load --text` or pasted becomes a library entry with no source, kept as a "recent" and pruned after 30 days unless Paul pins it. "Use raw text" is stored per script.
- **Links.** `perch://teleprompter/open?name=` opens a library script (safe tier). Opening an Obsidian note by file path goes through `teleprompter.load` (guarded), so it works only where Paul has turned on "Let links run any command" or from the CLI and the window's own Open dialog.
- **Integration with the repo's current machinery.** Mac only, but follow the current API: add the `teleprompter.*` commands to the v2 API with schemas and conformance cases, register the settings in the settings registry (regenerate `SettingsTable.g.swift`), add a state feature (`teleprompter {running, mode}`), Search entries and App Intents where the other Presenting features have them. The shared JSON item is a Mac-only feature, so list it wherever other Mac-only items are listed so Windows tolerates and preserves it. No Windows code is written.
- **Packaging.** The local ad-hoc build is the primary target. `scripts/package.sh` must keep working: add `com.apple.security.device.audio-input` when signing with the hardened runtime (it has no entitlements file today), copy any SwiftPM resource bundles WhisperKit needs into the app, and confirm the permission prompt still appears. Voice mode needs Apple silicon (CoreML); on a universal build the Intel slice compiles but Voice mode reports "needs Apple silicon". Test the mic flow under both ad-hoc and signed builds.

## Left to the builder
Default WhisperKit model and the model list (benchmark tiny, base and small English models for accuracy against lag on this Mac; start from an English-only base or small model), exact aligner thresholds, scroll feel constants, how session-deck stores notes, the allow-list of callout titles, and file layout inside the module.

## Voice model benchmark (Task 10 outcome for "Left to the builder")
Run on 2026-12-08 on this Mac (Apple M4 Max, macOS 27.2.1) with WhisperKit 1.1.1, from audio FILES only (no microphone): an invented 317-word presentation passage spoken by macOS `say` in three takes (Daniel, en-GB, 101.8 s; Eddy, en-US, 120.8 s; Daniel at a fast rate, 82.3 s), converted to 16 kHz mono with `afconvert`, transcribed in a scratch package outside the repository. Word error rate (WER) is against the script, after the aligner's own normalisation (numbers, case, punctuation). Rolling mode is how Voice mode runs: every 1 s the newest 8 s of audio is transcribed (greedy English decoding, no retries, log-probability thresholds off) and the cleaned hypothesis goes through `VoiceFollowCore` and the real `ScriptAligner`. "Work per update" is the decode time for one update; divided by the 1 s step it is the streaming real-time factor (RTF). "Follow" is where the aligner ended and how far behind it ran, in seconds, against a straight-line estimate of where the voice was (rough: `say` pauses at paragraphs, so small negative values mean the estimate ran behind, not the cursor ahead).

| Model | Download | First load (compiles for the Neural Engine, once) | Later loads | Whole-file RTF | WER (Daniel / Eddy / fast) | Work per 1 s update (mean, p95) | Follow: end reached, lag p90 / max |
|:--|:--|:--|:--|:--|:--|:--|:--|
| tiny.en | 153 MB | 4.1 s | 0.3 s | 0.009 to 0.011 | 2.8% / 5.7% / 2.2% | 0.05 to 0.07 s, p95 up to 0.08 s | 316 to 317 of 317; p90 0.7 to 1.2 s, max 2.4 s |
| base.en | 147 MB | 7.1 s | 0.3 s | 0.010 to 0.014 | 1.9% / 3.5% / 2.2% | 0.08 to 0.10 s, p95 up to 0.12 s | 317 of 317; p90 0.6 to 1.1 s, max 1.8 s |
| small.en | 487 MB | 19.4 s | 0.4 s | 0.030 to 0.043 | 0.3% / 1.6% / 1.3% | 0.25 to 0.33 s, p95 up to 0.37 s | 317 of 317; p90 0.5 to 1.0 s, max 1.5 s |
| large-v3-turbo (632 MB build) | 646 MB | 135.7 s | 1.2 s | 0.043 to 0.053 | 0.6% / 0.9% / 0.6% | 0.53 to 0.61 s, p95 up to 0.70 s | 316 to 317 of 317; p90 0.5 to 1.0 s, max 1.8 s |

Downloads took 33 to 89 s each on this Mac's connection (plus about 2 s for the tokenizer). With WhisperKit's default log-probability thresholds on, a third of the rolling windows (most cut mid-word) came back empty and the cursor stalled for up to 5 s; with them off, 1 or 2 windows in about 100 were empty and nothing invented text over silence in these files (silence is gated by loudness and `VoiceTranscript`'s hallucination guard instead). A 6 s window updated every 0.75 s followed just as well (small.en 0.21 to 0.27 s per update) but costs a third more work per second, so the 8 s / 1 s setting stays.

Outcome: the default (`WhisperModelCatalog.recommendedID`, used while `voiceModel` is empty) is **small.en**: the best accuracy whose streaming RTF stays comfortably under 0.5 (0.25 to 0.33). large-v3-turbo is more accurate than base but needs 0.53 to 0.61 s per 1 s update, so it would fall behind under load; it stays in the list, labelled as such. base.en is the fallback if small.en lags on a real voice or a busier Mac (a third of the work and a third of the download, following just as well on these files). The catalogue offers tiny.en, base.en, small.en and large-v3-turbo; the download step also loads the model once, so the Neural Engine compile happens behind the progress bar and not at the first Play. Lag with a real voice cannot be measured from files: it is a GATING hand check (hand-checks.md).

## Spike 1 result
Run on 2026-12-08, macOS 27.2.1 (build 26B131), with `swift tools/capture-spike/main.swift`. The script shows a 600 by 400 bright magenta borderless panel (`level = .screenSaver`) on the main display for about a second, captures the display with ScreenCaptureKit (`SCScreenshotManager.captureImage` with an `SCContentFilter(display:excludingWindows:[])`) and with `/usr/sbin/screencapture -x`, and counts magenta pixels. About 373 of the counted pixels are magenta already on the desktop, so the baseline is 373 and a visible panel adds 240,000.

| Run | ScreenCaptureKit (in the script's own process) | `screencapture -x` (separate process) |
|:--|:--|:--|
| Control, `sharingType = .readOnly` | 240,373 | 240,373 |
| Test, `sharingType = .none` | 373 | 373 |

Verdict: works for both of these capture paths on this Mac. `sharingType = .none` removed the panel from both captures completely, and the control proved the panel was on screen and capturable.

Limits of this result:
- The ScreenCaptureKit capture ran in the same process that owns the panel, so it does not prove that another app's ScreenCaptureKit stream (Zoom, Meet, Teams, QuickTime) honours `.none`. `screencapture` is a separate process, which is a better sign, but it is still not a conferencing app.
- Real-share check: NOT yet done. Paul could not test it at the time, so it stays a hand check for later: share the display in Zoom, show the panel with `.none`, and confirm the shared view omits it. Until then the page wording (Task 9) should not promise exclusion from other apps' shares, and "Test capture" ships either way (Task 8).
- Perch's magnifier (`Sources/TrackballRemapper/Overlay/LiveCapture.swift`) excludes Perch's own windows from Perch's own ScreenCaptureKit stream with `SCContentFilter(display:excludingWindows:)`. That is a different mechanism from hiding a window from other apps' captures, so it does not carry over.
- Gotcha for the real window: `NSScreen.main` is the screen with keyboard focus, not the display that capture tools default to. Match on `CGMainDisplayID()` when picking the display to test.
