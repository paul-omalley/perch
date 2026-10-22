// The settings panel for a button: draws the fields in window.PI_FIELDS and saves them as the button's settings.
let socket, uuid, settings = {};

function connectElgatoStreamDeckSocket(port, propertyInspectorUUID, registerEvent, info, actionInfo) {
  uuid = propertyInspectorUUID;
  settings = (JSON.parse(actionInfo).payload || {}).settings || {};
  socket = new WebSocket("ws://127.0.0.1:" + port);
  socket.onopen = () => socket.send(JSON.stringify({ event: registerEvent, uuid }));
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
    } else if (f.type === "textarea") { input = document.createElement("textarea"); }
    else { input = document.createElement("input"); input.type = f.type; }
    if (f.placeholder) input.placeholder = f.placeholder;
    input.value = settings[f.key] !== undefined ? settings[f.key] : (f.type === "select" ? f.options[0][0] : "");
    input.addEventListener("input", () => { settings[f.key] = f.type === "number" ? (input.value === "" ? "" : Number(input.value)) : input.value; refresh(); save(); });
    row.appendChild(input);
    host.appendChild(row);
  }
  refresh();
}

function refresh() {
  for (const f of window.PI_FIELDS) {
    const row = document.querySelector('[data-key="' + f.key + '"]');
    if (!f.showWhen) continue;
    const [key, value] = f.showWhen;
    const current = settings[key] !== undefined ? settings[key] : (window.PI_FIELDS.find((x) => x.key === key).options || [[""]])[0][0];
    row.classList.toggle("hidden", current !== value);
  }
}
