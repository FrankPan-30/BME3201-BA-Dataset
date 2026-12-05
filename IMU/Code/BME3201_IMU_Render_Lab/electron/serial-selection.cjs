// Electron supplies a Windows device_instance_id when checking a selected port.
// Keep authorization limited to devices explicitly selected during this session.
function createSerialSelection() {
  const ids = new Set();
  const key = (device) => {
    const instance = device?.deviceInstanceId ?? device?.device_instance_id;
    if (typeof instance === 'string' && instance) return 'instance:' + instance;
    return typeof device?.portId === 'string' && device.portId ? 'port:' + device.portId : null;
  };
  return {
    add(device) { const id = key(device); if (id) ids.add(id); },
    has(device) { const id = key(device); return id !== null && ids.has(id); },
  };
}
module.exports = { createSerialSelection };
