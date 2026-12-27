# Updates

**Check for Updates** (the Windows tray panel and menu, the Mac menu bar icon's right-click menu, and Perch Settings) asks GitHub for the newest release, only when pressed. Perch never checks on its own.

* **Windows** looks at `v*-windows` releases. After you agree, Velopack downloads the update and restarts Perch. A copy that was unzipped rather than installed, or a release without update files, gets a link to the download page.
* **Mac** looks at `v*` releases, downloads `Perch-<version>.dmg`, checks it against `Perch-<version>.sha256`, and opens it for you to drag across.
* Drafts and pre-releases are ignored. The check needs the repository to be public.
* The SHA-256 and Velopack's checks catch a damaged download. They do not protect against someone who can publish releases to the repository.

## Publishing a release the updater can use

Windows: run `PERCH_CLEAN=1 sh windows/tools/package.sh` with the Velopack CLI (`vpk`) available, then attach `Perch-Windows-<version>-Setup.exe`, `releases.win.json` and `Perch-<version>-full.nupkg` to a release tagged `v<version>-windows`. Releases are public: only a `PERCH_CLEAN=1` run produces the update files, and it keeps your settings and server address out of them.

Mac: run `scripts/package.sh` and attach the `.dmg` and `.sha256` to a release tagged `v<version>`.

## Not yet tried by hand (2.24.0)

No release with update files has been published, so downloading and installing has never run. Nothing on the Mac has been compiled.
