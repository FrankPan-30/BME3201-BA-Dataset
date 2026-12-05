# BME3201 IMU Render Lab

独立的三 IMU 上肢姿态工作站。Electron 42 和浏览器使用同一套采集、融合、回放、评分与导出代码。运行时只需本目录和自身的 npm 依赖。试次保存到当前应用或浏览器站点的 IndexedDB。

## 运行

需要 Node.js 24。首次从源码安装后运行以下命令。

```powershell
npm ci
npm test
npm run build
npm run desktop
```

浏览器开发模式使用 `npm run dev`。也可以用静态服务器部署 `dist/`。Chrome 或 Edge 可在 HTTPS 或 localhost 上使用 Web Serial。Electron 在设备选择框中打开选定的 COM 口。两端都使用 921600 baud。每个入口的 IndexedDB 各自保存，可用 JSON 转移试次。

## 采集

1. 选择 **Connect → ESP32 · USB serial**，打开 ESP32 的 COM 口。**Virtual hardware** 可用合成序列、原始固件文本流或带 `seq,startUs,mask,ax1…gz3` 列的 CSV 调试。
2. 内置校准参数来自仓库 2026-11-30 的实测文件。不同传感器或安装顺序应导入各自的参数。**Gyro zero** 使用 5 秒连续静止窗口更新陀螺偏置。**Save JSON** 保存当前内参。
3. 选择参考姿势并保持静止，按 **Set reference**。**Seated L** 的参考肘角为 90°，**Seated N** 为 0°。**Forward reach** 需要三颗 IMU 各自的安装前向轴，对应 MATLAB 的前伸姿势。参考满 60 秒时显示提示，继续接收帧。采集中断后若肢段发生运动，宜在下一次录制前重新参考。
4. 按 **Record trial**。按 `1` 至 `4` 标记 REST、REACH、LIFT_TRANSFER、RETURN，按 `M` 插入事件。**Stop and save** 将原始融合四元数和阶段事件写入存档。实时渲染按需更新，录制处理每一条被接收的 IMU 帧。序号缺失、段丢失与传感器饱和会保留为数据缺口。
5. 虚拟测试可用 **Drop upper arm** 检查上臂在 500 ms 后隐藏，其余段继续更新。已知角运动建议先用匹配的静止模式完成参考，再选 90° 或 30° 轨迹。

世界系为右手 Z-up、X-forward、Y-left。四元数按 `[w,x,y,z]` 排列并表示 sensor-to-world，偏置右乘，局部远端轴为 `[0,0,-1]`。`src/pose` 的核心类型、关节角计算及转换沿用 `Code/motion-lab/src/pose`。

## 回放与导出

- **Import data** 或拖放支持任意试次 ID 的 `motion-lab-imu/v1` JSON，以及 MATLAB 的 `pose_metrics.csv`。回放可暂停、拖动、跳阶段，支持 0.25×、0.5×、1×。MATLAB CSV 保留原时间基准，通过双臂段的 −90° Y 偏置恢复局部远端轴。有 `body_valid` 的人体参考行用于人体复盘。仅有夹具参考的文件标注为 MATLAB fixture。
- **IMU JSON** 兼容 Motion Lab 导入。现有总程序按所选试次 ID 校验，导出时填入目标 **JSON trial ID**。若要和总程序的试次时间线同步，输入数据本身也应采用该试次的零点。独立采集从首帧计时，MATLAB 导入保留原始时间。总程序的参考检查沿用 Seated L 的角度预期，导入其他参考模式后可能显示参考提示，文件内偏置仍会应用。
- **Frame CSV** 使用 UTF-8 BOM，包含原始融合四元数、阶段以及已应用参考偏置的角度。**common9 CSV** 每行 9 项，50 Hz。两个向量按活动侧外侧、前方、上方排列，肘角用 rad，躯干 pitch/roll 用 deg，roll 对左右侧均是右向定义。CSV 可通过 `numpy.loadtxt(path, delimiter=",", skiprows=1, encoding="utf-8-sig")` 读入相同列结构；如需保留空值，使用 `numpy.genfromtxt`。现有 `task_features.py` 的命令行入口读取 MAT 源数据，common9 对齐其数值特征接口。
- **Archive** 支持按受试者、试次 ID 和备注搜索。回放导入文件后可显式保存到本地存档。

两种独立 CSV 转换方式如下。

```powershell
npm run convert -- pose_metrics.csv trial.json --id MY-TRIAL --side right
```

```matlab
addpath('scripts')
export_motion_lab_json("pose_metrics.csv", "trial.json", "MY-TRIAL", "right");
```

## 后续接入 Motion Lab 时优先保持稳定的约定

以后修改时，优先保住 `src/pose` 的跨项目接口和 `motion-lab-imu/v1` 的数据含义。硬件、算法和界面可以在这两个边界之后迭代。以总程序的 `Code/motion-lab/src/pose` 和 `Code/motion-lab/IMU-INPUT.md` 为对照。

| 优先保持 | 具体约定 |
| --- | --- |
| **姿态类型和段名** | `PoseSource.ts` 的 `PoseSource`、`PoseFrame`、`PoseSample` 及其字段和返回类型保持兼容。段名固定为 `trunk`、`upperArm`、`forearm`，侧别为 `left` / `right`。状态保留 `ok`、`lost`、`missing`。单段缺失时由 `getFrameAt(t)` 返回其余段及各段状态，只有三段齐全才由 `getPoseAt(t)` 返回完整样本。 |
| **坐标、四元数和标定** | `poseMath.ts` 的世界系为右手 X 前、Y 左、Z 上。单位四元数为 `[w,x,y,z]`，方向为传感器到世界。标定沿用 `Calibration` 的 `offsets`、`heading`、`deskZ`。样本保存标定前的融合四元数，消费端对每段右乘偏置一次，即 `q_sensor × q_off`。骨段局部远端轴保持 `[0,0,-1]`。进入 Three.js 时统一用 `toThreeVector` 的 `[x,z,-y]` 和 `toThreeQuaternion` 的 `[x,z,-y,w]`。 |
| **关节角的含义** | 保留 `jointAngles.ts` 导出的 `JointAngles`，包括 `abduction`、`flexion`、`elbow`、`trunkForward`、`trunkLateral`、`trunkTilt`，单位均为度。肩外展按活动侧外向为正，肩屈曲按躯干前向为正，肘屈曲在上下臂伸直同向时为 0°。躯干前倾与侧倾在参考航向下分别以前、左为正，总倾角无方向。缺少所需肢段或投影无定义时，该项返回 `null`。需要新角度定义时，新增字段或版本，并保留旧字段的含义。 |
| **JSON 格式与时间锚点** | 保留 `schema`、`trialId`、`side`、`samples: [{t,q}]` 和可选的 `calibration.neutral` / `calibration.offsets`。缺段省略或写 `null`。每个样本的 `t` 为有限秒数且严格递增。接入总程序时，`trialId` 必须等于当前 BA 试次 ID，时间零点对齐该试次的 `Events.Start`，静息样本可为负。改试次 ID 只改变绑定，时间对齐由采集或导出适配层处理。 |

**可以在独立项目内改动**　界面、相机、渲染样式、串口与传感器驱动、姿态融合、缓冲策略、IndexedDB 和评分。设备接入层把不同硬件的输出转换为上述姿态契约，显示层通过 `PoseSource` 取数据。新增独立项目用途的试次说明、标定模式或事件可放在可选的 `imuLab` 元数据中，现有总程序只读取它认识的姿态字段。实时缓冲接入时，以 `PoseSource` 作为衔接点，按总程序的调用方验证插值、超时和恢复行为。

**合并前用同一份试次验收**　先运行 `npm test`，再用总程序原版 `parsePoseRecord` 导入导出文件，并通过 `createRecordedPose` 核对零点、左右侧、画面缺段和三个典型动作（肩外展、肩前屈、肘屈曲）。跨项目导出优先带完整的三段 `calibration.neutral` 与 `calibration.offsets`；现有总程序要有中立参考或可用的静息窗口才能建立标定，参考预期沿用 Seated L。若确实需要改变字段、单位、轴向或时间含义，应发布新 schema 版本或增加显式转换层，并用旧试次回归验证。

## 运动学指标

峰值外展使用运动段的最大正向外展，36° 触发提示。肘 ROM 为最大值减最小值。末个搬运阶段的最后 0.5 s 作为尾段持握代理，报告该窗口内肘角标准差。搬运变异度为搬运阶段肘角与躯干总倾角标准差的均方根。躯干前倾与侧倾按绝对峰值报告。肩肘协调按 `task_features.py` 计算躯干系肩抬高角与肘屈曲角的 Pearson 相关，50 Hz，任一变量近似恒定时为空。

综合分是探索性的协议评分。以 30% 外展、各 15% 前倾和侧倾、各 20% 搬运变异和尾段持握 SD 加权，阈值详见 `src/imu/imuAssessment.ts`。没有姿势参考、运动段完整姿态覆盖率低于 80%，或缺少可计算的搬运数据时，分数为空。角度数值与评分不能替代独立的人体测量验证。

## 参考

- Motion Lab 域类型、固件、MATLAB 及实测内参。仓库提交 `20c4c2f766dd58d7bcd64bec692527f880ba90a3`。
- 上肢运动任务的公开数据集背景。[Lucchetti et al., Scientific Data, 2025](https://www.nature.com/articles/s41597-025-06174-3)
- Electron 设备授权接口。[Electron Device Access](https://www.electronjs.org/docs/latest/tutorial/devices)


## 2026-12-03：肌电与 IMU 联合显示扩展

保留原有 3D、姿态接口、坐标/四元数、关节角定义及 motion-lab-imu/v1。Signals 可切换 EMG / Angles，3D 和侧栏角度同时保留。当前六路固件显示 CH1–6 实际接收的数据；读取旧的一路文件时 CH2–6 保留为空。ADS mode 为 T 内部测试、N 输入短接、E 六路外部台架输入。模式回传确认后才更新显示，录制期间禁止切换。现有输入保护、偏置/参考和隔离验证边界仍适用。

### 时间对齐约定

- I 行的 startUs 和 E 行的 first/last DRDY us 来自同一 ESP32 micros()，两流共用一个展开的 32 位时钟。保留每流的序号/ADC 索引和每次设备重启/重连的 clock_segment。
- E 块的 1–10 个采样时间由首末 DRDY 时间戳线性插值得到；不是每个 ADC 样本都有独立实测时间戳。I 行时间是顺序读取三块 IMU 之前的轮询起始时刻，不是三颗传感器同步触发采样。串口到达时间只记录为诊断信息，不能当物理采样时刻。
- 当前六路固件保持 EMG 每路原生约 1 kSPS 和 IMU 100 Hz（旧 CH1 文件保留原有约 2 kSPS），不按数组下标配对，也不把肌电降成 100 Hz 后冒充原始记录。采样率与端点观测误差仍需硬件验证，软件对齐不等于硬件同步。
- 联合记录仍以首个录制的 IMU 帧为试次零点，保留原来的姿态时间含义；同一设备时钟下的 EMG 相对该零点偏移，可能保留几毫秒负时间。修改 JSON trial ID 不会改变时间零点；对接 BA 时还必须另按对应 Events.Start 锚定。
- 设备重启/重连将中断当前记录并要求新参考。保存中断前的数据，不把重启前后的数据拼成连续有效试次。T/N/E 会重置 ADC 索引，但不会重置 micros()；此时只重置 EMG 索引守卫。

### 导出与兼容

联合原始数据放在可选 imuLab.acquisition 中，子格式 emg-imu-acquisition/v1；原有顶层 schema、trialId、side、samples 和 calibration 保持不变。旧总程序只读取它认识的姿态字段。JSON、IndexedDB 保存 EMG 原始计数、模式、块端点跨度、IMU 原始读数、时间戳、序号及中断原因。

EMG CSV 输出原采样率的 CH1 计数/名义 µV/限幅标记及 CH2–6 名义 µV；旧一路文件的 CH2–6 留空。Aligned CSV 为每个 EMG 样本关联同一时钟段内最近的完整 IMU 原始观测，并输出 imu_minus_emg_ms。5 ms 为关联门槛，不是已验证的测量同步精度；无匹配、缺段和重启边界保持为空，不做外推。姿态 Frame CSV 与 common9 CSV 的字段和含义不变。

运行 npm test 检查原有 13 项回归及新增联合采集测试。新增内容覆盖不同包到达次序、32 位回绕、ADC 索引重置、缺帧、分段、原生采样率、JSON 往返及原版 parsePoseRecord 导入。没有人体精度或临床验证声明。

Windows 安装后可双击 Start_Render_Lab.cmd；它运行本项目自己的 Electron，不需要同时打开 MATLAB 串口窗口。两个程序不能同时占用 COM3。

Windows 串口权限按用户在本次会话中明确选中的硬件实例匹配：设备选择事件的 `deviceInstanceId` 对应权限检查中的 `device_instance_id`。其他设备及其他来源不授予权限。可用 `node scripts/verify-real-bench.ts <trial.json> [sensor_calibration.json]` 检查真实台架导出的原生采样率、序号连续性、时钟分段与关联偏差；报告保存到试次文件旁边。


## 2026-12-05：六通道台架测试

固件 V2 同时启用 ADS1298 CH1–6，1000 SPS/通道、增益 6、UART 921600，CH7/8 关闭，RLD 和导联脱落激励仍关闭。CONFIG1=0x85，CH1–6 的 MUX 随 T/N/E 切换。数据率配置见 [TI ADS1298 数据手册第 67 页](https://www.ti.com/lit/ds/symlink/ads1298.pdf)。选择 1 kSPS 是为了给六路 ASCII 数据和三个 IMU 保留串口带宽；2 kSPS/六路需要进一步提高链路吞吐量，当前不支持。

E 行字段不变，active_mask=63、count 为每路的样本数，后续计数按 sample-major 顺序 CH1…CH6 交错排列。mask=1 继续读取旧的一路格式。内存和可选 imuLab.acquisition 中 counts 仍保留 CH1，新增可选 channelCounts 保存六个通道的原始计数数组；六路共享每个 ADC 帧的时间戳。顶层 motion-lab-imu/v1 和 src/pose 未改变。Aligned CSV 原有列后追加 CH2–6 的 µV 列，时间匹配规则不变。

界面以两列三行紧凑显示六路。内部测试与内部短接验证 ADC 路径，不能验证电极线导通；桌面悬空电极的外部输入可有很大噪声，不是人体肌电。采集 IMU 时对全零寄存器突发读数进行一次重读，失败则保留缺段及失败计数。旧 MATLAB CH1 仪表盘未适配六路 V2；当前请使用本目录桌面快捷方式。原六面校准参数不变；桌面 Seated N 参考仅用于模拟中立姿态。

本地完整验证证据在 verification/，不纳入仓库；仓库中的精简记录见 [validation summary](../../results/BME3201_IMU_Render_Lab/validation_summary_20261205.json) 和 [compatibility check](../../results/BME3201_IMU_Render_Lab/compatibility_20261205.json)。原始日志、试次、图像和运行依赖不默认上传。
