# The `perch` command line

`perch` controls a running Perch from a terminal or a script, on the Mac and on Windows, with the same commands and the same output. This page is the tour. The reference for every command is `perch help <command>`; the rules both platforms follow are in `docs/cli-api-v2.md`; the older commands and `perch://` links are in `docs/perch-automation.md`.

## Install and find it

* **Mac:** `Perch.app/Contents/Resources/bin/perch`. Settings, Automation has a button that links it into `~/.local/bin` (make sure that folder is on your `PATH`).
* **Windows:** `cli\perch.exe` in the install folder. Settings, Automation has an "Add to PATH" button.

`perch --version` prints the tool, the API and the Perch it found. `perch completion bash|zsh|fish|powershell` prints a completion script.

## Getting a token

You do not have to. Perch writes `automation.json` (port, process id, token) in its data folder while it runs, and the tool reads it. Settings, Automation shows the switches: **Allow automation** must be on. The token is for this computer and this user only. Never paste it into a script that is shared; the tool does not need you to.

* Perch is not running: exit 3 (`--launch` starts it first).
* The token was refused: exit 4. Perch may have restarted; try again.
* `PERCH_AUTOMATION_DIR=<folder>` or `--host-file <path>` points at another Perch (a scratch copy, a test).
* `perch doctor` checks every step and says what to fix.

## Output, formats and exit codes

* No flag: lists are aligned tables, `show` commands print `key: value`, actions print one sentence.
* `--json` prints the reply's data as one JSON document; `--envelope` prints `{ok, data|error, meta}`. On an error `--json` prints the error object to stdout and the exit code still says what happened. `-q` prints only ids (lists) or nothing (actions). Older commands (`perch set`, `get`, `state`, `macro`, `workspace run`, the feature toggles) keep their old `--json` shape (`perch help json`).
* Exit codes: 0 done; 1 failed or a job finished `partial`; 2 usage; 3 Perch not running; 4 not authorised; 5 validation; 6 permission or tier; 7 not on this platform; 8 not found; 9 timed out; 10 conflict or busy; 11 cancelled; 12 ambiguous; 13 needs `--yes`. `perch help exit-codes` prints the table.
* Unknown options and extra words are errors (exit 2) with a "did you mean" hint.

## Names, ids, tiers and `--yes`

A workspace, macro, device or backup is found by id, then exact name, then a name that starts with what you typed (`perch help ids`). Several matches is exit 12 and the candidates are listed; `--fuzzy` also matches any part of a name, `--exact` stops at the exact name. Quote names with spaces. Names can change; ids do not, so keep the id from `list --quiet`.

Every command has a tier (`perch help tiers`). **safe** commands read or toggle harmless things. **guarded** commands run things, write hardware or move data; a `perch://` link may run one only when "Let links run any command" is on (leave it off). **destructive** commands (delete, restore, forget, reset) are for a person at the token only: at a terminal they ask "... [y/N]", in a script they print what they would do and exit 13 until you add `--yes`. Most take `--dry-run` to show the plan first.

## Jobs

Anything slow (running a workspace or macro, a backup, a sync, a history restore) starts a job and prints `Accepted job j_...`. Add `--wait` to follow it: progress on stderr, results on stdout, and the exit code is the outcome (`--timeout` bounds the wait, default 60 s; the job keeps running). `perch job list|show|wait|cancel`.

## The commands

* **Toggles and the old forms:** `perch keep-awake on --minutes 30|--until 5pm|--app Keynote`, `focus-dim`, `hide-desktop`, `mirror`, `keystrokes`, `cursor-ring`, `spotlight`, `always-on-top` with `on|off|toggle`; `perch zoom show`, `draw show`, `break start|stop`, `perch perch pause|resume`; `perch state`, `perch commands`.
* **Settings:** `perch setting list|describe|get|set|reset|validate|apply|diff|export|import` (`perch help settings`).
* **Workspaces and macros:** `perch workspace list|show|create|run|plan|capture|export|import ...`, `perch macro list|show|run|stop|export|import ...`.
* **Windows and displays:** `perch window snap left`, `perch window place`, `perch display list`, `perch action list|run`.
* **Keep Awake status and schedules:** `perch keep-awake status`; `perch keep-awake schedule list|add|remove|enable|disable`.
  ```
  perch keep-awake schedule add weekdays 09:00 to 17:00
  perch keep-awake schedule add --days sat,sun --from 10:00 --to 12:30
  perch keep-awake schedule list
  perch keep-awake schedule disable 2
  ```
  A schedule's number is its position, not an id: list again after a removal.
* **Backup and sync:** `perch backup list|inspect|now|restore`, `perch sync status|now`.
  ```
  perch backup now --wait
  perch backup inspect "Perch 2026-10-20"       # what restoring it would change
  perch backup restore "Perch 2026-10-20" --dry-run
  perch backup restore "Perch 2026-10-20" --yes --wait
  ```
  A restore saves your settings first and a snapshot of each mouse, sets keyboards aside and never writes them, and opens sealed macros only with the passphrase saved on this computer. **No command takes a passphrase, a password or a sync address's credentials**; setting up sync, its folder and the backup folder stay in the app and in the guarded `computer.sync.*` and `computer.backup.*` settings. `perch sync status` shows the server's host name only.
* **History:** `perch history list|snapshots <device>|show <device> <snapshot>|save <device> --note ...|restore <device> <snapshot> --yes`.
* **Health:** `perch health list|show <device>`: battery, the hours-left estimate, and (only for a keyboard whose owner switched key counting on) total key presses. Never which keys, never what was typed.
* **Home:** `perch home list|set --actions keep-awake,mirror,workspace:<id>|reset`.
* **Mirror and the break timer:** `perch mirror cameras`, `perch break status`.
* **Events:** `perch events --filter job.updated,device.* [--since N] [--count N] [--timeout 30s] [--json]` (`perch help event-stream`). Types: `feature.changed`, `job.updated`, `device.connected`, `device.disconnected`, `display.changed`, `setting.changed`, `workspace.changed`, `macro.changed`, `home.changed`, `sync.changed`, `backup.created`. Payloads are in `docs/schemas/event.schema.json`. Perch keeps the last 500; if you ask for older ones it says events were lost and you read the state again.

## Scripting recipes

```sh
# Run a workspace and wait for it; stop the script if any app failed
perch workspace run "Morning setup" --wait || echo "something did not open" >&2

# The id of a macro, then its JSON
id=$(perch macro list --quiet | head -1); perch macro show "$id" --json | jq '.steps | length'

# Back up before a risky change, and keep the file name
perch backup now --wait --json | jq -r '.result.backup.name'

# React to something: print each finished job
perch events --filter job.updated --json | jq -c 'select(.data.job.state=="succeeded") | .data.job.kind'

# Wait for a job you started earlier
perch job wait j_0b8d5e1c4a7f4e3c9d2a6b1f8e7c3a50 --timeout 120

# Try a destructive change without doing it
perch backup restore "Perch 2026-10-20" --dry-run --json | jq '.wouldChange'
```

## Security notes

* Every call needs the token, and a request with an `Origin` or a wrong `Host` is refused, so a web page cannot drive Perch.
* "Let links run any command" is the one switch that widens what a `perch://` link may run. Leave it off. The doctor warns when it is on.
* Destructive commands never run from a link or Shortcuts. Secrets (sync password and headers, backup passphrase, the token) are never returned, exported, logged or settable through the API. `perch log tail` and every sync message are filtered: tokens, passwords, passphrases, headers and the user and password of a URL are replaced by `***`.
* Automation switches (Allow automation, links) can be read but not changed from the command line.

## Troubleshooting with `perch doctor`

`perch doctor` runs checks on this side (the discovery file, the process, the token, the versions) and on Perch's side: automation switches, the macOS permissions (Accessibility, Input Monitoring, Screen Recording) or on Windows elevation and Logi Options+ or Mouse Assistant, the config file, displays and devices, the token file, the input engine, devices that could not be opened, mirrored displays, sync reachability (host only, no credentials), the backup folder, and the log and disk. Each warning or failure prints a `fix:` line, and on the Mac a pane to open.

* `perch doctor --check perm` runs only the checks whose id is `perm` or starts with `perm.` (comma separated lists work); the exit code follows those.
* `perch doctor --strict` makes warnings fail. Exit 0 healthy, 1 a check failed, 3 Perch not running (the client checks still print).
* `perch doctor --fix` takes only the safe, reversible fixes: it removes an `automation.json` left behind by a Perch that has quit (Perch writes it again when it starts). Everything else prints its manual step.
* `perch log tail --lines 200 --grep hid` prints the end of Perch's own log with secrets taken out. It needs Perch running; the doctor says where the file is.
