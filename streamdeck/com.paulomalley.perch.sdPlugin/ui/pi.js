// The settings panel for a button: draws the fields in window.PI_FIELDS and saves them as the button's settings.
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
