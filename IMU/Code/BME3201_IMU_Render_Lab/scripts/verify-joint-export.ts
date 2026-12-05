import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import { decodeTrial } from '../src/imu/trial.ts';
import { parsePoseRecord, createRecordedPose } from '../src/pose/poseRecord.ts';
import { alignEmg, emgSamples } from '../src/imu/acquisition.ts';

const file = process.argv[2];
if (!file) throw new Error('Pass an exported joint JSON file');
const raw = JSON.parse(await fs.readFile(file, 'utf8'));
const old = parsePoseRecord(raw, raw.trialId);
const current = decodeTrial(raw);
assert.equal(old.samples.length, current.record.samples.length);
const data = current.metadata.acquisition;
assert.ok(data);
const samples = emgSamples(data.emg), pairs = alignEmg(data), matched = pairs.filter((p) => p.imu);
const source = createRecordedPose(old).source;
assert.ok(source.getPoseAt(old.samples[0].t));
assert.ok(source.getPoseAt(old.samples.at(-1)!.t));
assert.ok(samples.length > 0 && matched.length > 0);
for (const pair of matched) {
  assert.equal(pair.sample.segment, pair.imu!.segment);
  assert.ok(Math.abs(pair.dt!) <= .005001);
}
const report = {
  source: raw.imuLab?.origin === 'virtual' ? 'Synthetic joint recording; not real hardware'
    : raw.imuLab?.origin === 'serial' ? 'Real USB joint recording exported through the desktop UI' : 'Imported joint recording; inspect source provenance',
  poseFrames: old.samples.length, emgSamples: samples.length, emgBlocks: data.emg.length, imuObservations: data.imu.length,
  poseStart_s: old.samples[0].t, emgStart_s: samples[0].t,
  poseEnd_s: old.samples.at(-1)!.t, emgEnd_s: samples.at(-1)!.t,
  matched: matched.length, unmatched: pairs.length - matched.length,
  maxAbsoluteAssociationOffset_ms: matched.reduce((v, p) => Math.max(v, Math.abs(p.dt!)), 0) * 1000,
  originalPoseParserCompatible: true, originalRecordedPoseCompatible: true,
};
console.log(JSON.stringify(report, null, 2));
const output = process.argv[3] ?? new URL('../verification/ui_export_validation.json', import.meta.url);
if (!process.argv[3]) await fs.mkdir(new URL('../verification/', import.meta.url), { recursive: true });
await fs.writeFile(output, JSON.stringify(report, null, 2));
