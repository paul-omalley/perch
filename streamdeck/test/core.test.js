import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { test } from "node:test";
import { MockPerch } from "../tools/mock-perch.js";
import { KINDS, PerchClient, PerchOffline, StatePoller, automationFileCandidates, commandFor, countdown, readAutomation, viewFor } from "../com.paulomalley.perch.sdPlugin/bin/core.js";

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
    const url = `http://127.0.0.1:${mock.port}/v1/state`;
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
