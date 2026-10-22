// The logic of the Perch Stream Deck plugin with nothing from Stream Deck in it, so it can be tested on its own: where Perch's
// automation file is, talking to Perch's local server (and finding it again when Perch restarts), what a button should show for a
// given state, and what a button press should send. See docs/perch-automation.md for the protocol.

import fs from "node:fs";
import os from "node:os";
import path from "node:path";

// ---------------------------------------------------------------- where Perch keeps its automation file

/** The places the file can be, most likely first. `PERCH_AUTOMATION_FILE` wins (that is how the tests point at a mock). */
export function automationFileCandidates({ env = process.env, platform = process.platform, home = os.homedir() } = {}) {
  if (env.PERCH_AUTOMATION_FILE) return [env.PERCH_AUTOMATION_FILE];
  if (platform === "win32") {
    const roaming = env.APPDATA || path.join(home, "AppData", "Roaming");
    const local = env.LOCALAPPDATA || path.join(home, "AppData", "Local");
    return [
      path.join(roaming, "Perch", "automation.json"),             // where Perch for Windows keeps its data
      path.join(roaming, "TrackballRemapper", "automation.json"), // the name the Mac app uses
      path.join(local, "Perch", "automation.json"),
    ];
  }
  return [path.join(home, "Library", "Application Support", "TrackballRemapper", "automation.json")];
}

/** The contents of the first usable automation file, or null. */
export function readAutomation(candidates = automationFileCandidates(), readFile = (p) => fs.readFileSync(p, "utf8")) {
  for (const file of candidates) {
    try {
      const data = JSON.parse(readFile(file));
      if (Number.isInteger(data.port) && data.port > 0 && typeof data.token === "string" && data.token.length > 0) return data;
    } catch {
      // not there, or not readable: try the next place
    }
  }
  return null;
}

// ---------------------------------------------------------------- talking to Perch

/**
 * A client for Perch's local server. It reads automation.json again whenever a request fails (the port and the token change when Perch
 * restarts), and tries once more with what it found.
 */
export class PerchClient {
  constructor({ readAutomationFile = () => readAutomation(), fetchImpl = globalThis.fetch, timeoutMs = 2500 } = {}) {
    this.readAutomationFile = readAutomationFile;
    this.fetch = fetchImpl;
    this.timeoutMs = timeoutMs;
    this.automation = null;
  }

  async #request(method, route, body) {
    if (!this.automation) this.automation = this.readAutomationFile();
    if (!this.automation) throw new PerchOffline("Perch is not running");
    const { port, token } = this.automation;
    let response;
    try {
      response = await this.fetch(`http://127.0.0.1:${port}${route}`, {
        method,
        headers: { Authorization: `Bearer ${token}`, ...(body ? { "Content-Type": "application/json" } : {}) },
        body: body ? JSON.stringify(body) : undefined,
        signal: AbortSignal.timeout(this.timeoutMs),
      });
    } catch {
      this.automation = null;                               // look the file up again next time
      throw new PerchOffline("Perch is not answering");
    }
    if (response.status === 401) {
      this.automation = null;                               // a new token: read it again
      throw new PerchOffline("Perch refused the token");
    }
    const json = await response.json().catch(() => ({}));
    return { status: response.status, json };
  }

  /** Make a request; if it fails because Perch moved or restarted, read the file again and try once more. */
  async #withRetry(method, route, body) {
    try { return await this.#request(method, route, body); }
    catch (error) {
      if (!(error instanceof PerchOffline)) throw error;
      return await this.#request(method, route, body);       // #request re-reads the file because it was cleared
    }
  }

  /** The state snapshot, or throws PerchOffline. */
  async state() {
    const { status, json } = await this.#withRetry("GET", "/v1/state");
    if (status !== 200) throw new PerchOffline(`Perch answered ${status}`);
    return json;
  }

  /** Run a command. Returns { ok, message, error, state }. Throws PerchOffline when Perch cannot be reached. */
  async command(command, args = {}) {
    const { json } = await this.#withRetry("POST", "/v1/command", { command, args });
    return json;
  }
}

export class PerchOffline extends Error {}

// ---------------------------------------------------------------- one poller for every button

/** Asks for the state about once a second, however many buttons there are, and tells the listener what it found (null when offline). */
export class StatePoller {
  constructor(client, onState, { intervalMs = 1000, offlineIntervalMs = 2000, setTimer = setTimeout, clearTimer = clearTimeout } = {}) {
    this.client = client; this.onState = onState;
    this.intervalMs = intervalMs; this.offlineIntervalMs = offlineIntervalMs;
    this.setTimer = setTimer; this.clearTimer = clearTimer;
    this.timer = null; this.running = false; this.last = undefined;
  }

  start() { if (this.running) return; this.running = true; this.#tick(); }
  stop() { this.running = false; if (this.timer) this.clearTimer(this.timer); this.timer = null; }

  /** Ask now (after a button press) instead of waiting for the next tick. */
  async refreshNow() {
    if (this.timer) this.clearTimer(this.timer);
    this.timer = null;
    if (this.running) await this.#tick();
  }

  async #tick() {
    let state = null;
    try { state = await this.client.state(); } catch { state = null; }
    this.last = state;
    try { this.onState(state); } catch { /* a listener's mistake must not stop the polling */ }
    if (this.running) this.timer = this.setTimer(() => this.#tick(), state ? this.intervalMs : this.offlineIntervalMs);
  }
}

// ---------------------------------------------------------------- what the buttons are

/**
 * Each kind of button: the manifest id, a label, how to read its on/off from the state and how to build its command.
 * `feature` is the name in state.features, `prefix` the command prefix (keep-awake.toggle).
 */
export const KINDS = {
  keyCaps: { id: "com.paulomalley.perch.keycaps", label: "Key Caps", prefix: "key-caps" },
  keySound: { id: "com.paulomalley.perch.keysound", label: "Keyboard Sound", prefix: "key-sound" },
  keepAwake:   { id: "com.paulomalley.perch.keepawake",   label: "Keep Awake",   feature: "keepAwake",   prefix: "keep-awake" },
  focusDim:    { id: "com.paulomalley.perch.focusdim",    label: "Focus Dim",    feature: "focusDim",    prefix: "focus-dim" },
  hideDesktop: { id: "com.paulomalley.perch.hidedesktop", label: "Hide Desktop", feature: "hideDesktop", prefix: "hide-desktop" },
  mirror:      { id: "com.paulomalley.perch.mirror",      label: "Mirror",       feature: "mirror",      prefix: "mirror" },
  keystrokes:  { id: "com.paulomalley.perch.keystrokes",  label: "Keystrokes",   feature: "keystrokes",  prefix: "keystrokes" },
  cursorRing:  { id: "com.paulomalley.perch.cursorring",  label: "Cursor Ring",  feature: "cursorRing",  prefix: "cursor-ring" },
  pause:       { id: "com.paulomalley.perch.pause",       label: "Pause Perch",  prefix: "perch" },
  scrollDirection: { id: "com.paulomalley.perch.scrolldirection", label: "Scroll Direction" },
  smoothScroll:    { id: "com.paulomalley.perch.smoothscroll",    label: "Smooth Scrolling" },
  runAction:   { id: "com.paulomalley.perch.runaction",   label: "Run Action" },
  command:     { id: "com.paulomalley.perch.command",     label: "Perch Command" },
};

export const SCROLL_DIRECTIONS = ["natural", "traditional", "system"];
const SCROLL_TITLES = { natural: "Natural", traditional: "Traditional", system: "System" };

/** 1:05:09 or 4:30, the way Perch's own menu words a countdown. */
export function countdown(seconds) {
  const s = Math.max(Math.floor(seconds), 0);
  const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), sec = s % 60;
  const two = (n) => String(n).padStart(2, "0");
  return h > 0 ? `${h}:${two(m)}:${two(sec)}` : `${m}:${two(sec)}`;
}

/** What a button should show: { state: 0 (off) or 1 (on), title, offline }. `state` is Perch's snapshot, or null when it cannot be reached. */
export function viewFor(kindName, state, settings = {}, now = Date.now()) {
  const kind = KINDS[kindName];
  if (!state) return { state: 0, title: "Perch\nnot running", offline: true };

  switch (kindName) {
    case "keepAwake": {
      const f = state.features?.keepAwake;
      if (!f?.on) return { state: 0, title: kind.label, offline: false };
      const end = f.endsAt ? Date.parse(f.endsAt) : NaN;
      return { state: 1, title: Number.isFinite(end) ? countdown((end - now) / 1000) : "On", offline: false };
    }
    case "keyCaps": case "keySound": {
      const on = !!state.features?.keystrokes?.on && truthy(state.settings?.[kindName === "keyCaps" ? "keystrokes.showKeys" : "keystrokes.sound"]);
      return { state: on ? 1 : 0, title: kind.label.replace(" ", "\n"), offline: false };
    }
    case "pause":
      return { state: state.paused ? 1 : 0, title: state.paused ? "Paused" : kind.label, offline: false };
    case "scrollDirection": {
      const v = state.settings?.["scroll.direction"];
      return { state: 0, title: SCROLL_TITLES[v] ? `Scroll\n${SCROLL_TITLES[v]}` : "Scroll", offline: false };
    }
    case "smoothScroll": {
      const on = truthy(state.settings?.["scroll.smooth"]);
      return { state: on ? 1 : 0, title: on ? "Smooth\non" : "Smooth\noff", offline: false };
    }
    case "runAction":
      return { state: 0, title: (settings.title || "").trim() || (settings.id ? settings.id : "Run\nAction"), offline: false };
    case "command":
      return { state: 0, title: (settings.title || "").trim() || (settings.command ? settings.command : "Perch\nCommand"), offline: false };
    default: {
      const on = !!state.features?.[kind.feature]?.on;
      return { state: on ? 1 : 0, title: kind.label.replace(" ", "\n"), offline: false };
    }
  }
}

function truthy(v) { return v === true || v === "true" || v === "on" || v === 1; }

/**
 * What a press should send: { command, args }, or { error } when the button is not set up properly. `state` is the latest snapshot
 * (needed to know whether to turn Keep Awake on or off, and where the scroll direction is in its cycle).
 */
export function commandFor(kindName, settings = {}, state = null) {
  const kind = KINDS[kindName];
  switch (kindName) {
    case "keepAwake": {
      if (state?.features?.keepAwake?.on) return { command: "keep-awake.off", args: {} };
      const mode = settings.mode || "default";
      if (mode === "minutes") {
        const minutes = Number(settings.minutes);
        if (!Number.isFinite(minutes) || minutes <= 0) return { error: "Set the minutes in the button's settings" };
        return { command: "keep-awake.on", args: { minutes } };
      }
      if (mode === "until") {
        const until = String(settings.until || "").trim();
        return until ? { command: "keep-awake.on", args: { until } } : { error: "Set a time in the button's settings" };
      }
      if (mode === "app") {
        const app = String(settings.app || "").trim();
        return app ? { command: "keep-awake.on", args: { app } } : { error: "Set an app in the button's settings" };
      }
      return { command: "keep-awake.on", args: {} };
    }
    case "keyCaps": case "keySound": case "focusDim": case "hideDesktop": case "mirror": case "keystrokes": case "cursorRing":
      return { command: `${kind.prefix}.toggle`, args: {} };
    case "pause":
      return { command: "perch.toggle", args: {} };
    case "scrollDirection": {
      const now = state?.settings?.["scroll.direction"];
      const next = SCROLL_DIRECTIONS[(SCROLL_DIRECTIONS.indexOf(now) + 1) % SCROLL_DIRECTIONS.length];
      return { command: "setting.set", args: { key: "scroll.direction", value: next } };
    }
    case "smoothScroll": {
      const on = truthy(state?.settings?.["scroll.smooth"]);
      return { command: "setting.set", args: { key: "scroll.smooth", value: !on } };
    }
    case "runAction": {
      const id = String(settings.id || "").trim();
      return id ? { command: "action.run", args: { id } } : { error: "Set an action id in the button's settings" };
    }
    case "command": {
      const command = String(settings.command || "").trim();
      if (!command) return { error: "Set a command in the button's settings" };
      let args = {};
      const text = String(settings.args || "").trim();
      if (text) {
        try { args = JSON.parse(text); } catch { return { error: "The arguments are not valid JSON" }; }
        if (args === null || typeof args !== "object" || Array.isArray(args)) return { error: "The arguments must be a JSON object" };
      }
      return { command, args };
    }
    default:
      return { error: "Unknown button" };
  }
}
