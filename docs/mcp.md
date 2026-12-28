# perch mcp

`perch mcp` is a [Model Context Protocol](https://modelcontextprotocol.io) server on standard input and output. An assistant on the same
computer starts it and can then use Perch. It opens no port of its own: each call goes to the running Perch over `/v2` with the token from
`automation.json`, so Allow automation must be on.

## Setup

The command is `perch` (on Windows the full path of `perch.exe` in the `cli` folder of Perch's install folder) with the argument `mcp`. For example:

```json
{ "mcpServers": { "perch": { "command": "perch", "args": ["mcp"] } } }
```

With Claude Code: `claude mcp add perch -- perch mcp`.

## Tools

* One per automation command, with `.` written as `_` (`audio_mute`, `scene_on`, `workspace_run`).
* `perch_state`, and `perch_routes` to list the rest of the API.
* `perch_api_read` (GET), `perch_api_change` (POST, PUT, PATCH) and `perch_api_delete` (DELETE) for everything else. Guarded commands and the last two tools are marked destructive, so that an assistant asks before using them.

## What it may do

Every tool is offered. **The assistant decides which calls need your approval**, so set that there. It can run workspaces and macros, change
devices and delete things; treat an assistant with these tools as able to do what you can do in Perch. Perch's tiers still apply: a destructive
route without `confirm` only says what would happen.

To offer less, add `--read-only`, or `--deny` with tool names or command ids (a trailing `*` matches the rest):

```
perch mcp --deny "perch_api_delete,desk-kvm.*"
```

Denying a command's tool also stops it through the `perch_api_*` tools, which do not reach `/v2/command`. Other `/v2` routes that do a similar
thing (running a workspace, for instance) are still reachable through them; deny `perch_api_change` to close that too.

## Not yet tried by hand

Not tried with an assistant against a real Perch. The Mac side has not been compiled.
