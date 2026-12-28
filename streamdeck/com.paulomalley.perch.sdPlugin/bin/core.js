// The logic of the Perch Stream Deck plugin with nothing from Stream Deck in it, so it can be tested on its own: where Perch's
// automation file is, talking to Perch's local server (and finding it again when Perch restarts), what a button should show for a
// given state, and what a button press should send. See docs/cli-api-v2.md for the protocol.

import fs from "node:fs";
import os from "node:os";
import path from "node:path";

// ---------------------------------------------------------------- where Perch keeps its automation file

/** The places the file can be, most likely first. `PERCH_AUTOMATION_FILE` wins (that is how the tests point at a mock). */
export function automationFileCandidates({ env = process.env, platform = process.platform, home = os.homedir() } = {}) {
  if (env.PERCH_AUTOMATION_FILE) return [env.PERCH_AUTOMATION_FILE];
  const { join } = platform === "win32" ? path.win32 : path.posix;       // the paths of the platform asked about
  if (platform === "win32") {
    const roaming = env.APPDATA || join(home, "AppData", "Roaming");
    const local = env.LOCALAPPDATA || join(home, "AppData", "Local");
    return [
      join(roaming, "Perch", "automation.json"),             // where Perch for Windows keeps its data
      join(roaming, "TrackballRemapper", "automation.json"), // the name the Mac app uses
      join(local, "Perch", "automation.json"),
    ];
  }
  return [join(home, "Library", "Application Support", "TrackballRemapper", "automation.json")];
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
    this.wantsAudio = false;                                 // set while there is an Audio button to draw
  }

  async #request(method, route, body) {
    if (!this.automation) this.automation = this.readAutomationFile();
    if (!this.automation) throw new PerchOffline("Perch is not running", { notSent: true });
    const { port, token } = this.automation;
    let response;
    try {
      response = await this.fetch(`http://127.0.0.1:${port}${route}`, {
        method,
        headers: { Authorization: `Bearer ${token}`, ...(body ? { "Content-Type": "application/json" } : {}) },
        body: body ? JSON.stringify(body) : undefined,
        signal: AbortSignal.timeout(this.timeoutMs),
      });
    } catch (error) {
      this.automation = null;                               // look the file up again next time
      // A refused connection never reached Perch. Anything else (a timeout above all) may have, and may still be running.
      throw new PerchOffline("Perch is not answering", { notSent: error?.cause?.code === "ECONNREFUSED" });
    }
    if (response.status === 401) {
      this.automation = null;                               // a new token: read it again
      throw new PerchOffline("Perch refused the token", { notSent: true });
    }
    const json = await response.json().catch(() => ({}));
    return { status: response.status, json };
  }

  /** Make a request; if it fails because Perch moved or restarted, read the file again and try once more. */
  async #withRetry(method, route, body) {
    try { return await this.#request(method, route, body); }
    catch (error) {
      // Asking twice is harmless; doing twice is not (a toggle would undo itself), so a command is resent only if it never arrived.
      if (!(error instanceof PerchOffline) || (method !== "GET" && !error.notSent)) throw error;
      return await this.#request(method, route, body);       // #request re-reads the file because it was cleared
    }
  }

  /** The state snapshot, or throws PerchOffline. */
  async state() {
    const { status, json } = await this.#withRetry("GET", "/v2/state");
    if (status !== 200 || !json.ok) throw new PerchOffline(`Perch answered ${status}`, { outdated: status === 404 });
    if (!this.wantsAudio) return json.data;
    // The devices are not part of Perch's state, so they are asked for only when a button shows them. A Perch without audio
    // commands (before 2.34) just leaves them out.
    const audio = await this.audioDevices().catch(() => null);
    return { ...json.data, ...(audio ? { audio } : {}) };
  }

  /** The audio devices: [{ uid, name, output, input, defaultOutput, defaultInput, mutedOutput, mutedInput }]. */
  async audioDevices() {
    const { status, json } = await this.#withRetry("POST", "/v2/command", { command: "audio.list", args: {} });
    if (status !== 200 || !json.ok) throw new PerchOffline(`Perch answered ${status}`);
    return json.data?.value?.devices ?? [];
  }

  /** Run a command. Returns { ok, message, error, state }. Throws PerchOffline when Perch cannot be reached. */
  async command(command, args = {}, { legacy = false } = {}) {
    // The Perch Command button's arguments are typed by hand, so it stays on /v1, which reads "30" as a number and ignores extras.
    if (legacy) return (await this.#withRetry("POST", "/v1/command", { command, args })).json;
    const { json } = await this.#withRetry("POST", "/v2/command", { command, args });
    return json.ok ? { ok: true, message: json.data?.message, state: json.data?.state } : { ok: false, error: json.error?.message };
  }

  /** The workspaces' ids and names, in Perch's order. */
  async workspaces() {
    const { status, json } = await this.#withRetry("GET", "/v2/workspaces?limit=1000");
    if (status !== 200 || !json.ok) throw new PerchOffline(`Perch answered ${status}`);
    return (json.data.items ?? []).map(({ id, name }) => ({ id, name }));
  }
}

export class PerchOffline extends Error {
  constructor(message, { notSent = false, outdated = false } = {}) { super(message); this.notSent = notSent; this.outdated = outdated; }
}

// ---------------------------------------------------------------- Perch's event stream

/**
 * Listens to GET /v2/events so a button follows a change made in Perch at once. It carries no state: `onChange` means "ask again".
 * It reconnects for as long as it runs; `onConnected` says whether the stream is up, so the poller can ease off.
 */
export class EventStream {
  constructor(client, onChange, { onConnected = () => {}, retryMs = 3000, fetchImpl = globalThis.fetch } = {}) {
    this.client = client; this.onChange = onChange; this.onConnected = onConnected; this.retryMs = retryMs; this.fetch = fetchImpl;
    this.abort = null; this.timer = null; this.wake = null;
  }

  start() {
    if (this.abort) return;
    this.abort = new AbortController();
    this.#run(this.abort.signal);
  }

  stop() {
    this.abort?.abort(); this.abort = null;
    clearTimeout(this.timer); this.wake?.();
  }

  async #run(signal) {
    while (!signal.aborted) {
      try {
        const automation = this.client.readAutomationFile();
        if (automation) {
          const response = await this.fetch(`http://127.0.0.1:${automation.port}/v2/events?types=feature.changed,setting.changed,workspace.changed`,
            { headers: { Authorization: `Bearer ${automation.token}` }, signal });
          if (response.ok) {
            this.onConnected(true);
            let text = "";
            for await (const chunk of response.body) {
              text += Buffer.from(chunk).toString("utf8");
              const events = text.split("\n\n");
              text = events.pop();                                 // the last piece may be half an event
              if (events.some((e) => /^event: (?!stream\.hello)/m.test(e))) this.onChange();
            }
          }
        }
      } catch { /* not running, restarting or stopped: try again */ }
      this.onConnected(false);
      if (signal.aborted) break;
      await new Promise((resolve) => { this.wake = resolve; this.timer = setTimeout(resolve, this.retryMs); });
    }
  }
}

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

  /** One request at a time: asking while one is out means "once more after it", so there is only ever one timer. */
  #tick() {
    if (this.busy) { this.again = true; return this.busy; }
    this.busy = this.#poll().finally(() => { this.busy = null; });
    return this.busy;
  }

  async #poll() {
    let state = null;
    do {
      this.again = false;
      try { state = await this.client.state(); } catch (error) { state = error?.outdated ? { outdated: true } : null; }
      this.last = state;
      try { this.onState(state); } catch { /* a listener's mistake must not stop the polling */ }
    } while (this.again && this.running);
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
  cursorWrap:  { id: "com.paulomalley.perch.cursorwrap",  label: "Cursor Wrap",  feature: "cursorWrap",  prefix: "cursor-wrap" },
  autoHideCursor: { id: "com.paulomalley.perch.autohidecursor", label: "Auto Hide Cursor", title: "Auto Hide\nCursor", feature: "autoHideCursor", prefix: "auto-hide-cursor" },
  // "Find my pointer" is what Perch shows on screen; the command ids, the state feature and the settings keep the name spotlight.
  spotlight:   { id: "com.paulomalley.perch.spotlight",   label: "Find my pointer", title: "Find my\npointer", feature: "spotlight", prefix: "spotlight" },
  alwaysOnTop: { id: "com.paulomalley.perch.alwaysontop", label: "Always On Top", title: "Always\nOn Top", feature: "alwaysOnTop", prefix: "always-on-top" },
  zoom:        { id: "com.paulomalley.perch.zoom",        label: "Zoom" },
  draw:        { id: "com.paulomalley.perch.draw",        label: "Draw" },
  mouseJump:   { id: "com.paulomalley.perch.mousejump",   label: "Mouse Jump" },
  breakTimer:  { id: "com.paulomalley.perch.breaktimer",  label: "Break Timer" },
  workspace:   { id: "com.paulomalley.perch.workspace",   label: "Workspace" },
  scene:       { id: "com.paulomalley.perch.scene",       label: "Scene" },
  teleprompter: { id: "com.paulomalley.perch.teleprompter", label: "Teleprompter" },
  audio:       { id: "com.paulomalley.perch.audio",       label: "Audio" },
  pause:       { id: "com.paulomalley.perch.pause",       label: "Pause Perch",  prefix: "perch" },
  scrollDirection: { id: "com.paulomalley.perch.scrolldirection", label: "Scroll Direction" },
  smoothScroll:    { id: "com.paulomalley.perch.smoothscroll",    label: "Smooth Scrolling" },
  runAction:   { id: "com.paulomalley.perch.runaction",   label: "Run Action" },
  command:     { id: "com.paulomalley.perch.command",     label: "Perch Command" },
};

/** What a Teleprompter button can do, and the command for each. */
export const TELEPROMPTER_PRESSES = {
  show: { title: "Tele-\nprompter", command: "teleprompter.toggle", args: {} },
  play: { title: "Play /\nPause", command: "teleprompter.toggle-play", args: {} },
  next: { title: "Next\nsection", command: "teleprompter.jump", args: { sections: 1 } },
  back: { title: "Previous\nsection", command: "teleprompter.jump", args: { sections: -1 } },
};

/** What an Audio button can be: a mute, or choosing a default device. */
const AUDIO_MODES = {
  micMute:    { title: "Mic",    scope: "input",  mute: true },
  outputMute: { title: "Sound",  scope: "output", mute: true },
  output:     { title: "Output", scope: "output", command: "audio.output" },
  input:      { title: "Input",  scope: "input",  command: "audio.input" },
};
const audioMode = (settings) => AUDIO_MODES[settings.mode] ?? AUDIO_MODES.micMute;
const defaultDevice = (devices, scope) => devices?.find((d) => d[scope === "output" ? "defaultOutput" : "defaultInput"]);
/** The device a setting names, the way Perch picks it: its id or exact name first, else the one device whose name holds it. */
function namedDevice(devices, scope, wanted) {
  const side = (devices ?? []).filter((d) => d[scope]), w = wanted.toLowerCase();
  let found = side.filter((d) => d.uid === wanted || d.name.toLowerCase() === w);
  if (!found.length) found = side.filter((d) => d.name.toLowerCase().includes(w));
  return found.length === 1 ? found[0] : undefined;
}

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
export function viewFor(kindName, state, settings = {}, now = Date.now(), runtime = {}) {
  const kind = KINDS[kindName];
  if (!state) return { state: 0, title: "Perch\nnot running", offline: true };
  if (state.outdated) return { state: 0, title: "Update\nPerch", offline: true };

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
    case "alwaysOnTop": {
      const f = state.features?.alwaysOnTop;
      if (!f?.on) return { state: 0, title: kind.title, offline: false };
      const n = leadingNumber(f.detail);                    // "2 windows": the count is the title, the way the menu counts them
      return { state: 1, title: n === null ? "On" : `${n} pinned`, offline: false };
    }
    case "zoom": case "draw": case "mouseJump":
      return { state: 0, title: kind.label.replace(" ", "\n"), offline: false };
    case "breakTimer": {
      // Perch's state does not say whether a break is showing, so the button counts down the one it started itself.
      const left = breakSecondsLeft(runtime, now);
      if (left > 0) return { state: 1, title: countdown(left), offline: false };
      const minutes = Number(settings.minutes);
      return { state: 0, title: minutes > 0 ? `Break\n${minutes} min` : "Break\nTimer", offline: false };
    }
    case "workspace": {
      const name = String(settings.name || "").trim();
      return { state: 0, title: String(settings.title || "").trim() || name || "Workspace", offline: false };
    }
    case "scene": {
      const name = String(settings.name || "").trim();
      // The setting may be an id or part of a name, as Perch allows: the button also remembers what its own press turned on.
      const active = state.scene?.active && name !== "" ? [state.scene.name, state.scene.id] : [];
      const on = active.some((v) => v && [name, runtime.sceneName].some((w) => w && String(v).toLowerCase() === w.toLowerCase()));
      return { state: on ? 1 : 0, title: name || "Scene", offline: false };
    }
    case "audio": {
      const mode = audioMode(settings);
      const current = defaultDevice(state.audio, mode.scope);
      if (mode.mute) {
        const muted = current?.[mode.scope === "output" ? "mutedOutput" : "mutedInput"];
        return { state: muted ? 1 : 0, title: muted === undefined ? mode.title : `${mode.title}\n${muted ? "muted" : "on"}`, offline: false };
      }
      const wanted = String(settings.device || "").trim();
      const named = wanted ? namedDevice(state.audio, mode.scope, wanted) : undefined;
      const on = !!(named && current && named.uid === current.uid);
      const label = named?.name ?? (String(settings.deviceName || "").trim() || wanted);
      return { state: on ? 1 : 0, title: label ? label.slice(0, 12) : mode.title, offline: false };
    }
    case "teleprompter":
      return { state: 0, title: (TELEPROMPTER_PRESSES[settings.press] ?? TELEPROMPTER_PRESSES.show).title, offline: false };
    case "runAction":
      return { state: 0, title: (settings.title || "").trim() || (settings.id ? settings.id : "Run\nAction"), offline: false };
    case "command":
      return { state: 0, title: (settings.title || "").trim() || (settings.command ? settings.command : "Perch\nCommand"), offline: false };
    default: {
      const on = !!state.features?.[kind.feature]?.on;
      return { state: on ? 1 : 0, title: kind.title ?? kind.label.replace(" ", "\n"), offline: false };
    }
  }
}

function truthy(v) { return v === true || v === "true" || v === "on" || v === 1; }
/** The number a text such as "2 windows" starts with, or null. */
function leadingNumber(text) { const m = /^\s*(\d+)/.exec(String(text ?? "")); return m ? Number(m[1]) : null; }

/** Perch's own default for the break timer when the button gives no minutes (Settings > Zoom and Draw > Break > Length). */
export const DEFAULT_BREAK_MINUTES = 10;
export const BREAK_MINUTES = { min: 1, max: 180 };
/** Seconds left of the break this button started, or 0. `runtime` is the button's own memory ({ breakEndsAt } in ms). */
export function breakSecondsLeft(runtime = {}, now = Date.now()) {
  return Number.isFinite(runtime?.breakEndsAt) ? Math.max(Math.ceil((runtime.breakEndsAt - now) / 1000), 0) : 0;
}

/** What a button should remember once Perch has accepted its command (only the Break Timer remembers anything). */
export function runtimeAfter(kindName, request, runtime = {}, now = Date.now(), state = null) {
  if (kindName === "scene") return state?.scene?.active ? { ...runtime, sceneName: state.scene.name } : runtime;
  if (kindName !== "breakTimer") return runtime;
  if (request.command === "break.start") {
    const minutes = Number(request.args?.minutes) || DEFAULT_BREAK_MINUTES;
    return { ...runtime, breakEndsAt: now + minutes * 60000 };
  }
  if (request.command === "break.stop") return { ...runtime, breakEndsAt: null };
  return runtime;
}

/**
 * What a press should send: { command, args }, or { error } when the button is not set up properly. `state` is the latest snapshot
 * (needed to know whether to turn Keep Awake on or off, and where the scroll direction is in its cycle).
 */
export function commandFor(kindName, settings = {}, state = null, runtime = {}, now = Date.now()) {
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
    case "cursorWrap": case "autoHideCursor": case "alwaysOnTop":
      return { command: `${kind.prefix}.toggle`, args: {} };
    case "spotlight":
      return { command: settings.pressMode === "show" ? "spotlight.show" : "spotlight.toggle", args: {} };
    case "zoom": return { command: "zoom.show", args: {} };
    case "draw": return { command: "draw.show", args: {} };
    case "mouseJump": return { command: "mouse-jump.show", args: {} };
    case "breakTimer": {
      if (breakSecondsLeft(runtime, now) > 0) return { command: "break.stop", args: {} };
      const text = String(settings.minutes ?? "").trim();
      if (!text) return { command: "break.start", args: {} };      // Perch uses its own length
      const minutes = Number(text);
      if (!Number.isInteger(minutes) || minutes < BREAK_MINUTES.min || minutes > BREAK_MINUTES.max) return { error: `Set the minutes (${BREAK_MINUTES.min} to ${BREAK_MINUTES.max}) in the button's settings` };
      return { command: "break.start", args: { minutes } };
    }
    case "workspace": {
      const name = String(settings.name || "").trim();
      return name ? { command: "workspace.run", args: { name } } : { error: "Set a workspace in the button's settings" };
    }
    case "scene": {
      const name = String(settings.name || "").trim();
      return name ? { command: "scene.toggle", args: { name } } : { error: "Set a scene in the button's settings" };
    }
    case "audio": {
      const mode = audioMode(settings);
      if (mode.mute) return { command: "audio.toggle-mute", args: { scope: mode.scope } };
      const device = String(settings.device || "").trim();
      return device ? { command: mode.command, args: { device } } : { error: "Choose a device in the button's settings" };
    }
    case "teleprompter": {
      const { command, args } = TELEPROMPTER_PRESSES[settings.press] ?? TELEPROMPTER_PRESSES.show;
      return { command, args };
    }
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

/** What turning a dial should send (ticks is negative to the left), or null when there is nothing to do. */
export function rotateFor(kindName, settings = {}, state = null, ticks = 0) {
  if (!ticks) return null;
  if (kindName === "teleprompter") return { command: "teleprompter.jump", args: { sentences: ticks } };
  if (kindName !== "audio") return null;
  const mode = audioMode(settings);
  if (mode.mute) return { command: ticks > 0 ? "audio.unmute" : "audio.mute", args: { scope: mode.scope } };
  const devices = (state?.audio ?? []).filter((d) => d[mode.scope]);
  if (devices.length < 2) return null;
  const at = Math.max(devices.indexOf(defaultDevice(devices, mode.scope)), 0);
  const next = devices[(((at + ticks) % devices.length) + devices.length) % devices.length];
  return { command: mode.command, args: { device: next.uid } };
}

/** What pushing a dial should send. The same as a key, except that the teleprompter's plays or pauses. */
export function pushFor(kindName, settings = {}, state = null) {
  if (kindName === "teleprompter") return { command: "teleprompter.toggle-play", args: {} };
  const mode = audioMode(settings);
  if (kindName === "audio" && !mode.mute && !String(settings.device || "").trim()) return { command: "audio.toggle-mute", args: { scope: mode.scope } };
  return commandFor(kindName, settings, state);
}
