# Teleprompter Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a Mac-only Teleprompter to Perch's Presenting hub: a floating, see-through, capture-excluded script window with Manual, Pace (WPM) and WhisperKit Voice scrolling, a one-key pause, many import formats and an auto-cleaner for non-spoken text.

**Architecture:** Pure logic (settings, script model, cleaner, text extraction from file bytes, pace maths, run-state machine, voice aligner, script library) lives in `RemapperCore` with swift-testing tests. The Mac app target adds the panel and its scroll driver, a service (hotkeys, entry points), the importer glue (unzip, PDFKit, RTF/ODT readers), the WhisperKit follower, the settings page and the integration points that Zoom and Draw already use.

**Tech Stack:** Swift 5 mode on macOS 26, AppKit/SwiftUI, swift-testing (`import Testing`), WhisperKit (`argmaxinc/WhisperKit`, new SwiftPM dependency), PDFKit, `/usr/bin/unzip`.

**Spec:** `docs/superpowers/specs/2026-12-08-teleprompter-design.md` (read it first; this plan only records what it leaves open).

## Global Constraints
- macOS 26 only; Swift language mode 5; no availability fallbacks (as the rest of Perch).
- Pure logic goes in `Sources/RemapperCore/Teleprompter/`; nothing there imports AppKit. App code goes in `Sources/TrackballRemapper/Teleprompter/`. Tests in `Tests/RemapperCoreTests/Teleprompter*Tests.swift`, `import Testing`, `@testable import RemapperCore`.
- Do not change the bundle id or config folder names (`com.paulomalley.TrackballRemapper`, `TrackballRemapper`).
- Australian English in all UI text; no em dashes anywhere (UI, docs, comments).
- Script text, transcripts and audio are never logged. Nothing is written to disk about audio.
- The microphone and speech prompt may appear only when Voice mode is first started, never at launch or when only Manual/Pace is used. Model download only after an explicit click.
- Settings defaults: off, no hotkeys, tolerant decoding (a missing or odd key falls back to its default, as `ZoomToolsSettings`), values clamped by a `clamped` property.
- Limits from the spec: WPM 60 to 300 (default 150, step 5); opacity 20 to 100 percent; Pace countdown 3-2-1; recents pruned after 30 days unless pinned.
- Work on branch `teleprompter` in worktree `~/Developer/perch-teleprompter` (the main checkout has unrelated uncommitted `windows/tools/remote-test` edits; never stage them). Commits are signed through the 1Password agent: if a commit fails with an agent error, retry once, never bypass signing. Do not push, bump the version or release; Paul decides that.
- Before every commit run `swift test` for the task's filter; before the final task run the whole suite.

## Review Focus
1. Script with only front matter, or empty after cleaning: the window shows "Nothing to read" and Play does nothing, no crash or divide by zero in pace/stats.
2. Very long scripts (10,000+ words): import, clean and align stay fast and the window scrolls smoothly (aligner searches a bounded window, not the whole script).
3. Ad-libs and mis-hearings in Voice mode: the cursor holds, never jumps backwards on its own, and never races past Paul.
4. Non-UTF-8 text files, empty files, password-protected or corrupt .docx/.pptx/.pdf: a plain message, no crash, nothing half-imported.
5. Display changes (external screen unplugged, Spaces, full-screen app): the panel stays on a visible display and above full-screen apps; saved frame is clamped onto a connected display.

---

### Task 1: Spike 1 — does `sharingType = .none` hide a window from capture on macOS 27?

**Files:**
- Create: `tools/capture-spike/main.swift` (single-file script, run with `swift tools/capture-spike/main.swift`; not part of the package)
- Modify: `docs/superpowers/specs/2026-12-08-teleprompter-design.md` (append a "Spike 1 result" section)

**Interfaces:** Produces a recorded verdict (works, partly works, does not work) that Task 9 reads to choose the page wording.

- [ ] **Step 1:** Write a script that opens a bright-magenta borderless panel (`level = .screenSaver`, `sharingType = .none`) on the main display, waits 1 s, captures the display with ScreenCaptureKit (`SCScreenshotManager.captureImage` with an `SCContentFilter(display:excludingWindows:[])`) and with `/usr/sbin/screencapture -x`, counts magenta pixels in each image, prints both counts, repeats with `sharingType = .readOnly` as the control, and exits.
- [ ] **Step 2:** Run it (needs Screen Recording granted to Terminal). Expected: control run shows many magenta pixels; the `.none` run shows zero (works) or the same (does not work).
- [ ] **Step 3:** Ask Paul to repeat once in a real Zoom screen share (share the display, run the script, check the shared view). Record all three results in the spec, with the macOS version.
- [ ] **Step 4:** Commit (`docs: record teleprompter capture-exclusion spike`). The verdict does not block later tasks: Task 8 ships the toggle and "Test capture" either way.

### Task 2: `TeleprompterSettings` and config wiring

**Files:**
- Create: `Sources/RemapperCore/Teleprompter/TeleprompterSettings.swift`
- Modify: `Sources/RemapperCore/Config.swift` (the `zoomTools` lines at 339, 362-366, 404 are the pattern), `Sources/RemapperCore/SyncItems.swift` (lines 51, 60, 91, 141), `Sources/RemapperCore/ConfigHealth.swift` (line 30)
- Test: `Tests/RemapperCoreTests/TeleprompterSettingsTests.swift`

**Interfaces:**
- Produces: `public struct TeleprompterKey: Codable, Equatable, Sendable { public var keyCode: Int?; public var modifiers: [String] }`; `public enum TeleprompterMode: String, Codable, Sendable { case manual, pace, voice }`; `public struct CleanerOptions: Codable, Equatable, Sendable` (Bool fields `frontMatter, comments, callouts, codeAndQueries, wikiLinks, markdown, directions, tagsAndTasks, relatedSections`, all default true; `relatedHeadings: [String]` default `["Related", "Links", "References"]`; `scriptCalloutTitles: [String]` default `["Script", "Say"]`); `public struct TeleprompterSettings: Codable, Equatable, Sendable` with `keys: [String: TeleprompterKey]` (names `show, playPause, faster, slower, back, nextSection, voice, clickThrough`), `mode: TeleprompterMode` (.manual), `wpm: Int` (150), `opacity: Double` (0.9), `fontSize: Double` (56, 24...160), `lineSpacing: Double` (1.4, 1.0...2.5), `sideMargin: Double` (40, 0...200), `textColor: RGBA`, `backgroundColor: RGBA`, `mirror`, `guideBand` (true), `clickThrough` (false), `excludeFromCapture` (true), `countdown` (true), `snapToTop` (true), `clickerStepsBySentence` (true), `voiceModel: String` (""), `microphoneID: String` (""), `cleaner: CleanerOptions`; `var clamped: TeleprompterSettings`; `AppConfig.teleprompter`.
- `ConfigHealth` check key `"teleprompter"`; sync key `"global/teleprompter"` titled "Teleprompter".

- [ ] **Step 1: Failing tests** (mirror `ZoomToolsTests` settings tests): `defaultsAreOffWithNoHotKeys` (`keys.isEmpty`, mode `.manual`, `wpm == 150`, `opacity == 0.9`, `AppConfig.default.teleprompter == TeleprompterSettings()`); `settingsRoundTrip`; `missingAndOddKeysFallBackToDefaults` (decode `{"wpm":"fast","fontSize":9999}` gives `wpm == 150`, and `.clamped.fontSize == 160`); `clampingLimits` (`wpm` 10 gives 60, 999 gives 300; `opacity` 0 gives 0.2); `syncItemRoundTrips` (as the zoomTools sync test).
- [ ] **Step 2:** Run `swift test --filter TeleprompterSettingsTests`; expect compile failure.
- [ ] **Step 3:** Implement the types above in the new file using `ZoomToolsSettings.init(from:)` as the template; add the config property, the sync item and the health check exactly where `zoomTools` appears.
- [ ] **Step 4:** Run the filter plus `swift test --filter SettingsRegistryTests`. The registry test will fail listing `teleprompter` fields as unregistered; leave that failing for now and note it (Task 11 fixes it).
- [ ] **Step 5:** Commit.

### Task 3: Script model, statistics and the cleaner

**Files:**
- Create: `Sources/RemapperCore/Teleprompter/Script.swift`, `Sources/RemapperCore/Teleprompter/ScriptCleaner.swift`
- Test: `Tests/RemapperCoreTests/TeleprompterCleanerTests.swift`, fixture `Tests/RemapperCoreTests/Fixtures/teleprompter/obsidian-note.md` (a realistic note: YAML properties with `title`, a `%%comment%%`, `> [!note]`, a `> [!Script]` callout, a dataview block, `[[Note|Alias]]`, `![[embed]]`, a table, `#tag`, `- [ ]` tasks, `[pause]` directions, a "Related" section)

**Interfaces:**
- Produces: `public enum ScriptBlock: Equatable, Codable, Sendable { case heading(level: Int, text: String), spoken(text: String), direction(text: String) }`; `public struct Script`-independent helpers: `public struct RemovedItem: Equatable, Codable, Sendable { public var rule: String; public var text: String }`; `public struct CleanResult: Equatable, Sendable { public var title: String?; public var blocks: [ScriptBlock]; public var removed: [RemovedItem] }`; `public enum ScriptCleaner { public static func clean(_ raw: String, options: CleanerOptions) -> CleanResult }`; `public enum ScriptStats { public static func spokenWords(_ blocks: [ScriptBlock]) -> [String]` (raw tokens of `.spoken` blocks in order); `public static func wordCount(_ blocks: [ScriptBlock]) -> Int`; `public static func seconds(blocks: [ScriptBlock], wpm: Int) -> Double` }`.
- Consumes: `CleanerOptions` from Task 2.

- [ ] **Step 1: Failing tests:** `frontMatterRemovedAndTitleKept` (`title: Demo` gives `result.title == "Demo"`, no block contains `---`); `wikiLinksBecomeAlias` (`[[Note|Alias]]` gives `Alias`, `[[Note]]` gives `Note`, `![[x]]` gone); `commentsAndCalloutsRemoved` (the `[!note]` callout text absent, `[!Script]` callout text present as spoken); `directionsBecomeBlocks` (`[pause]` yields `.direction("pause")`, not in `spokenWords`); `headingsKept` (`## Intro` gives `.heading(level: 2, text: "Intro")`); `markdownStrippedToPlainText` (bold, italics, list markers, quote markers, link text kept, table cells joined); `tagsTasksRelatedRemoved`; `removalsAreReported` (each removed piece appears in `removed` with its rule name); `rulesCanBeSwitchedOff` (frontMatter false keeps the `---` block as text); `realNoteKeepsAllProse` (every sentence of the fixture's prose is present after cleaning, asserted by a list of expected sentences); `onlyFrontMatterGivesNoBlocks`; `secondsUsesWpm` (150 words at 150 WPM is 60 s; directions do not count; zero words gives 0, no divide by zero).
- [ ] **Step 2:** Run `swift test --filter TeleprompterCleanerTests`; expect compile failure.
- [ ] **Step 3:** Implement as a line-oriented pass (front matter first, then fenced blocks, comments, callouts, per-line rules, then inline rules, then paragraph joining so each non-empty paragraph is one `.spoken` block). Callouts whose title is in `scriptCalloutTitles` (case-insensitive) keep their body. Never throw; unknown syntax passes through as text.
- [ ] **Step 4:** Run the filter; expect PASS. Commit.

### Task 4: Text extraction from file bytes (Word, PowerPoint, deck HTML)

**Files:**
- Create: `Sources/RemapperCore/Teleprompter/TextExtraction.swift`
- Test: `Tests/RemapperCoreTests/TeleprompterExtractionTests.swift`, small fixtures under `Tests/RemapperCoreTests/Fixtures/teleprompter/` (`document.xml`, `slide-notes/` XML files with a `presentation.xml` and `.rels`, and one real HTML deck produced by the `session-deck` skill; inspect it to find where speaker notes live)

**Interfaces:**
- Produces: `public enum TextExtraction { public static func docxParagraphs(documentXML: Data) -> [String]; public static func pptxNotes(presentationXML: Data, presentationRels: Data, notesByPath: [String: Data], slideRelsByPath: [String: Data]) -> [(slide: Int, notes: String)]` (slide order from `presentation.xml`; slides without notes omitted); `public static func deckNotes(html: String) -> [(slide: Int, notes: String)]`; `public static func decodeText(_ data: Data) -> String?` (UTF-8, then UTF-16 with BOM, then Windows-1252; nil only for empty data) }`.
- Produces: `public enum ImportAssembler { public static func raw(fromSlides: [(slide: Int, notes: String)]) -> String }` (a Markdown heading `# Slide N` then the notes, so the cleaner treats slides as sections).

- [ ] **Step 1: Failing tests:** `docxParagraphsInOrder` (two paragraphs with multiple runs join runs without extra spaces, line breaks `<w:br/>` become `\n`); `pptxNotesFollowSlideOrderNotFileOrder`; `pptxSkipsSlidesWithoutNotes`; `deckNotesFromRealDeck` (expected note text per slide asserted from the fixture); `decodeTextHandlesBomAndLatin1` (`Data([0xE9])` gives `"é"`); `emptyDataGivesNil`; `assemblerMakesSlideHeadings`.
- [ ] **Step 2:** Run the filter; expect compile failure.
- [ ] **Step 3:** Implement with `XMLParser` delegates (docx `w:t`/`w:p`/`w:br`; pptx notes `a:t` inside `p:txBody` of the notes body placeholder, excluding slide-number and slide-image placeholders). `deckNotes` parses the structure the fixture shows.
- [ ] **Step 4:** Run; expect PASS. Commit.

### Task 5: Pace maths and the run-state machine

**Files:**
- Create: `Sources/RemapperCore/Teleprompter/TeleprompterRun.swift`
- Test: `Tests/RemapperCoreTests/TeleprompterRunTests.swift`

**Interfaces:**
- Produces: `public struct TeleprompterRun: Equatable, Sendable { public private(set) var mode: TeleprompterMode; public private(set) var isRunning: Bool; public private(set) var modeBeforeVoice: TeleprompterMode; public private(set) var position: Double }` where `position` is the fractional index into `ScriptStats.spokenWords`; mutating `loadScript(position: Double)` (paused, given position), `play()`, `pause()`, `togglePlay()`, `setMode(_:)`, `toggleVoice()` (voice to `modeBeforeVoice`, default `.manual`; any other mode to `.voice`, remembering the mode), `advance(dt: Double, wpm: Int, wordCount: Int)` (only when running and mode is `.pace`; adds `dt * Double(wpm) / 60`; clamps to `wordCount`; sets `isRunning = false` at the end), `nudge(by words: Double, wordCount: Int)` (works in every state), `seek(to: Double, wordCount: Int)` (clamped; used by the aligner and the jump list), and `public static func wpm(forFinishingIn minutes: Double, words: Int) -> Int` (clamped 60 to 300) and `public static func stepped(_ wpm: Int, by steps: Int) -> Int` (steps of 5, clamped).

- [ ] **Step 1: Failing tests:** `freshScriptStartsPausedAtGivenPosition`; `playRunsPaceAndPauseFreezesIt` (advance 10 s at 150 WPM from 0 gives 25.0; paused leaves it); `pauseDoesNotBlockNudge`; `manualModeNeverAutoAdvances`; `endOfScriptStopsRunning`; `toggleVoiceRemembersPreviousMode` (pace to voice to back is pace; manual first launch back is manual); `zeroWordsNeverDividesOrAdvances`; `positionClampedBothEnds`; `wpmForFinishingIn` (300 words in 2 minutes is 150; 10 words in 10 minutes clamps to 60); `steppedClamps` (295 by 3 steps gives 300; 65 by minus 3 gives 60).
- [ ] **Step 2:** Run; expect compile failure. **Step 3:** Implement. **Step 4:** Run; expect PASS. **Step 5:** Commit.

### Task 6: `ScriptAligner` (voice follow)

**Files:**
- Create: `Sources/RemapperCore/Teleprompter/ScriptAligner.swift`
- Test: `Tests/RemapperCoreTests/TeleprompterAlignerTests.swift`

**Interfaces:**
- Produces: `public struct ScriptAligner { public init(scriptWords: [String], startIndex: Int = 0); public private(set) var position: Int; public mutating func hear(_ transcript: String) -> Int?` (returns the new position when it moved, else nil); `public mutating func reanchor(at index: Int)`; `public static func normalise(_ word: String) -> String` (lowercase, punctuation stripped, digits and common number words unified: `"15"` and `"fifteen"` match) }`.
- Behaviour fixed by the spec: the transcript passed to `hear` is the recent rolling text (the follower sends the latest hypothesis), not deltas; the aligner matches its last few normalised words against a bounded window (about 40 words behind to 120 ahead of `position`); small skips and repeated words are tolerated; a long jump (more than 12 words ahead) needs at least 4 consecutive matched words; it never moves backwards on its own (only `reanchor` can); silence or no match returns nil and leaves `position`. Exact thresholds are the builder's, pinned by the tests below.

- [ ] **Step 1: Failing tests** using a 300-word fixture script string and scripted transcripts: `steadyReadingAdvancesMonotonically` (feed the script cumulatively word by word with a 2-word lag; position never decreases and ends within 3 words of the end); `skippedSentenceWithinWindowRecovers`; `adLibThenReturnHolds` (5 unrelated words return nil; reading resumes and matches); `repeatedPhraseDoesNotJumpToLaterOccurrence` (a phrase that appears twice picks the nearest forward occurrence); `longJumpNeedsFourConsecutiveWords` (a 30-word jump on 2 matching words returns nil; on 4 moves); `neverMovesBackwardsOnItsOwn` (feed an earlier passage; position unchanged); `reanchorMovesBackwards` (after `reanchor(at: 10)` matching continues from 10); `numbersAndPunctuationNormalise`; `emptyScriptAndEmptyTranscriptAreSafe`; `tenThousandWordScriptStaysFast` (1,000 `hear` calls on a 10,000-word script finish under 0.5 s).
- [ ] **Step 2:** Run; compile failure. **Step 3:** Implement. **Step 4:** Run; PASS. **Step 5:** Commit.

### Task 7: Script library (storage, source tracking, recents)

**Files:**
- Create: `Sources/RemapperCore/Teleprompter/ScriptLibrary.swift`
- Test: `Tests/RemapperCoreTests/TeleprompterLibraryTests.swift`

**Interfaces:**
- Produces: `public struct StoredScript: Codable, Equatable, Sendable { public var id: String; public var title: String; public var raw: String; public var sourcePath: String?; public var sourceModified: Date?; public var useRaw: Bool; public var position: Double; public var pinned: Bool; public var lastOpened: Date }`; `public final class ScriptLibrary { public init(directory: URL); public func list() -> [StoredScript]` (most recent first, unreadable files skipped); `public func save(_ s: StoredScript) throws`; `public func load(id: String) -> StoredScript?`; `public func delete(id: String)`; `public func pruneRecents(now: Date)` (removes unpinned scripts with no `sourcePath` and `lastOpened` older than 30 days); `public static func needsReload(_ s: StoredScript, fileModified: Date?) -> Bool` (true when `sourcePath != nil`, file exists and `fileModified > sourceModified`) }`. Files are `<id>.json` in the directory; ids are UUID strings.
- Also produces `public enum PositionCarry { public static func position(afterReloading old: [String], new: [String], oldPosition: Double) -> Double }` (finds the nearest matching run of five words in `new` around the same relative place; falls back to the same fraction of the script).

- [ ] **Step 1: Failing tests** (temporary directory): `saveListLoadDelete`; `corruptFileIsSkipped`; `recentsPrunedAfter30DaysUnlessPinnedOrSourced`; `needsReloadOnlyWhenFileIsNewer`; `positionCarriedByMatchingText` (insert a paragraph above the position in `new`; carried position follows the text); `positionCarryFallsBackToFraction`.
- [ ] **Step 2 to 5:** compile failure, implement, PASS, commit.

### Task 8: The panel, scroll driver and service (Manual and Pace, no voice yet)

**Files:**
- Create: `Sources/TrackballRemapper/Teleprompter/TeleprompterService.swift`, `TeleprompterPanel.swift`, `TeleprompterView.swift`, `ScrollDriver.swift`
- Modify: `Sources/TrackballRemapper/GlobalHotKey.swift` (add statics `teleprompterShow`, `teleprompterPlayPause`, `teleprompterFaster`, `teleprompterSlower`, `teleprompterBack`, `teleprompterNextSection`, `teleprompterVoice`, `teleprompterClickThrough` with the next free ids after the existing ones), `Sources/TrackballRemapper/AppDelegate.swift` (apply settings where line 1264 applies zoomTools; flash closure near line 144; `shutdown()` near line 636)
- Test: pure helpers only (below); the window is checked by hand.

**Interfaces:**
- Consumes: Tasks 2, 3, 5, 7.
- Produces: `final class TeleprompterService { static let shared; private(set) var settings: TeleprompterSettings; func apply(_ new: TeleprompterSettings); func shutdown(); var flash: ((String) -> Void)?; var isShowing: Bool; var isRunning: Bool; var mode: TeleprompterMode; func show(); func hide(); func toggle(); func play(); func pause(); func togglePlay(); func setSpeed(wpm: Int); func faster(); func slower(); func jump(sentences: Int); func jump(sections: Int); func open(scriptID: String); func open(script: StoredScript); func load(text: String, title: String?) }`. `TeleprompterPanel: NSPanel` (borderless, non-activating, `level` and `collectionBehavior` copied from `CursorRingService`'s window, `sharingType = settings.excludeFromCapture ? .none : .readOnly`, `ignoresMouseEvents = settings.clickThrough`, opacity from settings, draggable, resizable, frame stored per display and clamped onto a connected display, snap-to-top-centre under the camera when enabled).
- `ScrollDriver` runs on `CADisplayLink` (frame time, not a timer), calls `TeleprompterRun.advance(dt:wpm:wordCount:)`, and maps `position` (spoken-word index) to a y offset using a layout map built from the rendered blocks (`TeleprompterView` publishes each spoken word's line y); the read-along line sits one third from the top; manual wheel, arrow and Page keys call `nudge`; Space toggles play when the panel is key; hover shows controls (play/pause button, speed, mode, section list, close), idle fades them.
- Rendering: headings as dividers, directions dimmed, a reading-guide band when `guideBand`, mirror when `mirror`, countdown overlay 3-2-1 before the first run when `countdown`, "PAUSED" badge when `!isRunning` in Pace or Voice, a progress bar and elapsed/remaining time from `ScriptStats.seconds`. Empty or all-direction scripts show "Nothing to read".

- [ ] **Step 1:** Write `TeleprompterService` with `apply` registering the eight hotkeys exactly as `ZoomToolsService.apply` does, and the entry points above delegating to a `TeleprompterRun`. Hot keys: show toggles the panel; play/pause toggles run state.
- [ ] **Step 2:** Write the panel and view; wire the service into `AppDelegate` (apply on config change, flash, shutdown).
- [ ] **Step 3:** `swift build`; expect success. Launch a preview build (`scripts/build-app.sh` flow used for previews; never replace Paul's installed Perch) and verify by hand: window floats over a full-screen app, opacity slider works, click-through toggles back via hotkey, Pace scrolls at the set WPM (time 150 words against a stopwatch: about 60 s), Pause freezes it and manual wheel still moves it, mirror and guide band work, relocating to a second display and unplugging it keeps the panel visible.
- [ ] **Step 4:** Commit.

### Task 9: Import glue and the "Test capture" check

**Files:**
- Create: `Sources/TrackballRemapper/Teleprompter/ScriptImporter.swift`, `ZipEntries.swift`, `CaptureCheck.swift`
- Test: the importer lives in the app target, which the test target cannot reach, so it is verified by hand with fixture files (Step 2). The parsing it relies on is already covered by Task 4's tests.

**Interfaces:**
- Produces: `enum ScriptImporter { static func importFile(_ url: URL) throws -> (title: String, raw: String) ; static func importClipboard() -> (title: String, raw: String)? }`; `enum ImportError: LocalizedError` with messages "That file is empty", "This PDF has no text I can read (scanned pages are not supported)", "That file is protected or damaged", "Pages files are not supported: export to Word or PDF"; `enum ZipEntries { static func read(_ zip: URL, paths: [String]) throws -> [String: Data]; static func list(_ zip: URL, prefix: String) throws -> [String] }` using `/usr/bin/unzip -p` and `unzip -Z1`; `enum CaptureCheck { static func run() async -> CaptureCheckResult }` where `CaptureCheckResult` is `.hidden`, `.visible`, `.needsScreenRecording` (shows a magenta strip in the live panel's frame, captures with `ScreenSnapshot`, counts the strip's pixels inside the panel frame).
- Format table: `.txt .md .markdown` use `TextExtraction.decodeText`; `.docx` uses `ZipEntries` plus `TextExtraction.docxParagraphs`; `.rtf .rtfd .odt` use `NSAttributedString(url:options:documentAttributes:)` (`.rtf`, `.rtfd`, `.openDocument`) with paragraphs split on newlines; `.pdf` uses PDFKit page text joined into paragraphs; `.pptx` uses `ZipEntries` plus `TextExtraction.pptxNotes` plus `ImportAssembler`; `.html .htm` uses `TextExtraction.deckNotes` and, if it finds none, strips tags to text; `.pages` throws the Pages error; anything else is tried as text.

- [ ] **Step 1:** Implement the importer and zip reader; implement `CaptureCheck`.
- [ ] **Step 2:** By hand, import one real file of each format (make small fixtures with the `anthropic-skills` tools or by exporting from Word/Slides) plus a corrupt file and an empty file; expect each to load or show its message and none to crash.
- [ ] **Step 3:** Commit.

### Task 10: Voice mode with WhisperKit

**Files:**
- Modify: `Package.swift` (add dependency `https://github.com/argmaxinc/WhisperKit.git`, product `WhisperKit`, to the `TrackballRemapper` target only), `Resources/Info.plist` (add `NSMicrophoneUsageDescription`: "Perch listens to you read your script so the teleprompter can keep up. Audio stays on this Mac."), `scripts/build-app.sh` (copy any `*.bundle` SwiftPM resource bundles from the build products into `Contents/Resources`; when signing with the hardened runtime add an entitlements file `scripts/Perch.entitlements` with `com.apple.security.device.audio-input` and pass `--entitlements`), `scripts/package.sh` only if it needs the same
- Create: `Sources/TrackballRemapper/Teleprompter/SpeechFollower.swift`, `WhisperKitFollower.swift`, `WhisperModelStore.swift`, `scripts/Perch.entitlements`
- Modify: `TeleprompterService.swift` (voice wiring)

**Interfaces:**
- Produces: `protocol SpeechFollower: AnyObject { var onTranscript: ((String) -> Void)? { get set }; var onStatus: ((SpeechFollowerStatus) -> Void)? { get set }; func start(microphoneID: String) async throws; func stop() }`; `enum SpeechFollowerStatus { case idle, preparing(String), listening, failed(String) }`; `final class WhisperKitFollower: SpeechFollower` (streaming from the chosen input device with a rolling window; sends the latest hypothesis text through `onTranscript`; `stop()` tears down the engine so the macOS mic indicator goes off); `final class WhisperModelStore { static let shared; var installed: [String]; func sizeDescription(for model: String) async -> String?; func download(_ model: String, progress: @escaping (Double) -> Void) async throws; func path(for model: String) -> URL? }` storing models under `Application Support/TrackballRemapper/Teleprompter/Models`. On Intel (`#if arch(x86_64)`) `WhisperKitFollower` is replaced by a stub whose `start` throws "Voice mode needs a Mac with Apple silicon".
- Service behaviour: entering Voice mode with no installed model shows the page prompt "Download a speech model first" (no auto download); first start requests microphone permission; `onTranscript` feeds `ScriptAligner.hear`; a non-nil result calls `TeleprompterRun.seek`; manual nudges call `ScriptAligner.reanchor`; Pause calls `follower.stop()`, Play restarts it; leaving Voice mode stops it. Benchmark `tiny.en`, `base.en` and `small.en` reading the same 2-minute passage on this Mac; record lag and miss rate in the spec and set the default `voiceModel` to the best that keeps lag under about 2 s.

- [ ] **Step 1:** Add the dependency and make `swift build` succeed (expect a long first resolve). **Step 2:** Implement the follower, model store and service wiring. **Step 3:** By hand: download a model from the page, read a script aloud (no mic prompt before this point), confirm following, Pause (mic indicator off), Resume, ad-lib, speak while paused. **Step 4:** Run `scripts/build-app.sh` both ad-hoc and with the dev identity if present, and confirm the microphone prompt appears and works in both and that `scripts/package.sh` still produces a DMG whose app launches. **Step 5:** Commit.

### Task 11: Settings page, Presenting hub tile, menu bar page, library and import UI

**Files:**
- Create: `Sources/TrackballRemapper/Settings/TeleprompterPage.swift` (follow `ZoomDrawPage.swift` for layout, hotkey rows and Material components)
- Modify: `Sources/TrackballRemapper/Settings/SettingsView.swift` (add `case teleprompter` to the enum at line 85, its title near line 96 "Teleprompter", and its page at line 431), `Sources/RemapperCore/Home.swift` and `Sources/RemapperCore/Material/MenuPanelModel.swift` (hub tile and menu bar rows, as `zoomDraw` appears), `Sources/TrackballRemapper/AppDelegate.swift` (menu panel state near line 1143: running, mode, script title; actions near line 1187)
- Test: `Tests/RemapperCoreTests/MenuPanelModelTests.swift` (add the teleprompter rows), `HomeTests` if `Home.swift` has them

**Interfaces:** Page sections: Script (library list with open, rename, delete, pin, source and "reload from file", drag-and-drop zone, Paste, Open File, "what was removed" disclosure with Use raw text), Reading (mode picker, WPM stepper and "finish in N minutes", countdown, clicker step), Appearance (opacity, font size, line spacing, margins, colours, mirror, guide band, snap to top), Privacy (Exclude from screen sharing toggle, "Test capture" button showing `CaptureCheckResult` in words, and the Task 1 verdict as plain text), Voice (model picker with size, Download with progress, microphone picker, status line), Cleaning (the `CleanerOptions` toggles), Keyboard shortcuts (eight rows). Opening a script whose source file changed calls `ScriptLibrary.needsReload` and reloads, carrying the position with `PositionCarry`.

- [ ] **Step 1:** Add failing menu-panel model tests for the new rows (title "Teleprompter", running state, mode label), run, see them fail. **Step 2:** Implement the model rows, then the page. **Step 3:** `swift test --filter MenuPanelModelTests`; PASS. **Step 4:** By hand, walk through every section; confirm no microphone prompt appears until Voice is started. **Step 5:** Commit.

### Task 12: Actions, automation, v2 API, registry, Shortcuts, docs

**Files (find every one with `grep -rln "zoomTools\|zoomStill\|zoom.show" Sources Tests docs` and give each a teleprompter counterpart):**
- Modify: `Sources/RemapperCore/ActionCatalog.swift` (after line 232: entries `teleprompterToggle`, `teleprompterPlayPause`, `teleprompterFaster`, `teleprompterSlower`, `teleprompterBack`, `teleprompterForward`, `teleprompterPrevSection`, `teleprompterNextSection`, category `.tools`), `Sources/TrackballRemapper/SystemActions.swift` (after line 41: dispatch to `TeleprompterService.shared`), `Sources/RemapperCore/Automation.swift` and `Sources/TrackballRemapper/Automation/AutomationExecutor.swift` (commands `teleprompter.show`, `.hide`, `.toggle`, `.play`, `.pause`, `.toggle-play`, `.speed` (arg `wpm`), `.jump` (args `sentences` or `sections`), `.open` (arg `name` or `id`), all `safe`; `teleprompter.load` (args `file` or `text`, `title`) `guarded`), `Sources/TrackballRemapper/Automation/V2/HostBridge.swift` (state feature `teleprompter {running, mode}`), `Sources/RemapperCore/AutomationV2/Modules/Settings/ConfigSettings.swift` (lines 9, 35, 71: section `teleprompter`), `docs/schemas/settings/teleprompter.json` (one descriptor per settings field, as `zoomTools.json`), `docs/schemas/cli/core.json` and the CLI table inputs for the new commands, then regenerate with `python3 tools/gen_settings_tables.py` and `python3 tools/gen_automation_tables.py`, `Sources/TrackballRemapper/Shortcuts/PerchIntents.swift` (Play/Pause, Show/Hide, Open script by name), the search catalogue entries beside Zoom and Draw, `docs/cli.md`, `docs/cli-coverage.md`, `docs/perch-automation.md`.
- Create: `docs/teleprompter.md` (a short contract pointing at the spec, listing commands, actions, links and the settings item).
- Mac-only handling: wherever other Mac-only settings or items are listed so Windows tolerates and preserves them (check `grep -rn "MacOnly" Sources windows/src docs`), list `teleprompter`. Write no Windows code.
- Test: `Tests/RemapperCoreTests/SettingsRegistryTests.swift` (must pass now), automation tests (tiers: the nine safe commands are safe, `teleprompter.load` is guarded and is refused from a `perch://` link unless links may run any command), `Tests/RemapperCoreTests/ActionCatalogTests` if present (the eight actions exist and map to `sys(...)`), conformance goldens under `docs/conformance/golden/help/` regenerated the way the existing ones are (`teleprompter-play.txt` etc.).

- [ ] **Step 1:** Add the failing tests (tier table, action catalogue, registry), run, see them fail. **Step 2:** Implement each integration point by mirroring its `zoomTools`/`zoom.show` counterpart. **Step 3:** Regenerate tables and goldens; run the whole `swift test`; expect all green including `SettingsRegistryTests`. **Step 4:** By hand: `perch teleprompter toggle-play` from a terminal pauses and resumes a running script; bind `teleprompterPlayPause` to the Spotlight 2 button and confirm it pauses; `perch://teleprompter/open?name=...` opens a library script. **Step 5:** Commit.

### Task 13: Final checks and handover

- [ ] **Step 1:** `swift test` (whole suite) green; `swift build -c release` succeeds.
- [ ] **Step 2:** Install nothing over Paul's Perch. Build a preview app and run this checklist with Paul: capture exclusion in a real Zoom share (page wording matches the Task 1 verdict); a real 10-minute Obsidian note with properties cleans correctly; Voice mode read-through of a long script with an interruption and Pause; second display unplug; Spotlight 2 pause.
- [ ] **Step 3:** Update the vault project note and daily note (`01_Projects/Personal Tech/Perch ...`) and the memory index with the outcome; report open items (benchmark results, capture verdict, anything untested). Leave the branch unmerged and unpushed until Paul says go.
