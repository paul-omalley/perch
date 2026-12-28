// Writes everything in the plugin folder that is generated: the pictures (SVG for buttons and the actions list, PNG for the plugin and
// category icons, drawn with a small rasteriser so no image files are needed), the manifest, and the settings panels. Run: node tools/build.js

import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";
import { fileURLToPath } from "node:url";
import { KINDS } from "../com.paulomalley.perch.sdPlugin/bin/core.js";
import { keySvg, listSvg } from "../com.paulomalley.perch.sdPlugin/bin/icons.js";

const root = path.join(path.dirname(fileURLToPath(import.meta.url)), "..", "com.paulomalley.perch.sdPlugin");
const write = (rel, data) => { const f = path.join(root, rel); fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, data); };

// ---------------------------------------------------------------- the buttons

const ACTIONS = [
  { kind: "keyCaps", glyph: "keystrokes", toggle: true, tip: "Toggle visible key caps independently of keyboard sounds." },
  { kind: "keySound", glyph: "keystrokes", toggle: true, tip: "Toggle keyboard sounds independently of visible key caps." },
  { kind: "keepAwake", glyph: "keepAwake", toggle: true, tip: "Keep the computer awake. Press to turn on (the way you choose below) and again to turn off. Shows the time left.", pi: "keepawake" },
  { kind: "focusDim", glyph: "focusDim", toggle: true, tip: "Dim everything except the active window." },
  { kind: "hideDesktop", glyph: "hideDesktop", toggle: true, tip: "Hide the desktop icons behind your wallpaper." },
  { kind: "mirror", glyph: "mirror", toggle: true, tip: "Show or hide the camera mirror." },
  { kind: "keystrokes", glyph: "keystrokes", toggle: true, tip: "Show your keystrokes on screen and play keyboard sounds." },
  { kind: "cursorRing", glyph: "cursorRing", toggle: true, tip: "Always show the ring around the cursor." },
  { kind: "cursorWrap", glyph: "cursorWrap", toggle: true, tip: "Let the pointer wrap round the outer edges of your screens. Lit while on." },
  { kind: "autoHideCursor", glyph: "autoHideCursor", toggle: true, tip: "Hide the pointer when it is still or while you type. Lit while on." },
  { kind: "spotlight", glyph: "spotlight", toggle: true, tip: "Find my pointer: the double-tap spotlight that dims the screen round the pointer. Press to turn it on or off, or (in the settings) to shine it now. Lit while on.", pi: "spotlight" },
  { kind: "alwaysOnTop", glyph: "alwaysOnTop", toggle: true, tip: "Pin the front window on top, or unpin it. Lit while any window is pinned, with how many." },
  { kind: "pause", glyph: "pause", toggle: true, tip: "Pause every Perch remap and effect. Lit while paused." },
  { kind: "scrollDirection", glyph: "scrollDirection", toggle: false, tip: "Each press changes the wheel direction: natural, traditional, then the system's own." },
  { kind: "smoothScroll", glyph: "smoothScroll", toggle: true, tip: "Turn smooth scrolling on or off for every mouse." },
  { kind: "zoom", glyph: "zoom", toggle: false, tip: "Freeze the screen under the pointer and zoom in. Press again to leave." },
  { kind: "draw", glyph: "draw", toggle: false, tip: "Freeze the screen under the pointer and draw on it. Press again to leave." },
  { kind: "mouseJump", glyph: "mouseJump", toggle: false, tip: "Show the map of your displays and jump the pointer to one." },
  { kind: "breakTimer", glyph: "breakTimer", toggle: true, tip: "Start a full-screen break timer on the pointer's display. Press again to end it. Lit with the time left while it runs.", pi: "breaktimer" },
  { kind: "workspace", glyph: "workspace", toggle: false, tip: "Open a Perch workspace: its apps, with their windows put in place.", pi: "workspace" },
  { kind: "scene", glyph: "scene", toggle: true, tip: "Turn a Perch scene on, or off again. Lit while it is on.", pi: "scene" },
  { kind: "teleprompter", glyph: "teleprompter", toggle: false, tip: "Show the teleprompter, play or pause it, or move by a section. On a dial: turn to move by sentences, push to play or pause.", pi: "teleprompter",
    dial: { Rotate: "Move by sentences", Push: "Play or pause" } },
  { kind: "audio", glyph: "audio", toggle: true, tip: "Mute the microphone or sound, or make a device the default. On a dial: turn left to mute and right to unmute, or turn through the devices.", pi: "audio",
    dial: { Rotate: "Mute or change device", Push: "Press the button" } },
  { kind: "runAction", glyph: "runAction", toggle: false, tip: "Run any Perch button action by its id (for example snapLeft).", pi: "runaction" },
  { kind: "command", glyph: "command", toggle: false, tip: "Send any Perch automation command, with JSON arguments if it needs them.", pi: "command" },
];

for (const a of ACTIONS) {
  const file = a.kind.toLowerCase();
  if (a.toggle) { write(`imgs/${file}-off.svg`, keySvg(a.glyph, "off")); write(`imgs/${file}-on.svg`, keySvg(a.glyph, "on")); }
  else write(`imgs/${file}.svg`, keySvg(a.glyph, "on"));
  write(`imgs/${file}-list.svg`, listSvg(a.glyph, 20));
}

const state = (image) => ({ Image: image, ShowTitle: true, TitleAlignment: "bottom", FontSize: 11, TitleColor: "#FFFFFF" });
const manifest = {
  Name: "Perch",
  Author: "Paul O'Malley",
  Description: "Control Perch from your Stream Deck: Keep Awake, Focus Dim, Hide Desktop, Mirror, Keystrokes, the cursor tools, Find my pointer, Always On Top, Zoom, Draw, Mouse Jump, the break timer, workspaces, scenes, the teleprompter, audio, scrolling and any Perch action.",
  Version: "1.3.0.0",
  UUID: "com.paulomalley.perch",
  Icon: "imgs/plugin",
  Category: "Perch",
  CategoryIcon: "imgs/category",
  CodePath: "bin/plugin.js",
  SDKVersion: 2,
  Software: { MinimumVersion: "6.5" },
  OS: [{ Platform: "mac", MinimumVersion: "12" }, { Platform: "windows", MinimumVersion: "10" }],
  Nodejs: { Version: "20" },
  Actions: ACTIONS.map((a) => {
    const kind = KINDS[a.kind], file = a.kind.toLowerCase();
    return {
      Name: kind.label,
      UUID: kind.id,
      Icon: `imgs/${file}-list`,
      Tooltip: a.tip,
      Controllers: a.dial ? ["Keypad", "Encoder"] : ["Keypad"],
      ...(a.dial ? { Encoder: { layout: "$A1", TriggerDescription: a.dial } } : {}),
      UserTitleEnabled: false,
      SupportedInMultiActions: true,
      DisableAutomaticStates: true,
      ...(a.pi ? { PropertyInspectorPath: `ui/${a.pi}.html` } : {}),
      States: a.toggle ? [state(`imgs/${file}-off`), state(`imgs/${file}-on`)] : [state(`imgs/${file}`)],
    };
  }),
};
write("manifest.json", JSON.stringify(manifest, null, 2) + "\n");

// ---------------------------------------------------------------- the settings panels (property inspectors)

const PANELS = {
  keepawake: { heading: "Keep Awake", fields: [
    { key: "mode", label: "Turn on", type: "select", options: [["default", "For the usual time"], ["minutes", "For a number of minutes"], ["until", "Until a time"], ["app", "While an app is open"]] },
    { key: "minutes", label: "Minutes", type: "number", placeholder: "30", showWhen: ["mode", "minutes"] },
    { key: "until", label: "Until", type: "text", placeholder: "5pm or 17:30", showWhen: ["mode", "until"] },
    { key: "app", label: "App name", type: "text", placeholder: "Keynote", showWhen: ["mode", "app"] },
  ], note: "Pressing it again while it is on turns Keep Awake off." },
  spotlight: { heading: "Find my pointer", fields: [
    { key: "pressMode", label: "When pressed", type: "select", options: [["toggle", "Turn Find my pointer on or off"], ["show", "Find my pointer now"]] },
  ], note: "The button is lit while the double-tap Find my pointer is on, whichever you choose here. \"Find my pointer now\" shines the spotlight on the pointer straight away." },
  breaktimer: { heading: "Break Timer", fields: [
    { key: "minutes", label: "Minutes", type: "number", placeholder: "Perch's own length (10)" },
  ], note: "From 1 to 180. Leave it empty to use the length set in Perch (Settings, Zoom and Draw). Pressing the button again while the countdown shows ends the break. The countdown is the button's own: Perch does not say whether a break is showing." },
  workspace: { heading: "Workspace", fields: [
    { key: "name", label: "Workspace", type: "workspaces" },
    { key: "title", label: "Label", type: "text", placeholder: "Morning" },
  ], note: "The list comes from Perch, so keep it running. Perch opens the workspace's apps and puts their windows in place." },
  scene: { heading: "Scene", fields: [
    { key: "name", label: "Scene", type: "text", placeholder: "Live Demo" },
  ], note: "The scene's name, as in Perch's Scenes page. Pressing again while it is on turns it off." },
  teleprompter: { heading: "Teleprompter", fields: [
    { key: "press", label: "When pressed", type: "select", options: [["show", "Show or hide it"], ["play", "Play or pause"], ["next", "Next section"], ["back", "Previous section"]] },
  ], note: "Play and the section buttons act on the script that is open." },
  audio: { heading: "Audio", fields: [
    { key: "mode", label: "Button does", type: "select", options: [["micMute", "Mute the microphone"], ["outputMute", "Mute the sound"], ["output", "Choose the output"], ["input", "Choose the microphone"]] },
    { key: "device", label: "Device", type: "devices", showWhen: ["mode", "output", "input"] },
  ], note: "The devices come from Perch, so keep it running. A mute button acts on whichever device is the default." },
  runaction: { heading: "Run Action", fields: [
    { key: "id", label: "Action id", type: "text", placeholder: "snapLeft" },
    { key: "title", label: "Label", type: "text", placeholder: "Snap left" },
  ], note: "Any id from Perch's action list, for example snapLeft, maximise, toggleDarkMode, slowPointer." },
  command: { heading: "Perch Command", fields: [
    { key: "command", label: "Command", type: "text", placeholder: "keep-awake.on" },
    { key: "args", label: "Arguments (JSON)", type: "textarea", placeholder: '{"minutes": 30}' },
    { key: "title", label: "Label", type: "text", placeholder: "Awake 30" },
  ], note: "The same commands as the perch tool. Some are refused unless the token allows them; see Settings > Automation in Perch." },
};
for (const [name, panel] of Object.entries(PANELS)) {
  write(`ui/${name}.html`, `<!doctype html>
<html><head><meta charset="utf-8"><title>${panel.heading}</title><link rel="stylesheet" href="pi.css"></head>
<body><h1>${panel.heading}</h1><div id="fields"></div><p class="note">${panel.note}</p>
<script>window.PI_FIELDS = ${JSON.stringify(panel.fields)};</script><script src="pi.js"></script></body></html>
`);
}
write("ui/pi.css", `body { font: 13px -apple-system, "Segoe UI", sans-serif; color: #d8d8d8; background: #2d2d2d; margin: 12px; }
h1 { font-size: 13px; margin: 0 0 10px; color: #fff; }
.row { display: flex; align-items: center; margin: 6px 0; }
.row label { width: 112px; color: #a8a8a8; flex: none; }
.row input, .row select, .row textarea { flex: 1; min-width: 0; background: #1e1e1e; color: #fff; border: 1px solid #4a4a4a; border-radius: 3px; padding: 4px 6px; font: inherit; }
.row textarea { min-height: 54px; font-family: ui-monospace, Menlo, Consolas, monospace; }
.hidden { display: none; }
.note { color: #8a8a8a; margin-top: 12px; line-height: 1.4; }
`);
write("ui/pi.js", `// The settings panel for a button: draws the fields in window.PI_FIELDS and saves them as the button's settings.
let socket, uuid, settings = {}, workspaces = [], devices = [];

function connectElgatoStreamDeckSocket(port, propertyInspectorUUID, registerEvent, info, actionInfo) {
  uuid = propertyInspectorUUID;
  settings = (JSON.parse(actionInfo).payload || {}).settings || {};
  socket = new WebSocket("ws://127.0.0.1:" + port);
  socket.onopen = () => {
    socket.send(JSON.stringify({ event: registerEvent, uuid }));
    const action = JSON.parse(actionInfo).action;
    if (window.PI_FIELDS.some((f) => f.type === "workspaces")) socket.send(JSON.stringify({ event: "sendToPlugin", context: uuid, action, payload: { event: "getWorkspaces" } }));
    if (window.PI_FIELDS.some((f) => f.type === "devices")) socket.send(JSON.stringify({ event: "sendToPlugin", context: uuid, action, payload: { event: "getDevices" } }));
  };
  socket.onmessage = (message) => {
    const data = JSON.parse(message.data);
    if (data.event !== "sendToPropertyInspector") return;
    if (data.payload.event === "workspaces") workspaces = data.payload.workspaces;
    else if (data.payload.event === "devices") devices = data.payload.devices;
    else return;
    draw();
  };
  draw();
}

function save() { if (socket && socket.readyState === 1) socket.send(JSON.stringify({ event: "setSettings", context: uuid, payload: settings })); }

function draw() {
  const host = document.getElementById("fields");
  host.innerHTML = "";
  for (const f of window.PI_FIELDS) {
    const row = document.createElement("div");
    row.className = "row";
    row.dataset.key = f.key;
    const label = document.createElement("label"); label.textContent = f.label; row.appendChild(label);
    let input;
    if (f.type === "select") {
      input = document.createElement("select");
      for (const [value, text] of f.options) { const o = document.createElement("option"); o.value = value; o.textContent = text; input.appendChild(o); }
    } else if (f.type === "workspaces") {
      input = document.createElement("select");
      const names = workspaces.map((w) => w.name);
      // What is saved stays choosable even when Perch is not running or no longer lists it.
      if (settings[f.key] && !names.includes(settings[f.key])) names.unshift(settings[f.key]);
      for (const name of ["", ...names]) { const o = document.createElement("option"); o.value = name; o.textContent = name || "Choose a workspace"; input.appendChild(o); }
    } else if (f.type === "devices") {
      input = document.createElement("select");
      const side = settings.mode === "input" ? "input" : "output";
      // Saved by id, so that two devices of one name can be told apart; the name is kept for when Perch is not there to say.
      const list = devices.filter((d) => d[side]).map((d) => [d.uid, d.name]);
      if (settings[f.key] && !list.some(([uid]) => uid === settings[f.key])) list.unshift([settings[f.key], settings.deviceName || settings[f.key]]);
      for (const [value, text] of [["", "Choose a device"], ...list]) { const o = document.createElement("option"); o.value = value; o.textContent = text; input.appendChild(o); }
    } else if (f.type === "textarea") { input = document.createElement("textarea"); }
    else { input = document.createElement("input"); input.type = f.type; }
    if (f.placeholder) input.placeholder = f.placeholder;
    input.value = settings[f.key] !== undefined ? settings[f.key] : (f.type === "select" ? f.options[0][0] : "");
    input.addEventListener("input", () => { settings[f.key] = f.type === "number" ? (input.value === "" ? "" : Number(input.value)) : input.value; if (f.type === "devices") settings.deviceName = input.value === "" ? "" : input.selectedOptions[0].textContent;
      if (f.key === "mode") { delete settings.device; delete settings.deviceName; draw(); } else refresh();
      save(); });
    row.appendChild(input);
    host.appendChild(row);
  }
  refresh();
}

function refresh() {
  for (const f of window.PI_FIELDS) {
    const row = document.querySelector('[data-key="' + f.key + '"]');
    if (!f.showWhen) continue;
    const [key, ...values] = f.showWhen;
    const current = settings[key] !== undefined ? settings[key] : (window.PI_FIELDS.find((x) => x.key === key).options || [[""]])[0][0];
    row.classList.toggle("hidden", !values.includes(current));
  }
}
`);

// ---------------------------------------------------------------- a small rasteriser for the PNG icons

function crcTable() { const t = new Uint32Array(256); for (let n = 0; n < 256; n++) { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; t[n] = c >>> 0; } return t; }
const CRC = crcTable();
function crc32(buf) { let c = 0xffffffff; for (const b of buf) c = CRC[(c ^ b) & 0xff] ^ (c >>> 8); return (c ^ 0xffffffff) >>> 0; }
function chunk(type, data) {
  const len = Buffer.alloc(4); len.writeUInt32BE(data.length);
  const body = Buffer.concat([Buffer.from(type, "ascii"), data]);
  const crc = Buffer.alloc(4); crc.writeUInt32BE(crc32(body));
  return Buffer.concat([len, body, crc]);
}
function png(width, height, rgba) {
  const raw = Buffer.alloc((width * 4 + 1) * height);
  for (let y = 0; y < height; y++) { raw[y * (width * 4 + 1)] = 0; rgba.copy(raw, y * (width * 4 + 1) + 1, y * width * 4, (y + 1) * width * 4); }
  const ihdr = Buffer.alloc(13); ihdr.writeUInt32BE(width, 0); ihdr.writeUInt32BE(height, 4); ihdr[8] = 8; ihdr[9] = 6;
  return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk("IHDR", ihdr), chunk("IDAT", zlib.deflateSync(raw)), chunk("IEND", Buffer.alloc(0))]);
}

/** Shapes are functions (x, y) in 0..1 returning true inside; a layer is a shape and a colour. Drawn with 4x4 supersampling. */
const roundRect = (x, y, w, h, r) => (px, py) => {
  const cx = Math.min(Math.max(px, x + r), x + w - r), cy = Math.min(Math.max(py, y + r), y + h - r);
  return px >= x && px <= x + w && py >= y && py <= y + h && (px - cx) ** 2 + (py - cy) ** 2 <= r * r;
};
const ring = (cx, cy, outer, inner) => (px, py) => { const d = (px - cx) ** 2 + (py - cy) ** 2; return d <= outer * outer && d >= inner * inner; };
const capsule = (x1, y1, x2, y2, r) => (px, py) => {
  const dx = x2 - x1, dy = y2 - y1, t = Math.min(Math.max(((px - x1) * dx + (py - y1) * dy) / (dx * dx + dy * dy), 0), 1);
  return (px - (x1 + t * dx)) ** 2 + (py - (y1 + t * dy)) ** 2 <= r * r;
};
function render(size, layers) {
  const out = Buffer.alloc(size * size * 4), n = 4;
  for (let y = 0; y < size; y++) for (let x = 0; x < size; x++) {
    let hits = 0, cr = 0, cg = 0, cb = 0;
    for (let sy = 0; sy < n; sy++) for (let sx = 0; sx < n; sx++) {
      const px = (x + (sx + 0.5) / n) / size, py = (y + (sy + 0.5) / n) / size;
      let hit = null;
      for (const [shape, colour] of layers) if (shape(px, py)) hit = colour;
      if (hit) { hits++; cr += hit[0]; cg += hit[1]; cb += hit[2]; }
    }
    const i = (y * size + x) * 4;
    if (hits) { out[i] = Math.round(cr / hits); out[i + 1] = Math.round(cg / hits); out[i + 2] = Math.round(cb / hits); out[i + 3] = Math.round(255 * hits / (n * n)); }
  }
  return out;
}

const cup = (body, steam) => [
  [ring(0.69, 0.55, 0.115, 0.07), body],
  [roundRect(0.24, 0.40, 0.42, 0.34, 0.12), body],
  [capsule(0.37, 0.31, 0.37, 0.22, 0.025), steam], [capsule(0.51, 0.31, 0.51, 0.18, 0.025), steam],
];
const TEAL = [30, 136, 168], AMBER = [238, 140, 36], WHITE = [255, 255, 255];
const pluginLayers = [[roundRect(0.03, 0.03, 0.94, 0.94, 0.22), TEAL], ...cup(WHITE, AMBER)];
const mono = cup(WHITE, WHITE);
for (const [file, size, layers] of [["plugin.png", 256, pluginLayers], ["plugin@2x.png", 512, pluginLayers], ["category.png", 28, mono], ["category@2x.png", 56, mono]]) {
  write(`imgs/${file}`, png(size, size, render(size, layers)));
}
console.log("Wrote the pictures, the manifest and the settings panels.");
