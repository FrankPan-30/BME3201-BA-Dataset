import { test } from 'node:test';
import assert from 'node:assert/strict';
import { parseSerialLine } from '../src/imu/protocol.ts';
import { emgSamples, exportEmgCsv, exportAlignedCsv, readAcquisition, countsToUv, type Acquisition } from '../src/imu/acquisition.ts';
test('six-channel sample-major payload retains each channel and shared native sample times', () => {
  const line = 'E,1,8,10000,11000,T,63,2,1,2,3,4,5,6,-1,-2,-3,-4,-5,-6';
  const parsed = parseSerialLine(line);
  assert.equal(parsed.kind, 'emg'); if (parsed.kind !== 'emg') return;
  assert.deepEqual(parsed.packet.counts, [1, -1]);
  assert.deepEqual(parsed.packet.channelCounts, [[1,-1],[2,-2],[3,-3],[4,-4],[5,-5],[6,-6]]);
  const data: Acquisition = { schema:'emg-imu-acquisition/v1', clock:'ESP32 micros',
    origin:{event:'first-recorded-imu',deviceUs:10000,segment:0},
    timing:{emg:'linear interpolation between first/last DRDY timestamps',imu:'I2C polling-start timestamp',host:'diagnostic arrival time only'},
    emg:[{...parsed.packet,t:0,deviceUs:10000,segment:0,hostRxMs:1}], imu:[] };
  assert.ok(readAcquisition(data));
  assert.deepEqual(emgSamples(data.emg).map(s => [s.t,s.adcIndex,s.channelCounts]), [[0,8,[1,2,3,4,5,6]],[.001,9,[-1,-2,-3,-4,-5,-6]]]);
  const csv = exportEmgCsv(data).trim().split('\r\n')[1].split(',');
  assert.equal(+csv[12], countsToUv(6));
  assert.equal(exportAlignedCsv(data).trim().split('\r\n')[1].split(',').at(-1), String(countsToUv(6)));
  const corrupt = structuredClone(data); corrupt.emg[0].channelCounts![5].pop();
  assert.throws(() => readAcquisition(corrupt), /six-channel/);
  assert.equal(parseSerialLine(line + ',7').kind, 'invalid');
  assert.equal(parseSerialLine(line.replace(',6,-1,', ',8388608,-1,')).kind, 'invalid');
});
