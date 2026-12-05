import { segmentIds, type SegmentId } from '../pose/PoseSource.ts';
import type { Vec3 } from '../pose/poseMath.ts';

export type ImuReading = { accel: Vec3; gyro: Vec3 };
export type ImuPacket = {
  seq: number;
  startUs: number;
  mask: number;
  readings: Partial<Record<SegmentId, ImuReading>>;
};
export type ImuStats = {
  configured: [boolean, boolean, boolean];
  failures: Vec3;
  retries: Vec3;
};
export type EmgMode = 'T' | 'N' | 'E';
export type EmgPacket = {
  block: number; adcIndex: number; firstUs: number; spanUs: number;
  mode: EmgMode; mask: number; counts: number[]; channelCounts?: number[][];
};
export type SerialLine =
  | { kind: 'imu'; packet: ImuPacket }
  | { kind: 'emg'; packet: EmgPacket }
  | { kind: 'stats'; stats: ImuStats }
  | { kind: 'comment'; text: string }
  | { kind: 'ignored' | 'invalid' };

const uint32 = (value: string) => /^\d{1,10}$/.test(value) && +value <= 0xffffffff;
const decimal = /^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:e[+-]?\d+)?$/i;

export function parseSerialLine(raw: string): SerialLine {
  const line = raw.trim();
  if (!line) return { kind: 'ignored' };
  if (line.startsWith('E,')) {
    const f = line.split(',');
    if (f.length < 9 || !f.slice(1, 5).every(uint32) || !/^[TNE]$/.test(f[5]) ||
        !['1', '63'].includes(f[6]) || !/^(?:[1-9]|10)$/.test(f[7])) return { kind: 'invalid' };
    const channels = f[6] === '63' ? 6 : 1, count = +f[7];
    if (f.length !== 8 + count * channels) return { kind: 'invalid' };
    const payload = f.slice(8).map(Number);
    if (!f.slice(8).every((x) => /^-?\d+$/.test(x)) || payload.some((x) => !Number.isInteger(x) || x < -0x800000 || x > 0x7fffff)) return { kind: 'invalid' };
    const channelCounts = Array.from({ length: channels }, (_, ch) => Array.from({ length: count }, (_, i) => payload[i * channels + ch]));
    const counts = channelCounts[0];
    const spanUs = (+f[4] - +f[3]) >>> 0;
    if (counts.length === 1 ? spanUs !== 0 : spanUs < 100 * (counts.length - 1) || spanUs > 2000 * (counts.length - 1)) return { kind: 'invalid' };
    return { kind: 'emg', packet: { block: +f[1], adcIndex: +f[2], firstUs: +f[3], spanUs, mode: f[5] as EmgMode, mask: +f[6], counts,
      ...(channels === 6 && { channelCounts }) } };
  }
  if (line.startsWith('#')) {
    const match = /^# IMU_STATS configured=([01]{3}) read_failures=(\d+,\d+,\d+) read_retries=(\d+,\d+,\d+)$/.exec(line);
    if (!match) return { kind: 'comment', text: line };
    const counters = [match[2], match[3]].map((field) => field.split(','));
    if (!counters.every((counter) => counter.every(uint32))) return { kind: 'invalid' };
    return { kind: 'stats', stats: {
      configured: [...match[1]].map((bit) => bit === '1') as ImuStats['configured'],
      failures: counters[0].map(Number) as Vec3,
      retries: counters[1].map(Number) as Vec3,
    } };
  }

  const fields = line.split(',');
  if (fields.length !== 22 || fields[0] !== 'I' || !uint32(fields[1]) ||
      !uint32(fields[2]) || !/^[0-7]$/.test(fields[3])) return { kind: 'invalid' };
  const mask = Number(fields[3]);
  const readings: ImuPacket['readings'] = {};
  const valid = segmentIds.every((id, index) => {
    const values = fields.slice(4 + 6 * index, 10 + 6 * index);
    if (!(mask & (1 << index))) return values.every((value) => /^nan$/i.test(value));
    if (!values.every((value) => decimal.test(value) && Number.isFinite(Number(value)))) return false;
    readings[id] = { accel: values.slice(0, 3).map(Number) as Vec3, gyro: values.slice(3).map(Number) as Vec3 };
    return true;
  });
  if (!valid) return { kind: 'invalid' };
  return { kind: 'imu', packet: { seq: +fields[1], startUs: +fields[2], mask, readings } };
}

export function createLineDecoder(consume: (line: string) => void, overflow: () => void) {
  const decoder = new TextDecoder();
  let pending = '';
  let discard = false;
  function feed(text: string) {
    const lines = text.split('\n');
    for (let index = 0; index < lines.length; index++) {
      if (!discard) {
        pending += lines[index];
        if (pending.length > 8192) {
          pending = '';
          discard = true;
          overflow();
        }
      }
      if (index < lines.length - 1) {
        if (!discard) consume(pending);
        pending = '';
        discard = false;
      }
    }
  }
  return {
    push: (chunk: Uint8Array) => feed(decoder.decode(chunk, { stream: true })),
    reset() {
      decoder.decode();
      pending = '';
      discard = false;
    },
  };
}

export type FrameClock = { t: number; skipped: number; reset: boolean };

export function createFrameClock() {
  let previous: Pick<ImuPacket, 'seq' | 'startUs'> | undefined;
  let previousWall = 0;
  let elapsedUs = 0;
  let restart = false;
  return {
    restart() { restart = true; },
    push(current: Pick<ImuPacket, 'seq' | 'startUs'>, wall = performance.now()): FrameClock | null {
      let skipped = 0;
      let reset = false;
      if (previous) {
        const sequenceDelta = (current.seq - previous.seq) >>> 0;
        const timeDelta = (current.startUs - previous.startUs) >>> 0;
        const freshBoot = current.seq <= 300 && current.startUs <= 10_000_000 &&
          (sequenceDelta >= 0x80000000 || timeDelta >= 0x80000000 || timeDelta > 20_000_000);
        reset = restart || freshBoot;
        if (reset) {
          elapsedUs += Math.max(10_000, Math.round((wall - previousWall) * 1000));
        } else {
          if (!sequenceDelta || sequenceDelta >= 0x80000000 || !timeDelta || timeDelta >= 0x80000000) return null;
          elapsedUs += timeDelta;
          skipped = sequenceDelta - 1;
        }
      }
      restart = false;
      previous = { seq: current.seq, startUs: current.startUs };
      previousWall = wall;
      return { t: elapsedUs / 1e6, skipped, reset };
    },
  };
}
