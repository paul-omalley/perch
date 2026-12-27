# Teleprompter: the automation contract (Mac only)

The Teleprompter is a floating script reader for presenting. How it behaves (modes, the run state, the cleaner, Voice mode, privacy) is in the design spec, `docs/superpowers/specs/2026-12-08-teleprompter-design.md`. This page is the short contract for everything that drives it from outside the window: commands, button actions, links, Shortcuts, the state feature and the settings. It is Mac only; nothing here exists on Windows.

Replies and errors never repeat script text. The state and the replies name a script by its title at most.

## Commands

Run them with the `perch` tool, `POST /v2/command`, a `perch://` link or Apple Shortcuts. Source: `Automation.commands` and `TeleprompterAutomation` (`Sources/RemapperCore`), run by `AutomationExecutor+Teleprompter.swift`.

| Command | Arguments | Tier | Does | CLI |
|:--|:--|:--|:--|:--|
| `teleprompter.show` | | safe | shows the window on the pointer's display, with the most recent script if none is open | `perch teleprompter show` |
| `teleprompter.hide` | | safe | hides it; anything moving stops and the place is kept | `perch teleprompter hide` |
| `teleprompter.toggle` | | safe | show, or hide when showing | `perch teleprompter toggle` |
| `teleprompter.play` | | safe | starts the open script (Pace scrolls after the 3, 2, 1 count, Voice listens, Manual only changes the badge) | `perch teleprompter play` |
| `teleprompter.pause` | | safe | pauses it | `perch teleprompter pause` |
| `teleprompter.toggle-play` | | safe | play, or pause when running | `perch teleprompter toggle-play` |
| `teleprompter.speed` | `wpm` | safe | sets the Pace mode speed; a value outside 60 to 300 is held to the nearest end, steps of 1 are allowed | `perch teleprompter speed --wpm 160` |
| `teleprompter.jump` | exactly one of `sentences` or `sections` | safe | moves by whole sentences or sections (headings); negative goes back; held to 1000 either way | `perch teleprompter jump --sentences -1` |
| `teleprompter.open` | `name` or `id` | safe | opens a library script: by id, else by name (any case), else by the one name that contains the text; several matches or none is an error that lists no titles | `perch teleprompter open --name "Team update"` (`--script-id` for an id) |
| `teleprompter.load` | `file` (a full path; `~` is the home folder) or `text` (at most 1,000,000 bytes of UTF-8, the cap every way in shares: see below), and an optional `title` | guarded | reads the file (as the page's Import does, so the script remembers its file) or takes the text as a new library script with no source (a recent, pruned 30 days after it was last opened unless pinned), and shows it | `perch teleprompter load --file "$PWD/talk.md"` |

`teleprompter.open` and `teleprompter.load --file` read the library or the file off the main thread (the event tap shares the main run loop): the library is read and the script built on the service's own serial queue, the file is checked (even whether it exists) and read on `ScriptImporter.queue`, and the result is applied on the main thread only if nothing else was opened, deleted or quit meanwhile. `teleprompter.load --text` and `teleprompter.show` reply at once; the script is built in the background and the window says "Loading…" until it arrives. A missing file replies "There is no file at that path." (not found).

Every way a script comes in shares one cap of 1,000,000 bytes of UTF-8 text (`ScriptLimits`, about 170,000 words): a file import (the text taken out of the file, so a large Word or PowerPoint file with little text is fine), a PDF's text layer, Paste and Command-V, a drop, `teleprompter.load --text` and `--file`, and a reload from the file. Anything longer is refused with "That script is too long to load (the limit is 1 MB of text)." From the server and the CLI the reply waits for the result (up to 12 seconds, then "still working on it" and the result is shown on screen instead); a failed read replies with the importer's own message (`ImportError`). From a link the reply says it has started, and a failure is shown on screen. Every entry point runs on the main thread, because `TeleprompterService` is not main-actor isolated.

## HTML decks (import and `load --file`)

An `.html` or `.htm` file that holds speaker notes gives only the notes, one `# Slide N` section per slide, never the slide text. `TextExtraction.deckNotes` (`Sources/RemapperCore/Teleprompter/TextExtraction.swift`, with the new formats in `DeckNotes.swift`) tries these in order and uses the first that finds any notes:

1. Session-deck: `data-notes` on `<section class="slide">` (the slide number is the section's position among the slide sections).
2. Notes written as HTML: reveal.js `<aside class="notes">`, any element whose class list has `notes`, `speaker-notes`, `speaker-note` or `presenter-notes`, and any element with a `data-speaker-notes`, `data-presenter-notes` or `data-notes` attribute (a `<section>` is left to format 1: its `data-notes` counts only on a `section.slide`). Matching is on class or attribute, never on `id` alone, and an element with no visible text is ignored, so the empty `<div id="notes">` and `<aside id="notes-panel">` panels that a deck's script fills in are not notes. The slide number is the order the notes appear in (an empty one takes no number). An ordinary web page that has a `class="notes"` element therefore gives only that element's text, not the page.
3. A talk track keyed by slide number in a `<script>`: `const SCRIPT = { 1: `...`, 2: `...` }` (the full spoken track a deck shows in its P teleprompter window). The name is `SCRIPT`, `TALKTRACK`, `TALK_TRACK`, `TELEPROMPTER`, `SPEAKERSCRIPT` or `SPOKENSCRIPT` in any case, declared with `const`, `let`, `var` or `window.`; each key is a slide number (quoted or not) and each value a string literal or an array of them. The key is the slide number, so a slide with no track leaves a gap, and a value that is only one bracketed instruction (`[Opening hold. Nothing to say here.]`) is dropped. The object ends at the first entry that is not a literal, keeping what was read.
4. Notes in a `<script>` (any type, so a JSON island counts): an object key `notes`, `speakerNotes`, `speaker_notes` or `presenterNotes`, with a string literal ('..', "..", or a template literal) or an array of string literals for a value. A per-slide `{ title, notes: `...` }` object gives one slide; a per-scene `notes: [ 'beat', ... ]` array gives one slide whose beats are joined with a blank line. Each key is one slide, in document order. A key counts only as an object member (a quoted key must follow `{` or `,`), not in a comment or after `.` or `-`. Escapes (`\n`, `\'`, `\u00e9`, line continuations) are decoded and inline tags (`<em>`, `<br>`) become text. A value that is not a literal (`R.def.notes[R.bt]`, a variable, a call) and a template with `${...}` in it are skipped.
5. A notes map keyed by slide number, tried last: `const NOTES = { 1: ['cue', 'cue'] }` (the quick cues of a deck's notes pane; a deck that has a `SCRIPT` uses that instead, because cues are shorter than what is said). Same reading rules as format 3, with the names `NOTES`, `SPEAKERNOTES`, `SPEAKER_NOTES` or `PRESENTERNOTES`.

A page with notes in none of these gives its visible text, as before. The scan is one pass over the bytes, so an unterminated string, an unclosed script or a very large page is safe.

## Links

`perch://teleprompter/open?name=Team%20update` (safe) opens a library script. Any other command works the same way (`perch://teleprompter/toggle-play`). `perch://teleprompter/load?file=...` is guarded, so a link may run it only when "Let links run any command" is on, as for `action.run` and `workspace.run`.

## Button actions

In the action catalogue under Tools (`ActionCatalog.swift`, after Zoom and Draw), each a system action dispatched in `SystemActions.swift`:

`teleprompterToggle`, `teleprompterPlayPause`, `teleprompterFaster`, `teleprompterSlower`, `teleprompterBack` and `teleprompterForward` (one step: a sentence or a paragraph, as the page's "A clicker press moves" says, `clickerStepsBySentence`), `teleprompterPrevSection`, `teleprompterNextSection`.

## Apple Shortcuts

Play or Pause the Teleprompter (play, pause, or play or pause), Show or Hide the Teleprompter, and Open a Teleprompter Script (by name, with the library's names offered). They are actions only: the app already has the ten App Shortcuts phrases Apple allows.

## Home and Search

There is no Home quick action for the teleprompter yet: Windows holds its Home catalogue to the Mac's id for id and has no list of Mac-only tiles, so a Home shortcut waits until Windows has a teleprompter. The Presenting hub tile and the menu bar rows are the ways in. Search finds the Teleprompter page and its main settings (mode, pace, clicker step, text size and colours, hiding from screen sharing, Voice mode, shortcuts); the commands that need an argument (`speed`, `jump`, `open`) are not offered as palette commands.

## State

`GET /v2/state` has `teleprompter: {showing, running, mode, script?}`: whether the window shows, whether it is running (or counting in), the mode (`manual`, `pace`, `voice`) and the open script's title. Never its text.

## Settings

The settings registry describes every field of `TeleprompterSettings` in `docs/schemas/settings/teleprompter.json` (45 keys, all Mac only): the hot keys as `teleprompter.keys.<name>.keyCode` and `.modifiers` for `show`, `playPause`, `faster`, `slower`, `back`, `nextSection`, `voice` and `clickThrough` (guarded, as every shortcut is); `mode`, `wpm`, `opacity`, `fontSize`, `lineSpacing`, `sideMargin`, `textColor`, `backgroundColor`, `mirror`, `guideBand`, `clickThrough`, `excludeFromCapture` (guarded: turning it off would show the script in a share), `countdown`, `snapToTop` (off by default: a window that jumps back after you drag it looks broken until you know why), `clickerStepsBySentence`, `voiceModel`, `microphoneID`; and the cleaner's switches and lists as `teleprompter.cleaner.*`. Ranges are the model's `clamped` limits. Regenerate the tables with `python3 tools/gen_settings_tables.py` after changing the fragment.

## Sync

The shared item is `global/teleprompter` (Mac only), synced and backed up like the other presenting tools. Windows does not read it and carries it through untouched. The scripts themselves are not synced: they live in Application Support (`TrackballRemapper/Teleprompter`).

## Opening and saving

A reopened script carries on from its saved place. "Start from the top" is in the window's section menu (it is there even when the script has no headings), on the Teleprompter page under the open script (which shows the place, for example "Resume at 42%"), and on the Home key once the window has been clicked (End goes to the end). `teleprompter.jump --sentences -1000` also gets back to the top of most scripts. Saves of the place (every few seconds while Pace runs, and on pause, hide, a change of script and quitting) are written on a background queue, the latest one winning; a library read waits for them first, and quitting waits for the last one. A file or text dropped on the window, or Command-V while it is key, makes a new script as the page's drop and Paste do; a drop never makes the window key or brings Perch forward.

## Following your slides (2.23.0)

**Follow my slides** (off to start) moves the script to the matching `# Slide N` heading as you press Page Up, Page Down or the arrow keys in another app, which is what clickers send. The keys still reach your slideshow. It works only while the teleprompter shows and the script has slide headings (imported PowerPoint notes do).

* Perch counts clicks, so a slide with animations needs several clicks and throws the count off. Jump by section (window menu or the Next section shortcut) to correct it.
* A slide with no notes has no heading: the script stays put and the count carries on.
* The count starts at slide 1 from the top of the script, and is not limited to the slides that have notes. Keys with Ctrl, Alt, Command or Windows held, and keys typed into Perch itself, do not count.
* While it is on, arrow keys used in any other app move the script too.
* Hidden PowerPoint slides are not counted; their notes come in under a "Hidden slide" heading. Decks imported before 2.23.0 keep their old numbers, so import them again.
* HTML decks other than session decks (`<section class="slide">`) are numbered by note, not by slide, so following goes wrong if a slide has no notes. Edit the headings to match the slide numbers.

## Cue badges

`[PAUSE]`, `[DEMO ...]` and `[NEXT SLIDE]` show as amber, purple and blue badges. Other directions keep the plain style. Voice mode does not expect you to read any of them.

## Not yet tried by hand (2.23.0)

The Windows badges were rendered to a picture. Not tried: following a real slideshow or clicker, the Home tile and the settings row. Nothing on the Mac has been compiled.
