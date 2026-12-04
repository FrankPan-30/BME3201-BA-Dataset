"""Extract BA/HM/HH biomechanical features and run participant-disjoint Ridge baselines."""

import argparse
import csv
import hashlib
import json
import re
from collections import defaultdict
from pathlib import Path

import numpy as np
from scipy.io import loadmat
from scipy.linalg import solve
from scipy.signal import butter

from ba_data import (
    ARM_GROUPS, METADATA_KEYS, SOURCE_EMG_CHANNELS, _envelope, _fill_short_gaps,
    _filter_observed, _motion_features, _on_grid, _string_arrays, _unit,
)

ROOT = Path(__file__).resolve().parent
HZ = 50
KINEMATIC = (
    "duration_s", "trunk_pitch_rom_deg", "trunk_roll_rom_deg",
    "trunk_pitch_change_deg", "trunk_roll_change_deg",
    "shoulder_elevation_rom_deg", "elbow_rom_deg", "shoulder_elbow_ic",
    "upper_arm_lateral_change_deg",
)
EMG = tuple(f"emg_{name}_{stat}" for name in SOURCE_EMG_CHANNELS
            for stat in ("mean", "cv"))
TARGETS = ("wrist_sparc", "wrist_path_m", "capacity")
ALPHAS = (0.1, 1.0, 10.0, 100.0)


def sparc(speed, fs=HZ, cutoff=10.0, amplitude=0.05):
    """Adaptive-cutoff spectral arc length of nonnegative speed, padlevel=4.

    Based on Balasubramanian et al. 2015, DOI 10.1186/s12984-015-0090-9.
    """
    if len(speed) < 8 or not np.isfinite(speed).all() or np.sum(speed) <= 1e-10:
        return np.nan
    nfft = 2 ** (int(np.ceil(np.log2(len(speed)))) + 4)
    spectrum = np.abs(np.fft.rfft(speed, n=nfft))
    spectrum /= spectrum.max()
    freq = np.fft.rfftfreq(nfft, 1 / fs)
    eligible = np.flatnonzero((freq <= cutoff) & (spectrum >= amplitude))
    if not len(eligible) or eligible[-1] < 1:
        return np.nan
    end = eligible[-1] + 1
    f, mag = freq[:end], spectrum[:end]
    return -float(np.sqrt((np.diff(f) / f[-1]) ** 2 + np.diff(mag) ** 2).sum())


def corr(x, y):
    if min(np.std(x), np.std(y)) < 1e-6:
        return np.nan
    return float(np.corrcoef(x, y)[0, 1])


def write_csv(path, rows):
    if not rows:
        return
    with path.open("w", newline="", encoding="utf-8") as file:
        writer = csv.DictWriter(file, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)


def phase_features(common, emg, wrist, time, pitch, roll, sternum):
    upper = common[:, :3]
    elbow = np.degrees(common[:, 6])
    # A downward arm has zero shoulder elevation in the moving torso frame.
    elevation = np.degrees(np.arccos(np.clip(-upper[:, 2], -1, 1)))
    lateral = np.degrees(np.arcsin(np.clip(upper[:, 0], -1, 1)))
    speed = np.linalg.norm(np.gradient(wrist, 1 / HZ, axis=0), axis=1)
    duration = float(time[-1] - time[0])
    path = float(np.linalg.norm(np.diff(wrist, axis=0), axis=1).sum())
    result = dict(
        duration_s=duration,
        trunk_pitch_rom_deg=float(np.ptp(pitch)), trunk_roll_rom_deg=float(np.ptp(roll)),
        trunk_pitch_change_deg=float(np.max(np.abs(pitch - pitch[0]))),
        trunk_roll_change_deg=float(np.max(np.abs(roll - roll[0]))),
        shoulder_elevation_rom_deg=float(np.ptp(elevation)), elbow_rom_deg=float(np.ptp(elbow)),
        shoulder_elbow_ic=corr(elevation, elbow),
        upper_arm_lateral_change_deg=float(np.percentile(lateral, 95) - lateral[0]),
        wrist_sparc=sparc(speed), wrist_path_m=path,
        sternum_displacement_m=float(np.max(np.linalg.norm(sternum - sternum[0], axis=1))),
    )
    for j, name in enumerate(SOURCE_EMG_CHANNELS):
        values = emg[:, j]
        result[f"emg_{name}_mean"] = float(values.mean())
        result[f"emg_{name}_cv"] = float(values.std() / (values.mean() + 1e-8))
    return result


def extract(data, tasks):
    rows, intervals, quality, sequences = [], [], [], []
    for path in sorted(data.glob("*.mat")):
        if not re.fullmatch(r"(HS|ST)(0[1-9]|10)", path.stem):
            continue
        mat = loadmat(path, simplify_cells=True)
        subject = mat["s"]
        arrays = _string_arrays(mat["__function_workspace__"])
        blocks = [(arm, item) for arm in subject if arm in ARM_GROUPS for item in subject[arm]]
        references = [int(item[k]["arr"][0][4]) for _, item in blocks for k in METADATA_KEYS]
        if references != list(range(1, len(arrays) + 1)):
            raise ValueError(f"Unverified serialized channel metadata in {path}")
        for idx, (arm, item) in enumerate(blocks):
            code, markers, muscles, _ = arrays[4 * idx:4 * idx + 4]
            task = code[0]
            if task not in tasks:
                continue
            group = ARM_GROUPS[arm]
            side = subject["DomSide"] if group == "healthy" else subject["HemiSide"]
            if group == "nonaffected":
                side = {"LX": "RX", "RX": "LX"}[side]
            fs, efs = int(subject["KinFreq"]), int(subject["EmgFreq"])
            if (fs, efs) != (125, 1000):
                raise ValueError(f"Unexpected sampling rates in {path}")
            required = {"C7", "MANUBRIUM", "SHOULDER_RX", "SHOULDER_LX",
                        f"ELBOW_{side}", f"ULNA_{side}", f"RADIUS_{side}", f"Meta2_{side}"}
            missing = sorted(required - set(markers))
            if missing:
                for rep in range(1, len(np.atleast_1d(item["Events"]["Start"])) + 1):
                    quality.append(dict(trial=f"{path.stem}_{task}_{group}_{side}_{rep:02d}",
                        subject=path.stem, task=task, group=group,
                        status="excluded_missing_markers_" + "_".join(missing)))
                continue
            raw = item["Marker"].T / 1000
            clean = _filter_observed(_fill_short_gaps(raw, round(0.08 * fs)),
                                    butter(4, 6, fs=fs, output="sos"))
            marker_values = clean.reshape(len(clean), len(markers), 3)

            def marker(name):
                return marker_values[:, markers.index(name)]

            optical, wrist_global = _motion_features(marker, side, fs)
            sternum = marker("MANUBRIUM")
            right = _unit(marker("SHOULDER_RX") - marker("SHOULDER_LX"))
            front = marker("MANUBRIUM") - marker("C7")
            front = _unit(front - np.sum(front * right, axis=1, keepdims=True) * right)
            up = _unit(np.cross(right, front))
            # Original collection has global Y vertical, verified by acquisition paper.
            pitch = np.degrees(np.arctan2(front[:, 1], up[:, 1]))
            roll = np.degrees(np.arctan2(right[:, 1], up[:, 1]))
            # Right-positive roll has one global convention on both tested sides.
            envelope = _envelope(item["EMG"][[muscles.index(n) for n in SOURCE_EMG_CHANNELS]].T, efs)
            starts = np.atleast_1d(item["Events"]["Start"]).astype(int) - 1
            ends = np.atleast_1d(item["Events"]["End"]).astype(int) - 1
            for rep, (start, end) in enumerate(zip(starts, ends, strict=True), 1):
                if not 0 <= start < end < len(clean):
                    raise ValueError(f"Invalid event {path}/{task}/{arm}/{rep}")
                grid = start / fs + np.arange(1 + (end - start) * HZ // fs) / HZ
                uid = f"{path.stem}_{task}_{group}_{side}_{rep:02d}"
                e = _on_grid(envelope, grid, efs).astype(float)
                # Hand-direction features are unused here. Their marker gaps must
                # not exclude otherwise valid proximal motion.
                o = _on_grid(optical[:, :13], grid, fs).astype(float)
                w = _on_grid(wrist_global, grid, fs).astype(float)
                st = _on_grid(sternum, grid, fs).astype(float)
                p = _on_grid(pitch[:, None], grid, fs)[:, 0].astype(float)
                r = _on_grid(roll[:, None], grid, fs)[:, 0].astype(float)
                valid = all(np.isfinite(v).all() for v in (e, o, w, st, p, r))
                quality.append(dict(trial=uid, subject=path.stem, task=task, group=group,
                                    status="included" if valid else "excluded_nonfinite"))
                if not valid:
                    continue
                # Task-generic outbound proxy in torso coordinates, avoiding rigid trunk motion.
                excursion = np.linalg.norm(o[:, 7:10] - o[0, 7:10], axis=1)
                peak = int(np.argmax(excursion))
                apex = int(np.flatnonzero(excursion >= 0.95 * excursion[peak])[0])
                phases = {"whole": (0, len(grid))}
                if apex >= 8 and excursion[peak] > 0.03:
                    phases["outward_proxy"] = (0, apex + 1)
                    if len(grid) - apex >= 8:
                        phases["after_apex_proxy"] = (apex, len(grid))
                for phase, (a, b) in phases.items():
                    features = phase_features(o[a:b, :7], e[a:b], w[a:b], grid[a:b], p[a:b], r[a:b], st[a:b])
                    rows.append(dict(trial=uid, subject=path.stem, task=task, group=group, side=side,
                                     repetition=rep, phase=phase,
                                     capacity=float(subject["L_CA"]) if group == "affected" else np.nan,
                                     **features))
                    intervals.append(dict(trial=uid, phase=phase, start_sec=float(grid[a]),
                                          end_sec=float(grid[b-1]), end_exclusive_sec=float(grid[b-1]+1/HZ),
                                          source="published_Start_End" if phase == "whole" else
                                          "first_95pct_max_torso_relative_wrist_excursion",
                                          status="published" if phase == "whole" else "unreviewed_proxy"))
                sequences.append((uid, np.column_stack((o[:, :7], p, r)).astype(np.float32), e.astype(np.float32)))
    return rows, intervals, quality, sequences


def ridge_predict(x, y, test, alpha):
    """Train-fold standardization and finite imputation, using stable small linear systems."""
    med = np.nanmedian(x, axis=0)
    med = np.where(np.isfinite(med), med, 0.0)
    x = np.where(np.isfinite(x), x, med)
    test = np.where(np.isfinite(test), test, med)
    mean, scale = x.mean(axis=0), x.std(axis=0)
    scale = np.maximum(scale, 1e-8)
    z, ztest = (x-mean)/scale, (test-mean)/scale
    centered = y-y.mean()
    gram = np.einsum("ni,nj->ij", z, z, optimize=False)
    rhs = np.einsum("ni,n->i", z, centered, optimize=False)
    weight = solve(gram + alpha * np.eye(z.shape[1]), rhs, assume_a="pos")
    return np.einsum("ni,i->n", ztest, weight, optimize=False) + y.mean()


def evaluate(rows, tasks):
    predictions = []
    for task in tasks:
        for phase in ("whole", "outward_proxy"):
            for target in TARGETS:
                usable = [r for r in rows if r["task"] == task and r["phase"] == phase
                          and r["group"] in ("healthy", "affected")
                          and np.isfinite(r[target]) and (target != "capacity" or r["group"] == "affected")]
                # One participant per unit. Affected capacity is measured once per participant.
                groups = defaultdict(list)
                for r in usable:
                    groups[(r["subject"], r["group"])].append(r)
                summarized = []
                for (subject, group), repetitions in sorted(groups.items()):
                    summarized.append(dict(subject=subject, group=group,
                        **{k:float(np.nanmedian([r[k] for r in repetitions]))
                           for k in (*KINEMATIC, *EMG, target)}))
                subjects = sorted({r["subject"] for r in summarized})
                if len(subjects) < 6:
                    continue
                # No direct optical SPARC/path, capacity, or wrist trajectory enters X.
                for model, features in (("duration", ("duration_s",)), ("K", KINEMATIC), ("K_EMG", (*KINEMATIC, *EMG))):
                    x = np.array([[r[k] for k in features] for r in summarized])
                    y = np.array([r[target] for r in summarized])
                    ids = np.array([r["subject"] for r in summarized])
                    for subject in subjects:
                        test = ids == subject
                        train = ~test
                        errors = []
                        for alpha in ALPHAS:
                            inner = []
                            for val in sorted(set(ids[train])):
                                fit = train & (ids != val)
                                mask = ids == val
                                pred = ridge_predict(x[fit], y[fit], x[mask], alpha)
                                inner.append(np.mean(abs(pred-y[mask])))
                            errors.append(np.mean(inner))
                        alpha = ALPHAS[int(np.argmin(errors))]
                        pred = ridge_predict(x[train], y[train], x[test], alpha)
                        for index, value in zip(np.flatnonzero(test), pred, strict=True):
                            predictions.append(dict(task=task, phase=phase, target=target, model=model,
                                subject=subject, group=summarized[index]["group"], truth=y[index],
                                prediction=float(value), alpha=alpha))
                            if model == "duration":
                                predictions.append(dict(task=task, phase=phase, target=target, model="train_median",
                                    subject=subject, group=summarized[index]["group"], truth=y[index],
                                    prediction=float(np.median(y[train])), alpha=""))
    return predictions


def summaries(rows, predictions):
    groups = defaultdict(list)
    for r in rows:
        for name in (*KINEMATIC, "wrist_sparc", "sternum_displacement_m"):
            if np.isfinite(r[name]):
                groups[(r["task"], r["phase"], r["group"], name, r["subject"])].append(r[name])
    individuals = [dict(task=t, phase=p, group=g, metric=m, subject=s, value=float(np.median(v)))
                   for (t,p,g,m,s),v in groups.items()]
    scores = defaultdict(list)
    for r in predictions:
        scores[(r["task"],r["phase"],r["target"],r["model"],r["subject"])].append(abs(r["truth"]-r["prediction"]))
    agg = defaultdict(list)
    for (t,p,target,model,s),v in scores.items():
        agg[(t,p,target,model)].append(np.mean(v))
    results = [dict(task=t, phase=p, target=target, model=model, n_subjects=len(v), mae=float(np.mean(v)))
               for (t,p,target,model),v in agg.items()]
    return individuals, results


def paired_sides(individuals):
    values = defaultdict(dict)
    for row in individuals:
        if row["group"] in ("affected", "nonaffected"):
            key = tuple(row[k] for k in ("task", "phase", "metric", "subject"))
            values[key][row["group"]] = row["value"]
    return [dict(task=t, phase=p, metric=m, subject=s, affected=v["affected"],
                 nonaffected=v["nonaffected"], difference=v["affected"]-v["nonaffected"])
            for (t,p,m,s),v in values.items() if set(v)=={"affected", "nonaffected"}]


def synergy_check(sequences):
    """Descriptive six-channel NMF across tasks; fit no prediction labels."""
    groups = defaultdict(list)
    for uid, _, emg in sequences:
        subject, _, group, side, _ = uid.split("_")
        indices = np.linspace(0, len(emg)-1, 100).round().astype(int)
        groups[(subject, group, side)].append(np.maximum(emg[indices], 0))
    scores, weights = [], []
    for (subject, group, side), trials in sorted(groups.items()):
        x = np.concatenate(trials).T
        x /= np.maximum(np.percentile(x, 95, axis=1, keepdims=True), 1e-8)
        energy = np.sum(x*x)
        for rank in range(1, 7):
            candidates = []
            for seed in (3201, 3202, 3203):
                rng = np.random.default_rng(seed)
                w = rng.uniform(.1, 1, (6, rank))
                h = rng.uniform(.1, 1, (rank, x.shape[1]))
                for _ in range(150):
                    h *= np.einsum("mk,mt->kt", w, x, optimize=False) / np.maximum(
                        np.einsum("mk,ml,lt->kt", w, w, h, optimize=False), 1e-10)
                    w *= np.einsum("mt,kt->mk", x, h, optimize=False) / np.maximum(
                        np.einsum("ml,lt,kt->mk", w, h, h, optimize=False), 1e-10)
                residual = np.sum((x - np.einsum("mk,kt->mt", w, h, optimize=False))**2)
                candidates.append((residual, seed, w))
            residual, seed, w = min(candidates, key=lambda item: item[0])
            scores.append(dict(subject=subject, group=group, side=side, rank=rank,
                               n_trials=len(trials), vaf=float(1-residual/max(energy,1e-10)),
                               best_seed=seed, max_iterations=150))
            w /= np.maximum(np.linalg.norm(w, axis=0, keepdims=True), 1e-10)
            for channel, name in enumerate(SOURCE_EMG_CHANNELS):
                for module in range(rank):
                    weights.append(dict(subject=subject, group=group, side=side,
                        rank=rank, channel=name, module=module+1, loading=float(w[channel,module])))
    return scores, weights


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--data", type=Path, default=ROOT.parent.parent/"emg_dataset")
    parser.add_argument("--tasks", nargs="+", choices=("BA","HM","HH"), default=["BA","HM","HH"])
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--nmf", action="store_true", help="also run descriptive cross-task six-channel NMF")
    args = parser.parse_args()
    args.tasks = list(dict.fromkeys(args.tasks))
    if args.output.exists():
        parser.error("Use a new output directory")
    rows, intervals, quality, sequences = extract(args.data, args.tasks)
    if not rows:
        raise ValueError("No usable trials")
    args.output.mkdir(parents=True)
    write_csv(args.output/"features.csv", rows)
    write_csv(args.output/"phase_intervals.csv", intervals)
    write_csv(args.output/"quality.csv", quality)
    # One archive per trial keeps variable lengths and physical time unchanged.
    dest = args.output/"sequences"
    dest.mkdir()
    for uid, common9, emg in sequences:
        np.savez_compressed(dest/(uid+".npz"), common9=common9, emg6=emg, fs=HZ)
    print(f"Extracted {len(sequences)} trials; evaluating participant-disjoint Ridge baselines.",flush=True)
    predictions = evaluate(rows, args.tasks)
    individuals, results = summaries(rows, predictions)
    write_csv(args.output/"subject_features.csv", individuals)
    write_csv(args.output/"paired_sides.csv", paired_sides(individuals))
    write_csv(args.output/"predictions.csv", predictions)
    write_csv(args.output/"summary.csv", results)
    if args.nmf:
        nmf_scores, nmf_weights = synergy_check(sequences)
        write_csv(args.output/"nmf_vaf.csv", nmf_scores)
        write_csv(args.output/"nmf_weights.csv", nmf_weights)
    metadata = dict(version="multitask_features_v1", tasks=args.tasks, sample_rate=HZ,
                    global_vertical_axis="Y", missing="short bounded gaps only; finite whole trial required",
                    common9="upper_arm_xyz,forearm_xyz,elbow_rad,trunk_pitch_deg,trunk_roll_deg",
                    phase="published whole trial and unreviewed 95% excursion outward proxy",
                    model="Ridge, nested leave-one-participant-out; per-side repetition medians",
                    alphas=ALPHAS, targets=TARGETS, nmf=args.nmf)
    metadata["source_sha256"] = {
        p.name: hashlib.sha256(p.read_bytes()).hexdigest()
        for p in sorted(args.data.glob("*.mat")) if re.fullmatch(r"(HS|ST)(0[1-9]|10)", p.stem)
    }
    metadata["script_sha256"] = hashlib.sha256(Path(__file__).read_bytes()).hexdigest()
    (args.output/"config.json").write_text(json.dumps(metadata,indent=2),encoding="utf-8")
    print(args.output,flush=True)


if __name__=="__main__":
    main()
