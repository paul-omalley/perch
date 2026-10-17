# Absorb study (2026-10-17)

Source: github.com/pounat/absorb (Flutter/Dart, GPL-3.0, v1.12.0, 750 stars), an Audiobookshelf client for Android and iOS. There is no native Mac build; `/Applications/Absorb.app` on Paul's Mac is the iOS app running on Apple Silicon. **Licence rule for Perch:** take ideas and measurements, never code. Re-implement from scratch in Swift.

## What it really is
Card-based audiobook player ("Absorbing"), library shelves, stats, a very large settings screen (12 sections, about 107 searchable settings), car mode, Chromecast, CarPlay, widgets, offline downloads, multi-account, admin tools, ebook/PDF reader, optional on-device transcription. Privacy policy: no analytics, no third parties beyond the user's own server and a few public metadata APIs.

## The settings sync, as it actually works
- It is **not** a general WebDAV client. One JSON file (`absorb-settings-<16 hex of sha256(account)>.json`) in a folder the user already made, written with a blind HTTP PUT, read with GET, Basic auth plus optional custom headers (for proxies such as Cloudflare Access). No PROPFIND, MKCOL, ETag or locks. Labelled "Experimental" in the UI.
- Payload = the backup reduced by a hard-coded **allowlist** of 23 keys, with per-key reasons in comments (accounts and pending ledgers excluded; device-local settings stripped in both directions; TLS-trust option never synced so a tampered file cannot disable verification). 2 MiB cap.
- Change detection: SHA-256 of canonical JSON (sorted keys, timestamp excluded) compared with the hash of the last upload. Pull applies only if the remote timestamp is newer than last seen.
- Triggers: 20 s debounce after a change, 45 s poll (a free local hash compare), on foreground (push unsent, pull, push), on background. Exponential backoff 1 to 30 min on failures; manual actions ignore it.
- Conflicts: whole-file last-writer-wins on a device-clock timestamp. No merge, no prompt. After restoring a backup, a "Which copy should sync keep?" dialog.
- UX worth copying: live status ("Last synced 5 min ago") on the settings row and a banner; "Test connection" with a copyable diagnostics dialog (method, URL, status, redirect, body snippet); an explicit "what travels" sentence; "Include login info?" defaulting to settings-only; a toast with a count of settings changed.
- Weaknesses: silent data loss between two devices; a brand-new device can push its defaults over the remote before pulling; secrets (WebDAV password, tokens) in plain preferences and in an unencrypted backup file; no automatic snapshot before a restore, no per-setting preview, no transactional apply; Test does not check write permission.
- Backup file `.absorb`: pretty-printed plain JSON, `version: 3`, `createdAt`, `appVersion`, about 110 flat settings plus small structured buckets and per-item maps; import ignores unknown keys and leaves missing ones alone.

## Design system (measured)
- Neutral near-black surfaces `#0E0E0E` base with tone steps `#141414 #181818 #1E1E1E #242424`; light `#F6F6F6` down to `#E0E0E0`. Colour only as a small accent from a seed (default `#7C6FBF`), either taken from the cover being played or one of 11 presets. A page-background vertical gradient from `accent@6%` (user slider 0 to 45%).
- Radii: cards 24 (1 px `accent@15%` border), standard 16, buttons 14, pills and chips 20, sheet top 24. No shadows: tone and hairline borders (`onSurface@8%`).
- Type: system font; the signature is the spaced light wordmark ("A B S O R B", tracking 4, light, small) over a heavy tight page title (700, tracking -0.5); tabular figures wherever numbers change; a huge hero number with small unit suffixes on Stats.
- Content-derived colour: card background is the cover blurred once (sigma 30, cached) under a three-stop black scrim (30/60/85%); accent from the cover's palette, rejecting a vibrant swatch whose population is under 40% of the dominant one; ink colour chosen by the luminance of the top 28% of the blurred image.
- Pressable feedback: scale 0.90 and opacity 0.4, instant in, 150 ms out. Toasts are a custom blurred pill, not a snackbar (2 s, or 6 s when it offers something to tap).
- Settings: collapsible section cards (one open at a time), state-aware subtitles, segmented pickers, sliders that save on release, and an in-settings search with jump-and-pulse (rank: title prefix, title contains, extras, section; AND over words; on selection the section opens, scrolls, and the row pulses for 1.8 s). No per-setting reset anywhere (a gap).
- Weaknesses to avoid: thin accessibility (few labels, 24% disabled text, 6 px dots, no reduce-motion handling), touch-only idioms (swipe-up, long-press tab quick actions).

## Plan agreed in principle (see the conversation for decisions)
Two tracks: (A) backup/restore file and safe settings sync for Perch; (B) interface polish borrowed from Absorb. Perch already has the pieces that Absorb lacks and needs: per-device snapshots with word diffs and verified restore (History), secrets awareness (macro text never shown), and plain JSON files.
