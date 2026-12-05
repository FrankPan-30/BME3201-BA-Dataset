import snapshot from './sensor_calibration.json' with { type: 'json' };
import { object } from '../pose/poseRecord.ts';
import type { Vec3 } from '../pose/poseMath.ts';
import type { ImuReading } from './protocol.ts';

type Matrix = [Vec3, Vec3, Vec3];
type Validity = [boolean, boolean, boolean];
export type Intrinsics = {
  version: 1;
  gyro_bias_dps: Matrix;
  accel_offset_g: Matrix;
  accel_scale: Matrix;
  gyro_valid: Validity;
  accel_valid: Validity;
  saved_at?: string;
};

export function parseIntrinsics(value: unknown): Intrinsics {
  const input = object(value);
  if (input.version !== 1) throw new Error('Expected version 1 of sensor_calibration.json');
  function matrix(key: string, positive = false): Matrix {
    const rows = input[key];
    if (!Array.isArray(rows) || rows.length !== 3 ||
        !rows.every((row) => Array.isArray(row) && row.length === 3 &&
          row.every((cell) => Number.isFinite(cell) && (!positive || cell > 0)))) {
      throw new Error('Expected three finite XYZ rows in ' + key);
    }
    return rows.map((row) => [...row]) as Matrix;
  }
  function flags(key: string): Validity {
    const values = input[key];
    if (!Array.isArray(values) || values.length !== 3 || !values.every((value) => typeof value === 'boolean')) {
      throw new Error('Expected three boolean flags in ' + key);
    }
    return [...values] as Validity;
  }
  return {
    version: 1,
    gyro_bias_dps: matrix('gyro_bias_dps'),
    accel_offset_g: matrix('accel_offset_g'),
    accel_scale: matrix('accel_scale', true),
    gyro_valid: flags('gyro_valid'),
    accel_valid: flags('accel_valid'),
    saved_at: typeof input.saved_at === 'string' ? input.saved_at : undefined,
  };
}

export const defaultIntrinsics = parseIntrinsics(snapshot);
export function correctReading(raw: ImuReading, intrinsics: Intrinsics, index: number): ImuReading {
  return {
    accel: intrinsics.accel_valid[index] ? raw.accel.map((value, axis) =>
      (value - intrinsics.accel_offset_g[index][axis]) * intrinsics.accel_scale[index][axis]) as Vec3 : raw.accel,
    gyro: intrinsics.gyro_valid[index] ? raw.gyro.map((value, axis) =>
      value - intrinsics.gyro_bias_dps[index][axis]) as Vec3 : raw.gyro,
  };
}
