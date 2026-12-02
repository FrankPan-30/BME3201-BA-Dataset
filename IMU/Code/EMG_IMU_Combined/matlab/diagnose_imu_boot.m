function file=diagnose_imu_boot(portName,file)
% Disconnect the dashboard first. Reboots existing firmware; bench use only.
if nargin<1,portName='COM3';end
if nargin<2
    folder=emg_imu_results_dir();if ~isfolder(folder),mkdir(folder);end
    file=fullfile(folder,['imu_boot_' char(datetime('now','Format','yyyyMMdd_HHmmss')) '.txt']);
end
port=serialport(portName,921600,'Timeout',1);cleanup=onCleanup(@()delete(port));
configureTerminator(port,'LF');flush(port);writeline(port,'R');
raw=uint8([]);clock=tic;
while toc(clock)<9
    n=port.NumBytesAvailable;
    if n>0,raw=[raw read(port,n,'uint8')];else,pause(.01);end
end
clear cleanup;
fid=fopen(file,'w');if fid<0,error('Cannot write diagnostic file');end
closeFile=onCleanup(@()fclose(fid));fwrite(fid,raw,'uint8');
lines=splitlines(string(char(raw)));disp(lines(startsWith(strtrim(lines),'#')));
fprintf('Boot log saved: %s\n',file);
end
