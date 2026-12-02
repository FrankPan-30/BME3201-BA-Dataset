% Keep this handle in the base workspace for serial and render callbacks.
folder=fileparts(mfilename('fullpath'));
addpath(folder);
if exist('sensorApp','var')&&isa(sensorApp,'EMGIMUDashboard')&&isvalid(sensorApp)
    delete(sensorApp);
end
sensorApp=EMGIMUDashboard('COM3',true,'on');
calibrationPath=fullfile(emg_imu_results_dir(),'sensor_calibration.json');
if isfile(calibrationPath)
    try,sensorApp.Metrics.loadCalibration(calibrationPath);catch err,warning('%s',err.message);end
end

% User requested the electrode input. No human interface has been validated.
sensorApp.setMode('E');
