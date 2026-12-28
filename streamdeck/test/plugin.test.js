// Runs the real plugin (with the real Stream Deck SDK) against a pretend Stream Deck and a pretend Perch, and checks what the plugin
// tells Stream Deck to show and what it sends to Perch when a button is pressed.

import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { after, before, test } from "node:test";
import { fileURLToPath } from "node:url";
import { WebSocketServer } from "../com.paulomalley.perch.sdPlugin/node_modules/ws/wrapper.mjs";
import { MockPerch } from "../tools/mock-perch.js";
import { KINDS } from "../com.paulomalley.perch.sdPlugin/bin/core.js";

const pluginDir = path.join(path.dirname(fileURLToPath(import.meta.url)), "..", "com.paulomalley.perch.sdPlugin");
const file = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "perch-sd-int-")), "automation.json");
let mock, wss, socket, child, sent = [];
const waiters = [];
const ctx = (name) => `ctx-${name}`;

function waitFor(predicate, ms = 4000) {
  const found = sent.find(predicate);
  if (found) return Promise.resolve(found);
  return new Promise((resolve, reject) => {
    const w = { predicate, resolve, timer: setTimeout(() => { waiters.splice(waiters.indexOf(w), 1); reject(new Error("timed out waiting for a message; saw " + JSON.stringify(sent.slice(-6)))); }, ms) };
    waiters.push(w);
  });
}
const send = (message) => socket.send(JSON.stringify(message));
const appear = (name, settings = {}) => send({
  event: "willAppear", action: KINDS[name].id, context: ctx(name), device: "dev1",
  payload: { settings, coordinates: { column: 0, row: 0 }, controller: "Keypad", state: 0, isInMultiAction: false },
});
const press = (name, settings = {}) => send({
  event: "keyDown", action: KINDS[name].id, context: ctx(name), device: "dev1",
  payload: { settings, coordinates: { column: 0, row: 0 }, state: 0, isInMultiAction: false },
});

before(async () => {
  mock = await new MockPerch({ file }).start();
  wss = new WebSocketServer({ port: 0, host: "127.0.0.1" });
  await new Promise((r) => wss.on("listening", r));
  wss.on("connection", (ws) => {
    socket = ws;
    ws.on("message", (data) => {
      const m = JSON.parse(data.toString());
      sent.push(m);
      for (const w of [...waiters]) if (w.predicate(m)) { clearTimeout(w.timer); waiters.splice(waiters.indexOf(w), 1); w.resolve(m); }
    });
  });
  const info = {
    application: { font: "Arial", language: "en", platform: "mac", platformVersion: "14.0", version: "6.9.0.1" },
    plugin: { uuid: "com.paulomalley.perch", version: "1.1.0.0" },
    devicePixelRatio: 2, colors: {}, devices: [{ id: "dev1", name: "Stream Deck", size: { columns: 5, rows: 3 }, type: 0 }],
  };
  child = spawn(process.execPath, ["bin/plugin.js", "-port", String(wss.address().port), "-pluginUUID", "PLUGIN-UUID", "-registerEvent", "registerPlugin", "-info", JSON.stringify(info)],
    { cwd: pluginDir, env: { ...process.env, PERCH_AUTOMATION_FILE: file }, stdio: ["ignore", "inherit", "inherit"] });
  await waitFor((m) => m.event === "registerPlugin");
});

after(async () => {
  child?.kill();
  wss?.close();
  await mock?.stop();
});

test("the plugin registers with Stream Deck", () => {
  const reg = sent.find((m) => m.event === "registerPlugin");
  assert.equal(reg.uuid, "PLUGIN-UUID");
});

test("a toggle button shows off, then on after it is pressed", async () => {
  appear("focusDim");
  const first = await waitFor((m) => m.event === "setState" && m.context === ctx("focusDim"));
  assert.equal(first.payload.state, 0);
  press("focusDim");
  await waitFor((m) => m.event === "showOk" && m.context === ctx("focusDim"));
  assert.deepEqual(mock.log.at(-1), { command: "focus-dim.toggle", args: {} });
  await waitFor((m) => m.event === "setState" && m.context === ctx("focusDim") && m.payload.state === 1);
});

test("Keep Awake turns on the way the button is set up, and counts down", async () => {
  appear("keepAwake", { mode: "minutes", minutes: 30 });
  await waitFor((m) => m.event === "setState" && m.context === ctx("keepAwake"));
  press("keepAwake", { mode: "minutes", minutes: 30 });
  await waitFor((m) => m.event === "showOk" && m.context === ctx("keepAwake"));
  assert.deepEqual(mock.log.at(-1), { command: "keep-awake.on", args: { minutes: 30 } });
  const title = await waitFor((m) => m.event === "setTitle" && m.context === ctx("keepAwake") && /^\d+:\d\d$/.test(m.payload.title));
  assert.match(title.payload.title, /^(29|30):\d\d$/);
  const marker = sent.length;
  press("keepAwake", { mode: "minutes", minutes: 30 });                        // pressing again turns it off
  await waitFor((m) => m.event === "setState" && m.context === ctx("keepAwake") && m.payload.state === 0 && sent.indexOf(m) >= marker);
  assert.equal(mock.log.at(-1).command, "keep-awake.off");
});

test("scroll direction cycles and shows where it is", async () => {
  appear("scrollDirection");
  await waitFor((m) => m.event === "setTitle" && m.context === ctx("scrollDirection") && /Natural/.test(m.payload.title));
  press("scrollDirection");
  await waitFor((m) => m.event === "setTitle" && m.context === ctx("scrollDirection") && /Traditional/.test(m.payload.title));
  assert.deepEqual(mock.log.at(-1), { command: "setting.set", args: { key: "scroll.direction", value: "traditional" } });
});

test("run action and perch command buttons send what they are set to", async () => {
  appear("runAction", { id: "snapLeft" });
  press("runAction", { id: "snapLeft" });
  await waitFor((m) => m.event === "showOk" && m.context === ctx("runAction"));
  assert.deepEqual(mock.log.at(-1), { command: "action.run", args: { id: "snapLeft" } });
  appear("command", { command: "perch.toggle" });
  press("command", { command: "perch.toggle" });
  await waitFor((m) => m.event === "showOk" && m.context === ctx("command"));
  assert.equal(mock.log.at(-1).command, "perch.toggle");
});

test("a button that is not set up shows an alert and sends nothing", async () => {
  const count = mock.log.length;
  appear("runAction", {});                              // the same button, now with no action id
  press("runAction", {});
  await waitFor((m) => m.event === "showAlert" && m.context === ctx("runAction"));
  assert.equal(mock.log.length, count);
});

// ---------------------------------------------------------------- the pointer tools, Always On Top, Zoom, Draw, Mouse Jump, the break timer, workspaces

const stateOf = (name) => (m) => m.event === "setState" && m.context === ctx(name);

test("cursor wrap, auto hide cursor and find my pointer show the state, then flip when pressed", async () => {
  for (const [name, command] of [["cursorWrap", "cursor-wrap.toggle"], ["autoHideCursor", "auto-hide-cursor.toggle"], ["spotlight", "spotlight.toggle"]]) {
    appear(name);
    const first = await waitFor(stateOf(name));
    assert.equal(first.payload.state, 0, `${name} starts off`);
    press(name);
    await waitFor((m) => m.event === "showOk" && m.context === ctx(name));
    assert.deepEqual(mock.log.at(-1), { command, args: {} });
    await waitFor((m) => stateOf(name)(m) && m.payload.state === 1);
  }
});

test("find my pointer set to show now sends spotlight.show and leaves the feature alone", async () => {
  const lit = mock.features.spotlight.on;
  appear("spotlight", { pressMode: "show" });
  press("spotlight", { pressMode: "show" });
  await waitFor((m) => m.event === "showOk" && m.context === ctx("spotlight") && sent.filter((x) => x.event === "showOk" && x.context === ctx("spotlight")).length >= 2);
  assert.deepEqual(mock.log.at(-1), { command: "spotlight.show", args: {} });
  assert.equal(mock.features.spotlight.on, lit);
});

test("always on top lights with the number of pinned windows as its title", async () => {
  appear("alwaysOnTop");
  await waitFor((m) => m.event === "setTitle" && m.context === ctx("alwaysOnTop") && m.payload.title === "Always\nOn Top");
  press("alwaysOnTop");
  await waitFor((m) => m.event === "showOk" && m.context === ctx("alwaysOnTop"));
  assert.deepEqual(mock.log.at(-1), { command: "always-on-top.toggle", args: {} });
  await waitFor((m) => m.event === "setTitle" && m.context === ctx("alwaysOnTop") && m.payload.title === "1 pinned");
  await waitFor((m) => stateOf("alwaysOnTop")(m) && m.payload.state === 1);
  mock.pinned = 3;                                      // two more pinned from Perch itself: the next poll shows it
  await waitFor((m) => m.event === "setTitle" && m.context === ctx("alwaysOnTop") && m.payload.title === "3 pinned");
  press("alwaysOnTop");                                 // pressed with windows pinned: Perch unpins the front one (the mock unpins all)
  await waitFor((m) => stateOf("alwaysOnTop")(m) && m.payload.state === 0 && sent.filter(stateOf("alwaysOnTop")).length > 2 && m === sent.filter(stateOf("alwaysOnTop")).at(-1));
});

test("zoom, draw and mouse jump send their show commands", async () => {
  for (const [name, command] of [["zoom", "zoom.show"], ["draw", "draw.show"], ["mouseJump", "mouse-jump.show"]]) {
    appear(name);
    press(name);
    await waitFor((m) => m.event === "showOk" && m.context === ctx(name));
    assert.deepEqual(mock.log.at(-1), { command, args: {} });
  }
});

test("break timer starts with its minutes, counts down lit, and ends when pressed again", async () => {
  const settings = { minutes: 5 };
  appear("breakTimer", settings);
  await waitFor((m) => m.event === "setTitle" && m.context === ctx("breakTimer") && m.payload.title === "Break\n5 min");
  press("breakTimer", settings);
  await waitFor((m) => m.event === "showOk" && m.context === ctx("breakTimer"));
  assert.deepEqual(mock.log.at(-1), { command: "break.start", args: { minutes: 5 } });
  const title = await waitFor((m) => m.event === "setTitle" && m.context === ctx("breakTimer") && /^[34]:\d\d$/.test(m.payload.title) || (m.event === "setTitle" && m.context === ctx("breakTimer") && /^5:00$/.test(m.payload.title)));
  assert.match(title.payload.title, /^(4:5\d|5:00)$/);
  await waitFor((m) => stateOf("breakTimer")(m) && m.payload.state === 1);
  const marker = sent.length;
  press("breakTimer", settings);
  await waitFor((m) => m.event === "showOk" && m.context === ctx("breakTimer") && sent.indexOf(m) >= marker);
  assert.deepEqual(mock.log.at(-1), { command: "break.stop", args: {} });
  await waitFor((m) => stateOf("breakTimer")(m) && m.payload.state === 0 && sent.indexOf(m) >= marker);
});

test("break timer with a minutes setting that is out of range shows an alert and sends nothing", async () => {
  const count = mock.log.length;
  appear("breakTimer", { minutes: 500 });
  press("breakTimer", { minutes: 500 });
  await waitFor((m) => m.event === "showAlert" && m.context === ctx("breakTimer"));
  assert.equal(mock.log.length, count);
});

test("workspace runs the named workspace, and shows an alert when Perch refuses it", async () => {
  appear("workspace", { name: "Morning setup" });
  await waitFor((m) => m.event === "setTitle" && m.context === ctx("workspace") && m.payload.title === "Morning setup");
  press("workspace", { name: "Morning setup" });
  await waitFor((m) => m.event === "showOk" && m.context === ctx("workspace"));
  assert.deepEqual(mock.log.at(-1), { command: "workspace.run", args: { name: "Morning setup" } });

  appear("workspace", { name: "Nowhere" });
  press("workspace", { name: "Nowhere" });
  await waitFor((m) => m.event === "showAlert" && m.context === ctx("workspace"));
  assert.deepEqual(mock.log.at(-1), { command: "workspace.run", args: { name: "Nowhere" } });   // Perch was asked and said no

  const count = mock.log.length;
  appear("workspace", {});                              // not set up: nothing is sent
  press("workspace", {});
  await waitFor((m) => m.event === "showAlert" && m.context === ctx("workspace") && sent.filter((x) => x.event === "showAlert" && x.context === ctx("workspace")).length >= 2);
  assert.equal(mock.log.length, count);
});

test("a refused toggle (Perch says no) shows an alert", async () => {
  appear("cursorWrap");
  const before = sent.filter((m) => m.event === "showAlert" && m.context === ctx("cursorWrap")).length;
  const real = mock.run.bind(mock);
  mock.run = (command, args) => command === "cursor-wrap.toggle" ? (mock.log.push({ command, args }), { ok: false, error: "Cursor Wrap is not available on this display setup." }) : real(command, args);
  try {
    press("cursorWrap");
    await waitFor((m) => m.event === "showAlert" && m.context === ctx("cursorWrap") && sent.filter((x) => x.event === "showAlert" && x.context === ctx("cursorWrap")).length > before);
  } finally { mock.run = real; }
});

test("when Perch goes away the buttons grey out, and they come back when it returns", async () => {
  const stopped = sent.length;
  await mock.stop();
  await waitFor((m) => m.event === "setTitle" && m.context === ctx("focusDim") && /not running/.test(m.payload.title) && sent.indexOf(m) >= stopped, 6000);
  await waitFor((m) => m.event === "setImage" && m.context === ctx("focusDim") && String(m.payload.image).startsWith("data:image/svg+xml") && sent.indexOf(m) >= stopped);
  for (const name of ["cursorWrap", "autoHideCursor", "spotlight", "alwaysOnTop", "zoom", "draw", "mouseJump", "breakTimer", "workspace"]) {
    await waitFor((m) => m.event === "setTitle" && m.context === ctx(name) && /not running/.test(m.payload.title) && sent.indexOf(m) >= stopped, 6000);
    await waitFor((m) => m.event === "setImage" && m.context === ctx(name) && String(m.payload.image).startsWith("data:image/svg+xml") && sent.indexOf(m) >= stopped);
  }
  const marker = sent.length;
  await mock.start();                                   // a new port, written to the same file
  await waitFor((m) => m.event === "setTitle" && m.context === ctx("focusDim") && !/not running/.test(m.payload.title) && sent.indexOf(m) >= marker, 8000);
});

test("the workspace panel is given Perch's list", async () => {
  appear("workspace");
  send({ event: "propertyInspectorDidAppear", action: KINDS.workspace.id, context: ctx("workspace"), device: "dev1" });
  send({ event: "sendToPlugin", action: KINDS.workspace.id, context: ctx("workspace"), payload: { event: "getWorkspaces" } });
  const reply = await waitFor((m) => m.event === "sendToPropertyInspector");
  assert.equal(reply.payload.workspaces[0].name, "Morning setup");
});

test("turning a teleprompter dial moves by sentences", async () => {
  const dial = { action: KINDS.teleprompter.id, context: ctx("dial"), device: "dev1" };
  send({ event: "willAppear", ...dial, payload: { settings: {}, coordinates: { column: 0, row: 0 }, controller: "Encoder", isInMultiAction: false } });
  await waitFor((m) => m.event === "setFeedback" && m.context === ctx("dial"));
  send({ event: "dialRotate", ...dial, payload: { settings: {}, coordinates: { column: 0, row: 0 }, controller: "Encoder", ticks: -2, pressed: false } });
  const started = Date.now();
  while (mock.log.at(-1)?.command !== "teleprompter.jump" && Date.now() - started < 3000) await new Promise((r) => setTimeout(r, 20));
  assert.deepEqual(mock.log.at(-1), { command: "teleprompter.jump", args: { sentences: -2 } });
});

