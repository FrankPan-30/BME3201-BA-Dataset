"""V3.1 experiment provenance, completed-fold restore and prediction exports.

Embedded verbatim in the standalone Colab notebook; no repository import needed there.
This module never trains a model or reads evaluation labels to select a configuration.
"""

import ast
import csv
import hashlib
import json
import os
import tempfile
import types
from pathlib import Path

import numpy as np

AUDIT_SCHEMA = "bme3201-v3.1-audit-1"


def audit_jsonable(value):
    if isinstance(value, dict):
        return {str(k): audit_jsonable(v) for k, v in value.items()}
    if isinstance(value, (tuple, list)):
        return [audit_jsonable(v) for v in value]
    if isinstance(value, np.ndarray):
        return value.tolist()
    if isinstance(value, np.generic):
        return value.item()
    if isinstance(value, Path):
        return str(value)
    return value


def audit_hash(value):
    raw = json.dumps(audit_jsonable(value), sort_keys=True, ensure_ascii=False,
                     separators=(",", ":"), allow_nan=False).encode("utf-8")
    return hashlib.sha256(raw).hexdigest()


def audit_file_hash(path):
    digest = hashlib.sha256()
    with Path(path).open("rb") as stream:
        for chunk in iter(lambda: stream.read(8 * 1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def audit_atomic(path, writer):
    """Publish only a complete file, and remove the task's temporary copy on error."""
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, name = tempfile.mkstemp(prefix="." + path.name + ".", dir=path.parent)
    os.close(fd)
    tmp = Path(name)
    try:
        writer(tmp)
        os.replace(tmp, path)
    finally:
        tmp.unlink(missing_ok=True)


def audit_write_json(path, payload):
    def writer(tmp):
        tmp.write_text(json.dumps(audit_jsonable(payload), ensure_ascii=False,
                                  indent=2, allow_nan=False) + "\n", encoding="utf-8")
    audit_atomic(path, writer)


def audit_write_csv(path, rows):
    rows = list(rows)
    if not rows:
        raise ValueError(f"Refusing an empty audit table: {path}")
    def writer(tmp):
        with tmp.open("w", encoding="utf-8-sig", newline="") as stream:
            out = csv.DictWriter(stream, fieldnames=list(rows[0]))
            out.writeheader()
            out.writerows(rows)
    audit_atomic(path, writer)


def audit_freeze(path, payload):
    """An existing identity/contract is immutable, including on a notebook rerun."""
    path = Path(path)
    expected = {"schema": AUDIT_SCHEMA, "sha256": audit_hash(payload),
                "payload": audit_jsonable(payload)}
    if path.exists():
        found = json.loads(path.read_text(encoding="utf-8"))
        if found != expected:
            raise ValueError(f"Identity mismatch: {path}. Use a new experiment/run ID; "
                             "do not overwrite this manifest or reuse its checkpoints.")
    else:
        audit_write_json(path, expected)
    return expected["sha256"]


def audit_code_hash(namespace, names):
    """Fingerprint executed Python logic, ignoring notebook cell filenames/line numbers."""
    def code_record(code):
        def const(x):
            if isinstance(x, types.CodeType):
                return code_record(x)
            if isinstance(x, (bytes, bytearray)):
                return {"bytes": bytes(x).hex()}
            if isinstance(x, (tuple, frozenset)):
                return [const(v) for v in (sorted(x, key=repr) if isinstance(x, frozenset) else x)]
            if x is None or isinstance(x, (str, int, float, bool)):
                return x
            return repr(x)
        return {"bytecode": code.co_code.hex(), "constants": [const(v) for v in code.co_consts],
                "names": code.co_names, "varnames": code.co_varnames,
                "freevars": code.co_freevars, "cellvars": code.co_cellvars,
                "argcount": code.co_argcount, "kwonly": code.co_kwonlyargcount,
                "posonly": code.co_posonlyargcount, "flags": code.co_flags,
                "exceptiontable": getattr(code, "co_exceptiontable", b"").hex()}
    records = {}
    for name in sorted(names):
        obj = namespace[name]
        if isinstance(obj, type):
            records[name] = {n: code_record(v.__code__) for n, v in vars(obj).items()
                             if isinstance(v, types.FunctionType)}
        else:
            records[name] = {"code": code_record(obj.__code__),
                             "defaults": repr(obj.__defaults__), "kwdefaults": repr(obj.__kwdefaults__)}
    return audit_hash(records)


def audit_source_manifest(paths):
    return [{"file": Path(p).name, "bytes": Path(p).stat().st_size,
             "sha256": audit_file_hash(p)} for p in sorted(map(Path, paths))]


def audit_executed_sources(history):
    """Capture actual IPython cells, including top-level training/evaluation workflow."""
    if not isinstance(history, list):
        raise ValueError("IPython execution history unavailable; run all notebook cells in order")
    cells = {}
    for label in ("Cell 2", "Cell 3", "Cell 4"):
        prefix = f"# === {label}："
        matches = [source for source in history if isinstance(source, str) and source.lstrip().startswith(prefix)]
        if not matches:
            raise ValueError(f"Missing executed {label}; run all notebook cells in order")
        cells[label] = matches[-1]
    syntax = {name: ast.dump(ast.parse(source), include_attributes=False) for name, source in cells.items()}
    return {"sha256": audit_hash(syntax), "cells": cells}


def audit_validate_fold(fold_spec, expected_uids):
    partitions = [fold_spec[k] for k in ("fit_trial_ids", "validation_trial_ids", "test_trial_ids")]
    parts = [set(x) for x in partitions]
    if any(len(x) != len(y) for x, y in zip(partitions, parts)):
        raise ValueError("Duplicate trial IDs within fold")
    if any(parts[i] & parts[j] for i in range(3) for j in range(i)):
        raise ValueError("Overlapping trial partitions")
    if set.union(*parts) != set(expected_uids):
        raise ValueError("Fold does not cover the selected trials exactly")
    subjects = [set(fold_spec[k]) for k in ("fit_subjects", "validation_subjects", "test_subjects")]
    if any(subjects[i] & subjects[j] for i in range(3) for j in range(i)):
        raise ValueError("Subject leakage across fold partitions")


def audit_validate_comparison(reference, candidate, allowed=("KD_TRIAL_WEIGHT",)):
    """Permit only the predeclared ablation variable to differ from the baseline."""
    def shared(record):
        record = audit_jsonable(record)
        return {k: v for k, v in record.items() if k not in allowed}
    if shared(reference) != shared(candidate):
        raise ValueError("Comparison contract changed outside the declared ablation variable")


def audit_save_scalers(path, scalers):
    arrays = {}
    for key, value in scalers.items():
        if isinstance(value, tuple):
            arrays.update({f"{key}__{i}": np.asarray(v) for i, v in enumerate(value)})
        else:
            arrays[key] = np.asarray(value)
    def writer(tmp):
        with tmp.open("wb") as stream:
            np.savez_compressed(stream, **arrays)
    audit_atomic(path, writer)


def audit_scalers_equal(a, b):
    if set(a) != set(b):
        return False
    for key in a:
        x = a[key] if isinstance(a[key], tuple) else (a[key],)
        y = b[key] if isinstance(b[key], tuple) else (b[key],)
        if len(x) != len(y) or not all(np.array_equal(i, j, equal_nan=True) for i, j in zip(x, y)):
            return False
    return True


def audit_save_checkpoint(path, payload):
    import torch
    required = {"schema", "identity", "teacher", "student_direct", "student_kd",
                "projector", "scalers", "training"}
    if not required.issubset(payload) or payload["schema"] != AUDIT_SCHEMA:
        raise ValueError("Incomplete completed-fold checkpoint")
    audit_atomic(path, lambda tmp: torch.save(payload, tmp))


def audit_load_checkpoint(path, identity, recomputed_scalers):
    import torch
    # Only load locally produced, trusted experiment checkpoints.
    saved = torch.load(path, map_location="cpu", weights_only=False)
    if saved.get("schema") != AUDIT_SCHEMA or saved.get("identity") != identity:
        raise ValueError(f"Checkpoint identity mismatch: {path}; keep it and use a new run ID.")
    if not audit_scalers_equal(saved.get("scalers", {}), recomputed_scalers):
        raise ValueError(f"Fold scalers differ from checkpoint: {path}")
    for key in ("teacher", "student_direct", "student_kd", "projector", "training"):
        if key not in saved:
            raise ValueError(f"Checkpoint missing {key}: {path}")
    for key in ("Teacher", "Student_Direct", "Student_KD"):
        stats = saved["training"].get(key, {})
        if not stats.get("history") or not 1 <= stats.get("best_epoch", 0) <= stats.get("epochs_ran", 0):
            raise ValueError(f"Checkpoint missing valid training history: {path}/{key}")
    return saved


def audit_export_dense(path, metadata, lengths, predictions, truths, phase_prob,
                       phase_truth, embeddings, hz):
    """Ragged NPZ: offsets delimit each trial; no padding is exported."""
    lengths = np.asarray(lengths, dtype=np.int64)
    n = len(lengths)
    if not n or np.any(lengths < 1) or len(metadata) != n or hz <= 0:
        raise ValueError("Invalid dense-export metadata/lengths/sample rate")
    ids = [r["trial_id"] for r in metadata]
    if len(set(ids)) != n:
        raise ValueError("Duplicate dense-export trial_id")
    if any(len(x) != n for x in (predictions, truths, phase_prob, phase_truth, embeddings)):
        raise ValueError("Dense-export batch length mismatch")
    def flatten(arr):
        if any(len(arr[i]) < length for i, length in enumerate(lengths)):
            raise ValueError("Export length exceeds array length")
        return np.concatenate([np.asarray(arr[i])[:length] for i, length in enumerate(lengths)])
    pred, truth, prob, labels = map(flatten, (predictions, truths, phase_prob, phase_truth))
    if pred.shape[1:] != (2,) or truth.shape != pred.shape or prob.shape != (len(pred), 3):
        raise ValueError("Expected physical TD/speed curves and three phase probabilities")
    if not all(np.isfinite(x).all() for x in (pred, truth, prob, embeddings)):
        raise ValueError("Nonfinite valid-frame output")
    if not np.allclose(prob.sum(axis=1), 1, atol=1e-5) or np.any(prob < 0) or np.any(prob > 1):
        raise ValueError("Invalid phase probability")
    if not np.isin(labels, [0, 1, 2]).all():
        raise ValueError("Invalid valid-frame phase label")
    arrays = {k: np.asarray([r[k] for r in metadata]) for k in metadata[0]}
    arrays.update(offsets=np.r_[0, np.cumsum(lengths)], lengths=lengths,
                  frame_index=np.concatenate([np.arange(x) for x in lengths]),
                  time_s=np.concatenate([np.arange(x) / hz for x in lengths]),
                  time_basis=np.array("relative_to_trial_start"), sample_rate_hz=np.array(hz),
                  dense_columns=np.array(["td_displacement_m", "wrist_speed_m_s"]),
                  phase_names=np.array(["Outward", "Apex", "Return"]),
                  pred_dense=pred, truth_dense=truth, phase_prob=prob,
                  phase_pred=prob.argmax(axis=1), phase_truth=labels,
                  trial_embeddings=np.asarray(embeddings))
    def writer(tmp):
        with tmp.open("wb") as stream:
            np.savez_compressed(stream, **arrays)
    audit_atomic(path, writer)


def audit_run_groups(groups, runner, cleanup):
    """Run both arms sequentially; stop immediately on error and always release memory."""
    if list(groups) != ["baseline", "no_trial_kd"]:
        raise ValueError("The paired experiment requires baseline then no_trial_kd")
    results = []
    for group in groups:
        try:
            results.append(runner(group))
        finally:
            cleanup()
    return results


def audit_compare_groups(batch_dir):
    """Compare completed arms using participant means, not independent trial counts."""
    batch_dir = Path(batch_dir)
    roots = [batch_dir / group for group in ("baseline", "no_trial_kd")]
    manifests = [json.loads((root / "experiment_manifest.json").read_text()) for root in roots]
    if manifests[0]["payload"]["protocol_sha256"] != manifests[1]["payload"]["protocol_sha256"]:
        raise ValueError("Cannot compare arms with different protocols")
    for root, manifest in zip(roots, manifests):
        completion = json.loads((root / "COMPLETED.json").read_text())
        if completion["experiment_sha256"] != manifest["sha256"]:
            raise ValueError("Arm completion does not match experiment manifest")
    audit_validate_comparison(manifests[0]["payload"]["config"], manifests[1]["payload"]["config"])
    if [m["payload"]["config"]["KD_TRIAL_WEIGHT"] for m in manifests] != [.15, 0.0]:
        raise ValueError("Unexpected trial-distillation weights")

    def read(path):
        with path.open(encoding="utf-8-sig", newline="") as stream:
            return list(csv.DictReader(stream))

    def paired(filename, keys):
        tables = []
        for root in roots:
            rows = read(root / filename)
            table = {tuple(row[k] for k in keys): row for row in rows}
            if len(table) != len(rows):
                raise ValueError(f"Duplicate comparison key in {filename}")
            tables.append(table)
        if tables[0].keys() != tables[1].keys():
            raise ValueError(f"Arms have different records in {filename}")
        return [(tables[0][key], tables[1][key]) for key in sorted(tables[0])]

    subject_errors = {}
    for base, control in paired("v3_trial_predictions.csv", ("trial_id", "model", "target")):
        if (base["subject"], base["task"], base["fold"], base["group"], base["side"]) != (
                control["subject"], control["task"], control["fold"], control["group"], control["side"]):
            raise ValueError("Mismatched trial metadata between arms")
        truth = float(base["truth"])
        if truth != float(control["truth"]):
            raise ValueError("Mismatched trial truth between arms")
        # The teacher and direct model are restored from the same baseline checkpoint.
        if base["model"] in ("Teacher", "Student_Direct") and not np.isclose(
                float(base["pred"]), float(control["pred"]), rtol=1e-5, atol=1e-7):
            raise ValueError("Shared model predictions changed between arms")
        for task in ("ALL_TASKS", base["task"]):
            key = (task, base["target"], base["model"], base["subject"])
            errors = subject_errors.setdefault(key, [[], []])
            errors[0].append(abs(truth - float(base["pred"])))
            errors[1].append(abs(truth - float(control["pred"])))
    subject_rows = []
    for (task, target, model, subject), errors in sorted(subject_errors.items()):
        x, y = [float(np.mean(v)) for v in errors]
        subject_rows.append(dict(task=task, target=target, model=model, subject=subject,
                                 baseline_mae=x, no_trial_kd_mae=y, delta_control_minus_baseline=y-x))
    grouped = {}
    for row in subject_rows:
        grouped.setdefault((row["task"], row["target"], row["model"]), []).append(row)
    trial_rows = []
    for (task, target, model), rows in sorted(grouped.items()):
        x, y = [float(np.mean([r[k] for r in rows])) for k in ("baseline_mae", "no_trial_kd_mae")]
        trial_rows.append(dict(task=task, target=target, model=model, n_subjects=len(rows),
                               baseline_mae=x, no_trial_kd_mae=y, delta_control_minus_baseline=y-x,
                               improved_subjects=sum(r["no_trial_kd_mae"] < r["baseline_mae"] for r in rows)))
    out = batch_dir / "comparison"
    audit_write_csv(out / "paired_trial_comparison.csv", trial_rows)
    audit_write_csv(out / "paired_subject_errors.csv", subject_rows)
    dense_rows = []
    dense_metrics = ("td_curve_mae_m", "td_curve_r", "wspeed_curve_mae_m_s",
                     "wspeed_curve_r", "phase_acc", "phase_macro_f1")
    for base, control in paired("v3_dense_summary.csv", ("task", "model")):
        for metric in dense_metrics:
            x, y = float(base[metric]), float(control[metric])
            dense_rows.append(dict(task=base["task"], model=base["model"], metric=metric,
                                   baseline=x, no_trial_kd=y, delta_control_minus_baseline=y-x,
                                   higher_is_better=metric.endswith("_r") or metric.startswith("phase_")))
    audit_write_csv(out / "paired_dense_comparison.csv", dense_rows)
    readout_rows = []
    for base, control in paired("v3_hybrid_readout_summary.csv", ("model",)):
        for metric in ("cohort_bal_acc", "lca_mae", "lca_spearman"):
            x, y = float(base[metric]), float(control[metric])
            readout_rows.append(dict(model=base["model"], metric=metric, baseline=x, no_trial_kd=y,
                                     delta_control_minus_baseline=y-x, exploratory=True))
    audit_write_csv(out / "paired_readout_comparison.csv", readout_rows)
    primary = next(r for r in trial_rows if r["task"] == "BA" and r["target"] == "wrist_path_m"
                   and r["model"] == "Student_KD")
    audit_write_json(out / "primary_result.json", dict(primary,
        interpretation="Negative delta means lower wrist-path MAE after disabling trial KD; descriptive single-seed comparison",
        protocol_sha256=manifests[0]["payload"]["protocol_sha256"]))
    audit_write_json(batch_dir / "PAIR_COMPLETED.json", {
        "arms": {root.name: audit_file_hash(root / "COMPLETED.json") for root in roots},
        "comparison": {p.name: audit_file_hash(p) for p in sorted(out.glob("*")) if p.is_file()}})
    return primary
