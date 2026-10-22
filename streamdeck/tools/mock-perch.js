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
const FEATURES = { "focus-dim": "focusDim", "hide-desktop": "hideDesktop", "mirror": "mirror", "keystrokes": "keystrokes", "cursor-ring": "cursorRing" };

export class MockPerch {
  constructor({ file = process.env.PERCH_AUTOMATION_FILE || path.join(os.tmpdir(), `perch-mock-${process.pid}.json`), port = 0, token = crypto.randomBytes(32).toString("hex") } = {}) {
    this.file = file; this.wantedPort = port; this.token = token;
    this.log = [];                                  // every command received, for the tests
    this.reset();
  }

  reset() {
    this.paused = false;
    this.features = { keepAwake: { on: false }, focusDim: { on: false }, hideDesktop: { on: false }, mirror: { on: false }, keystrokes: { on: true }, cursorRing: { on: true } };
    this.settings = { "scroll.direction": "natural", "scroll.smooth": true };
    this.keepAwake = { on: false, detail: "", endsAt: null };
  }

  state() {
    const keepAwake = { on: this.keepAwake.on, detail: this.keepAwake.detail, endsAt: this.keepAwake.endsAt };
    return { app: "Perch", version: "1.14.0", platform: "mock", paused: this.paused, features: { ...this.features, keepAwake }, settings: { ...this.settings } };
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

  #handle(req, res) {
    if (req.headers.origin) return this.#send(res, 403, { ok: false, error: "Refused (browser request)" });
    const host = req.headers.host || "";
    if (host !== `127.0.0.1:${this.port}` && host !== `localhost:${this.port}`) return this.#send(res, 403, { ok: false, error: "Refused (host)" });
    if (req.method === "GET" && req.url === "/ping") return this.#send(res, 200, { app: "Perch", version: "1.14.0", platform: "mock" });
    if (req.headers.authorization !== `Bearer ${this.token}`) return this.#send(res, 401, { ok: false, error: "Missing or wrong token" });
    if (req.method === "GET" && req.url === "/v1/state") return this.#send(res, 200, this.state());
    if (req.method === "GET" && req.url === "/v1/commands") return this.#send(res, 200, { commands: [] });
    if (req.method === "POST" && req.url === "/v1/command") {
      let body = "";
      req.on("data", (c) => { body += c; });
      req.on("end", () => {
        let request;
        try { request = JSON.parse(body); } catch { return this.#send(res, 400, { ok: false, error: "Not JSON" }); }
        const result = this.run(String(request.command || ""), request.args || {});
        this.#send(res, result.ok ? 200 : 400, { ...result, ...(result.ok ? { state: this.state() } : {}) });
      });
      return;
    }
    this.#send(res, 404, { ok: false, error: "Not found" });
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
