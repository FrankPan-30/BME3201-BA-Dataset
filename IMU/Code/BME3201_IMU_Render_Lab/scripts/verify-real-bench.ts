import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import { decodeTrial } from '../src/imu/trial.ts';
import { parsePoseRecord, createRecordedPose } from '../src/pose/poseRecord.ts';
import { alignEmg, emgSamples, countsToUv, clippedEmg } from '../src/imu/acquisition.ts';
import { correctReading, defaultIntrinsics, parseIntrinsics } from '../src/imu/intrinsics.ts';
import { segmentIds } from '../src/pose/PoseSource.ts';
import { jointAngles } from '../src/pose/jointAngles.ts';
import { applyCalibration } from '../src/pose/poseMath.ts';
import { resolveReference } from '../src/imu/reference.ts';

const file = process.argv[2];
if (!file) throw new Error('Pass a real desktop-exported trial JSON');
const raw = JSON.parse(await fs.readFile(file, 'utf8'));
const intrinsicsFile = process.argv[3];
const intrinsics = intrinsicsFile ? parseIntrinsics(JSON.parse(await fs.readFile(intrinsicsFile, 'utf8'))) : defaultIntrinsics;
const trial = decodeTrial(raw), old = parsePoseRecord(raw, raw.trialId);
assert.equal(raw.imuLab.origin, 'serial');
const data = trial.metadata.acquisition!;
assert.ok(data && data.imu.length > 1 && data.emg.length > 1);
assert.ok(createRecordedPose(old).source.getPoseAt(old.samples[0].t));
const emg = emgSamples(data.emg), pairs = alignEmg(data), matched = pairs.filter(p => p.imu);
const stats = (v: number[]) => {
  const mean = v.reduce((a, b) => a + b, 0) / v.length;
  return { mean, sd: Math.sqrt(v.reduce((s, x) => s + (x - mean) ** 2, 0) / v.length), min: Math.min(...v), max: Math.max(...v) };
};
const gaps = (rows: { segment: number }[], seq: (r: any) => number, step: (r: any) => number) => rows.slice(1).reduce((n, r, i) =>
  n + (r.segment === rows[i].segment ? Math.max(0, ((seq(r) - seq(rows[i])) >>> 0) - step(rows[i])) : 0), 0);
const reference = resolveReference(raw.calibration, raw.side)!;
const angles = old.samples.map(p => jointAngles(applyCalibration(p.q, reference.offsets), raw.side, reference.heading));
const report = {
  source: 'Real ESP32 USB joint bench recording exported from IMU Render Lab',
  file, duration_s: data.imu.at(-1)!.t - data.imu[0].t,
  poseFrames: old.samples.length, imuObservations: data.imu.length, emgSamples: emg.length, emgBlocks: data.emg.length,
  activeChannels: data.emg.every(b => b.mask === 63) ? 6 : 1,
  everyBlockContainsAllSixChannels: data.emg.every(b => b.mask === 63 && b.channelCounts?.length === 6 && b.channelCounts.every(ch => ch.length === b.counts.length)),
  rawAllZeroSensorFrames: data.imu.flatMap(p => Object.entries(p.readings).filter(([,r]) => r && [...r.accel,...r.gyro].every(v => v === 0)).map(([sensor]) => ({sensor,seq:p.seq,t:p.t}))),
  imuRate_Hz: (data.imu.length - 1) / (data.imu.at(-1)!.t - data.imu[0].t),
  emgRate_SPS: (emg.length - 1) / (emg.at(-1)!.t - emg[0].t),
  imuMissingSequenceSamples: gaps(data.imu, p => p.seq, () => 1),
  emgMissingAdcSamples: gaps(data.emg, p => p.adcIndex, p => p.counts.length),
  completeThreeImuObservations: data.imu.filter(p => p.mask === 7).length,
  clockSegments: [...new Set([...data.imu, ...data.emg].map(p => p.segment))],
  emgModes: [...new Set(emg.map(p => p.mode))], clippedEmgSamples: emg.filter(p => clippedEmg(p.counts)).length,
  emgAmplitude_uV: stats(emg.map(p => countsToUv(p.counts))),
  alignment: { matched: matched.length, unmatched: pairs.length - matched.length,
    maxAbsoluteAssociationOffset_ms: Math.max(...matched.map(p => Math.abs(p.dt!))) * 1000,
    crossSegmentMatches: matched.filter(p => p.imu!.segment !== p.sample.segment).length,
    note: 'Nearest observed IMU within 5.001 ms; association offset is not measured physical synchronization accuracy. Edge/gap samples remain unmatched.' },
  intrinsicsSource: intrinsicsFile ?? 'src/imu/sensor_calibration.json',
  sensorsUsingStoredIntrinsics: segmentIds.map((id, index) => {
    const corrected = data.imu.map(p => correctReading(p.readings[id]!, intrinsics, index));
    return { id, accelNorm_g: stats(corrected.map(p => Math.hypot(...p.accel))),
      accelMean_g: [0, 1, 2].map(k => stats(corrected.map(p => p.accel[k])).mean),
      gyroMean_dps: [0, 1, 2].map(k => stats(corrected.map(p => p.gyro[k])).mean) };
  }),
  angles: Object.fromEntries(Object.keys(angles[0]).map(key => [key, stats(angles.map(a => (a as any)[key]).filter(Number.isFinite))])),
  originalPoseParserCompatible: true,
  limitations: ['ADS internal test only; physiological EMG and electrode cable continuity have not been validated.',
    'Stationary tabletop test only; joint-angle accuracy requires controlled motion/known-angle verification.',
    'EMG timestamps use DRDY-endpoint interpolation; IMUs use sequential I2C polling-start timestamps.'],
};
console.log(JSON.stringify(report, null, 2));
await fs.writeFile(file.replace(/\.json$/, '_validation.json'), JSON.stringify(report, null, 2));
