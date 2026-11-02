#!/usr/bin/env node
// A stand-in for the perch tool, so the extension's code can be tested without a running Perch.
const args = process.argv.slice(2);
const json = args.includes("--json");
const rest = args.filter((a) => a !== "--json");
const key = rest.slice(0, 2).join(" ");
if (process.env.STUB_EXIT) {
  const code = Number(process.env.STUB_EXIT);
  if (json) process.stdout.write(JSON.stringify({ code: "x", message: process.env.STUB_MESSAGE ?? "", hint: process.env.STUB_HINT ?? "" }));
  else process.stderr.write((process.env.STUB_MESSAGE ?? "") + "\n");
  process.exit(code);
}
if (key === "workspace list") {
  process.stdout.write(JSON.stringify({ items: [{ id: "w1", name: "WFH Setup", itemCount: 4 }] }));
} else if (key === "device list") {
  process.stdout.write(JSON.stringify({ items: [{ id: "istPro", name: "IST Pro", battery: { percent: 80 } }] }));
} else if (rest[1] === "toggle") {
  process.stdout.write("Cursor ring is on\n");
} else {
  process.stdout.write("echo " + rest.join(" ") + "\n");
}
