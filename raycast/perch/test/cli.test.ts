import assert from "node:assert/strict";
import { chmodSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { test } from "node:test";
import { callJson, callText, candidatePaths, errorFrom, findPerch, itemsOf, pick, PerchError } from "../src/lib/cli.ts";

const stub = join(dirname(fileURLToPath(import.meta.url)), "stub-perch.mjs");
chmodSync(stub, 0o755);

test("the preference comes first, with ~ expanded", () => {
  const c = candidatePaths("~/bin/perch", "darwin", "/Users/p");
  assert.equal(c[0], "/Users/p/bin/perch");
  assert.ok(c.includes("/Users/p/.local/bin/perch"));
  assert.ok(c.some((p) => p.endsWith("Perch.app/Contents/Resources/bin/perch")));
});

test("Windows looks for perch.exe in the install folder", () => {
  const c = candidatePaths(undefined, "win32", "C:\\Users\\p");
  assert.ok(c.every((p) => p.endsWith("perch.exe")));
});

test("findPerch takes the first that exists, else the bare name", () => {
  assert.equal(findPerch("/a", (p) => p === "/a", "darwin"), "/a");
  assert.equal(findPerch(undefined, () => false, "darwin"), "perch");
  assert.equal(findPerch(undefined, () => false, "win32"), "perch.exe");
});

test("a JSON list reads back as items", async () => {
  const data = await callJson(stub, ["workspace", "list"]);
  const items = itemsOf<{ id: string; name: string }>(data);
  assert.deepEqual(items.map((i) => i.name), ["WFH Setup"]);
  assert.equal(pick(itemsOf(await callJson(stub, ["device", "list"]))[0], "battery.percent"), 80);
});

test("a sentence comes back trimmed", async () => {
  assert.equal(await callText(stub, ["cursor-ring", "toggle"]), "Cursor ring is on");
});

test("exit 3 says Perch is not running", async () => {
  await assert.rejects(callText(stub, ["x", "y"], { env: { STUB_EXIT: "3", STUB_MESSAGE: "no automation.json" } }), (e: PerchError) => e.code === 3 && /not running/.test(e.message));
});

test("an error object on stdout gives the message and hint", async () => {
  await assert.rejects(callJson(stub, ["x", "y"], { env: { STUB_EXIT: "12", STUB_MESSAGE: "2 workspaces match", STUB_HINT: "use the id" } }), (e: PerchError) => e.code === 12 && e.message === "2 workspaces match" && e.hint === "use the id");
});

test("a missing tool is explained", async () => {
  await assert.rejects(callText("/nonexistent/perch", ["state"]), (e: PerchError) => e.code === 3 && /not found/.test(e.message));
});

test("errorFrom falls back to the exit-code sentence", () => {
  assert.match(errorFrom({ code: 13, stdout: "", stderr: "" }).message, /confirmation/);
});
