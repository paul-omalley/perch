# Configuration, backup, and sync

[All docs](../README.md) · [Home](../../README.md)

## The config file

On the Mac it's `~/Library/Application Support/TrackballRemapper/config.json`. If there's a syntax error, Perch logs it and runs on defaults, without overwriting your file.

The folder says `TrackballRemapper` because that was the first version's name. It stays so your permissions and settings carry over.

## Backup

**Backup & Sync > Backup** saves a readable `.perch` file. You can have it run daily. Restoring shows you what will change first, and saves a copy of your current settings.

Keyboard macros are only included if you set a passphrase, which encrypts them. If you lose it, those macros can't be recovered.

## Sync (experimental)

Keeps several computers the same through a WebDAV folder you host, over `https`.

- The first sync asks whether to merge, use the synced copy, or use this computer.
- If the same thing changed in two places, you're asked which to keep.
- Keyboards are never written to automatically. Changes wait for you to apply them.
- Use the same Perch version everywhere.

It hasn't been run across two real Macs yet.

On an unsigned Mac build you may get a Keychain prompt after each update. Choose **Always Allow**.
