# Backup and sync (2026-10-17)

Decided with Paul after the Absorb study (docs/research/2026-10-17-absorb-study.md). Ideas taken, no code: Absorb is GPL-3.0.

## Why not Absorb's approach
Absorb syncs one JSON file with a blind PUT and last-writer-wins. Two devices silently overwrite each other, and a new device can push its defaults over the server before pulling. Perch keeps the shape (one file, a folder you already run, Basic auth, a status line, a "test connection" with diagnostics) and replaces the semantics.

## Model
- State is a flat map of named items (`SyncItems`). A merge works on items, against `base`: the last state both sides agreed on.
- `SyncMerge`: both equal, keep; only one side differs from base, take that side; both differ, conflict (nothing sent until answered).
- `SyncEngine`: GET (conditional on the stored ETag), merge, PUT with `If-Match`; `If-None-Match: *` to create. 412 means re-read and merge again (four tries). A missing remote file is recreated, not read as "everything was deleted". A newer schema is refused.
- First sync with an existing remote copy never writes until the person chooses merge, synced copy, or this Mac. The choice is remembered until the first round completes, so a conflict part-way does not ask again (found in live testing).
- Registry items carry only name, maker and button names, so Macs that differ in ids, photos or source never ping-pong.
- Keyboards are set aside as "waiting" and applied by the person through `ConfigHistory.restore`. A waiting copy counts as this Mac's value, so not deciding never sends the stale state back over the newer one.

## Safety
https only (loopback excepted), redirects not followed, password in the Keychain only, macros never synced, 4 MiB cap, a full config copy before any apply with Undo.

## Backup file
`perch-backup` v1, items as above, macros only in an AES-GCM box keyed by PBKDF2 (600k rounds, random salt, header authenticated). Read validates format, version, size and iteration cap.

## Findings from live testing
1. Choice forgotten across a conflict round (fixed, `firstChoice`).
2. Same-minute backups overwrote each other (fixed: seconds in the name, plus a uniqueness check).
3. After a 304 the engine re-stamped every entry's writer and time (fixed: re-read before writing).
4. History snapshots do not cover global settings, so an apply was not undoable for them (fixed: safety copy and Undo).

## Not done
Real two-Mac run, run against the production server, sealed-macro round trip with a real keyboard's macros, per-setting reset, searchable settings, per-device accent colour.
