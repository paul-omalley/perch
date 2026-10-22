# Automation on Windows

Perch for Windows can be controlled from scripts, links, Power Automate Desktop and the Stream Deck. The full contract (the same on Mac and Windows) is `docs/perch-automation.md` in the repository; this is the Windows side.

## What runs

- A small control server inside Perch.exe, listening on `127.0.0.1` only (port 47615, or another free port). It needs a token on every request except `/ping`, refuses any request with an `Origin` header (a web page) and any `Host` that is not this PC.
- `%APPDATA%\Perch\automation.json` (port, token, process id) is there while Perch runs. `%APPDATA%\Perch\automation.token` keeps the token between runs; only your Windows account can read both. Make a new token from Settings, Automation.
- `perch.exe` is the command-line tool. It is in the `cli` folder inside Perch's install folder (`%LOCALAPPDATA%\Perch\current\cli\perch.exe` for the installer), not beside Perch.exe: Windows file names are not case sensitive, so the two would be one file. Settings, Automation can add the `cli` folder to your PATH.
- `perch://` links: Perch registers the protocol for your account only (`HKCU\Software\Classes\perch`). A link starts `Perch.exe --link "perch://..."`, which hands the link to the running Perch through a private named pipe and exits without a window. If Perch was not running it starts and then runs the link.

## The switches (this PC only, never synced)

| Switch | Default | |
|:--|:--|:--|
| Allow automation | on | the server and the files above |
| Allow perch:// links | on | safe commands only |
| Let links run any command | off | also button actions and macros |

## Examples

```
perch keep-awake on --minutes 30
perch keep-awake on --until 5pm
perch keep-awake on --app Teams
perch focus-dim toggle
perch set scroll.direction natural
perch get scroll.smooth
perch action snapLeft
perch macro "Morning setup"
perch state
```

Exit codes: 0 done, 1 refused or failed, 2 bad usage, 3 Perch is not running, 4 not authorised. `--launch` starts Perch first (it finds Perch.exe one folder above the tool, or the program `perch://` links run); `--json` prints the raw reply.

Power Automate Desktop: a "Run application" step with `perch.exe` and the arguments above, or "Run PowerShell script" with `Start-Process "perch://focus-dim/toggle"`.

Stream Deck: install the Perch plugin (`streamdeck/` in the repository); it reads `automation.json` by itself.

## Not run on a real PC yet

The server, the registry registration, the named pipe, the Settings page and the PATH button have only been built and tested on a Mac (the server, the tool and the link rules are unit-tested there, and the trimmed single-file tool was run against a live server). Try `perch ping`, a `perch://` link from the Run box (Win+R), and the Stream Deck buttons on the PC.
