import fs from 'node:fs/promises';
import { parseSerialLine } from '../src/imu/protocol.ts';
import { createAcquisitionClock } from '../src/imu/acquisitionClock.ts';
import { alignEmg, emgSamples, countsToUv, clippedEmg, type Acquisition } from '../src/imu/acquisition.ts';
const folder = process.argv[2] ?? 'verification';
const inputFile = process.argv[3];
const outputFile = process.argv[4] ?? 'six_channel_20261205_report.json';
const clock = createAcquisitionClock();
const data: Acquisition = { schema:'emg-imu-acquisition/v1',clock:'ESP32 micros',origin:{event:'first-recorded-imu',deviceUs:0,segment:0},
 timing:{emg:'linear interpolation between first/last DRDY timestamps',imu:'I2C polling-start timestamp',host:'diagnostic arrival time only'},emg:[],imu:[] };
let invalid=0, imuSkipped=0, emgSkipped=0, diagnostics, deviceStats:string[]=[];
{
 const text=inputFile ? await fs.readFile(`${folder}/${inputFile}`,'utf8')
  : (await Promise.all(['T','N','E'].map(mode => fs.readFile(`${folder}/six_channel_20261205_${mode}.txt`,'utf8')))).join('');
 for (const line of text.split('\n').slice(0,-1)) {
  const p=parseSerialLine(line);
  if(p.kind==='comment') { if(/^# MODE [TNE] READY/.test(p.text)) clock.resetStream('emg');if(p.text.startsWith('# STATS'))deviceStats.push(p.text);continue; }
  if(p.kind==='stats') {diagnostics=p.stats;continue;}
  if(p.kind==='invalid') {if(/^[IE],/.test(line))invalid++;continue;}
  if(p.kind==='imu') {const c=clock.push({stream:'imu',index:p.packet.seq,rawUs:p.packet.startUs});if(c){imuSkipped+=c.skipped;data.imu.push({...p.packet,t:c.t,deviceUs:c.deviceUs,segment:c.segment,hostRxMs:0});}}
  if(p.kind==='emg') {const b=p.packet,c=clock.push({stream:'emg',index:b.adcIndex,rawUs:b.firstUs,count:b.counts.length,spanUs:b.spanUs});if(c){emgSkipped+=c.skipped;data.emg.push({block:b.block,adcIndex:b.adcIndex,spanUs:b.spanUs,mode:b.mode,mask:b.mask,counts:b.counts,channelCounts:b.channelCounts,t:c.t,deviceUs:c.deviceUs,segment:c.segment,hostRxMs:0});}}
 }
}
const stat=(v:number[])=>{const mean=v.reduce((a,b)=>a+b,0)/v.length;return {mean,sd:Math.sqrt(v.reduce((s,x)=>s+(x-mean)**2,0)/v.length),min:Math.min(...v),max:Math.max(...v)};};
const all=emgSamples(data.emg), pairs=alignEmg(data), matched=pairs.filter(p=>p.imu);
const windows: (typeof all)[] = [];
for (const sample of all) {
 const previous=windows.at(-1)?.at(-1);
 if(!previous || previous.mode!==sample.mode || previous.segment!==sample.segment || sample.t-previous.t>.02) windows.push([]);
 windows.at(-1)!.push(sample);
}
const report={source:'Real ESP32-S3 / ADS1298 six-channel bench capture; electrodes on desk, not on a person',
 modes:windows.filter(rows=>rows.at(-1)!.t-rows[0].t>.5).map(window=>{const first=window[0].t,mode=window[0].mode;const rows=window.filter(p=>p.t>=first+.5);
 return {mode,start_s:rows[0].t,end_s:rows.at(-1)!.t,framesPerChannel:rows.length,rate_SPS:(rows.length-1)/(rows.at(-1)!.t-rows[0].t),
  channels:Array.from({length:6},(_,ch)=>{const counts=rows.map(p=>p.channelCounts![ch]),uv=counts.map(countsToUv);return {channel:ch+1,uV:stat(uv),clippedSamples:counts.filter(clippedEmg).length};})};}),
 imu:{frames:data.imu.length,rate_Hz:(data.imu.length-1)/(data.imu.at(-1)!.t-data.imu[0].t),completeThreeSensorFrames:data.imu.filter(p=>p.mask===7).length,missingSequenceSamples:imuSkipped,diagnostics,
  allZeroMotionReadings:data.imu.flatMap(p=>Object.entries(p.readings).filter(([,r])=>r&&[...r.accel,...r.gyro].every(v=>v===0)).map(([sensor])=>({sensor,seq:p.seq,t:p.t})))},
 invalidLines:invalid,missingAdcSamples:emgSkipped,clockSegments:[...new Set(all.map(p=>p.segment))],deviceStats,
 alignment:{matched:matched.length,unmatched:pairs.length-matched.length,maxAssociationOffset_ms:Math.max(...matched.map(p=>Math.abs(p.dt!)))*1000,crossSegmentMatches:matched.filter(p=>p.sample.segment!==p.imu!.segment).length},
 limits:['Internal test and input short exercise ADC paths, not electrode cable continuity.','External electrodes on a desk are floating: noise, drift or clipping is not physiological EMG or proof of a wiring fault.','RLD and lead-off disabled; no human electrical safety or electrode contact test.','Native six-channel rate 1000 SPS nominal, IMU 100 Hz; alignment uses MCU micros, DRDY endpoint interpolation and I2C polling-start timestamps, not PC arrival time.','Nearest IMU association tolerance 5.001 ms is not physical synchronization accuracy.']};
await fs.writeFile(`${folder}/${outputFile}`,JSON.stringify(report,null,2));
console.log(JSON.stringify(report,null,2));
