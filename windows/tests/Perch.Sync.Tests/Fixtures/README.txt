These files were written by the Mac app's own code, not by the Windows project.

How they were made (a throwaway Swift package outside the repo that compiles Sources/RemapperCore from the Mac app and calls
PerchBundle.make and the SyncDocument encoder):

  sealed.perch       PerchBundle.make(items, macros, passphrase: "correct horse battery staple é")  -- the real 600000 rounds
  sealed-fast.perch  the same with passphrase "pw" and 1000 rounds (quick to open)
  plain.perch        no passphrase: no macros
  sync-state.json    a SyncDocument as the Mac uploads it to the WebDAV server

All with createdAt/updatedAt = 1790000000 (2026-09-21T14:13:20Z), host "Studio", appVersion "1.2.3".

The reverse direction (a file written here opened by the Mac code): run the tests with PERCH_SYNC_EXPORT_DIR=<folder> to write
from-windows.perch, from-windows-plain.perch and from-windows-sync-state.json, then open them with the Swift tool:
  Fixture open <folder>/from-windows.perch "correct horse battery staple é"
  Fixture opensync <folder>/from-windows-sync-state.json
