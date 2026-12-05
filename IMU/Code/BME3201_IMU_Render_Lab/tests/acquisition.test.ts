import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createAcquisitionClock } from '../src/imu/acquisitionClock.ts';
import { parseSerialLine } from '../src/imu/protocol.ts';
import { alignEmg, emgSamples, exportAlignedCsv, exportEmgCsv } from '../src/imu/acquisition.ts';
import { Workstation } from '../src/imu/workstation.ts';
import { syntheticPacket } from '../src/imu/transport.ts';
import { defaultIntrinsics } from '../src/imu/intrinsics.ts';
import { decodeTrial, encodeTrial } from '../src/imu/trial.ts';
import { parsePoseRecord } from '../src/pose/poseRecord.ts';
import { identity } from '../src/pose/poseMath.ts';
const close=(a:number,b:number)=>assert.ok(Math.abs(a-b)<1e-8,a+' != '+b);
const emg=(index:number,us:number,count=10)=>['E',index/10,index,us>>>0,(us+(count-1)*500)>>>0,'T',1,count,...Array.from({length:count},(_,k)=>index+k)].join(',')+'\n';

test('EMG validates signed 24-bit payload, count, mode and wrapping DRDY span',()=>{
  const parsed=parseSerialLine(emg(0,0xffffff00));assert.equal(parsed.kind,'emg');
  if(parsed.kind==='emg'){assert.equal(parsed.packet.spanUs,4500);assert.equal(parsed.packet.counts.length,10)}
  for(const bad of [emg(0,0).replace(',T,',',X,'),emg(0,0).replace(',1,10,',',3,10,'),emg(0,0).replace(/,9\n$/,',8388608\n'),emg(0,0).replace('4500','0')])assert.equal(parseSerialLine(bad).kind,'invalid');
});
test('streams retain device offsets despite interleaved arrival and 32-bit wrap',()=>{
  const c=createAcquisitionClock();const wrap=0x100000000;
  close(c.push({stream:'imu',index:10,rawUs:wrap-4000})!.t,0);
  const earlier=c.push({stream:'emg',index:0,rawUs:wrap-4500,count:10,spanUs:4500})!;
  close(earlier.t,-.0005);close(earlier.endT,.004);
  const imu=c.push({stream:'imu',index:11,rawUs:6000})!;close(imu.t,.01);
  const next=c.push({stream:'emg',index:10,rawUs:500,count:10,spanUs:4500})!;
  close(next.t,.0045);assert.equal(next.deviceUs,wrap+500);assert.equal(next.segment,0);
  assert.equal(c.push({stream:'emg',index:10,rawUs:500,count:10,spanUs:4500}),null);
  const gap=c.push({stream:'emg',index:30,rawUs:10500,count:10,spanUs:4500})!;assert.equal(gap.skipped,10);
  c.restart();const boot=c.push({stream:'emg',index:0,rawUs:100000,count:10,spanUs:4500})!;
  assert.equal(boot.reset,true);assert.equal(boot.segment,1);
  const other=c.push({stream:'imu',index:0,rawUs:102000})!;assert.equal(other.segment,1);close(other.t-boot.t,.002);
});
test('combined recording keeps native-rate EMG, common zero, gaps and old pose compatibility',async()=>{
  const station=new Workstation();let sink:import('../src/imu/transport.ts').TransportSink;
  await station.connect({async connect(s){sink=s;s.state(true,'controlled serial')},async disconnect(){}});
  const feed=(x:string)=>sink.bytes(new TextEncoder().encode(x));
  const pose=[identity,identity,identity] as [typeof identity,typeof identity,typeof identity];
  const i=(seq:number,mask=7)=>syntheticPacket(seq,seq*10000,pose,pose,defaultIntrinsics,mask);
  feed(i(0));station.mode='seated-N';station.beginCapture('reference');
  for(let seq=1;seq<=301;seq++)feed(i(seq));assert.ok(station.reference);
  station.startRecording();
  for(let seq=302;seq<=401;seq++){
    const index=(seq-302)*20;feed(emg(index,seq*10000-5000));feed(emg(index+10,seq*10000));feed(i(seq,seq===330?5:7));
  }
  const trial=station.makeTrial('qa','synthetic interleaved serial; no physical accuracy claim');
  assert.equal(trial.record.samples.length,100);assert.equal(trial.acquisition!.imu.length,100);
  const samples=emgSamples(trial.acquisition!.emg);assert.equal(samples.length,2000);
  close(trial.record.samples[0].t,0);close(samples[0].t,-.005);close(samples[1].t-samples[0].t,.0005);
  const pairs=alignEmg(trial.acquisition!);assert.ok(pairs.some(x=>!x.imu));
  for(const row of pairs)if(row.imu){assert.equal(row.imu.segment,row.sample.segment);assert.ok(Math.abs(row.dt!)<=.005001)}
  assert.equal(exportEmgCsv(trial.acquisition!).trim().split('\r\n').length,2001);
  assert.equal(exportAlignedCsv(trial.acquisition!).trim().split('\r\n').length,2001);
  const {subject,notes,mode,events,origin,acquisition}=trial;
  const json=JSON.parse(encodeTrial(trial.record,{subject,notes,mode,events,origin,acquisition},'qa-trial'));
  assert.equal(parsePoseRecord(json,'qa-trial').samples.length,100);
  assert.equal(decodeTrial(json).metadata.acquisition!.emg.length,200);
  const last=station.recording!.samples.length;feed('# BME3201_EMG_IMU_V1\n');feed(i(0));
  assert.ok(station.recording!.interrupted);assert.equal(station.recording!.samples.length,last);assert.equal(station.reference,undefined);
  await station.disconnect();
});
test('nearest alignment never fills a gap or crosses a reboot segment',()=>{
  const base={schema:'emg-imu-acquisition/v1' as const,clock:'ESP32 micros' as const,
    origin:{event:'first-recorded-imu' as const,deviceUs:0,segment:0},
    timing:{emg:'linear interpolation between first/last DRDY timestamps' as const,imu:'I2C polling-start timestamp' as const,host:'diagnostic arrival time only' as const},
    emg:[{t:.01,deviceUs:10000,segment:1,hostRxMs:0,block:0,adcIndex:0,spanUs:0,mode:'T' as const,mask:1,counts:[0]}],
    imu:[{t:.01,deviceUs:10000,segment:0,hostRxMs:9999,seq:0,startUs:10000,mask:7,readings:{}}]};
  assert.equal(alignEmg(base)[0].imu,undefined);
});

test('ADS mode changes reset sample indexing without shifting the shared device clock',()=>{
 const c=createAcquisitionClock();c.push({stream:'imu',index:0,rawUs:1000000});
 c.push({stream:'emg',index:10000,rawUs:1000000,count:10,spanUs:4500});
 c.resetStream('emg');const next=c.push({stream:'emg',index:9,rawUs:2000000,count:10,spanUs:4500})!;
 close(next.t,1);assert.equal(next.segment,0);assert.equal(next.skipped,0);
 close(c.push({stream:'imu',index:100,rawUs:2002000})!.t,1.002);
});

test('simultaneous sequence and micros rollover is not a reboot',()=>{
 const c=createAcquisitionClock();c.push({stream:'imu',index:0xfffffffe,rawUs:0xfffffff0});
 const next=c.push({stream:'imu',index:0,rawUs:19984})!;
 assert.equal(next.reset,false);assert.equal(next.segment,0);assert.equal(next.skipped,1);close(next.t,.02);
});
