# Perch conformance suite

Language-neutral test cases for the API v2 contract (`docs/cli-api-v2.md` section 16). Both platforms run every case: the Mac in `Tests/RemapperCoreTests/AutomationV2ConformanceTests.swift`, Windows in its own test project. Case schema: `docs/schemas/conformance-case.schema.json`. The Mac phase 1 and 2 agent owns this folder; later phases add files, never edit another phase's.

```
hosts/<name>.json         fake host fixtures (default for router cases, cli for CLI cases) (`all` builds every area at once: capabilities and doctor order)
cases/<area>/*.json       kind "router": requests run against the pure router
cases/v1-compat/*.json    the frozen /v1 and /ping behaviour
cli/<area>/*.json         kind "cli": argv run through the CLI with a scripted transport
golden/help/*.txt         `perch help <path>` output at 80 columns (generated, then compared byte for byte)
golden/topics/*.txt       `perch help <topic>` output
golden/completion/*.txt   `perch completion <shell>` scripts
```

## Host fixture (hosts/default.json)

`platform`, `version`, `token`, `port`, `clock` (a fixed ISO 8601 time; a step's `advanceMs` moves it), `revisionEpoch`, `revisionStart` (so the first revision is `c41e9a02-41`), `switches` (`enabled`, `links`, `linksAny`), `permissions`, `configProblems`, `configPath`, `displayCount`, `deviceCount`, `facts` (`elevated`, `logiOptionsRunning`, `mouseAssistantRunning`, read by the Windows doctor checks), `bodyLimit` and `v1BodyLimit` (lowered so a small body proves the limit), `eventsRetained` (the ring size), `commandResults` (a command id to `{error:{kind,message}}` for the fake executor: kind is one of failed, invalid, validation, notFound, ambiguous, permission, busy), `refs` (lists for the lookup test route), `testModule` (true: register the reference test routes below). `hostPatch` in a case is a JSON merge patch over the fixture. Cases are tagged `platforms` where a result legitimately differs.

Determinism: request ids are `r_` plus a 12-digit hex counter starting at 1, job ids are `j_` plus a 32-digit hex counter starting at 1, the clock is fixed, the event epoch equals `revisionEpoch`. The fake executor answers `<feature>.<on|off|toggle>` with "<feature> <verb>", `setting.get` with "<key> is natural" and value `"natural"`, `action.run` with id `nope` as a not-found error, anything else with "Ran <command>"; its state is `Perch 2.8.8`, not paused, every feature off, setting `scroll.direction: natural`.

## Router cases

A step is a request (`method`, `path` with query, `headers`, `body`, `channel`) and an `expect` (`status`, `headers` compared case-insensitively on names, `body`, `events`). The harness adds `Host: 127.0.0.1:<port>` and `Authorization: Bearer <token>` unless `channel` is `none` (no Authorization) or `link`/`shortcut` (the router is called for that channel: no Host or token check, as perch:// links and shortcuts never go through `/v2`); a header whose value is `$absent` removes the default. A string `body` is sent as given (for bad JSON); anything else is serialised as JSON with `Content-Type: application/json; charset=utf-8`. Paths starting `/ping` or `/v1/` go to the v1 handler, everything else to the router.

Matchers are those of the schema (`$any`, `$string`, `$number`, `$bool`, `$uuid`, `$iso8601`, `$jobid`, `$requestid`, `$absent`, `$regex:`, `$contains:`). Objects match as supersets unless `"$exact": true`. One extension: an array whose first element is `"$prefix"` matches when the following elements match the leading elements of the actual array (used for long lists). `expect.events` is an ordered subsequence of the events published during the step.

A response from `GET /v2/events` has no JSON body: the harness opens the stream, takes what is queued without waiting (`stream.hello` and any replay) and exposes it as `{"stream": [event, ...]}`, then closes the stream.

## The settings fixture (hosts/settings.json)

The default host plus a `settings` member that builds the fake settings store the settings cases use: `devices` (the ids a per-device value may be given for), `values` (what is set: `key` or `key@device`; everything else is at its default, and a device that has no value of its own follows the shared one for the keys that allow it), `secrets` (the keys that have a value; it is never returned) and `resetAll` (whether the platform can reset everything). Writes go straight into that store, so the cases test the module's own rules; each platform tests its real config plumbing separately. Both platforms' fakes (`Tests/RemapperCoreTests/SettingsTestSupport.swift`, `windows/tests/Perch.Pointer.Tests/V2/FakeSettingsHost.cs`) must behave the same. A safety copy is saved at `/test/safety/config-before-<label>.json`.
## Workspaces fixture

`hosts/workspaces.json` is `default.json` plus a `workspaces` section the fake workspaces host is built from: `displays` (id, index, name, main, frame, usable), `apps` (name, bundleId, exe, running, installed), `windows` (open windows capture may save), `workspaces` (stored JSON) and `run` (`failApps`: apps whose launch fails; `holdAfter`: run that many items inline, then wait up to 5 seconds for a cancel). The fake derives each run outcome from the plan; an app not listed counts as installed. Cases under `cases/workspaces/` use `"host": "workspaces"` and `hostPatch` for variations. Numbers in rectangles are points on the Mac and pixels on Windows (the fixture uses the same numbers).

## Reference test routes (testModule: true)

Both platforms implement these in test code only. They exist so the core can be exercised without any area.

| Route | Does |
|:--|:--|
| `GET /v2/_test/ref/{kind}/{ref}` | resolves `ref` against `refs[kind]` by the one lookup rule (`?fuzzy`, `?exact`); data `{id, name}`, `meta.matched` |
| `GET /v2/_test/fail/{code}` | raises the error with that code ("Test failure.", hint "This is a test.") |
| `POST /v2/_test/safe`, `/guarded`, `/destructive` | tiers safe, guarded and destructive (dry run allowed; plan: effects `["Deletes the test thing."]`, plan `{removes:{things:1}}`, undo `"Settings, Undo"`) |
| `POST /v2/_test/import` | body `{onConflict}` required; guarded, destructive when `onConflict` is `replace` (effects `["Replaces 1 existing item."]`, undo null); dry run allowed |
| `POST /v2/_test/strict` | body `{name}` required, no other member |
| `POST /v2/_test/open` | any body member allowed; echoes the body |
| `GET /v2/_test/config`, `PUT /v2/_test/config` | a config value (`{value}`); `ETag` on both; PUT takes `If-Match` and bumps the revision (raising `setting.changed`, keys `["test.value"]`, source `api`) |
| `POST /v2/_test/publish` | body `{type, data}`: publishes an event |
| `POST /v2/_test/jobs` | body `{kind, singleton?, target?}`: begins a job, 202 with `Location` (async: `Idempotency-Key`, `?wait=`) |
| `POST /v2/_test/jobs/{id}/drive` | body `{op}`: `start`, `progress` (`step`, `of`, `label`), `item` (`item`, `outcome`, `note`), `finish` (`result`), `fail` (`code`, `message`), `check-cancel`, `acknowledge-cancel`; replies with the job |

## CLI cases

`argv` (the arguments after `perch`) and optional `stdin` in; `expect.exit`, `expect.stdout`, `expect.stderr` out (exact text, or one matcher string; line endings normalised). `expect.calls` lists the HTTP calls the tool must make, in order, and scripts the server: each call has `method`, `path` (exact or a matcher), optionally `body` (a superset match on the JSON the tool sent), `reply` (`{status, body}` or `{error: "unreachable"|"timed-out"}`) and, for `/v2/events`, `stream` (the lines of the response). Calls the tool makes beyond the list, or listed calls it does not make, fail the case. The CLI fixture (`hosts/cli.json`) gives the discovery result (`state` found, missing, stale or unreadable), the tool version (`toolVersion`), the environment variables and which streams are terminals. Colour is always off in cases. In `stdout` and `stderr` the harness replaces the discovery file's path with `<automation.json>`, so a case can pin a message that names it. The `cli-output-*` cases pin the exact text of reads, jobs, events, errors and not-running states on both tools; they are generated from the Mac tool against a scripted server and the other tool must print the same bytes.

## Help goldens

`golden/help/_top.txt` is `perch --help`; every command has `<path words joined by ->.txt`. Each platform renders help from its own copy of the table and compares byte for byte, so the two tools print the same text. Regenerate with `tools/gen_automation_tables.py --golden` (it runs `perch help <path>`, `perch help <topic>` and `perch completion <shell>`), review the diff, commit. Neither platform keeps a list of cases it is excused from: every case passes on every platform it is not tagged away from.

## Macros fixture and cases (phase 5)

`hosts/macros.json` is the default host plus a `macros` member: the macro list (`list`, in file order), `bindings` (the count of bindings that run each macro), `runMode` (`instant`: a run finishes at once; `hold`: it plays until stopped, so a case can cancel it; `busy`, `paused`, `permission`: the player refuses), `idStart` (new macro ids are `00000000-0000-4000-8000-` plus a 12-digit hex counter from here) and `keyboards` (VIA boards with their macro slots, decoded). Both platforms build a fake of the app's macros host from it (`MacrosTestSupport.swift`, `V2/MacrosTestSupport.cs`); with no `macros` member the area has an empty list, so `capabilities` always shows it. A write the fake applies bumps the config revision (so `If-Match` and `meta.revision` can be checked). `cases/macros/*.json` are router cases, `cli/macros/*.json` CLI cases (`--out` writes a file: the harness does not keep it).

## Devices fixture and cases (phase 6)

`hosts/devices.json` is the default host plus a `devices` member the fake devices host is built from (`DevicesTestSupport.swift`, `V2/DevicesTestSupport.cs`): `devices` (id, name, maker, family, connected, transport, registered, builtIn, renamable, forgettable, vendorId, productId, batteryPercent, charging, firmware, pages, controls `{kind,value,name}`, hasOwnSettings, notes), `base` and `profiles` (the stored bindings in the shared file format), `macros` (`{id,name}`), `shortcuts` (shortcut text to the members a shortcut action stores: the fake does not use either platform's real chord rules, which their unit tests cover), `appRule` (`dotted` for a bundle id, `exe` for a program name) and `appExample`, `unsupported` (an action kind or preset to the reason this computer cannot run it), `active` (the app in front and the device last used) and `keymaps` (a board id to its keymap, or `{notAvailable}`). Writes the fake applies bump the config revision; a removal, a clear and a replacing import note their Undo message. `cases/devices/*.json` are router cases, `cli/devices/*.json` CLI cases.

`hosts/all.json` is the default host plus the `settings`, `workspaces`, `macros`, `devices`, `windows`, `extras` and `diagnostics` members of the area fixtures, so every area is built over its fake at once, as in the real app. `cases/core/capabilities-all-areas.json` checks all eight areas and the features of each; `cases/diagnostics/doctor-order.json` checks the 19 server doctor checks in their one order. The area fixtures stay the place to put data for a case about one area.
