% Start a fresh MATLAB session for updated class definitions.
folder=fileparts(mfilename('fullpath'));addpath(folder);
sensorApp=EMGIMUDashboard('COM3',true,'on','body');
sensorApp.Figure.Name='BME3201 | Live signals / Desk test / Body test';
sensorApp.configureMounting([5 2 2],'Left'); % inspected current mounting; verify when reattaching
saved=fullfile(emg_imu_results_dir(),'sensor_calibration.json');
if ~isfile(saved),saved=fullfile(emg_imu_results_dir(),'wear_reused_table_calibration.json');end
if isfile(saved),sensorApp.Metrics.loadCalibration(saved);end
sensorApp.setMode('T'); % IMU preview; retain ADS internal test without human electrodes
