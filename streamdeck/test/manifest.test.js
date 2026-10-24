import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';

test('state-driven buttons disable Stream Deck automatic state changes', () => {
  const manifest = JSON.parse(fs.readFileSync(new URL('../com.paulomalley.perch.sdPlugin/manifest.json', import.meta.url)));
  const toggles = manifest.Actions.filter(action => action.States.length > 1);
  assert.ok(toggles.length > 0);
  for (const action of toggles) {
    assert.equal(action.DisableAutomaticStates, true, action.UUID);
  }
});

const manifest = JSON.parse(fs.readFileSync(new URL('../com.paulomalley.perch.sdPlugin/manifest.json', import.meta.url)));
const pluginDir = new URL('../com.paulomalley.perch.sdPlugin/', import.meta.url);

test('the manifest has one action for every kind of button, with its pictures and settings panel on disk', async () => {
  const { KINDS } = await import('../com.paulomalley.perch.sdPlugin/bin/core.js');
  assert.equal(manifest.Version, '1.1.0.0');
  assert.deepEqual(manifest.Actions.map(a => a.UUID).sort(), Object.values(KINDS).map(k => k.id).sort());
  assert.equal(new Set(manifest.Actions.map(a => a.UUID)).size, manifest.Actions.length);
  for (const action of manifest.Actions) {
    assert.ok(fs.existsSync(new URL(`${action.Icon}.svg`, pluginDir)), `${action.UUID} list icon`);
    for (const state of action.States) assert.ok(fs.existsSync(new URL(`${state.Image}.svg`, pluginDir)), `${action.UUID} ${state.Image}`);
    if (action.PropertyInspectorPath) assert.ok(fs.existsSync(new URL(action.PropertyInspectorPath, pluginDir)), action.PropertyInspectorPath);
  }
});

test('the new buttons are in the manifest with the right states and names', () => {
  const byId = Object.fromEntries(manifest.Actions.map(a => [a.UUID, a]));
  for (const id of ['cursorwrap', 'autohidecursor', 'spotlight', 'alwaysontop', 'breaktimer']) assert.equal(byId[`com.paulomalley.perch.${id}`].States.length, 2, id);
  for (const id of ['zoom', 'draw', 'mousejump', 'workspace']) assert.equal(byId[`com.paulomalley.perch.${id}`].States.length, 1, id);
  assert.equal(byId['com.paulomalley.perch.spotlight'].Name, 'Find my pointer');
  assert.equal(byId['com.paulomalley.perch.workspace'].PropertyInspectorPath, 'ui/workspace.html');
});

test('the plugin and package versions agree with the manifest', () => {
  for (const file of ['../package.json', '../com.paulomalley.perch.sdPlugin/package.json']) {
    assert.equal(JSON.parse(fs.readFileSync(new URL(file, import.meta.url))).version, '1.1.0', file);
  }
});
