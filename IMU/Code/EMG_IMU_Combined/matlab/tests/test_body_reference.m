function result=test_body_reference(calibrationPath,exportFolder)
% SYNTHETIC signals only. Does not establish wearable hardware accuracy.
e=SensorMetrics();e.loadCalibration(calibrationPath);c=e.Calibration;
a=[0 1 0;0 0 1;0 0 1];bias=c.gyro_bias_dps;
frame=[a./c.accel_scale+c.accel_offset_g bias];
for t=0:.01:2.1,e.ingestIMU(t,reshape(frame',1,18),7);end
[ok,msg]=e.beginCalibration('body_reference',[5 2 2],'Left');assert(ok,msg);
assert(e.getStatus().calibration_pending);
% Future supported-pose data, including bounded cyclic chest motion.
for t=2.11:.01:4.3
    x=frame;x(1,6)=bias(1,3)+.8*sin(2*pi*.6*t);
    e.ingestIMU(t,reshape(x',1,18),7);
end
s=e.getStatus();assert(~s.calibration_pending&&strcmp(s.reference_kind,'body'));
assert(s.body_alignment_valid&&s.reference_remaining_s>59);
assert(abs(s.elbow_deg)<.1&&abs(s.elevation_deg-90)<.1);
for k=1:200
    theta=90*k/200;R=SensorMetrics.qMatrix(SensorMetrics.rotationVector([0 theta*pi/180 0]));
    a(3,:)=(R'*[0;0;1])';x=[a./c.accel_scale+c.accel_offset_g bias];x(3,5)=bias(3,2)+45;
    e.ingestIMU(4.3+.01*k,reshape(x',1,18),7);
end
result=struct('source','SYNTHETIC three-page/body-reference tests; not a hardware accuracy result');
result.body_90deg_error_deg=abs(e.ElbowDeg-90);assert(result.body_90deg_error_deg<1);
assert(all(isnan(e.FixtureAngles))&&any(e.PoseHistory(:,18)==1));
e.export(exportFolder,[4.3 6.3],true);
p=readtable(fullfile(exportFolder,'pose_metrics.csv'));
assert(all(p.time_s>=4.3)&all(p.time_s<=6.3));assert(all(isnan(p.fixture_elbow_deg)));
assert(~isfile(fullfile(exportFolder,'emg_envelope.csv'))&&~isfile(fullfile(exportFolder,'trials.json')));
result.scoped_imu_export=true;
e.cancelPoseReference('Switched to desk');s=e.getStatus();
assert(~s.body_alignment_valid&&strcmp(s.reference_kind,'none')&&all(isnan(e.FixtureAngles))&&isnan(e.ElbowDeg));
assert(all(s.accelerometer_calibrated)&&all(s.gyro_calibrated));
result.mode_switch_preserves_intrinsic_calibration=true;
[ok,msg]=e.beginCalibration('body_reference',[5 2 2],'Left');assert(ok,msg);
e.cancelPoseReference('Disconnected');
for t=6.31:.01:8.5,e.ingestIMU(t,reshape(frame',1,18),7);end
s=e.getStatus();assert(~s.calibration_pending&&strcmp(s.reference_kind,'none'));
result.pending_reference_cancelled_on_disconnect=true;
% A rejected reference must remain unaccepted; do not weaken intrinsic gates.
[ok,msg]=e.beginCalibration('body_reference',[5 2 2],'Left');assert(ok,msg);
for t=8.51:.01:23.6
    x=frame;x(3,4)=bias(3,1)+20;
    e.ingestIMU(t,reshape(x',1,18),7);
end
s=e.getStatus();assert(~s.calibration_pending&&strcmp(s.reference_kind,'none'));
assert(strcmp(s.calibration_diagnostics.status,'rejected'));
assert(contains(s.calibration_message,'IMU 3'));
result.excess_motion_rejected_with_reason=true;result.passed=true;
disp(result);fprintf('BODY_REFERENCE_TESTS_PASSED\n');
end
