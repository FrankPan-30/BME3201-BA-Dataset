// Both UART streams originate from the ESP32 micros() counter. Arrival time is
// retained by the recorder but never used to synchronize EMG and IMU samples.
export type ClockStream = 'imu' | 'emg';
export type ClockPacket = { stream: ClockStream; index: number; rawUs: number; count?: number; spanUs?: number };
export type ClockStamp = { t: number; endT: number; deviceUs: number; segment: number; skipped: number; reset: boolean };
const wrap = 0x100000000;

export function createAcquisitionClock() {
  let originUs: number | undefined;
  let maximumUs = 0;
  let offsetUs = 0;
  let lastT = 0;
  let segment = 0;
  let restart = false;
  const previous: Partial<Record<ClockStream, { index: number; next: number; us: number }>> = {};
  return {
    restart() { if (originUs !== undefined) restart = true; },
    resetStream(stream: ClockStream) { delete previous[stream]; },
    push(packet: ClockPacket): ClockStamp | null {
      const count = packet.count ?? 1;
      const span = packet.spanUs ?? 0;
      if (!Number.isInteger(packet.rawUs) || packet.rawUs < 0 || packet.rawUs >= wrap ||
          !Number.isInteger(packet.index) || packet.index < 0 || packet.index >= wrap ||
          !Number.isInteger(count) || count < 1 || !Number.isFinite(span) || span < 0) return null;
      let us = packet.rawUs;
      if (originUs !== undefined) us += Math.round((maximumUs - us) / wrap) * wrap;
      const old = previous[packet.stream];
      const backwardIndex = old && ((packet.index - old.index) >>> 0) >= 0x80000000;
      const boot = old && backwardIndex && packet.index <= 300 && packet.rawUs < old.us % wrap && packet.rawUs < 10_000_000;
      let reset = false;
      if (originUs === undefined) {
        originUs = us;
        offsetUs = -us;
        maximumUs = us;
      } else if (restart || boot) {
        // Separate epochs. A monotonic display offset is not a measured reboot
        // duration; exports never match samples across different segments.
        segment++;
        us = packet.rawUs;
        offsetUs = (lastT + .01) * 1e6 - us;
        maximumUs = us;
        delete previous.imu; delete previous.emg;
        reset = true;
      }
      restart = false;
      const prior = previous[packet.stream];
      const skipped = prior ? (packet.index - prior.next) >>> 0 : 0;
      if (prior && (skipped >= 0x80000000 || us <= prior.us)) return null;
      previous[packet.stream] = { index: packet.index, next: (packet.index + count) >>> 0, us };
      maximumUs = Math.max(maximumUs, us + span);
      const t = (us + offsetUs) / 1e6;
      const endT = t + span / 1e6;
      lastT = Math.max(lastT, endT);
      return { t, endT, deviceUs: us, segment, skipped, reset };
    },
  };
}
