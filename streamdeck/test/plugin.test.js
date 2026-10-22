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
    plugin: { uuid: "com.paulomalley.perch", version: "1.0.0.0" },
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

test("when Perch goes away the buttons grey out, and they come back when it returns", async () => {
  const stopped = sent.length;
  await mock.stop();
  await waitFor((m) => m.event === "setTitle" && m.context === ctx("focusDim") && /not running/.test(m.payload.title) && sent.indexOf(m) >= stopped, 6000);
  await waitFor((m) => m.event === "setImage" && m.context === ctx("focusDim") && String(m.payload.image).startsWith("data:image/svg+xml") && sent.indexOf(m) >= stopped);
  const marker = sent.length;
  await mock.start();                                   // a new port, written to the same file
  await waitFor((m) => m.event === "setTitle" && m.context === ctx("focusDim") && !/not running/.test(m.payload.title) && sent.indexOf(m) >= marker, 8000);
});
