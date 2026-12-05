import { baPhases, type BaPhase } from '../ba.ts';
import { segmentIds, type Orientations } from '../pose/PoseSource.ts';
import { jointAngles, type JointAngles } from '../pose/jointAngles.ts';
import { applyCalibration, clampUnit, conjugate, dot, neutralPose, rotate, sideSign, type Vec3 } from '../pose/poseMath.ts';
import type { PoseRecord } from '../pose/poseRecord.ts';
import { resolveReference } from './reference.ts';
import { createReplaySource } from '../pose/segmentTimeline.ts';
import { phaseAt, phaseIntervals, type PhaseEvent } from './trial.ts';

export const angleKeys = ['abduction', 'flexion', 'elbow', 'trunkTilt'] as const;
export type AngleKey = typeof angleKeys[number];
export const angleStyle = {
  abduction: { label: 'Shoulder abduction', color: '#2B8CBE' },
  flexion: { label: 'Shoulder flexion', color: '#009E73' },
  elbow: { label: 'Elbow flexion', color: '#7E57C2' },
  trunkTilt: { label: 'Trunk tilt', color: '#D95F02' },
} as const;

export type AnglePoint = { t: number; angles: JointAngles };
export function recordedAngles(record: PoseRecord): AnglePoint[] {
  const reference = resolveReference(record.calibration, record.side);
  return record.samples.map(({ t, q }) => ({
    t, angles: jointAngles(reference ? applyCalibration(q, reference.offsets) : q, record.side, reference?.heading),
  }));
}

export type ImuAssessment = {
  abductionPeak: number | null;
  abductionAlert: boolean | null;
  elbowRom: number | null;
  holdSd: number | null;
  transportVariation: number | null;
  trunkForwardPeak: number | null;
  trunkLateralPeak: number | null;
  shoulderElbowIC: number | null;
  score: number | null;
  validFraction: number;
  durations: Record<BaPhase, number>;
};

const mean = (values: number[]) => values.reduce((sum, x) => sum + x, 0) / values.length;
const sd = (values: number[]) => {
  const m = mean(values);
  return Math.sqrt(mean(values.map((x) => (x - m) ** 2)));
};
function limits(values: number[]) {
  let min = Infinity;
  let max = -Infinity;
  for (const value of values) { min = Math.min(min, value); max = Math.max(max, value); }
  return { min, max };
}
function corr(pairs: [number, number][]) {
  if (pairs.length < 2) return null;
  const x = pairs.map(([value]) => value);
  const y = pairs.map(([, value]) => value);
  const xMean = mean(x);
  const yMean = mean(y);
  const xDeviation = sd(x);
  const yDeviation = sd(y);
  const deviation = xDeviation * yDeviation;
  if (xDeviation < 1e-6 || yDeviation < 1e-6) return null;
  return clampUnit(mean(x.map((value, i) => (value - xMean) * (y[i] - yMean))) / deviation);
}

function limbVectors(pose: Orientations) {
  if (!pose.trunk || !pose.upperArm || !pose.forearm) return null;
  const torsoInverse = conjugate(pose.trunk);
  return {
    upper: rotate(torsoInverse, rotate(pose.upperArm, neutralPose.distal)),
    fore: rotate(torsoInverse, rotate(pose.forearm, neutralPose.distal)),
  };
}

export function assessImu(record: PoseRecord, events: readonly PhaseEvent[]): ImuAssessment {
  const points = recordedAngles(record);
  const intervals = phaseIntervals(events, record.samples.at(-1)?.t ?? 0);
  const durations = Object.fromEntries(baPhases.map((phase) => [phase, 0])) as ImuAssessment['durations'];
  for (const interval of intervals) durations[interval.phase] += interval.end - interval.start;
  const reference = resolveReference(record.calibration, record.side);
  const active = points.filter((point) => phaseAt(events, point.t) !== 'REST');
  const analysed = active.length ? active : points;
  const values = (key: keyof JointAngles, selected = analysed) =>
    selected.flatMap(({ angles }) => angles[key] === null ? [] : [angles[key]]);
  const elbow = values('elbow');
  const abduction = values('abduction');
  const forward = values('trunkForward');
  const lateral = values('trunkLateral');
  const peakMagnitude = (series: number[]) => {
    const { min, max } = limits(series);
    return series.length ? Math.max(Math.abs(min), Math.abs(max)) : null;
  };
  const abductionPeak = abduction.length ? Math.max(0, limits(abduction).max) : null;
  const elbowLimits = limits(elbow);
  const elbowRom = elbow.length >= 2 ? elbowLimits.max - elbowLimits.min : null;
  const trunkForwardPeak = peakMagnitude(forward);
  const trunkLateralPeak = peakMagnitude(lateral);
  const transfer = points.filter(({ t }) => phaseAt(events, t) === 'LIFT_TRANSFER');
  const hold = intervals.filter(({ phase }) => phase === 'LIFT_TRANSFER').at(-1);
  const holdAngles = hold ? values('elbow', transfer.filter(({ t }) => t >= Math.max(hold.start, hold.end - .5) && t <= hold.end)) : [];
  const holdSd = holdAngles.length >= 2 ? sd(holdAngles) : null;
  const paired = transfer.filter(({ angles }) => angles.elbow !== null && angles.trunkTilt !== null);
  const transportVariation = paired.length >= 2
    ? Math.hypot(sd(values('elbow', paired)), sd(values('trunkTilt', paired))) / Math.SQRT2 : null;

  const coordination: [number, number][] = [];
  let valid = 0;
  const start = analysed[0]?.t ?? 0;
  const source = createReplaySource(record.samples, record.side, .08);
  const coverage = analysed.reduce((count, point, index) => {
    if (index && point.t - analysed[index - 1].t > .05 && phaseAt(events, analysed[index - 1].t) === phaseAt(events, point.t)) {
      return count + Math.max(0, Math.round((point.t - analysed[index - 1].t) * 100) - 1);
    }
    return count;
  }, analysed.length);
  for (const { t, q } of record.samples) {
    if ((!active.length || phaseAt(events, t) !== 'REST') && segmentIds.every((id) => q[id])) valid++;
  }
  const last = analysed.at(-1)?.t ?? start;
  for (let i = 0; start + i / 50 <= last + 1e-8; i++) {
    const t = start + i / 50;
    if (active.length && phaseAt(events, t) === 'REST') continue;
    const { q } = source.getFrameAt(t);
    const vectors = limbVectors(reference ? applyCalibration(q, reference.offsets) : q);
    if (!vectors) continue;
    coordination.push([
      Math.acos(clampUnit(-vectors.upper[2])) * 180 / Math.PI,
      Math.acos(clampUnit(dot(vectors.upper, vectors.fore))) * 180 / Math.PI,
    ]);
  }
  const validFraction = coverage ? valid / coverage : 0;
  let score: number | null = null;
  // Transparent exploratory score. Thresholds are protocol settings and require validation on reference data.
  if (reference && validFraction >= .8 && abductionPeak !== null && trunkForwardPeak !== null &&
      trunkLateralPeak !== null && transportVariation !== null && holdSd !== null) {
    const grade = (value: number, acceptable: number, poor: number) =>
      1 - Math.max(0, Math.min(1, (value - acceptable) / (poor - acceptable)));
    score = Math.round(100 * (
      .30 * grade(abductionPeak, 27, 60) + .15 * grade(trunkForwardPeak, 10, 35) +
      .15 * grade(trunkLateralPeak, 10, 35) + .20 * grade(transportVariation, 2, 12) +
      .20 * grade(holdSd, 1, 8)
    ));
  }
  const shoulderElbowIC = corr(coordination);
  return {
    abductionPeak, abductionAlert: abductionPeak === null ? null : abductionPeak >= 36, elbowRom,
    holdSd, transportVariation, trunkForwardPeak, trunkLateralPeak, shoulderElbowIC, score, validFraction, durations,
  };
}

const finiteText = (value: number | null | undefined) => value == null ? '' : value.toFixed(8);
const bom = '\uFEFF';
export function exportFrameCsv(record: PoseRecord, events: readonly PhaseEvent[]) {
  const keys = ['abduction', 'flexion', 'elbow', 'trunkTilt', 'trunkForward', 'trunkLateral'] as const;
  const header = ['time_s', 'phase', ...segmentIds.flatMap((_, index) =>
    ['w', 'x', 'y', 'z'].map((axis) => 'q' + (index + 1) + '_' + axis)),
    'abduction_deg', 'flexion_deg', 'elbow_deg', 'trunk_tilt_deg', 'trunk_forward_deg', 'trunk_lateral_deg'];
  const angles = recordedAngles(record);
  return bom + [header.join(','), ...record.samples.map(({ t, q }, index) => [
    finiteText(t), phaseAt(events, t) ?? '',
    ...segmentIds.flatMap((id) => (q[id] ?? [null, null, null, null]).map(finiteText)),
    ...keys.map((key) => finiteText(angles[index].angles[key])),
  ].join(','))].join('\r\n') + '\r\n';
}

export function exportCommon9Csv(record: PoseRecord) {
  const reference = resolveReference(record.calibration, record.side);
  const source = createReplaySource(record.samples, record.side, .08);
  const start = record.samples[0]?.t ?? 0;
  const end = record.samples.at(-1)?.t ?? -Infinity;
  const header = 'upper_arm_x,upper_arm_y,upper_arm_z,forearm_x,forearm_y,forearm_z,elbow_rad,trunk_pitch_deg,trunk_roll_deg';
  const rows = [header];
  for (let index = 0; start + index / 50 <= end + 1e-8; index++) {
    const t = start + index / 50;
    const { q } = source.getFrameAt(t);
    const pose = reference ? applyCalibration(q, reference.offsets) : q;
    const vectors = limbVectors(pose);
    if (!vectors || !pose.trunk) {
      rows.push(',,,,,,,,');
      continue;
    }
    // ba_data.py uses side-specific lateral, forward, up. task_features.py roll is right-positive for either side.
    const reorder = ([f, l, u]: Vec3) => [l * sideSign(record.side), f, u];
    const up = rotate(pose.trunk, [0, 0, 1])[2];
    const front = rotate(pose.trunk, [1, 0, 0])[2];
    const right = rotate(pose.trunk, [0, -1, 0])[2];
    rows.push([
      ...reorder(vectors.upper), ...reorder(vectors.fore), Math.acos(clampUnit(dot(vectors.upper, vectors.fore))),
      Math.atan2(front, up) * 180 / Math.PI, Math.atan2(right, up) * 180 / Math.PI,
    ].map(finiteText).join(','));
  }
  return bom + rows.join('\r\n') + '\r\n';
}
