# Perch CLI and automation API v2 (the shared contract)

Status: contract for phase 0 of `docs/cli-coverage.md` section 5. Mac (Swift) and Windows (C#) are built from this page and must behave identically. Where this page and the code disagree, this page wins for anything new and section 1.3 lists what changes in old behaviour. `docs/perch-automation.md` and `windows/docs/automation.md` stay the description of API v1, which does not change (section 1).

Machine-readable parts live in `docs/schemas/` (JSON Schema draft 2020-12): `envelope`, `job`, `event`, `setting-descriptor`, `resources`, `export-file`, `cli-command`, `conformance-case`, and `macros` (the macros area's request and keyboard shapes). The display, window, action and target shapes the windows area returns are part of `resources` (there is no separate windows schema). Prose here says what they cannot.

Words used precisely: **must** is a conformance rule, **should** is a default a builder may change only by telling the other platform's owner.

---

## 1. Scope and compatibility

### 1.1 Rule

Everything that works today keeps working byte for byte: `/ping`, `/v1/state`, `/v1/commands`, `/v1/command`, `perch://` links, the Stream Deck plugin, the 12 Apple Shortcuts intents, the `perch` syntax in `docs/perch-automation.md` (`perch focus-dim toggle`, `perch set ...`, `perch get ...`, `perch action ...`, `perch macro ...`, `perch workspace run ...`, `perch state|commands|ping`) and the legacy exit codes 0 to 4.

### 1.2 Where the new API lives: `/v2`, not extra `/v1`

Chosen: a new prefix `/v2/...`, additive. Reasons: (1) `/v1` replies (`{ok, message, value, state}`, bare arrays from `/v1/commands`, `error` as a string) are frozen by the Stream Deck plugin, Shortcuts and old tools, and the new envelope cannot be added to them without breaking those; (2) a prefix lets `/v2` use strict argument checking, correct statuses and typed arguments without a flag; (3) one version string per prefix keeps the handshake trivial. `/v1/command` stays the engine for the legacy command ids and `/v2/command` is the same engine with the envelope. Both call one executor, so a toggle behaves the same either way.

### 1.3 Differences from today that this contract changes (and why they are safe)

| # | Today | v2 contract | Safety |
|:--|:--|:--|:--|
| 1 | Mac `/v1` returns 500 for user mistakes (unknown action id, missing workspace, paused); Windows returns 400 | Mac `/v1` returns 400 for those, as Windows does. `/v1` bodies are unchanged | The plugin and tool read `ok` and `error`; the Mac tool already maps 400 to exit 2. Run `streamdeck/test` after the change |
| 2 | Mac wrong method on a known path is 404, Windows 405 | 405 with an `Allow` header on both, in `/v1` and `/v2` | No client depends on it |
| 3 | `/ping` is `{app, version, platform}` | adds `apiVersion`, `apis` (section 1.4) | Additive |
| 4 | Unknown command arguments are ignored (`--minuts 30` turns Keep Awake on for the default time) | `/v2` and the new CLI reject unknown arguments (exit 2). Legacy CLI forms warn on stderr for one release, then reject; `--lenient` or `PERCH_LENIENT=1` keeps the old behaviour | Open question 4 |
| 5 | Workspace lookup: Mac takes id, exact name, or a name that exactly one workspace contains. Windows takes id or exact name | One rule on both (section 5). `/v1` keeps each platform's old lookup so nothing already working breaks; the new CLI and `/v2` use the new rule, with `--fuzzy` for the old "contains" | A Mac script that relied on "contains" needs `--fuzzy` (the error says so). Open question 2 |
| 6 | CLI help goes to stdout (Mac) or stderr with exit 2 (Windows) | stdout, exit 0, on both (section 12.2) | |
| 7 | Windows `--json` exits 0 when HTTP 200, Mac when `ok` | exit code always follows the error code table | |
| 8 | `macro.run` replies "Started" even when the player is busy | `/v1` replies `ok:false, error:"Too many macros are running."` (HTTP 409 on both); `/v2` returns code `busy` | Bug fix |
| 9 | Exit codes proposed in `docs/cli-coverage.md` 5.3 renumber 3 and 4 | Codes 3 (not running) and 4 (not authorised) keep today's meaning (section 3.4) | Compatibility beats tidiness |
| 10 | Device example id `usb-258a-0033` | There is no such id in the code. Device ids are the existing `DeviceKind` strings (section 5.2) | |
| 11 | The `error` text of a refused `/v1` call differs by platform (Mac "Not authorised." 401, "Not found." 404, "Refused." 403; Windows "Missing or wrong token.", "Unknown path.", "Wrong Host." and "Requests from web pages are not allowed.") | **Kept as each platform ships it.** `/v1` is frozen, so a script that matches the text keeps working; the status codes, the `{ok:false, error}` shape and the `Allow` header are shared. The conformance cases check `error` with `$string` | Only the text is platform-specific |

### 1.4 Version handshake

Version string: `"<major>.<minor>"`, this document is `2.0`. Minor bumps only add (routes, optional fields, enum members clients must tolerate). Major bumps break; there is no plan for one.

`GET /ping` (no token) returns, additively: `{"app","version","platform","apiVersion":"2.0","apis":["v1","v2"]}`. The tool reads it first:

* no `apiVersion`: an old Perch. The tool speaks `/v1` and offers only the legacy forms; any other command exits 7 (`unsupported-on-platform`) with the hint "This Perch is older than the perch tool. Update Perch."
* `apiVersion` major 2: use `/v2`. A minor newer than the tool's is fine; unknown fields and enum members are ignored.
* major above what the tool knows: exit 7, hint "Update the perch tool."

`GET /v2/capabilities` (section 11.2) is the full handshake: what exists on this platform and build.

---

## 2. Transport and server rules

Same on both servers. The existing hand-written HTTP/1.1 servers are kept (one request per connection, `Connection: close`) except that the two streaming routes hold the connection open.

| Rule | Value |
|:--|:--|
| Bind | `127.0.0.1` only, port 47615 or any free port; `automation.json` and `automation.token` as today (`docs/perch-automation.md`) |
| Auth | `Authorization: Bearer <token>` on **every** `/v2` route, including `/v2/events`. Never a token in a URL or query. Only `/ping` is open |
| Token compare | constant time over the full 64 bytes (both servers already do this). A failed check waits 250 ms before the 401 so loopback guessing is slow |
| Host check | `Host` must be exactly `127.0.0.1:<port>` or `localhost:<port>`, otherwise 403 (`permission-denied`, `details.reason:"host"`). This is the DNS rebinding guard |
| Origin and CORS | a request with an `Origin` header is refused with 403 (`details.reason:"origin"`), including `OPTIONS`. A request carrying `Sec-Fetch-Site` with any value except `none` is refused the same way. The server never sends `Access-Control-*` headers |
| Body | at most **5 MiB** on `/v2` (413, `invalid-argument`, `details.reason:"body-too-large"`). `/v1` keeps its limits (Mac 64 KiB, Windows 1 MiB). Bodies must be `application/json; charset=utf-8` (415 otherwise). Top-level request members are strict: an unknown member is `invalid-argument`. Members inside imported items are tolerant (section 10) |
| Timeouts | request line and headers within 10 s; body within 15 s; any non-streaming handler within 30 s, after which the reply is `timeout` (504). Anything that can take more than 5 s **must** be a job (section 6). A hop to the UI thread that does not start within 10 s fails with `busy` |
| Exceptions to the timeout | `GET /v2/events` (no overall limit, heartbeat every 15 s, a client that does not accept data for 15 s is dropped) and `GET /v2/jobs/{id}/wait` (up to its `timeout`, max 120 s). The Windows server's `ReceiveTimeout`, `SendTimeout` and 30 s `CancelAfter` must be lifted for these two routes only. The Mac server has no timeouts today and must gain all of the above |
| Connections | at most 32 at once and 8 event streams. Beyond that: 503, code `busy`, `Retry-After: 1` |
| Headers sent | `Content-Type: application/json; charset=utf-8` (`text/event-stream` for events), `Cache-Control: no-store`, `X-Content-Type-Options: nosniff`, `Connection: close` |
| Request id | the server makes `r_` plus 12 hex and returns it in `meta.requestId` and `X-Request-Id`. A client `X-Request-Id` (up to 64 of `A-Za-z0-9._-`) is used instead |
| Logging | one line per request: method, route template (not the path), status, milliseconds, request id. Never a body, query, header, token, setting value, macro step or window title. Secrets never appear in any response (section 8.4) |
| Threads | parsing, auth, validation and name resolution run off the main thread. Model reads and writes hop to the main thread (Mac main actor, Windows `OnUi`) for the shortest time and always through the same store the UI binds to (`SettingsStore.config`, `PerchEngine.UpdateConfig`). A handler never edits `config.json` itself |
| Dry run | any mutating route that lists `dryRun` in the table accepts `?dryRun=true` and then changes nothing and returns what would change |
| Lists | sorted by `name` (case-insensitive, ordinal) then id unless the area says otherwise (displays by index, windows front to back, actions in catalogue order). Query `limit` (default 200, max 1000) and `cursor`; reply `{items, next?}`. `data` is always an object |
| Times and durations | ISO 8601 with offset in JSON. Durations in JSON are integer milliseconds; the CLI also accepts `30`, `30s`, `2m` |

Channels. Every request has a channel that tier checks use: `token` (the HTTP server), `link` (`perch://`), `shortcut` (App Intents). Links and shortcuts do not go through `/v2`; they call the same executor and the same tier check (section 4).

---

## 3. Envelope, errors, statuses, exit codes

### 3.1 Envelope (schema: `envelope.schema.json`)

```json
{ "ok": true,  "data": { },  "meta": { "apiVersion": "2.0", "platform": "mac", "requestId": "r_3f9a1c20b7de", "revision": "9c2e-41" } }
{ "ok": false, "error": { "code": "ambiguous", "message": "More than one workspace matches \"Morning\".",
                          "details": { "candidates": [ ] }, "hint": "Use the id, or a longer name." },
  "meta": { "apiVersion": "2.0", "platform": "windows", "requestId": "r_58d0e4aa1c03" } }
```

`/v2` replies are always the envelope, including 401, 403, 404, 405, 413 and 500. Only `/ping`, `/v1/*` and the SSE stream differ.

### 3.2 Error codes, HTTP status, exit code

| Code | HTTP | CLI exit | Means |
|:--|:--|:--|:--|
| `invalid-argument` | 400 (405, 413, 415 for method, size, type) | 2 | The request is malformed: unknown or missing member, wrong type, bad JSON, unknown route member, unknown flag |
| `validation-failed` | 422 | 5 | Well-formed but not acceptable: out of range, not an allowed value, would break a rule (macro over 500 steps, duplicate name). `details.problems[]` lists each |
| `unauthorized` | 401 | 4 | Missing or wrong token |
| `permission-denied` | 403 | 6 | The OS permission or the automation switch the operation needs is off (Mac Accessibility, Screen Recording, Input Monitoring; "Allow automation"; Windows elevated window). Also the Host and Origin refusals |
| `tier-denied` | 403 | 6 | The caller's channel or the item's tier forbids it (a link calling a guarded command, a destructive command from a link, a secret) |
| `needs-confirmation` | 428 | 13 | A destructive request without `confirm: true` |
| `not-found` | 404 | 8 | No such resource, route, setting key or job |
| `ambiguous` | 409 | 12 | A name or prefix matched more than one item (section 5) |
| `conflict` | 412 | 10 | `If-Match` did not match the current revision, or an idempotency key was reused with a different body |
| `busy` | 409 (503 when the server is full) | 10 | A singleton job is running, the macro player is full, the UI thread did not answer in time |
| `unsupported-on-platform` | 501 | 7 | The feature is not available on this platform, build or device (section 11.2 says which) |
| `timeout` | 504 | 9 | A server-side operation exceeded its limit. The CLI also exits 9 when `--wait`/`--timeout` runs out |
| `cancelled` | 200 (it is a job state, not a failed request) | 11 | A job was cancelled. It appears as a job's final state and in CLI exit codes, never as the error of an HTTP request |
| `not-running` | 503 | 3 | Perch (or a subsystem such as sync) is not running. The CLI uses it when it cannot reach the server at all |
| `internal` | 500 | 1 | A bug or an unexpected failure. Never used for a user mistake |

Exit 1 is also used for "the job finished with status partial" (some items failed, section 6.4).

### 3.3 `details` by code

`ambiguous`: `{kind, ref, candidates:[{id, name}]}`. `not-found`: `{kind, ref}`. `validation-failed`: `{problems:[{path, code, message, allowed?, min?, max?}]}`. `needs-confirmation`: `{effects:[string], plan:{...}, undo?}` (what would happen, in the same shape a dry run returns). `conflict`: `{expected, current}` for revisions, `{reason:"idempotency-key"}` for keys. `busy`: `{jobId?}` of the job in the way. `permission-denied`: `{permission, pane?}`. `unsupported-on-platform`: `{feature, platform, reason}`. `tier-denied`: `{tier, channel, reason?}`. `timeout`: `{limitMs}`. `invalid-argument`: `{reason, member?, flag?, suggestion?}`.

### 3.4 CLI exit codes

| Code | Meaning | Source |
|:--|:--|:--|
| 0 | done | |
| 1 | general failure: `internal`, a job with status `partial`, anything unmapped | existing |
| 2 | usage: bad flags, missing arguments, `invalid-argument` | existing |
| 3 | Perch is not running (no `automation.json`, dead pid, nothing answering) | existing, **kept** |
| 4 | not authorised (token rejected, after one re-read of `automation.json`) | existing, **kept** |
| 5 | `validation-failed` | new |
| 6 | `permission-denied`, `tier-denied` | new |
| 7 | `unsupported-on-platform` | new |
| 8 | `not-found` | new |
| 9 | timed out (`timeout`, or `--wait`/`--timeout` expired; the job keeps running) | new |
| 10 | `conflict`, `busy` | new |
| 11 | the job was `cancelled` | new |
| 12 | `ambiguous` | new |
| 13 | `needs-confirmation` (re-run with `--yes`) | new |

This is the table in the brief with three changes: 3 and 4 keep today's meaning (so "not running" is 3, not 8), which moves "not found" to 8 and "ambiguous" to 12, and "needs confirmation" gets 13. `perch help exit-codes` prints this table.

---

## 4. Permission tiers

| Tier | Who may call | Extra |
|:--|:--|:--|
| `safe` | token, links (when "Allow perch:// links"), shortcuts | harmless toggles, display-only operations, reads |
| `guarded` | token; links only when "Let links run any command" is on; shortcuts with confirmation unless that switch is on (as today) | can run things, launch things, send keystrokes, move data off the machine, change what runs, write hardware |
| `destructive` (new) | **token only**, never a link or shortcut whatever the switches say | the request must carry `confirm: true` (body member, or `?confirm=true` for DELETE and for any route). The CLI sends it for `--yes` |

Destructive means: deletes, resets (including reset-all), `forget`, `restore`, and any import with `onConflict=replace` that overwrites at least one existing item. Importing that only creates is guarded.

Without `confirm`, the reply is `needs-confirmation` (428) with `details.effects` (plain sentences: "Deletes the workspace Morning and its 4 apps. 2 Stream Deck buttons name it.") and `details.plan` (what a dry run returns) and `details.undo` (how, for example "Settings, Undo" when the app's own `ConfigUndo` covers it, or `null`). A destructive route **must** take a safety copy through the app's own mechanism (`ConfigUndo.capture`, `PerchItems.saveSafetyCopy`) before it writes and say so in `data.undo`. From a terminal the CLI asks "Delete workspace Morning? [y/N]" when stdin and stderr are both a TTY and `--yes` is absent; otherwise it prints the effects and exits 13.

Tier of a request = the highest tier of the route, of every setting key it touches, and of an escalation rule (an import's `onConflict=replace`). Reads are `safe` except exports with `includeSensitive` (guarded). The server needs the token for every `/v2` call anyway, so reads need no extra tier. The tier of each route is in the endpoint table; the tier of each setting is in its descriptor; `/v2/commands` carries the tier of each RPC command (the 50 existing ids keep today's tiers: only `action.run`, `macro.run` and `workspace.run` are guarded).

Existing setting keys stay safe for links: the original ten (`scroll.direction`, `scroll.smooth`, `pointer.slowFactor`, `keep-awake.allowScreenSaver`, `focus-dim.mode`, `focus-dim.strength`, `keystrokes.showKeys`, `keystrokes.sound`, `keystrokes.volume`, `keystrokes.returnBell`) are `tier: safe` in the registry. Every other key defaults to guarded, so `perch://setting/set` can no longer reach new keys.

---

## 5. Identifiers and lookup

### 5.1 Stable ids next to names

Every resource has an `id` that never changes and is never reused, and (where it has one) a `name` that can. Replies always carry both.

| Resource | Id | Notes |
|:--|:--|:--|
| Workspace, workspace item | existing UUID string | |
| Macro | existing id (lower-case UUID) | |
| Device | the existing `DeviceKind` raw string: `istPro`, `mxMaster3S`, `trackpad`, `kbd-<vid>-<pid>`, `custom-<vid>-<pid>`. A detected device nobody registered: `usb-<vid>-<pid>` (4 lower-case hex digits each) | same strings are the keys of `deviceSettings` on both platforms |
| Display | Mac: lower-case CGDisplay UUID. Windows: `d-` plus 12 hex of SHA-256 of the monitor device path | name plus index is not stable (two identical monitors share a name) |
| Window | `w<number>`: CGWindowID (Mac), HWND decimal (Windows) | valid while the window exists |
| Action | the catalogue id (`snapLeft`, `firstThird`, ...) | |
| Setting | the dotted key | |
| Job | `j_` plus 32 hex from a CSPRNG | |
| Binding | derived, not stored: `<device>~<app>~<trigger id>`, with an empty device or app left empty (`istPro~~hidBit-6`, `istPro~com.apple.Safari~hidBit-6`) | the model identifies a binding by its scope and control, so the id is that, written out: it needs no migration, never disagrees with the file, and is the same on both platforms. It changes only when the binding's scope or control does (`binding set --trigger` says `previousId`). Trigger ids: `hidBit-<n>`, `key-<n>`, `wheel-up\|down\|tiltLeft\|tiltRight`, `control-0x<cid>`, `gesture-<n>` (`device controls` lists them) |
| Profile | `<device>~<app>` (an app id alone names that app's profile on every device) | |
| Keyboard board | the device id of the keyboard | |

### 5.2 One lookup rule (all `{ref}` parameters and all `ref` flags)

Given a text `ref`, in this order, stopping at the first step that finds anything:

1. **Exact id** (case-insensitive). One match, done: `matched:"id"`.
2. **Exact name**, case-insensitive (Unicode simple case folding, no accent folding, leading and trailing spaces trimmed). One match: `matched:"name"`. More than one: `ambiguous`.
3. **Unique name prefix** (same folding). One match: `matched:"prefix"`. More than one: `ambiguous`. None: `not-found`.

With `fuzzy=true` (`--fuzzy`) a fourth step runs when step 3 finds nothing: a name that **contains** the text, unique or `ambiguous`; `matched:"contains"`. This reproduces the old Mac behaviour on request. Windows must adopt steps 1 to 3 (today it stops after step 2); Mac's old "contains" becomes opt-in.

Rules that apply everywhere: the reply to any lookup carries `matched` (in `meta.matched`); `ambiguous` always lists up to 10 `candidates` (`{id, name}`) in the list order of section 2: by name, case-insensitive ordinal (compared as upper case), then by id, whatever order the app holds them in; `--exact` (`exact=true`) stops after step 2; an id given where a name is expected still works (step 1 comes first); a ref that is the empty string is `invalid-argument`; a name that holds `/` or `?` must be percent-encoded in a path. Names are made unique on create and rename by the existing rules (`WorkspaceNames.unique`, `UniqueName`); imports may bring duplicates, which is why `ambiguous` exists. Lookup is implemented once in the shared core (`Ref` in section 15) and unit-tested with the same cases on both platforms.

Display refs also accept `main`, `primary`, a 1-based index (`2`; documented as not stable), a display id, or a name (same three steps). Window refs: a window id only; use `window list` to find one. App refs (for `target.app`, `--app`): bundle id or exe name exactly, then the lookup rule over running app names.

---

## 6. Jobs

### 6.1 Which operations are jobs

A route marked **job** in section 13 always replies `202 Accepted` with a job and `Location: /v2/jobs/{jobId}`; the work happens off the request. Jobs in API 2.0: `workspace.run`, `macro.run`, `backup.create`, `backup.restore`, `sync.now`, `history.restore`, a single `device.settings.set` that writes hardware, `keyboard.macro.set`, `keyboard.macro.import`. `POST ...?wait=<seconds>` (max 60) holds the reply until the job finishes and returns `200` with the finished job, else `202`: one round trip for short jobs.

### 6.2 Job object (schema `job.schema.json`)

`{jobId, kind, state, target?, cancelRequested?, createdAt, startedAt?, finishedAt?, progress?{step, of, label}, result?, error?, updateSeq}`.

* **accepted**: in the registry, nothing begun (queued behind the UI thread or another job). HTTP 202. `startedAt` absent.
* **running**: the first step began (`startedAt` set).
* **succeeded**: ran to the end. `result.status` is `ok` or `partial` (some items failed or were skipped with a problem; `result.items[]` says which). Not an error to the HTTP layer; the CLI exits 1 for `partial`.
* **failed**: could not run or was stopped by an error (`error` set; `error.code` may be `timeout`, `permission-denied`, `internal`, ...). `result` may still hold what was done before.
* **cancelled**: stopped on request. Steps already done stay done (Perch never closes apps or un-launches them).

`updateSeq` rises on every change. Per-item results (`result.items[]`, schema `itemResult`): `{item:{id,name}, outcome: launched|moved|unchanged|skipped|failed|stopped, note?, windowId?, display?, frame?, errorCode?}`. For a workspace run these replace the one-line summary the UI shows today (the data exists in `WorkspaceOutcome` on Mac and `StepResult` on Windows and is thrown away).

### 6.3 Registry

In memory only (lost on quit). Keeps all active jobs and the 100 most recent finished ones, and drops finished jobs older than one hour. Ids are 128 random bits, so they cannot be guessed (the token is still required). One registry per app, in the shared core, with an injected clock and id source so tests are deterministic. Each area owns its runner and calls `jobs.begin(kind, target)`, `job.progress(...)`, `job.item(...)`, `job.finish(result)`, `job.fail(error)`; it must check `job.cancelRequested` between steps.

Singleton rule: `workspace.run` and `backup.*`, `sync.now`, `history.restore` allow one running job per kind; a second request gets `busy` (409) with `details.jobId`. Macro runs follow the player's own limits (8 at once, 10 minute cap) and report `busy` when full.

Idempotency: header `Idempotency-Key` (up to 64 of `A-Za-z0-9_-`) on any job-starting POST. The same key with the same route and body within 10 minutes returns the same job (status 200, `meta.idempotentReplay:true`); the same key with a different body is `conflict`.

### 6.4 Routes and CLI

`GET /v2/jobs?state=&kind=` lists. `GET /v2/jobs/{id}` shows. `GET /v2/jobs/{id}/wait?timeout=<s>&since=<updateSeq>` long-polls: returns when the job is finished, or (with `since`) when `updateSeq` exceeds it, or after `timeout` seconds (default 30, max 120) with the job as it is and `meta.timedOut:true`. `POST /v2/jobs/{id}/cancel` sets `cancelRequested` and returns the job (200); cancelling a finished job is a no-op 200. Cancellation is cooperative: the state becomes `cancelled` when the runner reaches its next check. Convenience aliases: `POST /v2/workspaces:cancel` and `POST /v2/macros:stop-all`.

CLI: a job command prints `Accepted job j_.. (workspace.run: Morning)` and exits 0; with `--wait` it follows the job (progress lines to stderr when it is a TTY, `--quiet` silences them), prints the per-item results and exits by the table in section 3.4 using the job's outcome: `succeeded`+`ok` 0, `partial` 1, `failed` the code of `error.code`, `cancelled` 11, timeout 9. `--timeout` bounds the wait (default 60 s); on timeout the job keeps running and the CLI prints its id. `perch job list|show|wait|cancel` exist.

---

## 7. Events

`GET /v2/events` is Server-Sent Events (`text/event-stream`). Query: `since=<id>` (or the `Last-Event-ID` header), `types=job.updated,device.*` (comma list, `*` suffix globs), `heartbeat=<s>` (default 15, 5 to 60).

Framing, per event: `id: <n>`, `event: <type>`, `data: <one line of JSON>`, blank line. The JSON is the event object (`event.schema.json`: `{id, type, time, data}`). A comment line `: hb` is sent every heartbeat interval. The first event is always `stream.hello` `{apiVersion, epoch, lastId, revision}` (`epoch` is random per app run; it tells a client the ids restarted).

Replay: a ring buffer of the last **500** events. `since=n` replays events with id above `n` still in the ring. If `n` is older than the ring, or is above `lastId` (the app restarted), the stream starts with `stream.lost` `{reason: since-too-old|restarted, missed?, oldestId?}` and then continues live; the client must re-read state. A client that stops accepting data is sent `stream.lost {reason:"slow-client"}` and closed (queue of 256 events per client).

| Type | Data | Raised when |
|:--|:--|:--|
| `job.updated` | `{job}` | any job change (create, progress, item, finish) |
| `feature.changed` | `{feature, on, detail?, endsAt?}` | any `/v2/state` feature toggles, whoever caused it (UI, API, link) |
| `device.connected`, `device.disconnected` | `{device:{id,name,family?}}` (`id` is the device id of section 5.1, `family` is `mouse`, `trackball`, `keyboard`, `trackpad` or `other`) | Mac `SettingsStore.connectedDevices` change; Windows: the devices feature list changing |
| `display.changed` | `{count, displays[]}` | displays added, removed or rearranged (Mac `didChangeScreenParameters`; the Windows observer is new work) |
| `setting.changed` | `{keys[], scope, revision, source}` | any config write that touches settings, whoever made it |
| `workspace.changed` | `{action, id, name?, revision, source}` | create, update, rename, delete, import, reorder |
| `macro.changed` | `{action, id, name?, revision, source}` | same, for Perch macros (runs are `job.updated`) |
| `binding.changed` | `{action: create\|update\|delete\|move, id, device?, app?, revision, source}` | a binding was added, changed, removed or moved, whoever did it (the Buttons page, the CLI, an import, sync, Undo). `id` is the binding id (section 5.1); a change of control is a `delete` and a `create` |
| `device.changed` | `{action: register\|rename\|forget, device:{id,name,family?}, revision, source}` | a mouse was set up, renamed or forgotten (by the Devices page or the API) |
| `home.changed` | `{ids[], revision, source}` | the Home quick action list changed, whoever changed it (`source` may also be `automatic`) |
| `sync.changed` | `{state, lastSynced?, detail?}` | sync moved between `off`, `idle`, `syncing`, `error`, `conflicts` and `needs-choice` (`detail` passes the secret filter) |
| `backup.created` | `{id, name, size, automatic, source}` | a backup file was written, by anything |

`source` is `cli|api|ui|sync|import|link|shortcut|unknown` (`automatic` too, for `home.changed` and `backup.created`). Each event has **one publisher** on each platform: `device.connected` and `device.disconnected` come from the device list changing (Mac `HostBridge.devicesChanged`; Windows `DevicesHostPart`), `binding.changed` and `device.changed` from the devices area (a change the API makes is published once by the route, and the observer that watches the app for the Buttons page and Devices page skips it), and `home.changed`, `sync.changed` and `backup.created` from the extras area. Events are published from the shared bus (`events.publish(type, data)`); each area registers the types it raises in its module descriptor. CLI: `perch events [--filter job.updated,device.*] [--since N] [--count N] [--json]` prints one line per event (`--json`: one event object per line, NDJSON). `--timeout 30s` ends the command after that long with exit 0. A dropped connection reconnects up to 5 times with the last id; the app quitting ends it with exit 3.

---

## 8. Settings

### 8.1 Descriptor registry

Schema `setting-descriptor.schema.json`. The source of truth is `docs/schemas/settings/<section>.json` (one file per config section, arrays of descriptors). `tools/gen_automation_tables.py` generates `SettingsTable.g.swift` and `SettingsTable.g.cs` from them. The registry is **seeded from the existing config model** (about 225 typed fields in `docs/cli-coverage.md` section 2(d), seeds in `SearchCatalog`) by a one-off extraction, then curated by hand. A test per platform walks the public stored properties of each config struct and fails if one is neither in the registry nor in `settings/_excluded.json` with a reason (secrets, lists with their own commands such as `keepAwake.schedules` and `home.quickActions`, macro steps, binding tables). That test is what keeps the registry honest when the model grows.

Keys: `<config.json section>.<field>` (`ring.size`, `keepAwake.lowBatteryPercent`, `effects.pointerSpeed`), device settings `device.<field>` (scope device), per-computer `computer.<field>`. The ten legacy dotted names are `aliases` of their canonical keys; aliases are accepted wherever a key is and the canonical key is always returned. `scope.kind`: `global` (shared, synced `config.json`), `computer` (this computer only, not synced: automation switches, appearance, backup folder), `device` (a value per device id, optionally inheriting global), `app` and `device+app` (reserved; per-app scope carries bindings only today, so no key uses them in 2.0).

### 8.2 Tiers per key

Default `guarded`. A key is `safe` only when it cannot move data off the machine or change what runs and is a plain presentation or behaviour value (colours, sizes, strengths, on-screen toggles, the original ten). Always `guarded` (the schema enforces `effects`): anything under sync, backup, history; the automation switches, port and token; any key naming a command, shortcut, launch target, text to type, or hotkey that runs something; `computer.*` that point at folders or servers; per-device hardware writes (DPI, onboard profile, haptics). `destructive`: only the reset of everything (`POST /v2/settings:reset` with `all:true`). The automation switches (`computer.automation.*`) are readable but not settable through the API in 2.0 (open question 7).

### 8.3 Operations

* **list** `GET /v2/settings?section=&scope=&platform=&q=&include=values`: descriptors; with `include=values` also each current value for global and computer scope.
* **describe/get** `GET /v2/settings/{key}?device=<id>`: `{descriptor, value, default, isDefault, scope}`. Secrets return `{descriptor, isSet}` and never a value.
* **set** `PUT /v2/settings/{key}` body `{value, scope?:{kind:"device", device:"<id>"}}`: types are checked strictly (no `"on"` for a bool; the CLI coerces by descriptor type, `1`/`0` and `on`/`off` stay accepted there), range, step, enum and length are checked, out of range is `validation-failed` (not clamped). Reply `{key, previous, value, changed}`. Same validation and persistence as the UI: the value goes through the config store and the section's `clamped` rules; the registry's own range check must be at least as strict.
* **reset** `POST /v2/settings:reset` body `{keys?:[..], section?, scope?, all?}`; `all:true` is destructive. Whole-config reset exists on Mac; on Windows it returns `unsupported-on-platform` until built (capability `wholeConfigReset`).
* **validate-batch** `POST /v2/settings:validate` body `{changes:[{key, value, scope?}]}`: dry run, changes nothing. Reply `{valid, results:[{key, ok, previous?, value?, changed?, error?{code,message,details}}], wouldChange:[{key, scope, from, to}], tier}`. HTTP 200 whatever the results.
* **apply-batch** `POST /v2/settings:apply` same body plus optional `If-Match`: all or nothing in one store assignment (one undo step). If any change is invalid the reply is 422 `validation-failed` with the same `results` in `details` and nothing is applied. A batch may not include `hardware-write` keys (`invalid-argument`); set those one at a time (they return a job).
* **diff** `GET /v2/settings:diff`: keys that differ from default. **export** `GET /v2/settings:export?section=` (section 10). **import** `POST /v2/settings:import`.

### 8.4 Secrets

`secret:true` keys (sync password, sync headers, backup passphrase, the automation token) are never returned (only `isSet`), never exported (even with `includeSensitive`), never logged, never in events, never written through the API. A write attempt is `tier-denied` with `details.reason:"secret"` and the hint "Change this in the Perch app." A stdin-only route for secrets is not part of 2.0 (phase 9 may add it).

### 8.5 Revision and `If-Match`

The server keeps one counter for the shared config, bumped on every config change whatever its source (UI, CLI, sync, import, undo), in the one place both platforms already funnel changes (Mac `store.onChange`, Windows `PerchEngine.UpdateConfig`). Its value is an opaque string `<epoch>-<n>` where `epoch` is random per app run, so a revision from before a restart never matches. It is in `meta.revision` of every reply, in the `ETag` header (quoted) of GETs of config-backed resources, and in `setting.changed`-style events.

Writes may send `If-Match: "<rev>"` (or `*`). If it differs from the current revision the reply is 412 `conflict` with `details:{expected, current}` and nothing changes. Without `If-Match` a write is last-writer-wins. The CLI sends it by itself for `setting apply` and for read-edit-write commands (`workspace update --from-file`) using the revision it read in the same run, and `--retry-on-conflict` re-reads and re-applies once. Per-computer (`computer`) values are not versioned.

### 8.6 What phase 3 settled (refinements to 8.1 to 8.5)

Built as 8.1 to 8.5 describe, with these refinements (the schema `setting-descriptor.schema.json` gained `list` (`itemType`, `minItems`, `maxItems`), `allowed` and `readOnly`):

* **Registry.** `docs/schemas/settings/<section>.json` is merged by `tools/gen_settings_tables.py` (not `gen_automation_tables.py`) into `SettingsTable.g.swift` and `SettingsTable.g.cs`; `--check` fails when they are stale or a fragment breaks a rule (tiers, defaults inside their range, names unique). 232 settings: 146 shared, 63 per device (38 of them the shared sections a mouse can override, which carry `inheritsGlobal`), 23 per computer. `default: null` means unset (a nullable key); a key's value `null` unsets it, and `DELETE` sets the default (or unsets). A colour is a hex string. `docs/schemas/settings/_excluded.json` lists every part of the model with no descriptor and why (bindings, macros, workspaces, schedules, Home quick actions).
* **Strictness.** Type, range, enum members, list length and string length are strict and out of range is never clamped. `step` is the slider's granularity, so it is only enforced where the device quantises (`hardware-write` keys). A range is the model's own limit where it has one (`clamped`), otherwise the slider's.
* **Routes.** The collection verbs answer with a colon or a slash (`/v2/settings:validate`, `/v2/settings/validate`). `PUT ...?coerce=true` reads a text value by the descriptor's type (the CLI always sends it). `:apply` and `:reset` take `If-Match` as a header or as an `ifMatch` body member. A change names its device with `?device=<id>` or a body `scope`; there is no per-app scope.
* **Reads.** `GET /v2/settings` lists the descriptors of this platform (`platform=all` for both) and `values=true` adds current values (a secret gets `isSet`). Describe returns `scope.inherited` for a mouse that follows the shared value.
* **Hardware keys.** A `PUT` of a `hardware-write` key stores the value through the normal store and returns a finished job at once (the device is written by the app's own device writer, which Perch does not wait for); an unset (`null`) is an ordinary write.
* **Reset.** `DELETE` one key; `:reset` takes `keys`, `key`, `section` (with `device` for a mouse's own copy) or `all`. The CLI splits it: `setting reset`, `reset-section`, `reset-all`. `all` is destructive, takes a safety copy first and says where in `data.undo`; it is the Mac's "Reset everything to defaults", so it also replaces bindings, workspaces and macros. Windows answers `unsupported-on-platform` (`wholeConfigReset`).
* **Export and import.** Export is `redacted:true, containsSensitive:false` (secrets and per-computer values are left out unless `section=computer`). Import skips a setting that is not at its default, `onConflict:replace` overwrites it (destructive, with a safety copy), `rename` is refused, a bad item is reported and the rest import, an item for a key of the other platform is `noTargetHere`.
* **Events.** `setting.changed` lists the canonical keys that moved. The Mac raises it from the store observer (so a UI change names its keys too); Windows raises it from the module. A per-computer change raises it with `scope: {kind: "computer"}` and does not bump the revision. `["*"]` means everything (reset all).
* **CLI.** `perch setting list|describe|get|set|reset|reset-section|reset-all|validate|apply|diff|export|import` (`perch settings ...` is an alias). `apply` and `import` read `--from-file` (`-` is standard input). `--out` is not built: redirect standard output. The CLI does not yet send `If-Match` by itself for `apply`.

---

## 9. Resources

Each area below lists what exists, then the honest gaps. Routes are in section 13 and CLI paths in section 12.4. A result of `unsupported-on-platform` is always paired with an entry in `/v2/capabilities`.

**Workspaces** (list, show, create, update, rename, duplicate, delete, export, import, capture, run, plan, status, cancel, items). Shapes: `workspace`, `workspaceListEntry`, `workspacePlan` in `resources.schema.json`. Create takes `{name, items?}` or `{from: <workspace json>}`. `PATCH` takes `{name?, items?}`; item edits use the item sub-routes (add by `{app, display?, layout?|frame?}` from an open window, a bundle id or an exe; set display, frame as fractions, `launchIfClosed`, `launchTimeoutSeconds`, `minimised`, `titleContains`; remove; move to an index). **Capture**: `GET /v2/workspaces:capture` lists candidate open windows (`needs accessibility` on Mac), `POST /v2/workspaces:capture` `{name, windows:[id...]|all:true}` saves. **Plan** (`GET /v2/workspaces/{ref}/plan`, the same as `run` with `dryRun`) returns per item `launch|move|unchanged|skip`, the resolved display (with `fallback:true` when the named display is missing and the main one is used), the resolved rectangle, why anything is skipped (`no-target-for-this-platform`), and `missingDisplays`; it comes from the existing pure functions (`WorkspacePlan.make`, `WorkspaceLayout.resolve`, `WorkspacePlan.Build`). **Run** is a job; refuses with `permission-denied` (Mac, no Accessibility) before starting; `status` returns the running job and the last finished one; `cancel` needs a cancellation check between items added to `WorkspaceService.perform` (Mac) and `RunCore` (Windows); it stops later steps only. Workspace items are matched per platform: an item with no target here is reported in `show`, `plan` and the run result, never an error.

**Perch macros** (list, show, create, update, rename, duplicate, delete, validate, export, import, run, stop, stop-all, status). Shapes: `macro`, `macroListEntry`. Limits and safety rules are those of `docs/perch-macros-format.md` (500 steps, waits 10 to 60000 ms, 8 at once, 10 minute cap). `validate` (`POST /v2/macros:validate`) takes a macro and returns problems without saving. `delete` reports `bindingCount` and is destructive. As the macros page does, it leaves the bindings that name the macro in place (the button then reports a missing macro); the reply and the confirmation say how many (`bindingCount`), and Undo brings the macro back (as built, which refines the earlier draft that cleared them). `run` is a job whose result is `{status, macro, state: finished|stopped|busy, runs, durationMs}`; `busy` is a real error here. No recording from the CLI (needs an OS permission and a person). Macro `text` steps are sensitive in exports.

**Keyboard macros** (VIA and Vial boards): `GET /v2/keyboards`, `GET /v2/keyboards/{board}/macros`, `.../macros/{slot}` (read, any platform that can read the board). Writing (`PUT .../macros/{slot}`, `:import`) writes the keyboard's own memory: `guarded`, a job, Mac and Windows VIA only; Windows Vial returns `unsupported-on-platform` (`vialMacroWrite:false`). As built, keyboard macros are **read-only** in this release (`GET` only, `vialMacroWrite` reports `available:false` with the reason; open question 6 stays open for the write routes). A keyboard macro cannot be run from the host (the firmware runs it), so there is no run command. Vial unlock and flashing are never in the CLI.

**Devices** (list, show, controls, rename, forget; as built, `ignore`, `register` and `health` are not part of 2.0). Shape `device` (`resources.schema.json`): `id`, `name`, `maker`, `family` (`mouse`, `trackball`, `keyboard`, `trackpad`, `other`), `connected`/`state`, `transport` and `battery` and `firmware` (each `null` where the app cannot say: Windows reads them from the device's status line), `vendorId`/`productId`, `pages` (the app's own pages that apply), `bindingCount` (every scope of the device) and `appProfileCount`, `canRename`, `canForget`. `list` returns every device the app knows (connected, set up but unplugged, the trackpad, and on Windows a device the config has bindings for that is not here, flagged `registered:false`); `--connected` and `--family` filter. `show` adds `controls` (each with its trigger id, name, hardware id and the all-apps binding on it), `apps`, `settings` (`perch setting list --device <id>`: **per-device settings are ordinary settings of the settings area, scope device, and are set there**, hardware-writing ones as jobs) and `notes`. `rename` is the Devices page's "Edit Details" name for a mouse Perch learned from USB: built-in devices and keyboards answer `unsupported-on-platform`; a name already used by another device is `validation-failed` (the lookup rule needs names to differ). `forget` is destructive: it drops the registry entry, the device's own settings and its app profiles with their bindings, with the page's Undo (on Windows the Other mice page only forgets the registry entry; the API also removes what the config holds, with one Undo for both). Health (battery) is read-only inside `show`; key activity logs are never exposed.

**Bindings and profiles.** A binding is `{scope:{device, app?}, trigger, action, note?}` in a device's profile for all apps or for one app. `GET /v2/bindings?device=&app=&trigger=&effective=true` lists in the order the config holds them (all-apps bindings first, then each app profile; `order` is the 1-based place in the binding's own list), and with `effective=true` and a device (and app) lists the winning binding for each control with its `source` (`own`, `inherited-app`, `inherited-device`, `inherited-global`; a passthrough reads as none, as the engine does). `POST /v2/bindings` adds one (`device`, `trigger`, `action`, optional `app`, `appName`, `note`; a control that already has a binding there is `validation-failed` with `already-bound`), `PATCH /v2/bindings/{id}` changes the control, action or note, `DELETE /v2/bindings/{id}` removes one (guarded, with the Buttons page's Undo), `POST /v2/bindings/{id}/move {to}` changes its place, `POST /v2/bindings:clear {device, app?}` removes a device's bindings (**destructive**, with Undo), `GET /v2/bindings:export` and `POST /v2/bindings:import` use the export format of section 10 with `kind:"bindings"` (launch, shell and typed-text targets are redacted by default; `onConflict` is `skip` or `replace`, `rename` is refused because a binding has no name; replacing is destructive; a bad item such as an app of the other platform is reported `invalid` and the rest import; a device this computer has never seen is imported and flagged `noTargetHere`). **The action** is `{kind, ...}`: `catalogue` (`id` from `perch action list`; the UI builds the same stored action for it), `shortcut` (`shortcut` text such as `ctrl+alt+t`, or the stored `keyCode` and `modifiers`; Mac and Windows accept the same words, `cmd` acts as Ctrl on Windows, `alt` is Option on the Mac), `macro` (`target`: id or name by the lookup rule), `effects`/`pointerSpeed`/`scrollMode` (`mode`, `speedPercent`), `launch`/`shell`/`typeText` (`target`: guarded and private), `mouseClick`, `media`, `scrollStep`, `system`, `haptic`, `gesture` (`threshold` 30 to 400, `freezePointer`, `showFeedback`, optional `style` `ball` or `mouse` (default `ball`; a `mouse` gesture is continuous, see the mouse gesture in `docs/mx-master-4.md`; any other value is `not-allowed` at `action.style`, and the view shows `style` only when it is `mouse`, as the file stores it), `actions` for `tap`, `up`, `down`, `left`, `right`), `press` (`longPressSeconds` 0.2 to 1.5, `actions` for `short`, `long`), `ring` (the Actions Ring, Mac only for now: `slots`, 1 to 8 actions clockwise from the top, an empty slot is `none`; an out of range count is `out-of-range`), `none` and `passthrough`; a gesture or press cannot hold a gesture, press, ring or macro; a ring slot cannot hold a gesture, press or ring (a macro is allowed there) and cannot be a passthrough. A string is shorthand (`snapLeft`, `shortcut:ctrl+alt+t`, `macro:Sign off`, `effects:toggle`, `none`). Out of range values are refused, never clamped, and an action this computer cannot run is `validation-failed` (`not-supported-here`). Parameterised kinds are private in exports. `GET /v2/profiles` lists each device's all-apps profile and its app profiles; `POST /v2/profiles {app, device?, appName?}` makes an empty app profile as "Add App" does (an app named the other platform's way is `validation-failed`); `DELETE /v2/profiles/{ref}` removes an app's profile (by profile id, or by app id for every device) as "Remove Profile" does: **destructive**, with Undo, and it reports how many bindings go (Windows has the same Undo-backed removal, so `profileRemove` is available on both). `GET /v2/profiles:active[?device=&app=]` is read only: the device that last sent a press and the app in front, the profiles checked from most to least specific with which exist and which hold bindings, and why. **Profile switching does not exist**: scopes resolve by device and front app automatically and the only global switch is Pause. There is no `profile use` command, `perch help profile` says why, and `capabilities.features.profileSwitching` is `{available:false}`. **Keyboard keys**: `GET /v2/keyboards/{board}/keymap[?layer=N]` is read only, from the keymap the app has already read (Mac: the keyboard service; Windows: the keyboard state); a keyboard whose keymap has not been read answers `unsupported-on-platform` (`keyboardKeymap`). Keys are stored in the keyboard (VIA or Vial) and writing them is not part of 2.0 (`keyboardKeyWrite` is `{available:false}`).

**Actions** (list, describe, check, run). Shape `actionDescriptor`, from the catalogue (144 entries on the Mac, 143 plus `ring`; Windows has 9 not runnable once its table is regenerated, see `docs/parity-audit.md`). `run` (guarded) takes `{target?, dryRun?}`. Entries that need a parameter or a held button (`shortcut`, `launch`, `shell`, `text`, `macro`, `highlighter`, `slowPointer`, `scrollMode`, `gesture`, `press`, `ring`, `haptic`) are listed with `runnable:false` and `notRunnableReason`; running one is `invalid-argument`. (Run a macro with `macro run`.) `check` reports whether it can run now (paused, missing permission, no front window) without running it. The existing `action.run` command and `perch action <id>` keep working and return the same result inside the legacy reply.

**Displays and windows.** `GET /v2/displays` and `/{ref}`; `GET /v2/windows?app=&display=&all=true` (ordinary standard windows by default; Mac titles need Screen Recording and are empty without it, `doctor` says so); `GET /v2/windows/{id}`. **Targeting**: a window action (`targetable:true`) takes `target:{window?, app?, title?, display?}` (`resources.schema.json#/$defs/target`): `window` wins; else `app` (its frontmost standard window, narrowed by `title`; `ambiguous` only when `title` matches several); else `display` (the front window on it); else the front window, as today. New work on both platforms: `WindowManager.apply` (Mac) and `WindowLayoutRunner` (Windows) must act on a given window, not only the front one. Also `POST /v2/windows/{id}/place {layout|frame, toDisplay?}`, `/focus`, `/pin`, `/unpin` (`pin` replies `mode: "liveCopy"` on Mac, `"topmost"` on Windows), `GET /v2/windows:pinned`, `GET /v2/layouts?display=` (the named layouts and the rectangle each gives). Zoom, Draw, Mouse Jump and the break timer: the existing safe commands gain an optional typed `display` argument (`zoom.show`, `draw.show`, `break.start`), `POST /v2/pointer:jump {display}` moves the pointer without the map, `GET /v2/break` returns `{on, endsAt?}`.

**Readable aliases** for the generic action ids (CLI only; they map to `action run <id>` with the same `--app/--window/--display` target flags). The kebab-case word maps to the camelCase id with the `snap` prefix for the four halves:

| CLI | Action id | CLI | Action id |
|:--|:--|:--|:--|
| `window snap left|right|top|bottom` | `snapLeft` `snapRight` `snapTop` `snapBottom` | `window move left|right|up|down` | `moveLeft` ... `moveDown` |
| `window snap first-third|centre-third|last-third` | `firstThird` `centreThird` `lastThird` | `window resize smaller|larger` | `makeSmaller` `makeLarger` |
| `window snap first-two-thirds|centre-two-thirds|last-two-thirds` | `firstTwoThirds` ... | `window maximise|almost-maximise|maximise-height|centre|restore` | `maximise` `almostMaximise` `maximiseHeight` `centreWindow` `restoreWindow` |
| `window snap top-left|top-right|bottom-left|bottom-right|centre-half` | `topLeft` ... `centreHalf` | `window next-display|previous-display` | `nextDisplay` `previousDisplay` |
| `window pin|unpin|focus|place` | window routes above | `zoom show`, `draw show`, `pointer jump`, `break start|stop|status` | commands above |

**Extras** (phase 9, same conventions): Keep Awake schedules and status (`/v2/keep-awake/schedules`, `/v2/keep-awake`), backup (`/v2/backups`, create is a job, restore destructive, passphrase never in an argument), sync (`/v2/sync`, `:now` is a job; set-up and credentials stay in the app), history snapshots (`/v2/history/{device}`, restore destructive and a job), Home quick actions (`/v2/home/quick-actions`), Mirror cameras (`GET /v2/mirror/cameras`), read-only keyboard dumps. Never in the API: Logitech onboard profiles, haptic patterns, firmware, Vial unlock, key activity logs, typing tests, permission requests.

---

### 9.1 What phases 8 and 9 settled (extras, diagnostics, events)

Built as the **Extras** paragraph above describes, with these refinements. Every route is `/v2`, token required, enveloped. Lists are `{items, next?}` (`limit`, `cursor`) in the order stated; an `id` is the lookup key under the rule of section 5.2 (`meta.matched` says how it matched). A feature a platform lacks answers `unsupported-on-platform` (and says why in `/v2/capabilities` `features`, key `extras.<feature>`); a platform that has it reports `available:true`.

**Keep Awake** (`keepAwake` setting section is in `settings`; schedules are a list with their own routes). `GET /v2/keep-awake` (safe): `{on, mode?: manual|app|schedule, reason?, endsAt?, secondsLeft?, defaultMinutes: int|null, schedules:{count, enabled, activeNow}}`. `GET /v2/keep-awake/schedules`: `{items:[{id, index, days[], from, to, enabled, summary, activeNow}]}` in saved order; `id` is the 1-based position as text (`"1"`), which is **not stable** (deleting one renumbers the rest), so write calls should send `If-Match`. `POST /v2/keep-awake/schedules` (guarded, `dryRun`, `If-Match`, 201): body either `{text}` (the app's own typed form: "weekdays 09:00 to 17:00", parsed by `KeepAwakeSchedules.parse`; unreadable is `validation-failed` with the app's own sentence) or `{days?, from, to, enabled?}`. `days` is an array or a comma text of day names (`monday`, `mon`), `weekdays`, `weekends` or `every-day`; none means every day. `from` and `to` are `HH:mm`, the same day, `from` before `to`. `text` with any other member is `invalid-argument`. Reply `{schedule, count}`. `PATCH /v2/keep-awake/schedules/{id}` (guarded, `dryRun`, `If-Match`): any of `days, from, to, enabled`; reply `{schedule, previous, changed}`. `DELETE /v2/keep-awake/schedules/{id}` (guarded, `dryRun`, `If-Match`): reply `{removed, count, undo}`; the app offers Undo as its own page does. Every write goes through the store the Keep Awake page binds to (one undo step, the revision bump, sync). The existing `keep-awake.on|off|toggle` commands stay as they are.

**Backup.** `GET /v2/backups` (safe): `{folder:{path, isDefault, exists}, automatic, keep, includeMacros, hasSavedPassphrase, lastBackup?, items:[{id, name, date, size, automatic}]}`, newest first; `id` and `name` are the file name (no path is ever taken from a request). `GET /v2/backups/{ref}`: what the file holds and what restoring it would change: `{id, name, date, size, automatic, createdAt, host?, appVersion?, itemCount, macros: none|sealed-openable|sealed-needs-passphrase, changes:[{item, kind: changed|added|removed, details:[text]}], wouldChange}`. `POST /v2/backups` (guarded, job `backup.create`, singleton): makes a backup the way the app does (macros only when "include macros" is on and the passphrase saved on this computer seals them; **no passphrase ever travels through the API or an argument**). The job's result is `{status:"ok", backup:{id, name, size, automatic:false}, notes:[]}`. `POST /v2/backups/{ref}/restore` (**destructive**, job `backup.restore`, singleton, `dryRun`): the app's own restore: a safety copy of the settings and each mouse's history snapshot first, keyboards set aside (never written), sealed macros opened only with the passphrase saved on this computer, otherwise left out and said so. The confirmation says so in plain words and `undo` names the safety copy; the job result is `{status, safetyCopy?, settingsChanged, names, keyboardsWaiting[], macros: restored|left-out|none, notes[]}`. Folder, automatic, keep, include-macros and the passphrase are settings (`computer.backup.*`): the settings area owns them.

**Sync.** `GET /v2/sync` (safe): `{enabled, configured, state: off|idle|syncing|error|conflicts|needs-choice, lastSynced?, detail?, error?, conflicts: int, host?, settings:{enabled:"computer.sync.enabled", folder:"computer.sync.folder"}}`. `host` is the server's host name only: **never a user name, password, header, token, path or query**; `detail` and `error` pass through the secret filter. `POST /v2/sync:now` (guarded, job `sync.now`, singleton) runs one round the way the Sync now button does; with sync off or not set up it is `validation-failed` ("Sync is off." / "Sync is not set up."); a first sync that needs a person to choose, or a conflict, finishes the job with `result.status:"partial"` and `state` set accordingly (the choice is made in the app). Setting up, enabling and the folder stay in the app and in the guarded settings.

**History.** `GET /v2/history` (safe): `{items:[{device:{id, name}, kind: mouse|keyboard, count, latest?}]}` for every device that has snapshots (`device` is a device id as in section 5.1, looked up by the one rule). `GET /v2/history/{device}`: `{device, items:[{id, date, reason, note?}]}` newest first (`reason`: connected, beforeChange, afterChange, manual, beforeRestore). `GET /v2/history/{device}/{snapshot}`: `{id, date, reason, note?, changes:[text], wouldChange, restorable, restoreNote?}` comparing the snapshot with the device now (what restoring would change; a keyboard that is not plugged in is `restorable:false` with the app's sentence). `POST /v2/history/{device}` (guarded, 201, body `{note?}`): saves a snapshot by hand. `POST /v2/history/{device}/{snapshot}/restore` (**destructive**, job `history.restore`, singleton, `dryRun`): the app's own restore; the current state is saved first as a "Before a restore" snapshot, which is how it is undone; keyboards must be plugged in by cable. Result `{status, changed, remaining:[text], notes[], savedBefore:true}`; `partial` when differences remain after reading the device back.

**Health** (read-only, local, nothing else). `GET /v2/health` and `GET /v2/health/{device}`: `{items:[{device:{id, name}, connected, battery?:{percent, charging, readings, since, lastReading, hoursLeft?, daysLeft?}, keyUse?:{counting, days, presses, suspectedDoubleTypes}}]}`. `battery` is the last reading and the estimate the Health page shows (absent when none); `keyUse` exists only for a keyboard whose owner switched key counting on, and holds totals only: **never per-key counts, never what was typed**, and `counting:false` with no numbers when it is off. A device with neither is left out of the list and is `not-found` on its own route.

**Home.** `GET /v2/home/quick-actions` (safe, `ETag`): `{ids:[stored order], items:[{id, title, kind: toggle|act, summary, shown}], available:[{id, title, kind, summary, inUse}], default:[ids]}`; `items` are the tiles now shown, `available` is everything that may be chosen (the fixed actions then a `workspace:<id>` tile for each saved workspace). `PUT /v2/home/quick-actions` (guarded, `dryRun`, `If-Match`): body `{ids:[...]}` sets the list; an id the catalogue does not know, a workspace tile for a workspace that does not exist, or a repeat is `validation-failed` (`problems[]` names each); an empty list is allowed. Ids stored but unknown to this build (another platform's) are **kept** after the new ones and reported as `kept`. Reply `{ids, previous, changed, kept}`; raises `home.changed`. `POST /v2/home/quick-actions:reset` (guarded, `dryRun`, `If-Match`) sets the default list. Same validation and the same store as the Home page's Edit list.

**Mirror and the break timer.** `GET /v2/mirror/cameras` (safe): `{items:[{id, name, selected}], selected: id|null, permission: granted|denied|not-determined|unknown}` (listing a camera never asks for permission). `GET /v2/break` (safe): `{on, phase: idle|running|expired, endsAt?, secondsLeft?, overSeconds?}`. `GET /v2/state` gains the additive member `details`: `{mirror:{camera?}, keystrokes:{keys, sound}, focusDim:{mode, strength}, hideDesktop:{}, zoom:{showing}, draw:{showing}}` (only what the platform can say) and `firstRun:{welcomeShown}`. The Stream Deck plugin ignores both. The tray or menu bar picture is read through the settings (`computer.appearance.*`).

**Capabilities.** `features` gain `extras.keepAwake`, `extras.backup`, `extras.sync`, `extras.history`, `extras.health`, `extras.home`, `extras.mirror`, `extras.breakTimer`, each `{available, reason?}`; the area `extras` is available when the module is built.

**Events.** The extras area raises `home.changed`, `sync.changed` and `backup.created` (the section 7 table has their data). `device.connected` and `device.disconnected` carry `family` from the devices area's own classification on both platforms, and the `id` in them is the one `device list` and the `device.access` doctor check use. The workspace and macro `action` words are `create, update, rename, delete, import, reorder`. Payload schemas are in `event.schema.json`. The CLI's `--filter` also answers to `--types`.

**Diagnostics.** After the server checks of section 11.1 (in the order given there), the doctor lists, in this order: `token.file`, `engine.eventTap`, `device.access`, `display.layout`, `sync.reachable`, `backup.folder`, `disk.logs`. Each reads facts from the app and never changes anything, asks for a permission or sends a credential. `token.file`: the token file exists, only the owner can read it, and what is in it is the token the server uses (a Perch that started later would have replaced it). `engine.eventTap` (Mac: the event tap is running; Windows: the input hook is installed; `skip` if the engine is not running because Perch is paused). `device.access`: warns for a device that is connected but could not be opened (the app's own log lines of a refused HID open), naming the device (`details.devices[]` holds its `name`, its `id` when Perch can match it to a device, the same id `device list` and the device events use, and the `cause`) and the likely cause (Input Monitoring on Mac, another app holding it, Logi Options+ or the Mouse Assistant on Windows). `display.layout`: warns when two displays have the same frame (mirrored, which makes a workspace's display choice ambiguous) and lists the displays in `details`. `sync.reachable`: sync off is `skip`; otherwise a bounded (3 s) connection to the sync server's host with **no credentials sent**; only the host name is shown. `backup.folder`: automatic backups on and the folder missing or not writable is a warning. `disk.logs`: the log file over 50 MB or under 1 GB of free space on the config volume is a warning (`details` carries the numbers). A check whose facts the host cannot give is `skip` with "Could not tell.". `perch doctor --check <id>` runs everything and prints and exits by only the checks whose id equals `<id>` or starts with `<id>.` (unknown id: exit 2, listing the ids). `perch doctor --fix` takes only these steps, each named in its output: remove an `automation.json` whose process is gone (and the `automation.token` beside it). Everything else prints its manual step. `GET /v2/log?lines=<n>&grep=<text>` (safe, `lines` 1 to 1000, default 100) returns `{path, lines:[text], total, redactions}`: the last `n` lines of the app's own log that contain `grep` (case-insensitive, matched after filtering), **filtered**: a `Bearer` or `Basic` value, an `Authorization`, `token`, `password`, `passphrase`, `secret`, `apikey` or `headers` pair, the automation token, any run of 32 or more hex digits, and the user and password of a URL (`https://user:pw@host/p?token=x` becomes `https://***@host/p?token=***`) are replaced by `***` before anything leaves the app. `perch log tail [--lines N] [--grep S]` prints them.

## 10. Import and export

One file format (`export-file.schema.json`): `{format:"perch.export", version:1, kind, exportedAt, source:{app,version,platform,apiVersion}, redacted, containsSensitive, items:[...]}`. `kind` is `workspaces|macros|settings|bindings|profiles|keyboard-macros|home-quick-actions`. Item shapes are the resource shapes in `resources.schema.json`. Items are tolerant: unknown members are kept (a round trip through the Mac must not lose Windows fields), a malformed item is reported and the others still import.

**Export** `GET /v2/<resource>:export?ids=a,b&includeSensitive=false` (one or many; no `ids` means all). Redacted by default: sensitive content (macro `text` steps, `launch` and `shell` targets, `typeText`, workspace `titleContains`) is set to `null` and named in the item's `_redacted` array, and the file says `redacted:true`. `includeSensitive=true` (`--include-sensitive`) is `guarded`; the file then says `containsSensitive:true`. Secrets (section 8.4) are never exported. The CLI writes to `--out <file>` or stdout.

**Import** `POST /v2/<resource>:import` body `{file:<export file>, onConflict:"skip"|"replace"|"rename", allowRedacted?:bool, dryRun?:bool}` (default `skip`). Conflict means same id, or for resources without stable ids the same name. `rename` gives the incoming item a new unique name and a new id. Tier: `guarded` when nothing existing is overwritten; `destructive` (with `confirm`) when `replace` overwrites at least one. Items holding `_redacted` fields are refused with `validation-failed` unless `allowRedacted` (redacted fields then import empty), and `replace` never overwrites a field with a redacted one. The reply (and the dry run, which changes nothing) is `{plan:[{item:{id,name}, action: create|skip|replace|rename, newName?, repaired:[..], problems:[..], noTargetHere?:true}], summary:{create, skip, replace, rename, invalid}, undo?}`: `repaired` lists what the tolerant decoder fixed (clamped frames, trimmed launch timeouts), `noTargetHere` flags workspace items with no target on this platform. Import is synchronous (bounded by the 5 MiB body). The macro whole-config backup (`PerchBundle`) is a different thing and keeps its passphrase sealing.

---

## 11. Diagnostics

### 11.1 `perch doctor` (`GET /v2/doctor` plus client checks)

Result: `{healthy, summary:{pass,warn,fail,skip}, checks:[{id,status,title,message?,details?,remediation?{hint,command?,openPane?},origin}]}` (`resources.schema.json#/$defs/doctor`). `healthy` is true when no check is `fail`. Checks run in two places and merge: **client** (`origin:"cli"`, these work even when Perch is not running): `connect.discovery` (file present and parsable), `connect.process` (pid alive, so a stale `automation.json` is reported with the file path), `connect.ping`, `connect.token` (accepted, after one re-read), `version.api` (tool and app majors agree; minors noted), `version.tool`. **Server** (`origin:"server"`): `automation.switches` (allow automation, links, links-any: warn when links-any is on), `perm.accessibility`, `perm.inputMonitoring`, `perm.screenRecording` (Mac; each `pass` or `fail` with `openPane`; Screen Recording is `warn` because only titles and Mouse Jump pictures need it), `win.elevation` (Windows: Perch elevated or not, and a note that elevated windows cannot be moved by an unelevated Perch), `win.logiOptions` (Logi Options+ running and likely to fight for the same buttons), `win.mouseAssistant` (the ELECOM Mouse Assistant service needed for ELECOM route devices), `config.valid` (`ConfigHealth` on both platforms: the file reads, its `version` is one this Perch knows (1 to 2), and no value of the ring, keystrokes, keep awake, desktop, mirror, pointer tools, window tools or zoom tools settings is outside the range its `clamped` form allows; the message names the first problem and the file path, `details.problems` lists them all and `details.path` the file; a missing file is fine), `config.staleAutomationFile` (an `automation.json` whose pid is dead, found by the server on start), `settings.registry` (registry drift test result), `display.count`, `device.connected`. Checks that do not apply to this platform are `skip` with the message "Not applicable on this platform.", not absent, so output is the same shape on both. Both servers list the server checks in this order: `automation.switches`, the three `perm.*`, the three `win.*`, `config.valid`, `display.count`, `device.connected`, `settings.registry`, `config.staleAutomationFile`, then the seven checks that read facts from the app (section 9.1): `token.file`, `engine.eventTap`, `device.access`, `display.layout`, `sync.reachable`, `backup.folder`, `disk.logs`. That is 19 server checks and, with the six client checks, **25 in all**, with no id twice; the conformance case `doctor-order` pins the whole server list and its order, and `doctor-facts-*` pin the wording of the seven. The six client checks are always listed, in the order `connect.discovery`, `connect.process`, `connect.ping`, `version.api`, `connect.token`, `version.tool`, with `skip` for those an earlier failure made impossible. Doctor never asks for a permission and never changes anything.

Exit codes: 0 when `healthy` (`warn` allowed, `--strict` makes warn fail), 1 when any check failed, 3 when it could not connect (the client checks still print). Each failing check carries a remediation, for example `{hint:"Allow Perch in Privacy and Security, Accessibility.", openPane:"macos:Privacy_Accessibility"}`.

### 11.2 `perch capabilities` (`GET /v2/capabilities`)

Schema `capabilities` in `resources.schema.json`. `areas` has one entry per module (so a client can see "windows area present, window targeting not yet"), `features` has named features with `available`, `reason`, `mode`: `alwaysOnTop` (`liveCopy` Mac, `topmost` Windows), `workspaceCancel`, `windowTargeting`, `vialMacroWrite`, `profileSwitching` (false), `wholeConfigReset`, `profileRemove`, `keyboardKeymap`, `keyboardKeyWrite` (false), `events.displayChanged`, `elevatedWindowMove`, and the eight extras features `extras.keepAwake`, `extras.backup`, `extras.sync`, `extras.history`, `extras.health`, `extras.home`, `extras.mirror` and `extras.breakTimer` (section 9.1). With every area built, `areas` lists all eight (`core`, `settings`, `workspaces`, `macros`, `devices`, `windows`, `diagnostics`, `extras`) as `available:true` on both platforms; the conformance case `capabilities-all-areas` (host `all`) pins it. `permissions` gives the OS permission states (Mac) or `not-applicable`. `limits` repeats the numbers in section 2 so a client does not hard-code them. The CLI caches nothing; help marks Mac-only and Windows-only commands from the command table, not from capabilities, so help text is identical on both platforms (the golden test depends on it).

### 11.3 `perch version`

`perch version` and `perch --version` print `perch <tool version> (api 2.0), Perch <app version> on <platform>` (the app part is `Perch is not running` when it cannot be reached; exit 0 either way). `--json`: `{tool:{version,apiVersion}, app?:{version,platform,apiVersion}}`. `/ping` carries the app side.

---

## 12. The CLI

### 12.1 Shape

Noun-verb, driven by one table: `docs/schemas/cli/<area>.json` (entries of `cli-command.schema.json`), merged and turned into `CliTable.g.swift` and `CliTable.g.cs`. Parsing, help, `perch schema`, completion and golden help all come from the table, so a command is added by adding one JSON entry. An option can be `hidden` (accepted, never shown in help, `perch schema` or completion) and can `standsFor` a required positional (`workspace run --name` and `--id`, which the old tool took instead of the words). A command's request is a route template plus option-to-body/query maps; only a command that needs more than that (events, wait, interactive confirm) has a hand-written handler in the CLI's `Handlers/` folder.

### 12.2 Global flags and behaviour

| Flag | Meaning |
|:--|:--|
| `--json` | machine output (section 12.5) |
| `--envelope` | print the full envelope instead, on any command |
| `-q`, `--quiet` | print only ids (lists) or nothing (actions); errors still go to stderr |
| `--timeout <dur>` | bound the request (default 15 s) or the `--wait` (default 60 s); `events` stops after it with exit 0 |
| `-y`, `--yes` | confirm a destructive command |
| `-w`, `--wait` | on job commands, follow the job to the end |
| `--dry-run` | on commands that support it, show what would change |
| `--include-sensitive` | on exports |
| `--port <n>` | use this port instead of the one in the discovery file (token still from the file) |
| `--host-file <path>` | use this `automation.json` (and the `automation.token` beside it); also `PERCH_AUTOMATION_DIR` on both platforms (the Mac tool gains it; Windows has it). The flag wins |
| `--launch` | start Perch first and wait up to 10 s (existing) |
| `--fuzzy`, `--exact` | lookup steps (section 5.2) |
| `--lenient` | accept and ignore unknown options (compatibility; `PERCH_LENIENT=1`) |
| `--no-color` | no ANSI (also `NO_COLOR`). Output is plain by default when not a TTY |
| `-h`, `--help`, `-V`, `--version` | help and version |

Rules: **unknown flags and extra positionals are errors**: exit 2 with `perch: unknown option --minuts (did you mean --minutes?)` and the command's usage line, both on stderr. `--help` works at every level (`perch --help`, `perch workspace --help`, `perch workspace run --help`, and `perch help workspace run`), prints to **stdout**, exits 0. A command with no arguments that needs some prints its usage to stderr and exits 2; bare `perch` prints top-level help to stdout and exits 0. Flags may come before or after the command words and `--` ends flags. Help is plain text at 80 columns: usage line, description, arguments, options (with defaults, ranges and allowed values), tier and platform tags (`[guarded]`, `[destructive]`, `[Mac only]`), examples, exit codes the command can return. `perch help <topic>` shows topics: `ids`, `tiers`, `jobs`, `json`, `exit-codes`, `automation`, `settings`, plus any command path. Typed coercion: option values are converted by the declared type (int, number, bool accepts `true|false|on|off|yes|no|1|0`, duration, enum checked); legacy forms keep their loose coercion (section 12.5).

Output: no flag: lists print an aligned table with a header; `show` prints `key: value` lines; actions print one sentence; jobs print as in 6.4. Errors: `perch: <message>` and, when present, `hint: <hint>` on stderr; for `ambiguous` the candidates follow, one per line as `  <id>  <name>`.

`perch schema` prints the command tree as JSON: `{format:"perch.cli-schema", apiVersion, commands:[the table rows, without hidden options]}`. `perch completion bash|zsh|fish|powershell` prints a completion script generated from the same table (commands, options, enums; ref arguments complete from `list --quiet` of that resource); both tools print byte-identical scripts (`golden/completion`).

**Text both tools print** (pinned by the `cli-output-*` conformance cases and the goldens, so the two never drift): a usage mistake is `perch: <message>`, then `usage: <usage line>` and `Run "perch <command> --help" for details.` (or `Run "perch --help" for the commands.` at the top level), exit 2, all on stderr; a group on its own is `perch job needs a command.`; an unknown name suggests the nearest one by edit distance (adjacent swap costs one; a candidate counts when the distance is at most `max(1, min(2, length / 3))`); `--dry-run` on a command that cannot preview is a usage error (never silently run); an enum option or word is matched exactly (`perch completion PowerShell` is an error with the list). When Perch cannot be reached the message is `Perch is not running (or automation is switched off in Settings).` with the hint `Start Perch (or use --launch), and check Settings, Automation, Allow automation.`, or for a left-over `automation.json` `Perch is not running: <path> is left over from a Perch that has quit.`; with `--json` or `--envelope` such tool-side failures are printed as the error object (or the envelope) on stdout, as the server's are. `-q` prints ids for a list, nothing for an action, and still prints the answer of a read (`get`, `state`, `capabilities`, a job). A job prints `Job <id>: <state>` (`(partial)` when it ran to the end with failures), then what it is, progress while it runs, an error, the counts and one aligned line per item. Doctor prints a header, one line per check (`pass|warn|fail|skip`, id, title, message), a `fix:` line under a warning or failure, and a summary line. JSON is printed as Apple's pretty printer prints it (sorted keys, `"key" : value`, an empty container as `[` a blank line `]`) on both platforms. Event lines are `<time> <type padded to 18> <what happened>`; `perch events --json` skips the `stream.hello` line.

### 12.3 Legacy aliases

These keep their syntax and meaning and are rows in the table with `legacyJson:true`: `perch <feature> <verb> [--name value]` (the 12 toggle features and `perch`, via `/v2/command`), `perch set <key> <value>` (alias of `setting set`), `perch get <key>` (alias of `setting get`; prints the bare value, booleans as `true`/`false`), `perch action <id>` (alias of `action run`), `perch macro <name...>` (alias of `macro run`; the words are joined), `perch workspace run <name...>`, `perch state` (prints the `data` of `/v2/state`, pretty JSON as today), `perch commands` (id, tier, summary lines as today), `perch ping`. Numbers 0 and 1 and on/off/yes/no are still accepted as booleans in these.

### 12.4 Command tree

`state`, `commands`, `ping`, `version`, `doctor`, `capabilities`, `schema`, `completion`, `help`, `events`; `job` (list show wait cancel); `setting` (list describe get set reset validate apply diff export import); `workspace` (list show create rename duplicate delete update capture run plan status cancel export import; `item` add set move remove); `macro` (list show create update rename duplicate delete validate run stop status export import); `keyboard` (list; `macro` list show export, with set and import answering "not available yet"; `keymap show`); `device` (list show controls rename forget; per-device settings are `setting ... --device`); `binding` (list show add set remove move clear export import); `profile` (list show add remove active; there is no `profile use`); `action` (list describe check run); `display` (list show); `window` (list show layouts place focus pin unpin pinned snap move resize maximise almost-maximise maximise-height centre restore next-display previous-display); `zoom show`, `draw show`, `pointer jump`, `break` (start stop status), `teleprompter` (show hide toggle play pause toggle-play speed jump open load; Mac only, docs/teleprompter.md), `keep-awake` (on off toggle status; `schedule` list add remove enable disable); `backup` (list inspect now restore), `sync` (status now), `history` (list snapshots show save restore), `health` (list show), `home` (list set reset), `mirror cameras`, `log tail` (phase 9); plus the legacy forms. Option names follow section 9 (`--app`, `--window`, `--display`, `--device`, `--from-file`, `--out`, `--on-conflict`, `--allow-redacted`).

### 12.5 `--json` and legacy JSON

New commands: `--json` prints the response `data` as one pretty JSON document and `--envelope` prints the whole envelope. On error `--json` prints the envelope's `error` object as JSON to stdout and the exit code is set as usual. **Legacy forms** (rows with `legacyJson:true`) keep their old `--json` output exactly: the v1 reply shape `{"ok":true,"message":"...","value":...,"state":{...}}` (rebuilt from the v2 data) or `{"ok":false,"error":"<text>"}`, now with an added `"code"` member; exit codes follow section 3.4. A legacy form given `--wait`, `--dry-run` or any other v2-only flag prints the envelope shape instead. `perch state --json` and `perch commands --json` print the v1 shapes (the bare array for `commands`).

---

## 13. Endpoints

All `/v2`, all need the token, all reply with the envelope. Tier column: highest tier of the route; "per key" means the setting descriptors decide; "job" means 202 plus a job.

| Method and path | Tier | Notes |
|:--|:--|:--|
| `GET /ping` | none | no token. Adds `apiVersion`, `apis` |
| `GET /v2/state` | safe | the v1 state plus `apiVersion`, `revision`, `workspace{running,name,step,of}`, `macros{running[]}`, `breakTimer{on,endsAt}`, `jobs{active}`, and on the Mac `teleprompter{showing,running,mode,script}` (the script's title, never its text; docs/teleprompter.md) (additive; the Stream Deck plugin ignores them) |
| `GET /v2/capabilities`, `GET /v2/doctor` | safe | section 11 |
| `GET /v2/commands`, `POST /v2/command` | per command | the legacy RPC with typed descriptors (`name, type, required, enum, min, max, default, description`); `{command,args}` in, `{message, value?, state?}` out |
| `GET /v2/schema/{name}` | safe | serves a JSON Schema from this contract (`envelope`, `job`, `event`, `resources`, ...) |
| `GET /v2/events` | safe | SSE, section 7 |
| `GET /v2/jobs`, `GET /v2/jobs/{id}`, `GET /v2/jobs/{id}/wait`, `POST /v2/jobs/{id}/cancel` | safe | section 6 |
| `GET /v2/settings`, `GET /v2/settings/{key}` | safe | `?device=` for device scope |
| `PUT /v2/settings/{key}` | per key | `If-Match`; hardware keys return a job |
| `POST /v2/settings:validate`, `:apply`, `:reset`, `:import`; `GET /v2/settings:diff`, `:export` | per key; reset-all destructive | `:apply` and `:reset` take `If-Match` and `dryRun` |
| `GET, POST /v2/workspaces`; `GET, PATCH, DELETE /v2/workspaces/{ref}` | guarded (reads safe); DELETE destructive | `dryRun` on writes |
| `POST /v2/workspaces/{ref}/duplicate`, `GET /v2/workspaces/{ref}/plan` | guarded / safe | |
| `POST /v2/workspaces/{ref}/items`; `PATCH, DELETE /v2/workspaces/{ref}/items/{item}`; `POST /v2/workspaces/{ref}/items/{item}/move` | guarded | |
| `POST /v2/workspaces/{ref}/run` | guarded, job | `dryRun` returns the plan; `?wait=` |
| `GET /v2/workspaces:status`, `POST /v2/workspaces:cancel`, `GET, POST /v2/workspaces:capture`, `GET :export`, `POST :import` | safe / guarded | import destructive on replace |
| `GET, POST /v2/macros`; `GET, PATCH, DELETE /v2/macros/{ref}` | guarded (reads safe); DELETE destructive | |
| `POST /v2/macros/{ref}/duplicate`, `/run` (job), `/stop`; `POST /v2/macros:validate`, `:stop-all`; `GET :status`, `:export`; `POST :import` | guarded | |
| `GET /v2/keyboards`, `GET /v2/keyboards/{board}/macros[/{slot}]`; `PUT /v2/keyboards/{board}/macros/{slot}`, `POST .../macros:import` | safe (reads); writes guarded, job | writes are not built: read-only in this release (open question 6) |
| `GET /v2/devices`, `GET /v2/devices/{ref}`, `/controls` | safe | `?connected=&family=` |
| `PATCH /v2/devices/{ref}` (rename); `POST /v2/devices/{ref}/forget` | guarded; forget destructive | `dryRun`; ignore, register and health are not built |
| `GET, POST /v2/profiles`; `GET /v2/profiles/{ref}`, `GET /v2/profiles:active`; `DELETE /v2/profiles/{ref}` | safe / guarded; DELETE destructive | `{ref}` is `<device>~<app>` or an app id |
| `GET /v2/bindings`, `GET /v2/bindings/{id}`; `POST /v2/bindings`, `PATCH, DELETE /v2/bindings/{id}`, `POST /v2/bindings/{id}/move` | safe / guarded | `?device=&app=&trigger=&effective=`; the id is `<device>~<app>~<trigger id>` |
| `POST /v2/bindings:clear`; `GET /v2/bindings:export`, `POST /v2/bindings:import` | clear destructive; export safe (guarded with `includeSensitive`); import guarded, destructive when it replaces | |
| `GET /v2/keyboards/{board}/keymap` | safe | read only; `?layer=` |
| `GET /v2/actions`, `GET /v2/actions/{id}`, `POST /v2/actions/{id}/check` | safe | |
| `POST /v2/actions/{id}/run` | guarded | `{target?, dryRun?}` |
| `GET /v2/displays`, `GET /v2/displays/{ref}`; `GET /v2/windows`, `GET /v2/windows/{id}`; `GET /v2/windows:pinned`, `GET /v2/layouts` | safe | |
| `POST /v2/windows/{id}/place`, `/focus`, `POST /v2/windows:place`, `:focus` | guarded | moving or raising another app's window is not what a link should do without the opt-in; `action run` of a window action is guarded for the same reason (as built, which refines the earlier draft that made them safe) |
| `POST /v2/windows/{id}/pin`, `/unpin`, `POST /v2/windows:pin`, `:unpin`; `POST /v2/pointer:jump`; `GET /v2/break` | safe | pin is safe, as `always-on-top` commands are today |
| `/v2/keep-awake...`, `/v2/backups...`, `/v2/sync...`, `/v2/history...`, `/v2/home...`, `/v2/mirror/cameras` | per route | phase 9 |
| `GET/POST /v1/state`, `/v1/commands`, `/v1/command` | as today | frozen (section 1) |

A colon path segment (`workspaces:export`) is a collection-level verb, so it never collides with a `{ref}` (a workspace named "export" is `/v2/workspaces/export`).

---

## 14. Examples

Headers (`Authorization`, `Content-Type`) are left out. Each is one call per area.

**Settings: set one value**

```
PUT /v2/settings/ring.size        {"value": 64}
200 {"ok":true,"data":{"key":"ring.size","previous":48,"value":64,"changed":true},
     "meta":{"apiVersion":"2.0","platform":"mac","requestId":"r_a41f09c2d6e1","revision":"9c2e-42"}}
```

**Settings: refused value**

```
PUT /v2/settings/focus-dim.strength   {"value": 3}
422 {"ok":false,"error":{"code":"validation-failed","message":"focus-dim.strength must be between 0.1 and 0.95.",
     "details":{"problems":[{"path":"value","code":"out-of-range","min":0.1,"max":0.95}]}},"meta":{...}}
```

**Workspaces: run as a job and wait**

```
POST /v2/workspaces/Morning/run?wait=20      {}
202 {"ok":true,"data":{"jobId":"j_0b8d5e1c4a7f4e3c9d2a6b1f8e7c3a50","kind":"workspace.run","state":"running",
     "target":{"kind":"workspace","id":"3F2A9C7E-5B1D-4C8A-9E02-7D6B1A4F8C33","name":"Morning setup"},
     "createdAt":"2026-10-27T09:00:00+11:00","startedAt":"2026-10-27T09:00:00+11:00",
     "progress":{"step":1,"of":4,"label":"Safari"},"updateSeq":2},"meta":{"matched":"prefix","...":"..."}}
```

(`meta.matched` carries the lookup result, section 5.2, on any route that resolved a `{ref}`.) When it finishes within 20 seconds the reply is 200 with `state:"succeeded"` and:

```
"result":{"status":"partial","counts":{"launched":1,"moved":2,"failed":1},"items":[
  {"item":{"id":"...","name":"Safari"},"outcome":"moved","windowId":"w4182","display":"37D8832A-2D66-02CA-B9F7-8F30A301B230"},
  {"item":{"id":"...","name":"Figma"},"outcome":"failed","note":"Figma did not open a window in 15 seconds.","errorCode":"timeout"}]}
```

**Workspaces: ambiguous name**

```
GET /v2/workspaces/Mor
409 {"ok":false,"error":{"code":"ambiguous","message":"More than one workspace starts with \"Mor\".",
     "details":{"kind":"workspace","ref":"Mor","candidates":[{"id":"3F2A...","name":"Morning setup"},{"id":"9B1C...","name":"Mornings, quiet"}]},
     "hint":"Use the id, or more of the name."},"meta":{...}}
```

**Macros: show**

```
GET /v2/macros/Sign%20off
200 {"ok":true,"data":{"id":"5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11","name":"Sign off","mode":"once","gapMs":0,"ifRunning":"ignore",
     "steps":[{"type":"text","text":"Cheers, Paul"},{"type":"key","usage":40,"action":"tap"}],
     "bindingCount":1,"problems":[]},"meta":{...}}
```

**Devices: list**

```
GET /v2/devices?connected=true
200 {"ok":true,"data":{"items":[{"id":"istPro","name":"ELECOM ISTPRO","family":"elecom","connected":true,"registered":true,
     "route":"direct","hasOwnSettings":true,"hasOwnBindings":true,"battery":null},
     {"id":"usb-046d-b034","name":"Unregistered pointing device","family":"pointing","connected":true,"registered":false}]},"meta":{...}}
```

**Bindings: add and change, then the destructive refusal**

```
POST /v2/bindings   {"device":"istPro","trigger":"hidBit-7","action":{"kind":"catalogue","id":"snapRight"}}
200 {"ok":true,"data":{"id":"istPro~~hidBit-7","order":5,"action":{"kind":"catalogue","id":"snapRight","title":"Snap window to the right half"},"note":"Snap window to the right half","valid":true},"meta":{...}}

PATCH /v2/bindings/istPro~~hidBit-7   {"action":{"kind":"catalogue","id":"maximise"}}
200 {"ok":true,"data":{"id":"istPro~~hidBit-7","previousId":"istPro~~hidBit-7","changed":true,"order":5,"action":{...},"note":"..."},"meta":{...}}   (binding.changed {action:"update"} is published)

POST /v2/devices/istPro/forget            (no confirm)
428 {"ok":false,"error":{"code":"needs-confirmation","message":"This removes ELECOM ISTPRO's settings and 14 bindings.",
     "details":{"effects":["Removes the device's own settings","Removes 14 bindings"],"plan":{"removes":{"bindings":14}},"undo":"Perch Settings, Undo"}},"meta":{...}}
```

**Actions: run on a chosen window**

```
POST /v2/actions/snapLeft/run   {"target":{"app":"Safari","display":"2"}}
200 {"ok":true,"data":{"action":"snapLeft","window":{"id":"w4182","app":{"name":"Safari"},"title":"Perch","frame":{"x":0,"y":25,"w":960,"h":1055},"display":"37D8..."},
     "matched":"app-front"},"meta":{...}}
```

**Windows: list**

```
GET /v2/windows?app=Safari
200 {"ok":true,"data":{"items":[{"id":"w4182","app":{"name":"Safari","bundleId":"com.apple.Safari","pid":911},"title":"Perch","frame":{"x":0,"y":25,"w":960,"h":1055},
     "display":"37D8...","minimised":false,"frontmost":true,"pinned":false}]},"meta":{...}}
```

**Import dry run**

```
POST /v2/workspaces:import?dryRun=true  {"file":{"format":"perch.export","version":1,"kind":"workspaces","items":[...]},"onConflict":"replace"}
200 {"ok":true,"data":{"plan":[{"item":{"id":"3F2A...","name":"Morning setup"},"action":"replace","repaired":["frame clamped"],"problems":[],"noTargetHere":false}],
     "summary":{"create":0,"skip":0,"replace":1,"rename":0,"invalid":0}},"meta":{...}}
```

**Doctor**

```
GET /v2/doctor
200 {"ok":true,"data":{"healthy":false,"summary":{"pass":9,"warn":1,"fail":1,"skip":4},"checks":[
     {"id":"perm.accessibility","status":"fail","title":"Accessibility","message":"Perch cannot move windows.","origin":"server",
      "remediation":{"hint":"Allow Perch in Privacy and Security, Accessibility.","openPane":"macos:Privacy_Accessibility"}},
     {"id":"win.elevation","status":"skip","title":"Elevation","origin":"server"}]},"meta":{...}}
```

**Capabilities**

```
GET /v2/capabilities
200 {"ok":true,"data":{"apiVersion":"2.0","apis":["v1","v2"],"build":{"app":"Perch","version":"1.15.0","platform":"windows"},
     "areas":{"workspaces":{"available":true},"windows":{"available":true}},
     "features":{"alwaysOnTop":{"available":true,"mode":"topmost"},"vialMacroWrite":{"available":false,"reason":"The Windows Vial byte writer is not verified."},
                 "profileSwitching":{"available":false,"reason":"Profiles are chosen by device and front app, automatically."}},
     "permissions":{"accessibility":"not-applicable"},"limits":{"bodyBytes":5242880,"jobsRetained":100,"eventsRetained":500,"maxSseClients":8}},"meta":{...}}
```

**Events**

```
GET /v2/events?types=job.updated,device.*
id: 1
event: stream.hello
data: {"id":1,"type":"stream.hello","time":"2026-10-27T09:00:00+11:00","data":{"apiVersion":"2.0","epoch":"c41e9a02","lastId":1,"revision":"9c2e-42"}}

id: 2
event: device.connected
data: {"id":2,"type":"device.connected","time":"2026-10-27T09:01:12+11:00","data":{"device":{"id":"mxMaster3S","name":"MX Master 3S"}}}

: hb
```

---

## 15. Module registration (parallel work without shared-file edits)

### 15.1 Idea

Phase 1 builds the shared core **and a stub module for every area, already listed in the one registry file**. After that, each area is a folder of its own files and a phase never edits another area's files or the shared core (except by agreement). A module hands the core everything it contributes through one descriptor.

A module descriptor has: `id` (area name), `routes` (method, pattern, tier, escalation rules, async flag, dryRun flag, handler), `commands` (RPC command descriptors for `/v2/commands`), `jobKinds`, `events` (types it raises), `capabilities()` (areas and features), `doctorChecks` (server checks), and the file names of its CLI and settings fragments. Handlers get a request context (caller channel, parsed and strictly checked body or query, the lookup helper, `dryRun`, `confirm`, `ifMatch`, the job registry, the event bus, an injected clock, the host interface) and return data, a job, or a typed failure (`code`, `message`, `details`, `hint`). The core does the rest: auth, Host and Origin, limits, tier and confirm checks, envelope, statuses, request ids, revision and `If-Match`, idempotency, logging.

Host interface: one narrow interface per area, defined in the shared core and implemented in the platform host project (so the pure core and modules' logic never touch services directly): `onMain` (hop), `config` (read, `update(source, change)` which bumps the revision and raises `setting.changed`), `permissions`, `clock`, plus the area interfaces (`WorkspacesHost`, `MacrosHost`, `DevicesHost`, `WindowsHost`, `ExtrasHost`). Fakes for these power the conformance suite.

### 15.2 Registry and file names

| | Mac | Windows |
|:--|:--|:--|
| Pure core (tested, no system calls) | `Sources/RemapperCore/AutomationV2/Core/`: `Envelope.swift`, `Failure.swift`, `Tier.swift`, `Ref.swift`, `Router.swift`, `Module.swift`, `Jobs.swift`, `EventBus.swift`, `Idempotency.swift`, `Revision.swift`, `Hosts.swift` | `windows/src/Perch.Pointer.Core/AutomationV2/Core/` (same names, `.cs`) |
| Generated tables | `Sources/RemapperCore/AutomationV2/Generated/SettingsTable.g.swift`, `CliTable.g.swift`, `CommandTable.g.swift` | `.../AutomationV2/Generated/*.g.cs` |
| Area logic (pure) | `Sources/RemapperCore/AutomationV2/Modules/<Area>/` | `windows/src/Perch.Pointer.Core/AutomationV2/Modules/<Area>/` |
| Area module (binds to services) | `Sources/TrackballRemapper/Automation/V2/Modules/<Area>Module.swift` | `windows/src/Perch.Windows/Control/AutomationV2/Modules/<Area>Module.cs` |
| Host implementation | `Sources/TrackballRemapper/Automation/V2/HostBridge.swift` plus `HostBridge+<Area>.swift` | `.../Control/AutomationV2/HostBridge.cs` plus `HostBridge.<Area>.cs` (partial) |
| Transport (HTTP, SSE, limits) | `Sources/TrackballRemapper/Automation/V2/AutomationHTTP.swift` (called from the existing `AutomationService.route`) | `.../Control/AutomationV2/AutomationHttp.cs` (called from `AutomationServer.Route`) |
| **The registry** (one line per module, pre-filled with every area by phase 1) | `Sources/TrackballRemapper/Automation/V2/AutomationModules.swift` | `.../Control/AutomationV2/AutomationModules.cs` |
| CLI | `Sources/PerchCLI/`: `main.swift` (entry only), `Cli/Parser.swift`, `Cli/Render.swift`, `Cli/Client.swift`, `Cli/Handlers/` | `windows/src/Perch.Pointer.Core/Cli/` (`Parser.cs`, `Render.cs`, `Client.cs`, `Handlers/`); `Perch.Cli/Program.cs` entry only. `AutomationCli.cs` is split into these |

Area names (module ids): `core` (ping, state, capabilities, jobs, events, schema, commands, legacy RPC), `settings`, `workspaces`, `macros`, `devices` (devices, profiles, bindings), `windows` (actions, displays, windows, layouts, pointer tools), `diagnostics`, `extras`.

Shared data, one fragment per area so nobody edits the same file:

* CLI commands: `docs/schemas/cli/<area>.json`. Settings: `docs/schemas/settings/<section>.json` (the owning area, usually `settings`; per-section files). Resource schemas: `docs/schemas/<area>.*.schema.json` (new ones; the shared `resources.schema.json` is edited only to add a shape, by append).
* Conformance cases: `docs/conformance/cases/<area>/*.json`, CLI cases `docs/conformance/cli/<area>/*.json`, host fixtures `docs/conformance/hosts/*.json` (append only; one new fixture per area).
* Generator: `tools/gen_automation_tables.py` reads the fragments and writes the `.g.swift` and `.g.cs` files and `docs/conformance/golden/help/*.txt`. CI runs it and fails on a diff, so generated files are never edited by hand. (The existing precedent is `windows/tools/gen_catalog.py`.)

Rule of thumb for a reviewer: a phase pull request touches its own `Modules/<Area>` folders, its own fragments and cases, and at most the single `HostBridge+<Area>` file; a diff that touches `Core/` or another area's folder is a contract change and needs both platform owners.

---

## 16. Test strategy

**Language-neutral conformance suite** in `docs/conformance/`:

* `cases/<area>/*.json` (schema `conformance-case.schema.json`): each case names a fake host fixture (`hosts/<name>.json`: config, displays, windows, devices, permissions, a fixed clock, id seeds) and a list of steps, each a request (`method`, `path`, `headers`, `body`, `channel`) with the expected `status`, headers, body and published events. Matchers in expected strings: `$any`, `$string`, `$number`, `$bool`, `$uuid`, `$iso8601`, `$jobid`, `$requestid`, `$absent`, `$regex:`, `$contains:`; objects match as supersets unless `"$exact":true`. Cases are tagged with `platforms` where behaviour legitimately differs (a Windows-only `unsupported-on-platform`).
* No case is excused: the harnesses have no list of known divergences, so a case that only one platform passes fails. A case a platform cannot run is tagged with `platforms`.
* Both platforms run every case against the **pure router** in their core (no sockets): Swift `Tests/RemapperCoreTests/AutomationV2ConformanceTests.swift`, C# `windows/tests/Perch.Pointer.Tests/AutomationV2ConformanceTests.cs`. Each loads the JSON from `docs/conformance` (Mac via `#filePath`, Windows through the test project's `Content` include of the folder), builds its fake host from the fixture, injects the clock and id generator (job ids `j_` + a counter in hex padded to 32), and compares. A mismatch names the case id and step.
* Must-have case groups (phase 1): envelope for every error code and HTTP status; 401, Host, Origin, `Sec-Fetch-Site`, body size, content type, strict members; tier and channel matrix (safe, guarded, destructive across token, link, shortcut, including `confirm`); lookup rule (id, exact, prefix, ambiguous, `--fuzzy`, `--exact`) for every `ref` type; jobs (accepted, running, succeeded, partial, failed, cancelled, wait with `since`, idempotency, singleton `busy`); events (hello, replay, `lost`, filtering); revision and `If-Match`; settings (list, describe, set, range failure, batch validate and apply atomicity, secret refusal, legacy aliases); import and export (redaction, conflict policies, dry run); `v1-compat` (the frozen `/v1` replies for all 50 command ids, `/ping` additions, 400 not 500, 405 not 404).
* **CLI cases** (`docs/conformance/cli/<area>/*.json`, `kind:"cli"`): `argv` (and `stdin`) in; the HTTP calls the CLI must send, a scripted server reply, and the expected `exit`, `stdout`, `stderr`. Covers parsing (unknown flag, did-you-mean, variadic names, `--`), exit codes for every error code, `--wait` loops, `--yes` and prompts, legacy `--json` shapes, `--envelope`. Run by both CLIs with a scripted transport (the Windows CLI already has one: `AutomationCliOptions` plus a message handler).
* **Exact output cases** (`cli/core/cli-output-*.json`): the text of reads, jobs, events, server errors, usage mistakes and not-running states, compared byte for byte by both CLIs. The harness replaces the discovery file's path in the output with `<automation.json>`. They are generated from the Mac tool against a scripted server and reviewed; a change to wording is a change to these files.
* **Golden completion and topics**: `golden/completion/<shell>.txt` and `golden/topics/<topic>.txt`, written by `tools/gen_automation_tables.py --golden` like the help goldens and compared by both tools.
* **Golden help**: `docs/conformance/golden/help/<path>.txt` for the top level, every group and every command, at 80 columns, no colour, generated from the table by `tools/gen_automation_tables.py --golden` through the renderer in the Mac tool, reviewed, committed. Both CLI test suites render help from their own table and compare byte for byte, so the two tools print the same text. Help always lists every command with `[Mac only]` / `[Windows only]` tags whatever platform it runs on.
* **Transport tests** (per platform, a real loopback server, few and fast): HTTP parsing and limits, timeouts, SSE framing and heartbeat, long-poll, connection caps, constant-time token path, no `Access-Control-*`. Windows needs these run once on a real PC (the server has never run on one); add a checklist to `windows/docs/automation.md`.
* **Contract tests for old clients**: `streamdeck/tools/mock-perch.js` and `streamdeck/test` run the `v1-compat` cases; `AutomationTests.swift` and `Perch.Pointer.Tests` keep their parser tests; `Automation.problem` stays pure and tested.
* **Registry drift** test (section 8.1) and **generated files are current** check run in CI.

---

## 17. Phase plan

Matches `docs/cli-coverage.md` section 5. Paths are relative to the repository root; `Mac core` = `Sources/RemapperCore/AutomationV2`, `Mac host` = `Sources/TrackballRemapper/Automation/V2`, `Win core` = `windows/src/Perch.Pointer.Core/AutomationV2`, `Win host` = `windows/src/Perch.Windows/Control/AutomationV2`. A phase may touch only the files listed (and new files inside its own folders). Mac and Windows halves can be separate agents; they meet at the conformance cases.

| # | Phase | Files it may touch |
|:--|:--|:--|
| 0 | Contract (this page) | `docs/cli-api-v2.md`, `docs/schemas/*`; creates the empty folders `docs/schemas/cli/`, `docs/schemas/settings/`, `docs/conformance/{cases,cli,hosts,golden/help}`. Updates `docs/perch-automation.md` and `windows/docs/automation.md` with a link and the two stale lines (Windows `key-caps`; workspace lookup) only |
| 1 | Server and protocol core | **Mac:** `Mac core/Core/*`, `Mac core/Generated/*` (stub tables), stubs for every `Modules/<Area>` folder and module, `Mac host/{AutomationHTTP,HostBridge,AutomationModules}.swift`, edits to `Sources/TrackballRemapper/Automation/AutomationService.swift` (call the v2 router, `/ping`, 400/405 fixes, timeouts), `Sources/RemapperCore/Automation.swift` (tier enum gains `destructive`, typed descriptors), `AutomationExecutor.swift` (one registry line, state additions), `AutomationShortcuts.swift` (tier check). **Windows:** the same under `Win core` and `Win host`, plus `AutomationServer.cs`, `Automation.cs`, `WindowsAutomationHost.cs`. **Shared:** `tools/gen_automation_tables.py`, `docs/conformance/**` (core groups) |
| 2 | CLI core | `Sources/PerchCLI/**`; `windows/src/Perch.Pointer.Core/Cli/**`, `AutomationCli.cs` (becomes a thin shim), `windows/src/Perch.Cli/Program.cs`; `docs/schemas/cli/core.json`; `docs/conformance/cli/core/**`, `golden/help/**`. Needs phase 1 for `--wait` and `events` |
| 3 | Settings | `Mac core/Modules/Settings/**`, `Mac host/Modules/SettingsModule.swift`, `HostBridge+Settings.swift`; Windows equivalents; `docs/schemas/settings/*.json`, `docs/schemas/cli/settings.json`; `docs/conformance/cases/settings/**`. Reads config structs, edits none. Mac: a read of per-computer values from `UserDefaults` (`AutomationService`, `BackupService`, `SyncService` accessors, read-only calls). Windows: `Perch.Sync/Settings.cs` reads |
| 4 | Workspaces | `Modules/Workspaces/**` and `WorkspacesModule`, `HostBridge+Workspaces` (both platforms); small edits to `Sources/TrackballRemapper/Presenting/WorkspaceService.swift` and `windows/src/Perch.Pointer/WindowTools/WorkspaceService.cs` (cancellation check, structured per-item result); `docs/schemas/cli/workspaces.json`, `workspace.*.schema.json`, cases |
| 5 | Macros | `Modules/Macros/**`, `MacrosModule`, `HostBridge+Macros`; small edits to `Sources/TrackballRemapper/MacroPlayer.swift` and `windows/src/Perch.Macros/MacroRuntime.cs` (completion callback, busy result); `docs/schemas/cli/macros.json`, cases. Keyboard macros read-only |
| 6 | Devices, profiles, bindings | `Modules/Devices/**`, `DevicesModule`, `HostBridge+Devices`; reads `SettingsStore`, `MouseRegistry`; per-device settings use phase 3's registry; `docs/schemas/cli/devices.json`, cases. Soft dependency on phase 7 for "this action runs here" |
| 7 | Actions, displays, windows | `Modules/Windows/**`, `WindowsModule`, `HostBridge+Windows`; edits to `Sources/TrackballRemapper/WindowManager.swift` and `Presenting/WindowList.swift` (act on a given window; stable display id), `windows/src/Perch.Platform/Native/WindowLayoutRunner.cs`, `Perch.Pointer/WindowTools/WindowNative.cs`, `Perch.Core/Actions/WindowsTable.cs` (platform flag); `docs/schemas/cli/windows.json`, cases |
| 8 | Diagnostics and event sources | `Modules/Diagnostics/**`, `DiagnosticsModule`, `HostBridge+Diagnostics`; event hooks in `Sources/TrackballRemapper/Settings/SettingsStore.swift`, `Engine.swift` (screen change), `PerchEngine.cs`, `DevicePlanner`, and a new Windows display-change observer; `docs/schemas/cli/diagnostics.json`, cases |
| 9 | Extras | one file per feature under `Modules/Extras/` and `ExtrasModule` / `HostBridge+Extras`; `docs/schemas/cli/extras.json`; cases. Features separately mergeable: keep-awake, backup, sync, history, health, home, mirror, keyboards (read-only) |
| 10 | Docs and tests, continuous | `docs/perch-automation.md`, `windows/docs/automation.md`, the Automation pages (`Sources/TrackballRemapper/Settings/AutomationPage.swift`, the Windows `AutomationPage.cs`, `AutomationExamples.cs`), `streamdeck/tools/mock-perch.js`, `streamdeck/test/**`, Shortcuts notes, the Windows real-PC checklist, `docs/conformance/**` gaps |

Order: 0, then 1; then 2, 3, 4, 5, 7 in parallel; 6 after 3; 8 and 9 last; 10 throughout. Sizes as in `docs/cli-coverage.md`. A phase is done when its conformance cases pass on both platforms, its help goldens match, `streamdeck/test` still passes, and `doctor` reports its area in `capabilities`.

---

## 18. Open questions for Paul

1. **Exit codes.** The brief's table puts "not found" at 3, "ambiguous" at 4 and "not running" at 8, but today's tools return 3 for not running and 4 for not authorised. Recommended: keep 3 and 4 as they are and use the table in section 3.4 (not found 8, ambiguous 12, needs confirmation 13). Alternative: take the brief's numbers and accept that existing shell scripts testing `$? -eq 3` change meaning.
2. **Name matching.** Recommended: id, exact name, unique prefix, with `--fuzzy` for the old Mac "contains". This tightens Mac slightly and loosens Windows. Alternative: keep "contains" as the default step 3 on both.
3. **Revision granularity.** Recommended: one counter for the whole shared config, `If-Match` optional, `--retry-on-conflict` in the CLI. Alternative: a revision per section (fewer false conflicts when the UI edits something unrelated, more bookkeeping).
4. **Typos in the old syntax.** Recommended: unknown options on the legacy forms warn for one release and then fail; new commands fail at once. Alternative: fail everywhere now.
5. **Device ids.** Recommended: reuse the existing `DeviceKind` strings and `usb-<vid>-<pid>` only for unregistered devices. Alternative: a new scheme for all devices, which would need a migration of every `deviceSettings` key and every saved binding scope.
6. **Keyboard macro writes in 2.0.** Recommended: read-only in 2.0, with Mac and VIA writes added later behind `guarded` and a job. Writing keyboard memory from a script is slow and can fail halfway, and the Windows Vial writer is unverified.
7. **Automation switches over the API.** Recommended: readable, not settable (a script that turns off "Allow automation" cuts itself off, and one that turns on "Let links run any command" widens what a web link can do). Alternative: settable but `guarded`.
8. **`--json` on old forms.** Recommended: keep the exact v1-shaped reply for legacy forms and use the envelope for new commands (section 12.5), with `--envelope` to force it. Alternative: switch every `--json` to the envelope now and tell script owners.
