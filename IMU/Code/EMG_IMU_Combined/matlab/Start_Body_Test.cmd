@echo off
start "" /b "C:\Program Files\MATLAB\R2025b\bin\matlab.exe" -nosplash -nodesktop -logfile "%~dp0body_viewer.log" -r "run('%~dp0run_body_test.m')"
