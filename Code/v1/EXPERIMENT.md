# BA 抓球模型实验记录

## 当前进度

2026-12-04 将 V1 代码、依赖和文档归入 `Code/v1/`。运行目录改为 `Code/v1`，默认数据路径为仓库根目录的 `emg_dataset/`，共享结果位于 `Code/runs/`。

2026-12-01 更新为多任务特征建模，新增 [MULTITASK_PLAN.md](MULTITASK_PLAN.md) 和 `task_features.py`。BA、HM、HH 的特征、嵌套留人 Ridge 及跨任务 6 路描述性 NMF 已完成。新结果在 `../runs/multitask_features_v1/`，共纳入 438/448 次动作。当前优先复核自动向外运动阶段，再检验 HM 腕路径等物理目标。原 BA 神经网络实验记录保留如下。

训练入口是 `train_ba.py`。完整训练包括教师、无蒸馏学生和蒸馏学生。20 人、149 次抓球已完成五折 4 轮试跑、五折 24 轮运行，以及教师轮数和输入模态两项对照。下一步优先检验肌电对抓球前伸动作评估的增益。

`../runs/ba_v1_pilot/` 保存 4 轮试跑。24 轮结果见 [本轮汇总](../../model_results/full_20261127_035248_233057/summary.csv)。

## 模型与数据

- `ba_data.py` 从 `../../emg_dataset/` 读取原始 MAT，按 BA Start/End 取整次抓球，将 6 路肌电包络和光学特征对齐到 50 Hz。肌电通道为 BB、TB、AD、MD、FCR、ECR。
- **教师**有肌电和光学两个分支，每个分支是一层 1D CNN 加一层 BiLSTM。输入为 6 路 sEMG 和 16 个光学特征，两路逐帧融合为 24 维。原配方分别在两个模态遮挡约 30% 的连续时间段，重建所遮挡的信号。
- **学生**输入 6 路 sEMG 和 7 个公共运动学特征 `K_opt`。`K_opt` 由光学数据算出，包括胸廓坐标系中的上臂方向、前臂方向和肘屈角。学生输出逐帧 12 维特征，蒸馏时投影到 24 维以拟合冻结教师。整次动作按前、中、后三个时间区间平均池化，生成 36 维表示。
- **评估**按受试者做五折。同一人的双侧和重复试验归入同一折。标准化和线性读出在当折训练受试者上拟合。当前是整次动作离线评估，实际 IMU 特征的对应关系需要同步采集验证。

## 修改记录

| 版本 | 修改 | 状态 |
|---|---|---|
| `ba_v1_pilot` | 实现双模态教师、无蒸馏学生和蒸馏学生。 | 五折各 4 轮已完成。教师光学重建 MAE 为 0.772，线性插值为 0.560。蒸馏学生腕路径 MAE 为 7.81 cm，无蒸馏为 8.39 cm，动作时长基线为 6.59 cm。 |
| `ba_v1_teacher_controls` | 新增 `--teacher-epochs`、`teacher-only` 和 `teacher-comparison`。`teacher-comparison` 同时训练光学教师和肌电＋光学教师，统一使用光学掩码重建损失。 | 已完成 4/24 轮教师对照及 24 轮输入模态对照。 |
| `multitask_features_v1` | 新增 BA/HM/HH 躯干倾角、IC、腕速 SPARC、9 维序列和分阶段轻量模型，跨任务 NMF 维数检查。 | 特征与 Ridge 已运行，NMF 已运行。HM 向外运动代理段的腕路径 MAE 为 K 3.54 cm、K＋EMG 2.84 cm。自动阶段、10 位患者的粗等级回归和 NMF 模块均需进一步复核。 |

## 2026-11-27 完整训练结果

`full_20261127_035248_233057` 使用 `full` 模式、五折、种子 3201。教师和两个学生均训练 24 轮。与 4 轮试跑的受试者划分一致，逐试验的插值误差在 `2e-7` 内一致。PyTorch 和 NumPy 版本不同，轮数效应需在同环境下进一步核对。

| 指标 | 本轮结果 | 对照 |
|---|---:|---:|
| 教师光学重建标准化 MAE | 0.670 | 4 轮 0.772；插值 0.560 |
| 教师肌电重建标准化 MAE | 0.659 | 4 轮 0.697；插值 0.543 |
| 学生到教师的线性对齐 MSE | 蒸馏 0.141 | 无蒸馏 0.175 |
| 腕路径长度 MAE | 蒸馏 8.50 cm | 无蒸馏 8.41 cm；仅用时长 6.59 cm |
| 上臂外移变化 MAE | 蒸馏 4.10° | 无蒸馏 4.06°；简单信号统计量 2.75° |

线性对齐在 17/20 人上改善，腕路径和上臂外移尚未观察到相应增益。上臂外移可用 `K_opt` 上臂外侧分量直接计算。149 次重新计算与导出真值的 MAE 约为 `3e-6°`，该指标适合检查表示保留了多少现有运动学信息。

## 2026-11-27 教师对照结果

`teachers_20261127_114204_525866` 包含 `teacher-only_4ep`、`teacher-only_24ep` 和 `teacher-comparison_24ep`。三组使用相同软件版本、种子 3201、五折划分和 149 次试验。逐试验光学插值误差一致。`teacher-only_24ep` 逐试验复现先前 `full` 的教师重建结果。

- **轮数对照。** 原配方从 4 轮到 24 轮，光学重建 MAE `0.772 → 0.670`，肌电 `0.697 → 0.659`。上臂外移读出误差 `3.44° → 4.23°`。见 [4 轮汇总](../../model_results/teachers_20261127_114204_525866/teacher-only_4ep/summary.csv) 和 [24 轮汇总](../../model_results/teachers_20261127_114204_525866/teacher-only_24ep/summary.csv)。
- **模态对照。** 在相同的光学重建目标下，加入 EMG 后光学 MAE `0.587 → 0.568`，14/20 人和 3/5 折改善。插值为 `0.560`。卒中患侧为仅光学 `0.587`、肌电＋光学 `0.577`、插值 `0.463`。腕路径读出误差 `8.17 → 10.36 cm`，上臂外移 `4.81° → 5.12°`。见 [模态对照汇总](../../model_results/teachers_20261127_114204_525866/teacher-comparison_24ep/summary.csv)。
- **训练目标对照。** 对于同样的肌电＋光学输入，训练目标从同时重建两种信号改为只重建光学后，光学 MAE `0.670 → 0.568`，19/20 人改善。结果支持光学补段任务的目标选择。其腕路径和外移读出误差均高于原训练目标。

当前主线是检验肌电能否为抓球前伸动作评估提供额外信息。优先固定同一个 `REACH` 窗口和受试者划分，对比轻量的 `K_opt` 与 `K_opt＋EMG`，用光学腕路径等可独立计算的读出来评估，有独立代偿标注后再做代偿识别。保留既有完整蒸馏结果作为对照，追加蒸馏安排在确认下游增益之后。若继续研究光学重建机制，可加入打乱肌电配对的同容量对照。

## 运行方法

在仓库的 `Code/v1` 目录用 Python 3.12 执行。建议在同一个环境中运行整组比较。默认数据路径为 `../../emg_dataset`，可用 `--data` 指定其他位置。每条命令使用新的输出目录。

```bash
python3 -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt
```

**1. 比较教师训练轮数。** 下面两次均使用原配方和相同划分，只改变教师轮数。

```bash
python train_ba.py --mode teacher-only --teacher-epochs 4 --folds 5 --seed 3201 --output ../runs/ba_v1_teacher_4ep
python train_ba.py --mode teacher-only --teacher-epochs 24 --folds 5 --seed 3201 --output ../runs/ba_v1_teacher_24ep
```

对照两个 `summary.csv` 中的 `teacher_optical_mae_z`、`teacher_emg_mae_z` 及动作指标。核对两次 `splits.json` 一致，并以各自表中的插值误差作参考。

**2. 检验肌电对教师的贡献。** 两个教师使用相同的网络形状、初始权重、训练顺序、光学掩码和光学重建目标。光学教师将肌电分支输出置零，双模态教师接收同次试验部分可见的肌电。预先确定轮数。下面以 24 轮为例。

```bash
python train_ba.py --mode teacher-comparison --teacher-epochs 24 --folds 5 --seed 3201 --output ../runs/ba_v1_teacher_modalities
```

在 `summary.csv` 比较 `teacher_optical_only_mae_z`、`teacher_emg_optical_mae_z` 和 `interp_optical_mae_z`，三项使用同一批留出试验和完全相同的光学掩码。再比较两个教师冻结表示的 `wrist_path_length_m` 与 `upper_arm_lateral_change_deg`，并参考 `duration` 和 `feature_summary` 基线。连续指标的 `score` 是受试者宏平均 MAE，单位见指标名。`cohort_exploratory` 是探索性的组别平衡准确率，分开解读。

**3. 复跑完整蒸馏。** `full` 用于复现完整训练，或在下游对照出现增益后追加实验。以下示范让教师训练 24 轮，两个学生均训练 4 轮。

```bash
python train_ba.py --mode full --teacher-epochs 24 --epochs 4 --folds 5 --seed 3201 --output ../runs/ba_v1_kd_teacher24_student4
```

`full` 独立训练同时重建肌电与光学的教师。比较 `student_direct` 和 `student_kd` 的腕路径及上臂外移 MAE，以及相同划分下的简单基线。

## 结果文件与交接

| 文件 | 用途 |
|---|---|
| `config.json`、`splits.json` | 保存运行模式、轮数、教师输入与目标、随机种子和每折参与者名单。 |
| `summary.csv` | 优先查看，含重建和下游读出汇总。 |
| `trial_metrics.csv`、`probe_predictions.csv` | 核对逐试验重建与下游预测，支持按受试者成对比较。 |
| `fold_*.pt` | 每折模型参数及标准化参数。教师模态对照的两个模型键为 `teacher_optical_only` 和 `teacher_emg_optical`，`teacher_use_emg` 记录载入后编码时各自的开关。 |
| `student_embeddings.csv` | `full` 运行的留出学生表示，绘制嵌入时按折处理。 |

每次提交新修改时，在「修改记录」追加版本和变更。每次运行结束后，记录输出目录、模式、轮数、种子、有效受试者数、关键指标和结论。比较实验时先核对 `splits.json`、`config.json` 和相同单位的基线。
