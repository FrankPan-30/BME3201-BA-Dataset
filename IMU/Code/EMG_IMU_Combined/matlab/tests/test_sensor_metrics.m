function result=test_sensor_metrics(destination)
% SYNTHETIC algorithm tests, never participant or hardware measurement data.
rng(3201);result=struct('source','Synthetic algorithm verification only');
testRoot=tempdir;folder=tempname(testRoot);mkdir(folder);
clean=onCleanup(@()removeTestFolder(folder,testRoot));
for axis=[1 2 3]
    v=zeros(1,3);v(axis)=pi;
    q=SensorMetrics.rotationVector(v);R=SensorMetrics.qMatrix(q);
    assert(norm(SensorMetrics.qMatrix(SensorMetrics.matrixQ(R))-R,'fro')<1e-10);
end

% Stationary calibration must recover known bias, not absorb motion.
e=SensorMetrics();bias=[3 -2 1;-4 .5 -1;-5 1 -1];
x=[repmat([0 0 1],3,1) bias];e.ingestIMU(0,reshape(x',1,18),7);
[ok,~]=e.beginCalibration('gyro');assert(ok);
for t=.01:.01:5.1,e.ingestIMU(t,reshape(x',1,18),7);end
assert(all(e.Calibration.gyro_valid));assert(max(abs(e.Calibration.gyro_bias_dps-bias),[],'all')<1e-10);
result.gyro_bias_recovery=true;

% Six faces with known offset and scale must recover calibration parameters.
a=SensorMetrics();offset=[.05 -.03 .02];scale=[1.1 .9 1.05];clock=0;
ideal=[1 0 0;-1 0 0;0 1 0;0 -1 0;0 0 1;0 0 -1];
for face=1:6
    frame=repmat([0 0 1 0 0 0],3,1);frame(1,1:3)=ideal(face,:)./scale+offset;
    clock=clock+.01;a.ingestIMU(clock,reshape(frame',1,18),7);
    [ok,~]=a.beginCalibration('face',1,face);assert(ok);
    for k=1:205,clock=clock+.01;a.ingestIMU(clock,reshape(frame',1,18),7);end
end
assert(a.Calibration.accel_valid(1));
assert(max(abs(a.Calibration.accel_offset_g(1,:)-offset))<1e-10);
assert(max(abs(a.Calibration.accel_scale(1,:)-scale))<1e-10);
result.six_face_recovery=true;

% Known neutral geometry and common yaw: rotating the whole assembly must
% not be misreported as shoulder lateral movement or elbow flexion.
e=calibrated(folder);neutral=repmat([0 0 1 0 0 0],3,1);
for t=0:.01:2.1,e.ingestIMU(t,reshape(neutral',1,18),7);end
[ok,msg]=e.captureReference('body',[1 1 1],'Right',true);assert(ok,msg);
for k=1:200
    frame=neutral;frame(:,6)=45;e.ingestIMU(2.1+.01*k,reshape(frame',1,18),7);
end
assert(abs(e.ElbowDeg)<.01&&abs(e.LateralDeg)<.01);
result.common_yaw_rejected_from_relative_angles=true;

% Known 60-degree elbow movement with correct gravity projection.
e=calibrated(folder);
for t=0:.01:2.1,e.ingestIMU(t,reshape(neutral',1,18),7);end
[ok,msg]=e.captureReference('body',[1 1 1],'Right',true);assert(ok,msg);
e.ingestIMU(2.11,reshape(neutral',1,18),7);e.event('Start B',2.11);e.event('Go',2.11);
for k=1:200
    theta=60*k/200;R=SensorMetrics.qMatrix(SensorMetrics.rotationVector([0 -theta*pi/180 0]));
    frame=neutral;frame(3,1:3)=(R'*[0;0;1])';frame(3,5)=-30;
    e.ingestIMU(2.11+.01*k,reshape(frame',1,18),7);
end
result.elbow_60deg_error_deg=abs(e.ElbowDeg-60);assert(result.elbow_60deg_error_deg<1);
e.event('Hold',4.11);frame(3,5)=0;
for k=1:210,e.ingestIMU(4.11+.01*k,reshape(frame',1,18),7);end
e.event('Return',6.21);e.event('End',6.21);
assert(abs(e.LastTrial.elbow_rom_deg-60)<1&&e.LastTrial.hold_sd_deg<1);
result.known_rom_deg=e.LastTrial.elbow_rom_deg;result.known_hold_sd_deg=e.LastTrial.hold_sd_deg;
e.ingestIMU(6.22,reshape(neutral',1,18),3);
assert(isnan(e.ElbowDeg)&&~e.Calibration.body_alignment_valid);
result.invalid_frame_invalidates_body_reference=true;

% Bench reference must never silently enable anatomical output.
e=calibrated(folder);for t=0:.01:2.1,e.ingestIMU(t,reshape(neutral',1,18),7);end
[ok,~]=e.captureReference('bench');assert(ok);
e.ingestIMU(2.11,reshape(neutral',1,18),7);assert(isnan(e.ElbowDeg)&&isfinite(e.BenchRelativeDeg));
result.bench_gate=true;

% Envelope, normalization and timing from controlled noisy carrier bursts.
e=SensorMetrics();clock=feed(e,0,2,[0 NaN NaN NaN NaN NaN],1);
[ok,~]=e.beginCalibration('baseline',1);assert(ok);
clock=feed(e,clock,20.1,[0 NaN NaN NaN NaN NaN],1);
assert(isfinite(e.Calibration.baseline_mean_uV(1)));
[ok,~]=e.beginCalibration('reference',1);assert(ok);
clock=feed(e,clock,3.1,[100 NaN NaN NaN NaN NaN],1);
assert(isfinite(e.Calibration.reference_uV(1)));
clock=feed(e,clock,3,[0 NaN NaN NaN NaN NaN],1);
e.event('Start A',clock);e.event('Go',clock);
clock=feed(e,clock,1,[0 NaN NaN NaN NaN NaN],1);
clock=feed(e,clock,2,[100 NaN NaN NaN NaN NaN],1);
e.event('Relax',clock);
clock=feed(e,clock,1,[100 NaN NaN NaN NaN NaN],1);
clock=feed(e,clock,2,[0 NaN NaN NaN NaN NaN],1);e.event('End',clock);
r=e.LastTrial;assert(abs(r.onset_ms-1000)<300&&abs(r.release_ms-1000)<300);
result.synthetic_onset_ms=r.onset_ms;result.synthetic_release_ms=r.release_ms;
d=e.Events(contains({e.Events.kind},'CH1_'));
assert(all([d.confirmation_s]-[d.candidate_s]>=.099));
result.causal_confirmation_recorded=true;

% Known 2:1 normalized carrier levels; CCI is the mean pointwise minimum,
% and remains available independently of unavailable joint angles.
e=calibrated(folder);c=e.Calibration;c.baseline_mean_uV(1:2)=0;c.baseline_sd_uV(1:2)=.1;c.reference_uV(1:2)=100;
writeCal(c,fullfile(folder,'pair.json'));e.loadCalibration(fullfile(folder,'pair.json'));
clock=feed(e,0,2,[40*sqrt(2) 20*sqrt(2) NaN NaN NaN NaN],.01);
e.event('Start B',clock);e.event('Go',clock);
clock=feed(e,clock,1,[40*sqrt(2) 20*sqrt(2) NaN NaN NaN NaN],.01);e.event('Hold',clock);
clock=feed(e,clock,2,[40*sqrt(2) 20*sqrt(2) NaN NaN NaN NaN],.01);e.event('Return',clock);
e.event('End',clock);assert(abs(e.LastTrial.bb_tb_cci-.2)<.015);
assert(isnan(e.LastTrial.hold_sd_deg)&&isnan(e.LastTrial.elbow_rom_deg));
result.cci_for_known_pair=e.LastTrial.bb_tb_cci;
counts=nan(20,6);counts(:,1)=8388607;e.ingestEMG(clock+(1:20)'/2000,counts,'E');
assert(isnan(e.Normalized(1))&&strcmp(e.EMGState{1},'Clipping / invalid'));
counts(:,1)=10;e.ingestEMG(clock+.02+(1:20)'/2000,counts,'T');
assert(all(isnan(e.Normalized)));result.clipping_and_internal_test_rejected=true;
e=SensorMetrics();feed(e,0,2,[50000 NaN NaN NaN NaN NaN],1);
assert(~isfinite(e.Envelope(1)));result.excessive_unclipped_input_rejected=true;

% Export/load round trip must not restore an old anatomical reference.
e=calibrated(folder);e.saveCalibration(fullfile(folder,'roundtrip.json'));
e.loadCalibration(fullfile(folder,'roundtrip.json'));assert(~e.Calibration.body_alignment_valid);
result.calibration_roundtrip=true;result.passed=true;
if nargin>0,writeCal(result,destination);end
disp(result);fprintf('SENSOR_METRICS_SYNTHETIC_TESTS_PASSED\n');
end
function e=calibrated(folder)
e=SensorMetrics();c=e.Calibration;c.gyro_valid(:)=true;c.accel_valid(:)=true;
writeCal(c,fullfile(folder,'known_test_calibration.json'));e.loadCalibration(fullfile(folder,'known_test_calibration.json'));
end
function writeCal(c,path)
fid=fopen(path,'w');clean=onCleanup(@()fclose(fid));fwrite(fid,jsonencode(c,'PrettyPrint',true),'char');
end
function finish=feed(engine,start,duration,amplitude,noise)
n=round(duration*2000);scale=2.4e6/(6*2^23);
for k=1:10:n
    count=min(10,n-k+1);t=start+(k:k+count-1)'/2000;
    signal=sin(2*pi*100*t).*amplitude+noise*randn(count,6);
    engine.ingestEMG(t,round(signal/scale),'E');
end
finish=start+n/2000;
end
function removeTestFolder(folder,root)
% Verify the final absolute target before recursive cleanup on Windows.
target=char(java.io.File(folder).getCanonicalPath());
parent=char(java.io.File(root).getCanonicalPath());
assert(startsWith(lower(target),lower([parent filesep]))&&~strcmpi(target,parent));
if isfolder(target),rmdir(target,'s');end
end
