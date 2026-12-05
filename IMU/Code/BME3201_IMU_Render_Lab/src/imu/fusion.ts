import { segmentIds, type Orientations, type Quat, type SegmentId } from '../pose/PoseSource.ts';
import {
  add, axisAngle, clampUnit, conjugate, dot, identity, multiply, normalizeQuat, rotate, scale, type Vec3,
} from '../pose/poseMath.ts';
import type { PoseRow } from '../pose/poseRecord.ts';
import { correctReading, type Intrinsics } from './intrinsics.ts';
import type { ImuPacket, ImuReading } from './protocol.ts';

export const gravity: Vec3 = [0, 0, 1];
export const cross = (a: Vec3, b: Vec3): Vec3 =>
  [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
export function unit(vector: Vec3): Vec3 | null {
  const length = Math.hypot(...vector);
  return length > 1e-8 ? scale(vector, 1 / length) : null;
}
export const clipped = (raw: ImuReading) => raw.gyro.some((value) => Math.abs(value) >= 490);

function fromGravity(measured: Vec3): Quat {
  const cosine = clampUnit(dot(measured, gravity));
  if (cosine > 1 - 1e-8) return identity;
  if (cosine < -1 + 1e-8) return [0, 1, 0, 0];
  return normalizeQuat([1 + cosine, ...cross(measured, gravity)]) ?? identity;
}

export function createFusion() {
  let states: Partial<Record<SegmentId, { t: number; q: Quat }>> = {};
  return {
    reset() { states = {}; },
    align(q: Orientations, t: number) {
      for (const id of segmentIds) if (q[id]) states[id] = { t, q: q[id] };
    },
    push(packet: ImuPacket, t: number, intrinsics: Intrinsics): PoseRow {
      const q: Orientations = {};
      segmentIds.forEach((id, index) => {
        const raw = packet.readings[id];
        if (!raw || clipped(raw)) return;
        const { accel, gyro } = correctReading(raw, intrinsics, index);
        const measured = Math.abs(Math.hypot(...accel) - 1) < .15 ? unit(accel) : null;
        const old = states[id];
        if (!old && !measured) return;

        let next = old ? old.q : fromGravity(measured!);
        if (old) {
          const dt = t - old.t;
          if (dt <= 0) return;
          let speed = scale(gyro, Math.PI / 180);
          if (measured) {
            const predicted = rotate(conjugate(old.q), gravity);
            speed = add(speed, scale(cross(measured, predicted), 1.5));
          }
          // Current angular velocity cannot account for motion through a missing interval.
          const length = Math.hypot(...speed);
          if (length > 1e-9) next = multiply(old.q, axisAngle(scale(speed, 1 / length), length * Math.min(dt, .02)));
        }
        q[id] = normalizeQuat(next) ?? identity;
        states[id] = { t, q: q[id] };
      });
      return { t, q };
    },
  };
}
