// The Perch plugin for Stream Deck: one action per kind of button, one shared poller for the state, and the glue between them.
// The logic is in core.js (so it can be tested without a Stream Deck) and the pictures in icons.js.

import streamDeck, { SingletonAction } from "@elgato/streamdeck";
import { EventStream, KINDS, PerchClient, PerchOffline, StatePoller, commandFor, pushFor, rotateFor, runtimeAfter, viewFor } from "./core.js";
import { GLYPH_NAMES, dataUrl, keySvg } from "./icons.js";

const client = new PerchClient();
let latest = null;                                   // the last state from Perch, or null while it cannot be reached
const buttons = new Map();                           // action id -> { action, kind, settings, runtime, shown } (runtime: what the button remembers, such as a break it started)
const GLYPH_FOR = { keyCaps: "keystrokes", keySound: "keystrokes", keepAwake: "keepAwake", focusDim: "focusDim", hideDesktop: "hideDesktop", mirror: "mirror", keystrokes: "keystrokes",
                    cursorRing: "cursorRing", cursorWrap: "cursorWrap", autoHideCursor: "autoHideCursor", spotlight: "spotlight", alwaysOnTop: "alwaysOnTop",
                    zoom: "zoom", draw: "draw", mouseJump: "mouseJump", breakTimer: "breakTimer", workspace: "workspace", pause: "pause", scrollDirection: "scrollDirection", smoothScroll: "smoothScroll", runAction: "runAction", command: "command", scene: "scene", teleprompter: "teleprompter", audio: "audio" };
for (const g of Object.values(GLYPH_FOR)) if (!GLYPH_NAMES.includes(g)) throw new Error(`No drawing for ${g}`);

/** Draw one button for the current state, sending Stream Deck only what changed. */
function render(button, now = Date.now()) {
  const view = viewFor(button.kind, latest, button.settings, now, button.runtime);
  const shown = button.shown ?? {};
  const key = `${view.state}|${view.title}|${view.offline}`;
  if (key === shown.key) return;
  button.shown = { key };
  const { action } = button;
  if (action.isDial?.()) {
    action.setFeedback({ title: KINDS[button.kind].label, value: view.title.replace("\n", " ") });
    return;
  }
  if (!action.isKey()) return;
  if (view.offline !== shown.offline) {
    // Offline: a greyed picture. Back online: let the manifest's own pictures show again.
    action.setImage(view.offline ? dataUrl(keySvg(GLYPH_FOR[button.kind], "offline")) : undefined);
  }
  button.shown.offline = view.offline;
  action.setState(view.state);
  action.setTitle(view.title);
}

function renderAll() { for (const button of buttons.values()) render(button); }

const poller = new StatePoller(client, (state) => { latest = state; renderAll(); });
// The stream shows most changes at once. The poll stays at a second, because not everything Perch changes raises an event.
const events = new EventStream(client, () => poller.refreshNow());

/** One class per kind of button; they differ only in the id in the manifest and the kind. */
function makeAction(kindName) {
  return class extends SingletonAction {
    manifestId = KINDS[kindName].id;

    onWillAppear(ev) {
      buttons.set(ev.action.id, { action: ev.action, kind: kindName, settings: ev.payload.settings ?? {}, runtime: {}, shown: null });
      if (kindName === "audio") client.wantsAudio = true;
      poller.start();
      events.start();
      render(buttons.get(ev.action.id));
    }

    onWillDisappear(ev) {
      buttons.delete(ev.action.id);
      client.wantsAudio = [...buttons.values()].some((b) => b.kind === "audio");
      if (buttons.size === 0) { poller.stop(); events.stop(); }
    }

    onDidReceiveSettings(ev) {
      const button = buttons.get(ev.action.id);
      if (!button) return;
      button.settings = ev.payload.settings ?? {};
      button.runtime = { ...button.runtime, sceneName: null };
      button.shown = null;
      render(button);
    }

    // The settings panel has no token, so it asks the plugin for the list of workspaces.
    async onSendToPlugin(ev) {
      if (ev.payload?.event === "getDevices") {
        let devices = [];
        try { devices = await client.audioDevices(); } catch { /* not running: the panel keeps what is saved */ }
        await streamDeck.ui.sendToPropertyInspector({ event: "devices", devices });
        return;
      }
      if (ev.payload?.event !== "getWorkspaces") return;
      let workspaces = [];
      try { workspaces = await client.workspaces(); } catch { /* not running: the panel keeps what is saved */ }
      await streamDeck.ui.sendToPropertyInspector({ event: "workspaces", workspaces });
    }

    onKeyDown(ev) {
      return this.queue(ev, (settings, runtime) => commandFor(kindName, settings, latest, runtime));
    }

    onDialDown(ev) {
      return this.queue(ev, (settings) => pushFor(kindName, settings, latest));
    }

    onDialRotate(ev) {
      return this.queue(ev, (settings) => rotateFor(kindName, settings, latest, ev.payload.ticks));
    }

    // One press at a time per button, each worked out from what the one before it left: two quick dial clicks move two devices on.
    queue(ev, work) {
      const button = buttons.get(ev.action.id);
      const run = async () => {
        const request = work(button?.settings ?? ev.payload.settings ?? {}, button?.runtime);
        if (request) await this.send(ev.action, button, request);
      };
      if (!button) return run();
      button.tail = (button.tail ?? Promise.resolve()).then(run).catch((error) => streamDeck.logger.error(`${kindName}: ${error}`));
      return button.tail;
    }

    async send(action, button, request) {
      if (request.error) {
        streamDeck.logger.warn(`${kindName}: ${request.error}`);
        await action.showAlert();
        return;
      }
      try {
        const reply = await client.command(request.command, request.args, { legacy: kindName === "command" });
        if (reply.ok) {
          if (button) button.runtime = runtimeAfter(kindName, request, button.runtime, Date.now(), reply.state);
          // A reply's state has no device list: keep the last one until the poll brings the new one.
          if (reply.state) latest = latest?.audio ? { ...reply.state, audio: latest.audio } : reply.state;
          renderAll();
          await action.showOk?.();
        } else {
          streamDeck.logger.warn(`${request.command}: ${reply.error ?? "refused"}`);
          await action.showAlert();
        }
      } catch (error) {
        if (!(error instanceof PerchOffline)) streamDeck.logger.error(`${request.command}: ${error}`);
        await action.showAlert();
      }
      const refreshed = poller.refreshNow();
      if (kindName === "audio") await refreshed;
    }
  };
}

for (const kindName of Object.keys(KINDS)) streamDeck.actions.registerAction(new (makeAction(kindName))());

// The countdown on Keep Awake changes every second even when Perch's state is the same, so redraw once a second between polls.
setInterval(renderAll, 1000).unref?.();

// The newer settings behaviour needs Stream Deck 7.1; the older one works on every version the manifest allows.
streamDeck.settings.useLegacySettingsBehavior = true;
streamDeck.connect();
