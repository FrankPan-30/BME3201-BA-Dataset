function destination=run_tests(destination)
% Software/synthetic checks only; no serial connection or hardware movement.
if nargin<1,destination=tempname;end
folder=fileparts(mfilename('fullpath'));addpath(folder);addpath(fullfile(folder,'tests'));
if ~isfolder(destination),mkdir(destination);end
summary=struct('source','Software and synthetic verification only; not wearable accuracy validation');
summary.sensor_metrics=test_sensor_metrics(fullfile(destination,'sensor_metrics.json'));
summary.wear=test_wear_calibration(fullfile(destination,'wear.json'));
calibration=fullfile(emg_imu_results_dir(),'sensor_calibration.json');
if isfile(calibration)
    summary.fixture=test_fixture_mode(calibration);
    summary.body=test_body_reference(calibration,fullfile(destination,'synthetic_body_export'));
else
    summary.fixture_and_body='Skipped: save a completed three-IMU calibration first.';
end
app=EMGIMUDashboard('COM3',false,'off','fixture');cleanup=onCleanup(@()delete(app));
tabs=findall(app.Figure,'Type','uitab');assert(numel(tabs)==3);
assert(all(ismember({'Live signals','Desk test','Body test'},{tabs.Title})));
app.selectTest('body');state=app.getStatus();assert(strcmp(state.TestKind,'body')&&~state.Metrics.body_alignment_valid);
app.selectTest('fixture');state=app.getStatus();assert(strcmp(state.TestKind,'fixture'));
summary.three_page_ui=true;
fid=fopen(fullfile(destination,'software_verification.json'),'w');fwrite(fid,jsonencode(summary,'PrettyPrint',true),'char');fclose(fid);
fprintf('SOFTWARE_VERIFICATION_PASSED / %s\n',destination);
end
