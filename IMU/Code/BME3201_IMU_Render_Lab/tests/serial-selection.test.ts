import { createRequire } from 'node:module';
import { test } from 'node:test';
import assert from 'node:assert/strict';
const { createSerialSelection } = createRequire(import.meta.url)('../electron/serial-selection.cjs');

test('Windows permission device must match the explicitly selected hardware instance', () => {
  const selected = createSerialSelection();
  selected.add({ portId: 'session-port-1', deviceInstanceId: 'USB\\VID_TEST\\ONE' });
  assert.equal(selected.has({ device_instance_id: 'USB\\VID_TEST\\ONE', name: 'USB Serial' }), true);
  assert.equal(selected.has({ device_instance_id: 'USB\\VID_TEST\\TWO', name: 'USB Serial' }), false);
  assert.equal(selected.has({ name: 'USB Serial' }), false);
  assert.equal(selected.has({}), false);
  assert.equal(createSerialSelection().has({ device_instance_id: 'USB\\VID_TEST\\ONE' }), false);
});

test('port ID fallback never grants another or unidentified port', () => {
  const selected = createSerialSelection();
  selected.add({ portId: 'port-1' });
  assert.equal(selected.has({ portId: 'port-1' }), true);
  assert.equal(selected.has({ portId: 'port-2' }), false);
  assert.equal(selected.has({ portId: '' }), false);
});
