# Backup & Sync, History and Health (Perch.Sync)

The Windows port of the Mac app's Backup and Sync, History and Health. Projects: `Perch.Sync.Core` (pure logic, tested), `Perch.Sync`
(Windows glue and pages), `Perch.Sync.Tests` (102 xunit tests).

## What it does

* **Backup & Sync** (global page, order 800).
  * Backup: writes `.perch` files, the same plain JSON the Mac writes. Folder defaults to Google Drive `Apps\Perch` when a Drive "Apps"
    folder is found (a `G:\My Drive` style drive letter, `%USERPROFILE%\My Drive`, or `%USERPROFILE%\Google Drive`), otherwise
    `Documents\Perch Backups`. You can pick any folder. Optional daily automatic backup (off by default), keeping the newest N automatic
    ones. Restore shows a preview (added, changed, removed, in words), asks for confirmation, saves a whole copy of the config and each
    device's History first, and offers Undo afterwards.
  * Sync: WebDAV over https (http only to this PC, for testing). One `state.json` on the server, written with `If-Match` /
    `If-None-Match` so two machines never half-overwrite each other; the Mac's three-way merge per item; a first-sync choice (merge,
    use the synced copy, use this PC); a conflict list where you choose per item. Automatic: a change is sent 10 s after the last edit (at most a minute after the first unsent one),
    the server is checked every 2 minutes (a cheap conditional GET), 2 s after Perch's window comes to the front (not if a round ran in the last 30 s), and again 8 s after the PC wakes or unlocks (the host's SystemResumed event; any back-off is cleared); failures back off from
    1 minute doubling to 30. Marked **Experimental**, as on the Mac. Off until you turn it on.
* **History** (a page for every device): snapshots of what the shared config holds for the device (settings, pointer and scroll
  overrides, button profiles). Taken 8 s after Perch starts, 15 s after changes stop, and before every restore, plus ones you save by
  hand (never thinned out). Retention is the Mac's (all for 3 days, one a day to 60 days, one a week to 400 days). Restore is verified:
  the config is read back and compared with the snapshot, and anything still different is listed.
* **Health** (a page for every device): checks over the config (nothing mapped, the same control set twice, a Mac-only shortcut, an empty
  app profile), battery history and estimate, a report-rate test, and (keyboards only) opt-in key use.

Everything is applied through `host.UpdateConfig` on a copy (`ConfigStore.Decode(ConfigStore.Encode(host.Config))`), never by writing the
file, so members this code does not know survive.

## Safety

* Nothing leaves this PC unless you switch sync on (address, username and password typed by you) or press Back up now / switch on the
  daily backup. Nothing is written to a device by any of this.
* The sync password and backup passphrase go in `host.Secrets` under the Mac's names, `sync-webdav` and `backup-passphrase` (DPAPI, this
  Windows account only). They are never logged, never in a settings file, never in a backup. Addresses with a user name or password in them
  are refused. Logs hold item counts and error kinds, never URLs, file contents or secrets.
* A restore or a change from the server always takes a safety copy first (`%APPDATA%\Perch\safety`, newest 10 kept) and a History snapshot
  of each device. Undo is on the page.
* Items from a Mac that this PC does not model (`keyboard/*`, `registry/*`, anything newer) are kept aside untouched in
  `sync\foreign-items.json` and sent back as they were, so syncing from Windows never deletes a Mac's keyboards or device names.

## Compatibility with the Mac (proved, not assumed)

The `.perch` format, the cipher and the `state.json` format are byte-compatible. How it was proved (see
`tests/Perch.Sync.Tests/Fixtures/README.txt`): a throwaway Swift package outside the repo compiled the Mac app's real `RemapperCore`
(`PerchBundle`, `SyncDocument`) and wrote fixture files; these tests then

1. open the Mac's sealed bundle (real 600000 PBKDF2 rounds, AES-256-GCM, a non-ASCII passphrase) and recover the macros exactly;
2. read each Mac file and write it back **byte for byte** (so key order, spacing, `\/` escapes, dates to the second and base64 all match);
3. build a bundle from the same items and get the Mac's plain file byte for byte;
4. the reverse: files written by this code (sealed bundle with the real parameters, plain bundle, `state.json`) were opened by the Mac
   code (`PerchBundle.read`, `macros(passphrase:)`, the `SyncDocument` decoder) and decrypted correctly; a wrong passphrase was refused.

Cipher, for the record: PBKDF2-HMAC-SHA256, 32-byte key, 16-byte random salt, 600000 rounds (the file records its own count; 1 to 5 million
accepted); AES-256-GCM with a 12-byte nonce; the stored box is nonce + ciphertext + 16-byte tag; authenticated data is
`"perch-backup/macros/1"` + the salt bytes; passphrase is UTF-8. Dates are `yyyy-MM-ddTHH:mm:ssZ` (Swift will not read fractions).

## What is stored on this PC (`%APPDATA%\Perch`)

| Path | What |
|:--|:--|
| `sync\settings.json` | server address, user name, headers, whether it is on, this PC's id. No password. |
| `sync\base.json` | what this PC and the server last agreed on (items and ETag). |
| `sync\backup-settings.json` | backup folder, daily on or off, how many to keep. |
| `sync\foreign-items.json` | Mac-only items carried through untouched. |
| `sync\item-shadow.json` | remembers the text an item arrived as, so a re-encoded copy is not sent back as a "change". |
| `safety\config-before-*.json` | whole-config safety copies (newest 10). |
| `history\<device>\*.json` | History snapshots. |
| `health\battery-<device>.jsonl` | battery readings, the Mac's format (read by Health, appended by whoever can read a battery). |
| `health\keys-<device>.json` | key use: a total per key per day, the Mac's format, pruned to 120 days. No order, no text, no time of day. |
| `health\key-use-settings.json` | which keyboards have key counting switched on (off by default). |
| `secrets.dat` | (shared) holds `sync-webdav` and `backup-passphrase`, DPAPI-encrypted. |

## Testing it on the PC, step by step

### A. Local only (no network, nothing leaves the PC)

1. Open Perch, then **Backup & Sync**. The banner says "No backup yet" and the chip says "Sync off". The Sync section says it is off.
2. Press **Back up now**. A message names the folder. Open the folder: one `perch-backup-<date>-<pc>.perch`. Open it in Notepad: readable
   JSON with `"format" : "perch-backup"`. No `sealedMacros` (Windows reads no macros).
3. Make a change in Perch (a button binding or a device setting). Press **Back up now** again, then under **Recent backups** press
   **Restore...** on the older file. The preview should list your change as "changed". Press **Restore**, confirm. The setting goes back.
   Press **Undo this restore**: your change returns.
4. Open any device and its **History** page. Within ~15 s of a change there is an "After changes" snapshot. Press **Details**: it lists
   what differs from now in words, and never repeats typed text or commands. Press **Save a snapshot...**, give it a name, then change
   something else, open it, **Restore this...**, confirm. The page says "Read back from the config: it matches."
5. Open the device's **Health** page. The Set-up checks should read sensibly. Press **Test...** under Report rate and move a mouse in
   circles for 6 seconds: you get Hz for the mice Perch can tell apart (a mouse it cannot identify shows as such). This asks the host
   for the raw mouse feed for the length of the test only and lets go afterwards, so the Pointer feature goes back to not producing it.
5b. Key use (open the Alice's Health page): switch on "Count my key presses on ...". Open Notepad and type a few keys: within about 2
   seconds the page shows the total, "Most pressed" bars and percentages rise. Hold a key down: it counts once. Click into a password box
   (a sign-in field, a browser password field) and type: the counts do not change. Hit one key very fast twice, or use a worn switch:
   "Keys that may type twice" lists it (a down within 30 ms of that key's own release); otherwise it says "healthy switch". Try the 7/30/90
   day picker and **Reset counts** (asks first). Restart Perch: the counts are still there (saved every minute, and on switching off and
   on exit; look at `%APPDATA%\Perch\health\keys-<kind>.json`: only key numbers and daily totals). Switch it off: counting stops and the
   file stops growing. Sign-in screen and apps run as administrator are not counted.
6. Daily backup: switch it on; one `perch-auto-...` file appears (within a minute); switching it off and on again does not make a
   second one the same day.
7. Mac files: copy a `.perch` made by the Mac app into the backup folder; it appears under Recent backups. **Restore...** shows its
   preview; Mac keyboards and device names show "kept aside". Cancel if you do not want to apply it. If it has sealed macros, type its
   passphrase in the box: after Restore the page says the passphrase opened them (they are not applied on Windows).

### B. A throw-away server on this PC (still nothing leaves it)

1. Run any WebDAV server on loopback, for example `rclone serve webdav C:\temp\perch-dav --addr 127.0.0.1:8080 --user paul --pass test`.
2. In Backup & Sync, **Set up the connection...**: address `http://127.0.0.1:8080/perch-sync`, user `paul`, password `test`, then
   **Test connection**. Expect: reach the folder (it makes it), write, safe-overwrite check, read back, clean up. If the server cannot refuse
   a stale write the page says Perch will double-check before each write; that is fine.
3. **Save and turn on sync**. The first round creates `state.json`; the banner reads "Started the synced copy from this PC".
4. Change a setting and wait 10 s (or press **Sync now**): "Sent 1 change". Open `C:\temp\perch-dav\perch-sync\state.json`: readable JSON.
5. Edit `state.json` by hand (change a `dpi` value inside an item, bump `revision`) and press **Sync now**: "Received 1 change", and the
   setting changes. **Undo the last change from the server** puts it back.
6. Stop the server and press **Sync now**: a plain error ("Could not reach the server") and a gentle slow-down for automatic tries.

### C. Against the real server (https://sync.omalley.biz/perch-sync, user paul)

1. **Set up the connection...** (the address and user are pre-filled), type the password, **Test connection**, then **Save and turn on sync**.
   The password is kept encrypted for your Windows account.
2. If the Mac has already synced, this PC meets an existing copy: you get "Choose which copy to keep" and nothing has changed on either side.
   Pick **Use the synced copy** (Windows then looks like the Mac) or **Merge both**. Merge can raise conflicts for the shared button list, which is expected.
3. Check the Mac still sees its keyboards and device names after Windows has synced (the Mac's Backup & Sync page, then Sync now): they must
   still be there. This is the main thing to look for.
4. Change the same setting on both machines before either syncs: the second to sync gets a conflict list; choose per item; nothing is sent
   until you do.
5. Put the PC to sleep and wake it: a round runs about 8 seconds later.

## What to check (things only the PC can show)

* The pages in light and dark and at a small window width; the connection form's typed text survives a background status refresh.
* The folder and file pickers (they use `OpenFolderDialog` / `OpenFileDialog`).
* Google Drive detection on the PC's actual layout (it looks for `X:\My Drive\Apps`, `X:\Google Drive\My Drive\Apps`,
  `%USERPROFILE%\My Drive\Apps`, `%USERPROFILE%\Google Drive\My Drive\Apps`, `%USERPROFILE%\Google Drive\Apps`).
* That `host.UpdateConfig` from the sync thread's `RunOnUi` round-trip does not make the engine reload the file and echo `ConfigChanged`
  in a way that matters (a stray extra "up to date" round is harmless).

## What needs other features (documented, not done)

* **Battery readings** (Health): this feature only reads `health\battery-<device>.jsonl`. A feature that learns a battery level (Logitech)
  should append lines like `{"charging":false,"date":1800000000,"percent":80}` (date in Unix seconds), at most one every 30 minutes unless
  the level changes. `BatteryStore.Record` in `Perch.Sync.Core` does this and applies the same rule; Logitech would need a reference to
  `Perch.Sync.Core` or to write the line itself.
* **Keyboard macros** (Backup): `SyncFeature.MacroProvider` is a hook that, if set, makes backups carry macros sealed with the saved
  passphrase. Nothing sets it today (Windows Perch reads no macros). Sealed macros in a Mac backup are opened to check the passphrase only.
* **Keyboard hardware state in History** (keys, knobs, lighting): needs the Keyboards feature to expose it. `DeviceSnapshot.Keyboard`
  carries any JSON it is handed, but nothing supplies it.
* **Key use heatmap and "never pressed"**: left out. They need the keyboard's base-layer key codes, which only the Keyboards feature reads from the board; the definition shipped for the Alice has the geometry but no default key codes. Counts are named with `QmkKeycode.Label` from `Perch.Keyboards.Core`.
* **Device names and photos** (`registry/*`): carried through untouched, not applied.
