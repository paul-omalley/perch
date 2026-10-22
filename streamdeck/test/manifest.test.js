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
