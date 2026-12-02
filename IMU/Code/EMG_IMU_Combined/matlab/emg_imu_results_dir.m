function folder=emg_imu_results_dir()
% Keep source in IMU/Code and data in IMU/results after a repository checkout.
module=fileparts(fileparts(mfilename('fullpath')));
code=fileparts(module);[imuRoot,name]=fileparts(code);
if strcmpi(name,'Code')
    folder=fullfile(imuRoot,'results','EMG_IMU_Combined');
else
    folder=fullfile(module,'results');
end
end
