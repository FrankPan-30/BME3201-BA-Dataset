folder=fileparts(mfilename('fullpath'));addpath(folder);
sensorApp=EMGIMUDashboard('COM3',true,'on','fixture'); % simple view, saved calibration loaded
sensorApp.Figure.Name='BME3201 | Live signals / Desk test / Body test';
% Desk axes are fixed +X; body mounting is separately confirmed in its page.
sensorApp.setMode('T');
fixtureStatusTimer=timer('ExecutionMode','fixedSpacing','Period',1,'BusyMode','drop', ...
    'TimerFcn',@(~,~)write_dashboard_status(sensorApp,fullfile(emg_imu_results_dir(),'fixture_live_status.json')));
start(fixtureStatusTimer);
sensorApp.Figure.DeleteFcn=@(~,~)stopFixtureLogger(fixtureStatusTimer);
fprintf('FIXTURE_VIEWER_READY / saved calibration auto-loaded / no participant\n');
function stopFixtureLogger(logger)
if isvalid(logger),stop(logger);delete(logger);end
end
