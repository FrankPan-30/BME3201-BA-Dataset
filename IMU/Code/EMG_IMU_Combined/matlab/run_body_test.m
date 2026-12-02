% Start in a fresh MATLAB process after updating classes.
folder=fileparts(mfilename('fullpath'));addpath(folder);
sensorApp=EMGIMUDashboard('COM3',true,'on','body');
sensorApp.Figure.Name='BME3201 | Live signals / Desk test / Body test';
sensorApp.setMode('T'); % IMU wear test only; electrodes remain disconnected from the body.
bodyStatusTimer=timer('ExecutionMode','fixedSpacing','Period',1,'BusyMode','drop', ...
    'TimerFcn',@(~,~)write_dashboard_status(sensorApp,fullfile(emg_imu_results_dir(),'body_live_status.json')));
start(bodyStatusTimer);
sensorApp.Figure.DeleteFcn=@(~,~)stopBodyLogger(bodyStatusTimer);
fprintf('BODY_TEST_VIEWER_READY / confirm actual mounting before reference\n');
function stopBodyLogger(logger)
if isvalid(logger),stop(logger);delete(logger);end
end
