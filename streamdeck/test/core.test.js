import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { test } from "node:test";
import { MockPerch } from "../tools/mock-perch.js";
import { KINDS, PerchClient, PerchOffline, StatePoller, automationFileCandidates, breakSecondsLeft, commandFor, countdown, readAutomation, runtimeAfter, viewFor, EventStream, rotateFor, pushFor } from "../com.paulomalley.perch.sdPlugin/bin/core.js";

const tmp = () => path.join(fs.mkdtempSync(path.join(os.tmpdir(), "perch-sd-")), "automation.json");
const clientFor = (file) => new PerchClient({ readAutomationFile: () => readAutomation([file]), timeoutMs: 1000 });

// ---------------------------------------------------------------- finding the file

test("automation file locations", () => {
  assert.deepEqual(automationFileCandidates({ env: { PERCH_AUTOMATION_FILE: "/x/a.json" }, platform: "darwin" }), ["/x/a.json"]);
  assert.deepEqual(automationFileCandidates({ env: {}, platform: "darwin", home: "/Users/p" }), ["/Users/p/Library/Application Support/TrackballRemapper/automation.json"]);
  const win = automationFileCandidates({ env: { APPDATA: "C:\\Users\\p\\AppData\\Roaming", LOCALAPPDATA: "C:\\Users\\p\\AppData\\Local" }, platform: "win32", home: "C:\\Users\\p" });
  assert.equal(win.length, 3);
  assert.ok(win[0].includes("Perch") && win[0].endsWith("automation.json"));
  assert.ok(win[1].includes("TrackballRemapper"));
});

test("readAutomation takes the first good file and ignores bad ones", () => {
  const files = { "/a": "not json", "/b": JSON.stringify({ port: 0, token: "x" }), "/c": JSON.stringify({ port: 47615, token: "abc", pid: 1 }) };
  const read = (p) => { if (!(p in files)) throw new Error("missing"); return files[p]; };
  assert.equal(readAutomation(["/missing", "/a", "/b", "/c"], read).port, 47615);
  assert.equal(readAutomation(["/missing", "/a", "/b"], read), null);
});

// ---------------------------------------------------------------- what a button shows

test("countdown wording", () => {
  assert.equal(countdown(270), "4:30");
  assert.equal(countdown(3909), "1:05:09");
  assert.equal(countdown(-5), "0:00");
});

const on = (extra = {}) => ({ paused: false, features: { keepAwake: { on: false }, focusDim: { on: true }, hideDesktop: { on: false }, mirror: { on: false }, keystrokes: { on: true }, cursorRing: { on: false }, ...extra }, settings: { "scroll.direction": "traditional", "scroll.smooth": false } });

test("buttons say Perch is not running when there is no state", () => {
  for (const kind of Object.keys(KINDS)) {
    const v = viewFor(kind, null);
    assert.equal(v.offline, true, kind);
    assert.equal(v.state, 0, kind);
    assert.match(v.title, /not running/, kind);
  }
});

test("toggle buttons follow the state", () => {
  const s = on();
  assert.equal(viewFor("focusDim", s).state, 1);
  assert.equal(viewFor("hideDesktop", s).state, 0);
  assert.equal(viewFor("keystrokes", s).state, 1);
  assert.equal(viewFor("cursorRing", s).state, 0);
  assert.equal(viewFor("pause", { ...s, paused: true }).state, 1);
  assert.equal(viewFor("pause", s).state, 0);
  assert.equal(viewFor("smoothScroll", s).state, 0);
  assert.equal(viewFor("smoothScroll", { ...s, settings: { "scroll.smooth": true } }).state, 1);
});

test("keep awake shows the time left while it is on", () => {
  const now = Date.parse("2026-10-23T12:00:00Z");
  const s = on({ keepAwake: { on: true, endsAt: "2026-10-23T13:05:09Z" } });
  const v = viewFor("keepAwake", s, {}, now);
  assert.equal(v.state, 1);
  assert.equal(v.title, "1:05:09");
  assert.equal(viewFor("keepAwake", on({ keepAwake: { on: true, endsAt: null } }), {}, now).title, "On");
  assert.equal(viewFor("keepAwake", on(), {}, now).state, 0);
});

test("scroll direction shows where it is", () => {
  assert.equal(viewFor("scrollDirection", on()).title, "Scroll\nTraditional");
});

test("run action and command buttons show their own label", () => {
  assert.equal(viewFor("runAction", on(), { id: "snapLeft", title: "Left" }).title, "Left");
  assert.equal(viewFor("runAction", on(), { id: "snapLeft" }).title, "snapLeft");
  assert.equal(viewFor("command", on(), {}).title, "Perch\nCommand");
});

// ---------------------------------------------------------------- what a press sends

test("keep awake press: on the way you chose, off when it is on", () => {
  const off = on();
  assert.deepEqual(commandFor("keepAwake", {}, off), { command: "keep-awake.on", args: {} });
  assert.deepEqual(commandFor("keepAwake", { mode: "minutes", minutes: "30" }, off), { command: "keep-awake.on", args: { minutes: 30 } });
  assert.deepEqual(commandFor("keepAwake", { mode: "until", until: " 5pm " }, off), { command: "keep-awake.on", args: { until: "5pm" } });
  assert.deepEqual(commandFor("keepAwake", { mode: "app", app: "Keynote" }, off), { command: "keep-awake.on", args: { app: "Keynote" } });
  assert.ok(commandFor("keepAwake", { mode: "minutes", minutes: "" }, off).error);
  assert.ok(commandFor("keepAwake", { mode: "until" }, off).error);
  assert.ok(commandFor("keepAwake", { mode: "app" }, off).error);
  assert.deepEqual(commandFor("keepAwake", { mode: "minutes", minutes: 30 }, on({ keepAwake: { on: true } })), { command: "keep-awake.off", args: {} });
});

test("toggle presses use the feature's toggle command", () => {
  assert.equal(commandFor("focusDim").command, "focus-dim.toggle");
  assert.equal(commandFor("hideDesktop").command, "hide-desktop.toggle");
  assert.equal(commandFor("cursorRing").command, "cursor-ring.toggle");
  assert.equal(commandFor("mirror").command, "mirror.toggle");
  assert.equal(commandFor("keystrokes").command, "keystrokes.toggle");
  assert.equal(commandFor("pause").command, "perch.toggle");
});

test("scroll direction cycles natural, traditional, system", () => {
  const dir = (d) => commandFor("scrollDirection", {}, { settings: { "scroll.direction": d } }).args.value;
  assert.equal(dir("natural"), "traditional");
  assert.equal(dir("traditional"), "system");
  assert.equal(dir("system"), "natural");
  assert.equal(dir(undefined), "natural");               // unknown: the cycle starts at the beginning
});

test("smooth scrolling flips", () => {
  assert.deepEqual(commandFor("smoothScroll", {}, { settings: { "scroll.smooth": true } }).args, { key: "scroll.smooth", value: false });
  assert.deepEqual(commandFor("smoothScroll", {}, { settings: { "scroll.smooth": false } }).args, { key: "scroll.smooth", value: true });
});

test("run action and generic command need setting up", () => {
  assert.deepEqual(commandFor("runAction", { id: " snapLeft " }), { command: "action.run", args: { id: "snapLeft" } });
  assert.ok(commandFor("runAction", {}).error);
  assert.deepEqual(commandFor("command", { command: "keep-awake.on", args: '{"minutes": 30}' }), { command: "keep-awake.on", args: { minutes: 30 } });
  assert.deepEqual(commandFor("command", { command: "focus-dim.toggle" }), { command: "focus-dim.toggle", args: {} });
  assert.ok(commandFor("command", {}).error);
  assert.match(commandFor("command", { command: "x", args: "{nope" }).error, /JSON/);
  assert.match(commandFor("command", { command: "x", args: "[1]" }).error, /object/);
});

// ---------------------------------------------------------------- talking to a (pretend) Perch

test("state and commands against the mock server", async () => {
  const file = tmp();
  const mock = await new MockPerch({ file }).start();
  try {
    const client = clientFor(file);
    assert.equal((await client.state()).features.focusDim.on, false);
    const reply = await client.command("focus-dim.toggle");
    assert.equal(reply.ok, true);
    assert.equal(reply.state.features.focusDim.on, true);
    assert.equal((await client.state()).features.focusDim.on, true);
    const bad = await client.command("keep-awake.on", { until: "soon" });
    assert.equal(bad.ok, false);
    assert.match(bad.error, /not a time/);
    assert.deepEqual(mock.log.map((l) => l.command), ["focus-dim.toggle", "keep-awake.on"]);
  } finally { await mock.stop(); }
});

test("a restart changes the port and the token and the client finds the new ones", async () => {
  const file = tmp();
  const mock = await new MockPerch({ file }).start();
  try {
    const client = clientFor(file);
    await client.state();
    const oldPort = mock.port, oldToken = mock.token;
    await mock.restart();
    assert.notEqual(mock.token, oldToken);
    const s = await client.state();                       // the old port is dead: the client reads the file again and tries once more
    assert.equal(s.app, "Perch");
    assert.equal(client.automation.token, mock.token);
    void oldPort;
  } finally { await mock.stop(); }
});

test("a new token on the same port is picked up after a refusal", async () => {
  const file = tmp();
  const mock = await new MockPerch({ file }).start();
  try {
    const client = clientFor(file);
    await client.state();
    mock.token = "f".repeat(64);
    fs.writeFileSync(file, JSON.stringify({ port: mock.port, token: mock.token, pid: 1 }));
    assert.equal((await client.state()).app, "Perch");
  } finally { await mock.stop(); }
});

test("offline: no file, then Perch appears", async () => {
  const file = tmp();
  const client = clientFor(file);
  await assert.rejects(client.state(), PerchOffline);
  const mock = await new MockPerch({ file }).start();
  try { assert.equal((await client.state()).app, "Perch"); } finally { await mock.stop(); }
});

test("offline: a file that points at nothing", async () => {
  const file = tmp();
  fs.writeFileSync(file, JSON.stringify({ port: 1, token: "x" }));
  await assert.rejects(clientFor(file).state(), PerchOffline);
});

test("the server refuses the wrong token, browser requests and other hosts", async () => {
  const file = tmp();
  const mock = await new MockPerch({ file }).start();
  try {
    const url = `http://127.0.0.1:${mock.port}/v2/state`;
    assert.equal((await fetch(url)).status, 401);
    assert.equal((await fetch(url, { headers: { Authorization: "Bearer nope" } })).status, 401);
    assert.equal((await fetch(url, { headers: { Authorization: `Bearer ${mock.token}`, Origin: "https://evil.example" } })).status, 403);
    assert.equal((await fetch(url, { headers: { Authorization: `Bearer ${mock.token}` } })).status, 200);
    assert.equal((await fetch(`http://127.0.0.1:${mock.port}/ping`)).status, 200);
  } finally { await mock.stop(); }
});

// ---------------------------------------------------------------- the shared poller

test("the poller reports state, goes null when Perch goes, and comes back", async () => {
  const file = tmp();
  const mock = await new MockPerch({ file }).start();
  const seen = [];
  const poller = new StatePoller(clientFor(file), (s) => seen.push(s ? "state" : "offline"), { intervalMs: 20, offlineIntervalMs: 20 });
  try {
    poller.start();
    await new Promise((r) => setTimeout(r, 80));
    assert.ok(seen.includes("state"));
    await mock.stop();
    await new Promise((r) => setTimeout(r, 120));
    assert.equal(seen.at(-1), "offline");
    await mock.start();
    await new Promise((r) => setTimeout(r, 150));
    assert.equal(seen.at(-1), "state");
  } finally { poller.stop(); await mock.stop(); }
});

test("refreshNow asks straight away", async () => {
  const file = tmp();
  const mock = await new MockPerch({ file }).start();
  let count = 0;
  const poller = new StatePoller(clientFor(file), () => { count++; }, { intervalMs: 60000 });
  try {
    poller.start();
    await new Promise((r) => setTimeout(r, 50));
    const before = count;
    await poller.refreshNow();
    assert.equal(count, before + 1);
  } finally { poller.stop(); await mock.stop(); }
});

test('key caps and sound reflect their own setting and the master switch', () => {
  const state = { features: { keystrokes: { on: true } }, settings: { 'keystrokes.showKeys': true, 'keystrokes.sound': false } };
  assert.equal(viewFor('keyCaps', state).state, 1);
  assert.equal(viewFor('keySound', state).state, 0);
  state.settings['keystrokes.showKeys'] = false;
  state.settings['keystrokes.sound'] = true;
  assert.equal(viewFor('keyCaps', state).state, 0);
  assert.equal(viewFor('keySound', state).state, 1);
  state.features.keystrokes.on = false;
  assert.equal(viewFor('keySound', state).state, 0);
  assert.deepEqual(commandFor('keyCaps'), { command: 'key-caps.toggle', args: {} });
  assert.deepEqual(commandFor('keySound'), { command: 'key-sound.toggle', args: {} });
});

// ---------------------------------------------------------------- the pointer tools, window tools, break timer and workspaces

const tools = (extra = {}) => ({ paused: false, features: { cursorWrap: { on: true }, autoHideCursor: { on: false }, spotlight: { on: true }, alwaysOnTop: { on: false }, ...extra }, settings: {} });

test("cursor wrap, auto hide cursor and find my pointer follow their state features", () => {
  const s = tools();
  assert.equal(viewFor("cursorWrap", s).state, 1);
  assert.equal(viewFor("autoHideCursor", s).state, 0);
  assert.equal(viewFor("spotlight", s).state, 1);
  assert.equal(viewFor("cursorWrap", { ...s, features: {} }).state, 0);           // an older Perch that does not know the feature
  assert.equal(viewFor("autoHideCursor", s).title, "Auto Hide\nCursor");
  assert.equal(viewFor("spotlight", s).title, "Find my\npointer");
  assert.equal(KINDS.spotlight.label, "Find my pointer");
  assert.equal(KINDS.spotlight.id, "com.paulomalley.perch.spotlight");           // the id keeps the old name
});

test("always on top shows how many windows are pinned", () => {
  assert.deepEqual(viewFor("alwaysOnTop", tools()), { state: 0, title: "Always\nOn Top", offline: false });
  assert.deepEqual(viewFor("alwaysOnTop", tools({ alwaysOnTop: { on: true, detail: "2 windows" } })), { state: 1, title: "2 pinned", offline: false });
  assert.equal(viewFor("alwaysOnTop", tools({ alwaysOnTop: { on: true, detail: "1 window" } })).title, "1 pinned");
  assert.equal(viewFor("alwaysOnTop", tools({ alwaysOnTop: { on: true } })).title, "On");
  assert.equal(viewFor("alwaysOnTop", tools({ alwaysOnTop: { on: true, detail: "pinned" } })).title, "On");
});

test("the new toggles send their toggle command", () => {
  assert.deepEqual(commandFor("cursorWrap"), { command: "cursor-wrap.toggle", args: {} });
  assert.deepEqual(commandFor("autoHideCursor"), { command: "auto-hide-cursor.toggle", args: {} });
  assert.deepEqual(commandFor("alwaysOnTop"), { command: "always-on-top.toggle", args: {} });
  assert.deepEqual(commandFor("spotlight", {}), { command: "spotlight.toggle", args: {} });
  assert.deepEqual(commandFor("spotlight", { pressMode: "toggle" }), { command: "spotlight.toggle", args: {} });
});

test("find my pointer can shine the spotlight now instead of switching the feature", () => {
  assert.deepEqual(commandFor("spotlight", { pressMode: "show" }), { command: "spotlight.show", args: {} });
  assert.equal(viewFor("spotlight", tools(), { pressMode: "show" }).state, 1);       // still lit from the feature
});

test("zoom, draw and mouse jump are plain presses with no lit state", () => {
  assert.deepEqual(commandFor("zoom"), { command: "zoom.show", args: {} });
  assert.deepEqual(commandFor("draw"), { command: "draw.show", args: {} });
  assert.deepEqual(commandFor("mouseJump"), { command: "mouse-jump.show", args: {} });
  for (const kind of ["zoom", "draw", "mouseJump"]) assert.equal(viewFor(kind, tools()).state, 0, kind);
  assert.equal(viewFor("mouseJump", tools()).title, "Mouse\nJump");
});

test("break timer: start with the minutes, then end it while the countdown shows", () => {
  const now = Date.parse("2026-10-24T10:00:00Z");
  assert.deepEqual(commandFor("breakTimer", {}, tools(), {}, now), { command: "break.start", args: {} });
  assert.deepEqual(commandFor("breakTimer", { minutes: "5" }, tools(), {}, now), { command: "break.start", args: { minutes: 5 } });
  assert.deepEqual(commandFor("breakTimer", { minutes: 15 }, tools(), {}, now), { command: "break.start", args: { minutes: 15 } });
  for (const bad of ["0", "181", "2.5", "soon", "-3"]) assert.ok(commandFor("breakTimer", { minutes: bad }, tools(), {}, now).error, bad);

  const started = runtimeAfter("breakTimer", { command: "break.start", args: { minutes: 5 } }, {}, now);
  assert.equal(breakSecondsLeft(started, now + 60000), 240);
  assert.deepEqual(viewFor("breakTimer", tools(), { minutes: 5 }, now + 60000, started), { state: 1, title: "4:00", offline: false });
  assert.deepEqual(commandFor("breakTimer", { minutes: 5 }, tools(), started, now + 60000), { command: "break.stop", args: {} });

  assert.equal(viewFor("breakTimer", tools(), { minutes: 5 }, now + 301000, started).state, 0);          // the five minutes are up
  assert.equal(commandFor("breakTimer", { minutes: 5 }, tools(), started, now + 301000).command, "break.start");
  const stopped = runtimeAfter("breakTimer", { command: "break.stop", args: {} }, started, now + 60000);
  assert.equal(breakSecondsLeft(stopped, now + 60000), 0);
  assert.equal(viewFor("breakTimer", tools(), {}, now, {}).title, "Break\nTimer");
  assert.equal(viewFor("breakTimer", tools(), { minutes: 5 }, now, {}).title, "Break\n5 min");
});

test("a break started without minutes counts down Perch's usual ten", () => {
  const now = 1_000_000;
  const started = runtimeAfter("breakTimer", { command: "break.start", args: {} }, {}, now);
  assert.equal(breakSecondsLeft(started, now), 600);
  assert.deepEqual(runtimeAfter("zoom", { command: "zoom.show", args: {} }, {}, now), {});     // nothing else remembers anything
});

test("workspace needs a name and sends it", () => {
  assert.deepEqual(commandFor("workspace", { name: " Morning setup " }), { command: "workspace.run", args: { name: "Morning setup" } });
  assert.ok(commandFor("workspace", {}).error);
  assert.ok(commandFor("workspace", { name: "  " }).error);
  assert.equal(viewFor("workspace", tools(), { name: "Morning setup" }).title, "Morning setup");
  assert.equal(viewFor("workspace", tools(), { name: "Morning setup", title: "AM" }).title, "AM");
  assert.equal(viewFor("workspace", tools(), {}).title, "Workspace");
});

test("the mock runs the new commands the way Perch words them", async () => {
  const file = tmp();
  const mock = await new MockPerch({ file }).start();
  try {
    const client = clientFor(file);
    let s = (await client.command("cursor-wrap.toggle")).state;
    assert.equal(s.features.cursorWrap.on, true);
    s = (await client.command("auto-hide-cursor.on")).state;
    assert.equal(s.features.autoHideCursor.on, true);
    s = (await client.command("spotlight.toggle")).state;
    assert.equal(s.features.spotlight.on, true);
    assert.equal((await client.command("spotlight.show")).state.features.spotlight.on, true);   // showing it does not change the feature
    s = (await client.command("always-on-top.toggle")).state;
    assert.deepEqual(s.features.alwaysOnTop, { on: true, detail: "1 window" });
    s = (await client.command("always-on-top.on")).state;
    assert.equal(s.features.alwaysOnTop.detail, "2 windows");
    s = (await client.command("always-on-top.off")).state;
    assert.equal(s.features.alwaysOnTop.on, false);
    for (const c of ["zoom.show", "draw.show", "mouse-jump.show"]) assert.equal((await client.command(c)).ok, true, c);
    assert.equal((await client.command("break.start", { minutes: 5 })).ok, true);
    assert.equal(mock.breakTimer.minutes, 5);
    assert.equal((await client.command("break.start", { minutes: 500 })).ok, false);
    assert.equal((await client.command("break.stop")).ok, true);
    assert.equal(mock.breakTimer, null);
    assert.equal((await client.command("workspace.run", { name: "morning" })).ok, true);       // part of a name that fits one
    assert.match((await client.command("workspace.run", { name: "pairing" })).error, /More than one/);
    assert.match((await client.command("workspace.run", { name: "Nowhere" })).error, /No workspace/);
  } finally { await mock.stop(); }
});

test("workspaces come from Perch", async () => {
  const file = tmp();
  const mock = await new MockPerch({ file }).start();
  try {
    assert.equal((await clientFor(file).workspaces())[0].name, "Morning setup");
  } finally { await mock.stop(); }
});

test("the event stream says when something changed, and only then", async () => {
  const file = tmp();
  const mock = await new MockPerch({ file }).start();
  let changes = 0, up = false;
  const stream = new EventStream(clientFor(file), () => changes++, { onConnected: (c) => { up = c; }, retryMs: 20 });
  try {
    stream.start();
    await new Promise((r) => setTimeout(r, 100));
    assert.equal(up, true);
    assert.equal(changes, 0);
    mock.emit();
    await new Promise((r) => setTimeout(r, 50));
    assert.equal(changes, 1);
  } finally { stream.stop(); await mock.stop(); }
});

test("scene and teleprompter buttons", () => {
  const state = { features: {}, scene: { active: true, name: "Presenting" } };
  assert.equal(viewFor("scene", state, { name: "presenting" }).state, 1);
  assert.equal(viewFor("scene", state, { name: "Other" }).state, 0);
  assert.deepEqual(commandFor("scene", { name: "Presenting" }), { command: "scene.toggle", args: { name: "Presenting" } });
  assert.ok(commandFor("scene", {}).error);
  assert.deepEqual(commandFor("teleprompter", {}), { command: "teleprompter.toggle", args: {} });
  assert.deepEqual(commandFor("teleprompter", { press: "back" }), { command: "teleprompter.jump", args: { sections: -1 } });
});

test("asking again while a poll is out leaves one timer, not two", async () => {
  let asked = 0, timers = 0, release;
  const client = { state: () => { asked++; return new Promise((r) => { release = r; }); } };
  const poller = new StatePoller(client, () => {}, { setTimer: () => ++timers, clearTimer: () => {} });
  poller.start();
  const again = poller.refreshNow();
  release({});
  await new Promise((r) => setImmediate(r));
  release({});
  await again;
  assert.equal(asked, 2);
  assert.equal(timers, 1);
  poller.stop();
});

test("a command that may have arrived is not sent twice", async () => {
  let posts = 0;
  const client = new PerchClient({ readAutomationFile: () => ({ port: 1, token: "t" }), fetchImpl: async () => { posts++; throw new Error("timed out"); } });
  await assert.rejects(client.command("scene.toggle", { name: "x" }), PerchOffline);
  assert.equal(posts, 1);
});

test("an old Perch says it needs updating, and a scene button follows what it turned on", () => {
  assert.equal(viewFor("focusDim", { outdated: true }).title, "Update\nPerch");
  const state = { scene: { active: true, id: "s1", name: "Live Demo" } };
  const runtime = runtimeAfter("scene", { command: "scene.toggle" }, {}, 0, state);
  assert.equal(viewFor("scene", state, { name: "Live" }, 0, runtime).state, 1);
  assert.equal(viewFor("scene", state, { name: "s1" }).state, 1);
});

test("an audio button mutes, chooses a device and lights from the device list", async () => {
  const file = tmp();
  const mock = await new MockPerch({ file }).start();
  const client = clientFor(file);
  try {
    assert.equal((await client.state()).audio, undefined);
    client.wantsAudio = true;
    let state = await client.state();
    assert.equal(viewFor("audio", state, {}).state, 0);
    const press = commandFor("audio", {});
    await client.command(press.command, press.args);
    state = await client.state();
    assert.equal(viewFor("audio", state, {}).title, "Mic\nmuted");
    assert.equal(viewFor("audio", state, { mode: "output", device: "Speakers" }).state, 1);
    assert.deepEqual(rotateFor("audio", { mode: "output" }, state, 1), { command: "audio.output", args: { device: "hp" } });
    assert.deepEqual(rotateFor("audio", {}, state, -1), { command: "audio.mute", args: { scope: "input" } });
    assert.deepEqual(rotateFor("teleprompter", {}, state, -2), { command: "teleprompter.jump", args: { sentences: -2 } });
    assert.deepEqual(pushFor("teleprompter", {}), { command: "teleprompter.toggle-play", args: {} });
    assert.ok(commandFor("audio", { mode: "output" }).error);
  } finally { await mock.stop(); }
});

test("a device button lights only for the device a press would choose", () => {
  const audio = [{ uid: "a", name: "USB Mic", input: true }, { uid: "b", name: "USB Mic Pro", input: true, defaultInput: true }];
  const state = { features: {}, audio };
  assert.equal(viewFor("audio", state, { mode: "input", device: "USB Mic" }).state, 0);
  assert.equal(viewFor("audio", state, { mode: "input", device: "b", deviceName: "USB Mic Pro" }).state, 1);
  assert.equal(viewFor("audio", state, { mode: "input", device: "b" }).title, "USB Mic Pro");
});

