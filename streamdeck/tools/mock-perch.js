#!/usr/bin/env node
// A small pretend Perch: the same local server, token and automation.json as the real one (docs/perch-automation.md), with state that
// changes when commands arrive. For trying the plugin without Perch, and for the tests.
//   node tools/mock-perch.js            writes automation.json to PERCH_AUTOMATION_FILE (or a temp file) and serves until Ctrl-C

import crypto from "node:crypto";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import { pathToFileURL } from "node:url";

const SAFE_SETTINGS = {
  "scroll.direction": ["natural", "traditional", "system"],
  "scroll.smooth": "bool", "pointer.slowFactor": "number", "keep-awake.allowScreenSaver": "bool",
  "focus-dim.mode": ["activeWindow", "allWindows"], "focus-dim.strength": "number", "keystrokes.sound": "bool", "keystrokes.volume": "number",
};
const FEATURES = { "focus-dim": "focusDim", "hide-desktop": "hideDesktop", "mirror": "mirror", "keystrokes": "keystrokes", "cursor-ring": "cursorRing",
                   "cursor-wrap": "cursorWrap", "auto-hide-cursor": "autoHideCursor", "spotlight": "spotlight" };
const WORKSPACES = [{ id: "ws-morning", name: "Morning setup" }, { id: "ws-present", name: "Presenting" }, { id: "ws-pair-a", name: "Pairing A" }, { id: "ws-pair-b", name: "Pairing B" }];
const PRESS_ONLY = { "spotlight.show": "Find my pointer", "mouse-jump.show": "Mouse Jump", "zoom.show": "Zoom", "draw.show": "Draw" };

export class MockPerch {
  constructor({ file = process.env.PERCH_AUTOMATION_FILE || path.join(os.tmpdir(), `perch-mock-${process.pid}.json`), port = 0, token = crypto.randomBytes(32).toString("hex") } = {}) {
    this.file = file; this.wantedPort = port; this.token = token;
    this.log = [];                                  // every command received, for the tests
    this.streams = new Set();                       // open /v2/events connections
    this.reset();
  }

  reset() {
    this.paused = false;
    this.scene = { active: false };
    this.devices = [
      { uid: "spk", name: "Speakers", output: true, input: false, defaultOutput: true, mutedOutput: false },
      { uid: "hp", name: "Headphones", output: true, input: false, defaultOutput: false, mutedOutput: false },
      { uid: "mic", name: "USB Mic", output: false, input: true, defaultInput: true, mutedInput: false },
    ];
    this.features = { keepAwake: { on: false }, focusDim: { on: false }, hideDesktop: { on: false }, mirror: { on: false }, keystrokes: { on: true }, cursorRing: { on: true }, cursorWrap: { on: false }, autoHideCursor: { on: false }, spotlight: { on: false } };
    this.pinned = 0;                                // how many windows Always On Top has pinned
    this.breakTimer = null;                         // { minutes } while a break is showing (Perch's real state does not say; the mock keeps it for the tests)
    this.settings = { "scroll.direction": "natural", "scroll.smooth": true };
    this.keepAwake = { on: false, detail: "", endsAt: null };
  }

  state() {
    const keepAwake = { on: this.keepAwake.on, detail: this.keepAwake.detail, endsAt: this.keepAwake.endsAt };
    const alwaysOnTop = { on: this.pinned > 0, ...(this.pinned > 0 ? { detail: `${this.pinned} window${this.pinned === 1 ? "" : "s"}` } : {}) };
    return { app: "Perch", version: "1.14.0", platform: "mock", paused: this.paused, scene: { ...this.scene }, features: { ...this.features, keepAwake, alwaysOnTop }, settings: { ...this.settings } };
  }

  async start() {
    this.server = http.createServer((req, res) => this.#handle(req, res));
    await new Promise((resolve) => this.server.listen(this.wantedPort, "127.0.0.1", resolve));
    this.port = this.server.address().port;
    this.#writeFile();
    return this;
  }

  /** Stop and start again with a new port and token, as Perch does when it restarts. */
  async restart({ downFor = 0 } = {}) {
    await this.stop();
    if (downFor) await new Promise((r) => setTimeout(r, downFor));
    this.token = crypto.randomBytes(32).toString("hex");
    this.wantedPort = 0;
    return this.start();
  }

  async stop() {
    try { fs.rmSync(this.file, { force: true }); } catch { /* already gone */ }
    if (!this.server) return;
    this.server.closeAllConnections?.();
    await new Promise((resolve) => this.server.close(resolve));
    this.server = null;
  }

  #writeFile() {
    fs.mkdirSync(path.dirname(this.file), { recursive: true });
    fs.writeFileSync(this.file, JSON.stringify({ port: this.port, token: this.token, pid: process.pid, version: "1.14.0", platform: "mock" }), { mode: 0o600 });
  }

  #send(res, status, body) { res.writeHead(status, { "Content-Type": "application/json" }); res.end(JSON.stringify(body)); }
  #ok(res, data) { this.#send(res, 200, { ok: true, data, meta: { apiVersion: "2.0" } }); }
  #fail(res, status, code, message) { this.#send(res, status, { ok: false, error: { code, message }, meta: { apiVersion: "2.0" } }); }

  /** Tell every event stream that something changed. */
  emit(type = "feature.changed") {
    for (const res of this.streams) res.write(`id: 1\nevent: ${type}\ndata: {}\n\n`);
  }

  #handle(req, res) {
    if (req.headers.origin) return this.#fail(res, 403, "permission-denied", "Refused (browser request)");
    const host = req.headers.host || "";
    if (host !== `127.0.0.1:${this.port}` && host !== `localhost:${this.port}`) return this.#fail(res, 403, "permission-denied", "Refused (host)");
    const route = req.url.split("?")[0];
    if (req.method === "GET" && route === "/ping") return this.#send(res, 200, { app: "Perch", version: "1.14.0", platform: "mock", apiVersion: "2.0" });
    if (req.headers.authorization !== `Bearer ${this.token}`) return this.#fail(res, 401, "unauthorized", "Missing or wrong token");
    if (req.method === "GET" && route === "/v2/state") return this.#ok(res, this.state());
    if (req.method === "GET" && route === "/v2/workspaces") return this.#ok(res, { items: WORKSPACES });
    if (req.method === "GET" && route === "/v2/events") {
      res.writeHead(200, { "Content-Type": "text/event-stream" });
      res.write(`id: 0\nevent: stream.hello\ndata: {}\n\n`);
      this.streams.add(res);
      res.on("close", () => this.streams.delete(res));
      return;
    }
    if (req.method === "POST" && (route === "/v2/command" || route === "/v1/command")) {
      let body = "";
      req.on("data", (c) => { body += c; });
      req.on("end", () => {
        let request;
        try { request = JSON.parse(body); } catch { return this.#fail(res, 400, "invalid-argument", "Not JSON"); }
        const result = this.run(String(request.command || ""), request.args || {});
        if (route === "/v1/command") this.#send(res, result.ok ? 200 : 400, { ...result, ...(result.ok ? { state: this.state() } : {}) });
        else if (!result.ok) return this.#fail(res, 400, "invalid-argument", result.error);
        else this.#ok(res, { message: result.message, ...(result.value ? { value: result.value } : {}), state: this.state() });
        this.emit();
      });
      return;
    }
    this.#fail(res, 404, "not-found", "Not found");
  }

  /** Run one command against the pretend state. */
  run(command, args) {
    this.log.push({ command, args });
    const [feature, verb] = command.split(".");
    if (feature === "keep-awake") {
      const k = this.keepAwake;
      if (verb === "toggle") return this.run(k.on ? "keep-awake.off" : "keep-awake.on", {});
      if (verb === "off") { this.keepAwake = { on: false, detail: "", endsAt: null }; return { ok: true, message: "Keep Awake off" }; }
      if (verb === "on") {
        let endsAt = null, detail = "until you turn it off";
        if (args.minutes !== undefined) { endsAt = new Date(Date.now() + Number(args.minutes) * 60000).toISOString(); detail = `${args.minutes} minutes`; }
        else if (args.until !== undefined) {
          if (!/^\d{1,2}(:\d\d)? ?(am|pm)?$/i.test(String(args.until))) return { ok: false, error: "That is not a time Perch understands." };
          endsAt = new Date(Date.now() + 3600000).toISOString(); detail = `until ${args.until}`;
        } else if (args.app !== undefined) detail = `while ${args.app} is open`;
        this.keepAwake = { on: true, detail, endsAt };
        return { ok: true, message: `Keep Awake on (${detail})` };
      }
    }
    if (feature === "always-on-top" && ["on", "off", "toggle"].includes(verb)) {
      // on pins the front window, off unpins every window, toggle pins the front window or unpins it when it is already pinned.
      this.pinned = verb === "off" || (verb === "toggle" && this.pinned > 0) ? 0 : this.pinned + 1;
      return { ok: true, message: this.pinned > 0 ? "Pinned the front window" : "Unpinned every window" };
    }
    if (PRESS_ONLY[command]) return { ok: true, message: `${PRESS_ONLY[command]} shown` };
    if (command === "break.start") {
      if (args.minutes !== undefined && !(Number(args.minutes) >= 1 && Number(args.minutes) <= 180)) return { ok: false, error: "minutes is from 1 to 180." };
      this.breakTimer = { minutes: args.minutes === undefined ? 10 : Number(args.minutes) };
      return { ok: true, message: `Break timer started for ${this.breakTimer.minutes} minutes` };
    }
    if (command === "scene.toggle") {
      if (!args.name) return { ok: false, error: "scene.toggle needs an id or a name." };
      const on = !(this.scene.active && this.scene.name === args.name);
      this.scene = on ? { active: true, name: String(args.name) } : { active: false };
      return { ok: true, message: `Scene ${args.name} ${on ? "on" : "off"}` };
    }
    if (["teleprompter.toggle", "teleprompter.toggle-play", "teleprompter.jump"].includes(command)) return { ok: true, message: "Teleprompter" };
    if (command === "audio.list") return { ok: true, message: `${this.devices.length} audio devices`, value: { devices: this.devices.map((d) => ({ ...d })) } };
    if (feature === "audio") {
      const scope = args.scope === "output" || verb === "output" ? "output" : "input";
      const isDefault = scope === "output" ? "defaultOutput" : "defaultInput", muted = scope === "output" ? "mutedOutput" : "mutedInput";
      const side = this.devices.filter((d) => d[scope]);
      const found = args.device ? side.find((d) => d.uid === args.device || d.name.toLowerCase().includes(String(args.device).toLowerCase())) : side.find((d) => d[isDefault]);
      if (!found) return { ok: false, error: "No such device" };
      if (verb === "output" || verb === "input") { for (const d of side) d[isDefault] = d === found; }
      else found[muted] = verb === "toggle-mute" ? !found[muted] : verb === "mute";
      return { ok: true, message: found.name };
    }
    if (command === "break.stop") { this.breakTimer = null; return { ok: true, message: "Break timer ended" }; }
    if (command === "workspace.run") {
      const wanted = String(args.id ?? args.name ?? "").trim().toLowerCase();
      if (!wanted) return { ok: false, error: "workspace.run needs an id or a name." };
      const exact = WORKSPACES.filter((w) => w.id.toLowerCase() === wanted || w.name.toLowerCase() === wanted);
      const found = exact.length ? exact : WORKSPACES.filter((w) => w.name.toLowerCase().includes(wanted));
      if (found.length === 0) return { ok: false, error: `No workspace called "${args.id ?? args.name}".` };
      if (found.length > 1) return { ok: false, error: `More than one workspace fits "${args.id ?? args.name}".` };
      return { ok: true, message: `Started the workspace ${found[0].name}` };
    }
    if (FEATURES[feature] && ["on", "off", "toggle"].includes(verb)) {
      const f = this.features[FEATURES[feature]];
      f.on = verb === "toggle" ? !f.on : verb === "on";
      return { ok: true, message: `${feature} ${f.on ? "on" : "off"}` };
    }
    if (feature === "perch" && ["pause", "resume", "toggle"].includes(verb)) {
      this.paused = verb === "toggle" ? !this.paused : verb === "pause";
      return { ok: true, message: this.paused ? "Perch paused" : "Perch resumed" };
    }
    if (command === "setting.set") {
      const rule = SAFE_SETTINGS[args.key];
      if (!rule) return { ok: false, error: "Unknown setting" };
      let value = args.value;
      if (rule === "bool") value = value === true || value === "true" || value === "on";
      else if (Array.isArray(rule) && !rule.includes(value)) return { ok: false, error: `Value must be one of ${rule.join(", ")}` };
      this.settings[args.key] = value;
      return { ok: true, message: `${args.key} is ${value}` };
    }
    if (command === "setting.get") return SAFE_SETTINGS[args.key] ? { ok: true, message: String(this.settings[args.key]), value: this.settings[args.key] } : { ok: false, error: "Unknown setting" };
    if (command === "action.run" || command === "macro.run") return args.id ? { ok: true, message: `Ran ${args.id}` } : { ok: false, error: "Needs an id" };
    return { ok: false, error: `Unknown command ${command}` };
  }
}

if (import.meta.url === pathToFileURL(process.argv[1] || "").href) {
  const mock = await new MockPerch().start();
  console.log(`Mock Perch on 127.0.0.1:${mock.port}\nautomation file: ${mock.file}\nPERCH_AUTOMATION_FILE=${mock.file} (set this for the plugin if it is not the default path)`);
  process.on("SIGINT", async () => { await mock.stop(); process.exit(0); });
}
