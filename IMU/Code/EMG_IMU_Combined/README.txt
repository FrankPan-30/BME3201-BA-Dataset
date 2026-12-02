BME3201 / EMG + IMU metrics prototype / updated 2026-12-02

Run matlab/Start_EMG_IMU.cmd (MATLAB R2025b + Signal Processing Toolbox).
Default port COM3, 921600 baud. Close other serial viewers first.
The English window has Live signals, Desk test and Body test tabs.
Advanced calibration is available through Live signals > Calibration....
Start_Fixture_Test.cmd starts in Desk test; Start_Body_Test.cmd starts in Body test.
See THREE_PAGE_TEST_GUIDE.txt for current procedures and validation criteria.
The viewer requests external CH1 input; firmware boots in internal test until E.
CH1 is acquired at nominal 2kSPS; CH2..6 are reserved, not zeros.
Three MPU6050 modules now run at100Hz, +/-2g and +/-500deg/s.
Use matching firmware and viewer; earlier 50Hz/460800 results are historical.

Implementation
SensorMetrics.m: causal EMG filtering/RMS, calibration, activation candidates,
normalized envelopes, relative quaternion orientation, joint geometry, ROM,
HOLD standard deviation, BB/TB and FCR/ECR CCI, AD/MD metrics and trial export.
MetricsPanel.m: guided calibration, reference validity and explicit manual cues.
EMGIMUDashboard.m: serial acquisition, raw display, metrics integration and export.
METRICS_GUIDE.txt explains actual use, assumptions and the remaining validation.

Current physical validation
All three IMUs are on the table; electrodes are not contacting a person.
Real 5s stationary gyro zero has been captured and saved to
results/sensor_calibration.json, loaded for the same module order at startup.
In the GitHub layout, data is in IMU/results/EMG_IMU_Combined; source is in
IMU/Code/EMG_IMU_Combined. emg_imu_results_dir.m supports both layouts.
All three accelerometer six-face fits were completed on 2026-11-30.
Saved gyro and acceleration parameters auto-load at startup. This fit check
is separate from independent angular accuracy verification. A fresh body
reference and confirmed mounting are required after wearing/repositioning.
Desk fixture angles are stored separately from participant/body angle columns.
The current Dec 2 hand-held desk test demonstrates response, not known-90deg accuracy.
The present floating electrode input is grossly noisy; clipping or excessive
amplitude blocks physiological calibration and derived EMG results.

Signal processing and limits
Two causal Butterworth sections: 2nd-order HP20Hz then 2nd-order LP450Hz.
RMS trailing window50ms, updates10ms, initialization warmup0.5s.
No optional50Hz notch currently enabled. Baseline20s, reference3s.
Onset/offset: baseline+3SD and+2SD, SD floor0.25uV,100ms continuous dwell.
Both candidate and confirmation timestamps are saved. Filtering/window latency
is retained, not falsely subtracted. UI cue and clock-mapping latency remain
unvalidated; timing values are provisional, not clinical millisecond accuracy.
Stages are manual tags, not an automatic reach/target-detection state machine.
No shoulder-compensation classifier or clinical label is fabricated.
A joint-reference timeout of60s is an engineering guard, not an accuracy guarantee.
IMU invalid frames/gaps or gyro overrange invalidate the body reference.
Only gyro+accelerometer attitude fusion is used; yaw drift remains a limitation.
Body reference requires calibrated accelerometers, verified axes and a specified
straight-forward reference posture; this is an engineering alignment method.
A clinician-approved alternative is needed when that pose cannot be achieved.
No wrist angle, force, torque or validated hand trajectory is supplied.

Hardware
ADS1298 SCLK12 DIN11 DOUT13 CS10 DRDY9 START8 RESET7.
3V3/PWDN/CLKSEL ->3V3; GND/AGND/DAISY_IN ->GND; camera ribbon disconnected.
CH1 electrode leads ->IN1P andIN1N; never ground IN1N. Other ADC channels off.
IMU1 SDA1 SCL2 AD0GND (0x68); IMU2 SDA1 SCL2 AD03V3 (0x69).
IMU3 SDA4 SCL5 AD0GND (0x68). Shared3V3 andGND.
Human input protection, bias electrode and PC isolation are not validated.
RLD/lead-off excitation remain off. This is a bench prototype, not a validated
human recording system. Battery use alone does not establish complete safety.

Exports
Raw emg.csv/imu.csv; pose_metrics.csv; emg_envelope.csv; calibration.json;
events.json; trials.json; metric_status.json; metadata.json; diagnostics.txt.
Unavailable measures are NaN, displayed as--. Quaternions are scalar first.
The MCU clock is shared, but IMU reads are sequential and internal clocks are
independent. Read/DRDY observation times are not exact analog sample instants.

Verification
results/metrics_synthetic_tests.json: explicitly synthetic known-motion tests.
results/metrics_hardware_validation.json: actual table hardware throughput and zero.
results/metrics_validation_session: actual raw and derived table measurements.
results/metrics_real_input_replay.json: real invalid-input rejection.
Historical retests are retained; none are claimed to be participant recordings.

Technical references
https://www.mathworks.com/help/signal/ref/butter.html
https://www.mathworks.com/help/matlab/ref/filter.html
https://www.ti.com/lit/ds/symlink/ads1298.pdf
