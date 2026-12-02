@echo off
start "" /b "C:\Program Files\MATLAB\R2025b\bin\matlab.exe" -nosplash -nodesktop -logfile "%~dp0wear_preview.log" -r "run('%~dp0run_wear_preview.m')"
