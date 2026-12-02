function result=test_wear_calibration(destination)
% SYNTHETIC only: verify acceptance, motion rejection and preview isolation.
rng(3210);result=struct('source','Synthetic tests, not wearable accuracy validation');
e=SensorMetrics();bias=[3 -2 1;-4 .5 -1;-5 1 -1];
frame=[repmat([0 0 1],3,1) bias];e.ingestIMU(0,reshape(frame',1,18),7);
[ok,msg]=e.beginCalibration('weargyro');assert(ok,msg);
for t=.01:.01:10.1
    x=frame;x(:,1:3)=x(:,1:3)+.018*sin(2*pi*t);
    x(:,4:6)=x(:,4:6)+.45*sin(2*pi*t);
    if t<.6,x(:,4:6)=x(:,4:6)+6;end % initial button movement is not the zero
    e.ingestIMU(t,reshape(x',1,18),7);
end
assert(all(e.Calibration.gyro_valid)&&~any(e.Calibration.accel_valid));
assert(max(abs(e.Calibration.gyro_bias_dps-bias),[],'all')<.02);
assert(strcmp(e.CalibrationDiagnostics.status,'captured'));
result.quiet_window_bias_error_dps=max(abs(e.Calibration.gyro_bias_dps-bias),[],'all');
result.no_false_six_face_calibration=true;

% Body reference remains gated, while preview is explicitly requested.
for t=10.11:.01:12.2,e.ingestIMU(t,reshape(frame',1,18),7);end
[ok,~]=e.captureReference('body',[1 1 1],'Left',true);assert(~ok);
[ok,~]=e.captureReference('wear_preview',[1 1 1],'Left',false);assert(~ok);
[ok,msg]=e.captureReference('wear_preview',[1 1 1],'Left',true);assert(ok,msg);
e.ingestIMU(12.21,reshape(frame',1,18),7);
assert(abs(e.PreviewAngles(1))<1e-5&&abs(e.PreviewAngles(2)-90)<1e-5);
e.event('Start B',12.21);e.event('Go',12.21);
for k=1:200
    x=frame;x(3,1:3)=[.5 .2 1.1]; % uncalibrated accel must not steer preview
    x(3,5)=bias(3,2)-30;e.ingestIMU(12.21+.01*k,reshape(x',1,18),7);
end
result.preview_known_60deg_error_deg=abs(e.PreviewAngles(1)-60);
assert(result.preview_known_60deg_error_deg<.2);
assert(isnan(e.ElbowDeg)&&~e.Calibration.body_alignment_valid);
e.event('Hold',14.21);
for t=14.22:.01:15.5,e.ingestIMU(t,reshape(frame',1,18),7);end
e.event('Return',15.5);e.event('End',15.5);
assert(isnan(e.LastTrial.elbow_rom_deg)&&isnan(e.LastTrial.hold_sd_deg));
p=e.PoseHistory;assert(all(p(:,18)==0)&&all(isnan(p(:,14))));
assert(any(isfinite(p(:,19))));result.preview_excluded_from_formal_trials=true;
for t=15.51:.01:32.3,e.ingestIMU(t,reshape(frame',1,18),7);end
assert(all(isnan(e.PreviewAngles)));result.preview_expires=true;

% Sustained changing motion must not be turned into gyro bias.
m=SensorMetrics();m.ingestIMU(0,reshape(frame',1,18),7);m.beginCalibration('weargyro');
for t=.01:.01:10.1
    x=frame;x(2,1)=.2*sin(2*pi*t);x(2,5)=bias(2,2)+4*sin(2*pi*t);
    m.ingestIMU(t,reshape(x',1,18),7);
end
assert(~any(m.Calibration.gyro_valid)&&contains(m.CalibrationMessage,'IMU 2'));
result.moving_sensor_identified_and_rejected=true;

% Missing frames reject the complete capture; no partial parameter commit.
m=SensorMetrics();m.ingestIMU(0,reshape(frame',1,18),7);m.beginCalibration('weargyro');
for k=1:1010
    mask=7;if k==500,mask=3;end
    m.ingestIMU(k/100,reshape(frame',1,18),mask);
end
assert(~any(m.Calibration.gyro_valid)&&contains(m.CalibrationMessage,'missing IMU data'));
result.missing_frames_rejected=true;
result.passed=true;
if nargin>0
    fid=fopen(destination,'w');clean=onCleanup(@()fclose(fid));fwrite(fid,jsonencode(result,'PrettyPrint',true),'char');
end
disp(result);fprintf('WEAR_CALIBRATION_SYNTHETIC_TESTS_PASSED\n');
end
