import assert from "node:assert/strict";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { test } from "node:test";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const pkg = JSON.parse(readFileSync(join(root, "package.json"), "utf8"));

test("every command in the manifest has a source file", () => {
  for (const c of pkg.commands) assert.ok(existsSync(join(root, "src", `${c.name}.ts`)) || existsSync(join(root, "src", `${c.name}.tsx`)), c.name);
});

test("every source file is in the manifest", () => {
  const names = new Set(pkg.commands.map((c: { name: string }) => c.name));
  for (const f of readdirSync(join(root, "src")).filter((f: string) => /\.tsx?$/.test(f))) assert.ok(names.has(f.replace(/\.tsx?$/, "")), f);
});

test("the icon exists", () => assert.ok(existsSync(join(root, "assets", pkg.icon))));

test("command names are unique", () => {
  const names = pkg.commands.map((c: { name: string }) => c.name);
  assert.equal(new Set(names).size, names.length);
});
