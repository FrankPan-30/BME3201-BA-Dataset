import fs from 'node:fs/promises';
import {parseSerialLine} from '../src/imu/protocol.ts';
import {createAcquisitionClock} from '../src/imu/acquisitionClock.ts';
const file=process.argv[2];if(!file)throw new Error('Usage: node scripts/check-serial.ts firmware.txt');
const clock=createAcquisitionClock();let imu=0,emg=0,samples=0,invalid=0,skippedImu=0,skippedEmg=0,resets=0;
let begin=Infinity,end=-Infinity,firstEmg=Infinity,lastEmg=-Infinity;
for(const line of (await fs.readFile(file,'utf8')).split(/\r?\n/)){
 const p=parseSerialLine(line);
 if(p.kind==='comment'){
  if(p.text.startsWith('# BME3201_EMG_IMU_V1')||p.text.startsWith('# Commands: R=reboot'))clock.restart();
  if(/^# MODE [TNE] READY/.test(p.text))clock.resetStream('emg');continue;
 }
 if(p.kind==='invalid'){invalid++;continue}
 if(p.kind==='imu'){
  const s=clock.push({stream:'imu',index:p.packet.seq,rawUs:p.packet.startUs});if(!s)continue;
  imu++;skippedImu+=s.skipped;resets+=+s.reset;begin=Math.min(begin,s.t);end=Math.max(end,s.t);
 }
 if(p.kind==='emg'){
  const s=clock.push({stream:'emg',index:p.packet.adcIndex,rawUs:p.packet.firstUs,count:p.packet.counts.length,spanUs:p.packet.spanUs});if(!s)continue;
  emg++;samples+=p.packet.counts.length;skippedEmg+=s.skipped;resets+=+s.reset;firstEmg=Math.min(firstEmg,s.t);lastEmg=Math.max(lastEmg,s.endT);
 }
}
console.log(JSON.stringify({source:'Previously recorded real bench serial; internal test, not human EMG',imuFrames:imu,emgBlocks:emg,emgSamples:samples,imuDeviceSpan_s:end-begin,emgDeviceSpan_s:lastEmg-firstEmg,skippedImu,skippedEmg,clockSegments:resets+1,malformedOrBootText:invalid,timestamps:'Shared ESP32 clock; host arrival time never used'},null,2));
