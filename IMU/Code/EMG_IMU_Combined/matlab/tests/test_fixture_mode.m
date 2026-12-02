function result=test_fixture_mode(calibrationPath)
% SYNTHETIC motion through real saved calibration, not a hardware accuracy claim.
e=SensorMetrics();e.loadCalibration(calibrationPath);c=e.Calibration;
gravity=repmat([0 0 1],3,1);bias=c.gyro_bias_dps;
frame=[gravity./c.accel_scale+c.accel_offset_g bias];
for t=0:.01:2.1,e.ingestIMU(t,reshape(frame',1,18),7);end
[ok,msg]=e.captureReference('fixture',[1 1 1],'Left',true);assert(ok,msg);
e.ingestIMU(2.11,reshape(frame',1,18),7);
assert(max(abs(e.FixtureAngles-[0 90 0]))<.01);
e.event('Start B',2.11);e.event('Go',2.11);
for k=1:200
    theta=90*k/200;
    R=SensorMetrics.qMatrix(SensorMetrics.rotationVector([0 -theta*pi/180 0]));
    a=gravity;a(3,:)=(R'*[0;0;1])';
    x=[a./c.accel_scale+c.accel_offset_g bias];x(3,5)=bias(3,2)-45;
    e.ingestIMU(2.11+.01*k,reshape(x',1,18),7);
end
result=struct('source','Synthetic fixture motion using real saved calibration');
result.fixture_90deg_error_deg=abs(e.FixtureAngles(1)-90);assert(result.fixture_90deg_error_deg<1);
e.event('Hold',4.11);x(3,5)=bias(3,2);
for t=4.12:.01:5.3,e.ingestIMU(t,reshape(x',1,18),7);end
e.event('Return',5.3);e.event('End',5.3);
assert(isnan(e.LastTrial.elbow_rom_deg)&&isnan(e.LastTrial.hold_sd_deg));
p=e.PoseHistory;assert(size(p,2)==24&&all(p(:,18)==0)&&all(isnan(p(:,14))));
assert(any(isfinite(p(:,22))));result.fixture_excluded_from_participant_metrics=true;
for t=5.31:.01:62.3,e.ingestIMU(t,reshape(x',1,18),7);end
assert(all(isnan(e.FixtureAngles)));result.expiry_works=true;
e=SensorMetrics();e.loadCalibration(calibrationPath);
for t=0:.01:2.1,e.ingestIMU(t,reshape(frame',1,18),7);end
[ok,msg]=e.captureReference('fixture',[1 1 1],'Left',true);assert(ok,msg);
e.ingestIMU(2.11,reshape(frame',1,18),3);assert(all(isnan(e.FixtureAngles)));
result.missing_frame_invalidates_fixture=true;
app=EMGIMUDashboard('COM3',false,'off');s=app.getStatus();
assert(all(s.Metrics.accelerometer_calibrated)&&all(s.Metrics.gyro_calibrated));
assert(~isempty(s.StartupCalibrationFile)&&isempty(s.StartupCalibrationError));delete(app);
result.direct_dashboard_constructor_loads_saved_calibration=true;result.passed=true;
disp(result);fprintf('FIXTURE_MODE_TESTS_PASSED\n');
end
