> 2026-12-05: firmware now acquires six ADS channels at 1 kSPS/channel. Use `../BME3201_IMU_Render_Lab/Start_Render_Lab.cmd`; the MATLAB CH1 dashboard below is legacy and has not been adapted to the V2 six-channel stream. RLD remains disabled; bench only.

# ADS1298 + three-IMU acquisition prototype

Current code snapshot: 2026-12-02. English MATLAB dashboard with **Live signals**, **Desk test** and **Body test** pages. The original single/three-IMU project elsewhere under IMU/Code remains as historical work.

## Run

Requires MATLAB R2025b and Signal Processing Toolbox. Windows launchers assume MATLAB at C:/Program Files/MATLAB/R2025b; edit this installation path if needed. Default serial port is COM3 at 921600 baud. Close other serial viewers before connecting.

- Start with [matlab/Start_Fixture_Test.cmd](matlab/Start_Fixture_Test.cmd) for the desk test. ADS stays in internal-test mode.
- [matlab/Start_Body_Test.cmd](matlab/Start_Body_Test.cmd) opens the wearable IMU page. Confirm the actual mounting before reference capture; this launcher also keeps ADS in internal-test mode.
- [matlab/Start_EMG_IMU.cmd](matlab/Start_EMG_IMU.cmd) opens Live signals and requests external CH1 bench input. This does not authorize human electrode use.
- Every launcher contains the same three pages. Save results before switching between Desk and Body; switching invalidates the reference and starts a separate test interval. Viewing Live signals leaves the current test context intact.

The firmware sketch is [firmware/EMG_IMU_Combined/EMG_IMU_Combined.ino](firmware/EMG_IMU_Combined/EMG_IMU_Combined.ino), with IMUConcurrent.h in the same sketch directory. ESP32-S3 / Arduino ESP32 core. Acquisition rates: ADS CH1 nominal 2 kSPS, IMUs 100 Hz. IMUs use +/-2 g and +/-500 deg/s. CH2-6 are reserved and display no fabricated data.

## Repository data layout

Source: IMU/Code/EMG_IMU_Combined. Completed sensor parameters: IMU/results/EMG_IMU_Combined/sensor_calibration.json. emg_imu_results_dir.m resolves this repository layout and the original local module/results layout. Saved test folders are created under the same results directory.

The included calibration belongs to the three physical modules, in their original order. Do not reuse it for replacement hardware or another unit. All three gyro and six-face fits are complete; no old body reference is restored. A new mounting confirmation and reference are required after wearing, repositioning, mode changes, restart, stream loss or expiry.

This update intentionally includes source, instructions, necessary calibration and a compact completion record. Large raw sessions, images, temporary diagnostics, generated test output and MATLAB logs are excluded.

## Operation

Use [THREE_PAGE_TEST_GUIDE.txt](THREE_PAGE_TEST_GUIDE.txt) for the current detailed Chinese procedure. The short desk procedure is: fix boards 1/2; place all boards flat with +Z/LED up and +X aligned; Set reference; slowly move board 3 +X from horizontal to vertical and back. Initial elbow is about 0 deg, arm elevation about 90 deg, lateral plane about 0 deg. Use a rigid measured angle to validate accuracy. Reference capture itself does not establish accuracy. The engineering reference expires after 60 s.

In Body test, Mounting confirms IMU 1 sternum, IMU 2 upper arm, IMU 3 forearm, the side and signed axes. Default +Z/-X/-X is only the previous mounting candidate. The reference pose is upright trunk with the tested arm supported straight forward horizontally. The program waits for new steady data for up to 15 s, permits bounded breathing motion and reports failed gates. Body estimates are engineering outputs with independent wearable accuracy still pending.

## Wiring

| Module | ESP32-S3 connection |
|---|---|
| IMU 1 | SDA GPIO1, SCL GPIO2, AD0 GND; address 0x68 |
| IMU 2 | SDA GPIO1, SCL GPIO2, AD0 3V3; address 0x69 |
| IMU 3 | SDA GPIO4, SCL GPIO5, AD0 GND; address 0x68 |
| All IMUs | 3V3 and common GND |
| ADS1298 SPI | SCLK12, DIN11, DOUT13, CS10, DRDY9, START8, RESET7 |

Keep the camera ribbon disconnected for this pin allocation. Input protection, bias/reference electrode circuitry and PC isolation have not been validated for human EMG; electrodes remain disconnected from a person. RLD and lead-off excitation are off. Firmware boots in T internal test; N input short measures electronics noise; E reads external CH1 for bench work. R reboots the existing firmware.

## Verification and current limitations

Run from MATLAB: add this matlab directory to the path, then run_tests. Results go to a temporary directory by default. Checks cover known synthetic motion, EMG processing and invalid-signal rejection, separate fixture/body angle columns, reference expiry/cancellation and three-page UI construction. They do not establish human angular or physiological accuracy.

The Dec 2 hand-held desk test produced clear motion response; its physical 90 deg target was approximate and was not an independent accuracy validation. At the end, IMU 2 gyro saturation correctly cleared the reference. Later IMU 1 was absent from a boot, then recovered following a software restart without agent wiring changes. All three modules returned correct IDs and 480 post-reboot frames were valid; no particular faulty wire was identified. Firmware still initializes each IMU once at boot and does not automatically recover an initially absent module.

Only acceleration and gyro attitude fusion is implemented; heading drift remains. No validated wrist angle, force, torque or hand trajectory is supplied. EMG timing, UI cues and clock mapping still require validation. The full six-channel human EMG system is not yet implemented or validated.
