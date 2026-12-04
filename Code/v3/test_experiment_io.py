"""Synthetic infrastructure checks: no optimization steps, no research training."""

import ast
import copy
import hashlib
import json
import random
from pathlib import Path

import numpy as np
import pandas as pd
import pytest
import torch
from torch import nn
from torch.nn.utils.rnn import pack_padded_sequence, pad_packed_sequence
from sklearn.model_selection import StratifiedKFold

import experiment_io as audit

HERE = Path(__file__).resolve().parent


def notebook_namespace(tmp_path):
    nb = json.loads((HERE / "Colab_Multitask_Distill_v3_1.ipynb").read_text())
    ns = dict(vars(audit))
    ns.update(np=np, pd=pd, torch=torch, nn=nn, random=random, DEVICE=torch.device("cpu"), HZ=50,
              pack_padded_sequence=pack_padded_sequence, pad_packed_sequence=pad_packed_sequence,
              OUT_DIR=tmp_path, StratifiedKFold=StratifiedKFold)
    for cell in nb["cells"]:
        if cell["cell_type"] == "code":
            # Define notebook functions/classes; do not execute its data or training cells.
            nodes = [n for n in ast.parse("".join(cell["source"])).body
                     if isinstance(n, (ast.FunctionDef, ast.ClassDef)) and not n.name.startswith("audit_")]
            if nodes:
                exec(compile(ast.Module(body=nodes, type_ignores=[]), "<v3.1-test>", "exec"), ns)
    return ns


def scalers():
    return {"common9": (np.zeros(9, np.float32), np.ones(9, np.float32)),
            "phys": (np.zeros(2), np.zeros(2), np.ones(2)),
            "dense_sd": np.array([0.1, 0.5], np.float32)}


def checkpoint(identity):
    stats = dict(best_epoch=1, epochs_ran=2, history=[{"epoch": 1}, {"epoch": 2}])
    return dict(schema=audit.AUDIT_SCHEMA, identity=identity, scalers=scalers(),
                teacher={"w": torch.ones(1)}, student_direct={"w": torch.ones(1)},
                student_kd={"w": torch.ones(1)}, projector={"w": torch.ones(1)},
                training={name: copy.deepcopy(stats) for name in ("Teacher", "Student_Direct", "Student_KD")})


def test_original_v3_preserved_and_standalone_helper_in_sync():
    original = HERE / "Colab_Multitask_Distill_v3.ipynb"
    assert hashlib.sha256(original.read_bytes()).hexdigest() == "e319bd932a40e03e9454c641d27bdcfe8c4b8bcdb38fe5157b6329ce06a58e34"
    nb = json.loads((HERE / "Colab_Multitask_Distill_v3_1.ipynb").read_text())
    helper = (HERE / "experiment_io.py").read_text()
    assert any("".join(c["source"]) == helper for c in nb["cells"])
    for cell in nb["cells"]:
        if cell["cell_type"] == "code":
            ast.parse("".join(cell["source"]))
            assert cell["outputs"] == [] and cell["execution_count"] is None


def test_manifest_refuses_parameter_change_without_overwrite(tmp_path):
    path = tmp_path / "manifest.json"
    original = {"seed": 3201, "KD_TRIAL_WEIGHT": 0.15}
    audit.audit_freeze(path, original)
    before = path.read_bytes()
    assert audit.audit_freeze(path, original) == audit.audit_hash(original)
    with pytest.raises(ValueError, match="Identity mismatch"):
        audit.audit_freeze(path, dict(original, KD_TRIAL_WEIGHT=0))
    assert path.read_bytes() == before


@pytest.mark.parametrize("field", ["config", "data", "fold", "code", "calibration", "environment"])
def test_checkpoint_rejects_changed_identity(tmp_path, field):
    identity = {x: "original" for x in ("config", "data", "fold", "code", "calibration", "environment")}
    path = tmp_path / "fold.pt"
    audit.audit_save_checkpoint(path, checkpoint(identity))
    changed = dict(identity, **{field: "changed"})
    with pytest.raises(ValueError, match="identity mismatch"):
        audit.audit_load_checkpoint(path, changed, scalers())


def test_checkpoint_roundtrip_and_changed_scaler_rejected(tmp_path):
    identity = {"hash": "same"}
    path = tmp_path / "fold.pt"
    audit.audit_save_checkpoint(path, checkpoint(identity))
    restored = audit.audit_load_checkpoint(path, identity, scalers())
    assert torch.equal(restored["teacher"]["w"], torch.ones(1))
    assert restored["training"]["Teacher"]["best_epoch"] == 1
    changed = scalers()
    changed["dense_sd"] *= 2
    with pytest.raises(ValueError, match="scalers differ"):
        audit.audit_load_checkpoint(path, identity, changed)
    audit.audit_save_scalers(tmp_path / "scalers.npz", scalers())
    with np.load(tmp_path / "scalers.npz", allow_pickle=False) as saved:
        np.testing.assert_array_equal(saved["common9__0"], np.zeros(9))


def test_legacy_and_incomplete_checkpoint_rejected(tmp_path):
    path = tmp_path / "legacy.pt"
    torch.save({"teacher": {}, "tasks": ["BA"]}, path)
    with pytest.raises(ValueError, match="identity mismatch"):
        audit.audit_load_checkpoint(path, {}, scalers())
    payload = checkpoint({})
    payload["training"]["Student_KD"].pop("history")
    torch.save(payload, path)
    with pytest.raises(ValueError, match="training history"):
        audit.audit_load_checkpoint(path, {}, scalers())


def test_failed_atomic_write_retains_existing_and_cleans_tmp(tmp_path):
    path = tmp_path / "weights.pt"
    path.write_bytes(b"original")
    def broken(tmp):
        tmp.write_bytes(b"incomplete")
        raise RuntimeError("interrupted")
    with pytest.raises(RuntimeError, match="interrupted"):
        audit.audit_atomic(path, broken)
    assert path.read_bytes() == b"original"
    assert list(tmp_path.iterdir()) == [path]


def test_comparison_allows_only_declared_factor():
    base = {"KD_TRIAL_WEIGHT": .15, "LR": .0015, "SEED": 3201}
    audit.audit_validate_comparison(base, dict(base, KD_TRIAL_WEIGHT=0))
    for key, value in (("LR", .003), ("SEED", 1)):
        with pytest.raises(ValueError, match="outside"):
            audit.audit_validate_comparison(base, dict(base, **{key: value}))


def test_code_hash_ignores_cell_location_but_detects_changed_logic():
    left, right, changed = {}, {}, {}
    exec(compile("def f(x):\n return x + 1\n", "cell1", "exec"), left)
    exec(compile("\n\ndef f(x):\n return x + 1\n", "cell9", "exec"), right)
    exec(compile("def f(x):\n return x + 2\n", "cell1", "exec"), changed)
    assert audit.audit_code_hash(left, ["f"]) == audit.audit_code_hash(right, ["f"])
    assert audit.audit_code_hash(left, ["f"]) != audit.audit_code_hash(changed, ["f"])


def test_executed_sources_detect_top_level_workflow_changes():
    history = [f"# === Cell {i}：example\nx = {i}\n" for i in (2, 3, 4)]
    original = audit.audit_executed_sources(history)
    changed = history + ["# === Cell 4：example\nx = 999\n"]
    assert original["sha256"] != audit.audit_executed_sources(changed)["sha256"]
    with pytest.raises(ValueError, match="Missing executed"):
        audit.audit_executed_sources(history[:2])


def test_ipython_history_contains_current_cell_before_identity_check(tmp_path, monkeypatch):
    monkeypatch.setenv("IPYTHONDIR", str(tmp_path / "ipython"))
    shell_class = pytest.importorskip("IPython.core.interactiveshell").InteractiveShell
    shell = shell_class()
    shell.user_ns["capture"] = audit.audit_executed_sources
    for source in ("# === Cell 2：preprocess\nx = 2", "# === Cell 3：model\nx = 3",
                   "# === Cell 4：training\nrecord = capture(_ih)"):
        result = shell.run_cell(source, store_history=True)
        assert result.success
    assert len(shell.user_ns["record"]["sha256"]) == 64


def test_actual_notebook_logic_fingerprint_is_serializable_and_stable(tmp_path):
    nb = json.loads((HERE / "Colab_Multitask_Distill_v3_1.ipynb").read_text())
    train_ast = ast.parse("".join(nb["cells"][5]["source"]))
    names = next(ast.literal_eval(n.value) for n in train_ast.body if isinstance(n, ast.Assign)
                 and any(isinstance(t, ast.Name) and t.id == "LOGIC_NAMES" for t in n.targets))
    one, two = notebook_namespace(tmp_path), notebook_namespace(tmp_path / "other")
    assert audit.audit_code_hash(one, names) == audit.audit_code_hash(two, names)


def test_notebook_folds_are_subject_disjoint_and_deterministic(tmp_path):
    ns = notebook_namespace(tmp_path)
    subjects = np.array([f"{g}{i:02d}" for g in ("HS", "ST") for i in range(1, 11) for _ in range(2)])
    uids = np.array([f"{s}_{i % 2}" for i, s in enumerate(subjects)])
    ns.update(SUBJECTS=subjects, UIDS=uids, SEED=3201, N_FOLDS=5)
    first, second = ns["make_fold_plan"](), ns["make_fold_plan"]()
    assert first == second
    assert len({s for fold in first for s in fold["test_subjects"]}) == 20
    for fold in first:
        assert len(fold["fit_subjects"]) == 14
        assert len(fold["validation_subjects"]) == 2
        assert len(fold["test_subjects"]) == 4
    invalid = copy.deepcopy(first[0])
    invalid["test_trial_ids"].append(invalid["fit_trial_ids"][0])
    with pytest.raises(ValueError, match="Overlapping"):
        audit.audit_validate_fold(invalid, uids)


def test_dense_export_excludes_padding_and_preserves_units(tmp_path):
    lengths = [3, 2]
    pred = np.full((2, 4, 2), np.nan)
    truth = np.full_like(pred, np.nan)
    prob = np.full((2, 4, 3), np.nan)
    labels = np.full((2, 4), -100)
    for i, length in enumerate(lengths):
        pred[i, :length] = [.12, .34]
        truth[i, :length] = [.10, .30]
        prob[i, :length] = [.1, .7, .2]
        labels[i, :length] = 1
    path = tmp_path / "frames.npz"
    audit.audit_export_dense(path, [{"trial_id": "a"}, {"trial_id": "b"}], lengths,
                             pred, truth, prob, labels, np.zeros((2, 3)), 50)
    with np.load(path, allow_pickle=False) as saved:
        np.testing.assert_array_equal(saved["offsets"], [0, 3, 5])
        np.testing.assert_allclose(saved["time_s"], [0, .02, .04, 0, .02])
        np.testing.assert_allclose(saved["pred_dense"], np.tile([.12, .34], (5, 1)))
        np.testing.assert_array_equal(saved["phase_pred"], np.ones(5))


def test_real_notebook_forward_export_without_training(tmp_path):
    ns = notebook_namespace(tmp_path)
    rng = np.random.default_rng(3201)
    n, t = 2, 9
    ns.update(LENGTHS=np.array([9, 7]), PHYS_X=np.ones((n, 2), np.float32),
              NONLIN_IDX=[0, 1, 2], TARGETS_RAW=np.ones((n, 3), np.float32),
              TASK_IDS=np.array([0, 1]), HZ=50,
              TRIAL_MANIFEST=[{"trial_id": "a"}, {"trial_id": "b"}])
    for name, ch in (("COMMON9", 9), ("OPTICAL15", 15), ("EMG6", 6), ("EMG12", 12), ("DENSE2", 2)):
        ns[name] = rng.uniform(size=(n, t, ch)).astype(np.float32)
    ns["PHASE_LBL"] = np.zeros((n, t), dtype=np.int64)
    ns["PHASE_LBL"][1, 7:] = -100
    scale = dict(scalers(), optical15=(np.zeros(15, np.float32), np.ones(15, np.float32)),
                 y_trial=(np.zeros(3, np.float32), np.ones(3, np.float32)))
    model = ns["DenseJointSemanticNet"](9, 6, 3, 4, 8, 3, 2, True, 0)
    model.eval()
    with torch.no_grad():
        result = ns["predict_model"](model, np.arange(n), scale, "common9", "emg6",
                                     export_fold=1, export_model="Student_KD")
    assert result[0].shape == (2, 3)
    with np.load(tmp_path / "frame_predictions/fold_01_Student_KD.npz", allow_pickle=False) as saved:
        np.testing.assert_allclose(saved["pred_dense"], np.concatenate([result[1][0, :9], result[1][1, :7]]))
        assert saved["trial_embeddings"].shape == (2, 24)
        assert len(saved["phase_prob"]) == 16


def test_paired_queue_is_sequential_and_cleans_between_arms():
    events = []
    def run(group):
        events.append(group)
        return group
    result = audit.audit_run_groups(["baseline", "no_trial_kd"], run, lambda: events.append("cleanup"))
    assert result == ["baseline", "no_trial_kd"]
    assert events == ["baseline", "cleanup", "no_trial_kd", "cleanup"]


def test_paired_queue_stops_after_baseline_failure():
    events = []
    def broken(group):
        events.append(group)
        raise RuntimeError("baseline interrupted")
    with pytest.raises(RuntimeError, match="interrupted"):
        audit.audit_run_groups(["baseline", "no_trial_kd"], broken, lambda: events.append("cleanup"))
    assert events == ["baseline", "cleanup"]


def make_pair_fixture(tmp_path):
    subjects = ["HS01", "HS01", "ST01"]
    base_errors, control_errors = [.1, .3, .4], [.05, .05, .2]
    for group, weight, errors in (("baseline", .15, base_errors), ("no_trial_kd", 0, control_errors)):
        out = tmp_path / group
        config = dict(SEED=3201, KD_TRIAL_WEIGHT=weight)
        sha = audit.audit_freeze(out / "experiment_manifest.json", dict(config=config, protocol_sha256="same"))
        audit.audit_write_json(out / "COMPLETED.json", dict(experiment_sha256=sha))
        trials = []
        for i, subject in enumerate(subjects):
            for model in ("Teacher", "Student_Direct", "Student_KD"):
                trials.append(dict(trial_id=f"trial_{i}", subject=subject, task="BA", fold=1,
                                   group="healthy" if subject.startswith("HS") else "affected",
                                   side="RX", model=model, target="wrist_path_m", truth=1,
                                   pred=1 + (errors[i] if model == "Student_KD" else .25)))
        audit.audit_write_csv(out / "v3_trial_predictions.csv", trials)
        audit.audit_write_csv(out / "v3_dense_summary.csv", [dict(task="BA", model="Student_KD",
            td_curve_mae_m=.1, td_curve_r=.8, wspeed_curve_mae_m_s=.1,
            wspeed_curve_r=.8, phase_acc=.9, phase_macro_f1=.9)])
        audit.audit_write_csv(out / "v3_hybrid_readout_summary.csv", [dict(model="Student_KD_emb",
            cohort_bal_acc=.8, lca_mae=.6, lca_spearman=.7)])


def test_paired_comparison_uses_subject_means_and_checks_shared_predictions(tmp_path):
    make_pair_fixture(tmp_path)
    primary = audit.audit_compare_groups(tmp_path)
    assert primary["n_subjects"] == 2
    assert primary["baseline_mae"] == pytest.approx(.3)
    assert primary["no_trial_kd_mae"] == pytest.approx(.125)
    assert primary["delta_control_minus_baseline"] == pytest.approx(-.175)
    assert (tmp_path / "PAIR_COMPLETED.json").exists()
    path = tmp_path / "no_trial_kd/v3_trial_predictions.csv"
    text = path.read_text(encoding="utf-8-sig").replace("1.25", "1.99")
    path.write_text(text, encoding="utf-8-sig")
    with pytest.raises(ValueError, match="Shared model predictions changed"):
        audit.audit_compare_groups(tmp_path)


def test_actual_control_branch_reuses_common_weights_and_leaves_kd_initial(tmp_path):
    nb = json.loads((HERE / "Colab_Multitask_Distill_v3_1.ipynb").read_text())
    tree = ast.parse("".join(nb["cells"][5]["source"]))
    branch = next(node for node in ast.walk(tree) if isinstance(node, ast.If)
                  and ast.unparse(node.test) == "EXPERIMENT_ARM == 'baseline'")
    teacher, direct, kd = [nn.Linear(2, 1) for _ in range(3)]
    before_kd = copy.deepcopy(kd.state_dict())
    common_teacher, common_direct = [nn.Linear(2, 1) for _ in range(2)]
    with torch.no_grad():
        for parameter in common_teacher.parameters(): parameter.fill_(3)
        for parameter in common_direct.parameters(): parameter.fill_(4)
    identity = dict(experiment_sha256="baseline-hash", fold=1)
    payload = checkpoint(identity)
    payload.update(teacher=common_teacher.state_dict(), student_direct=common_direct.state_dict())
    path = tmp_path / "baseline/fold_01.pt"
    audit.audit_save_checkpoint(path, payload)
    ns = dict(vars(audit))
    ns.update(EXPERIMENT_ARM="no_trial_kd", BATCH_DIR=tmp_path,
              checkpoint_identity=dict(identity, experiment_sha256="control-hash"),
              BASELINE_MANIFEST=dict(sha256="baseline-hash"),
              SHARED_BASELINE_CHECKPOINTS={path.name: audit.audit_file_hash(path)},
              fold=1, scalers=scalers(), teacher=teacher, student_direct=direct, student_kd=kd)
    exec(compile(ast.Module(body=[branch], type_ignores=[]), "<control-branch-test>", "exec"), ns)
    for key, value in common_teacher.state_dict().items():
        assert torch.equal(teacher.state_dict()[key], value)
    for key, value in common_direct.state_dict().items():
        assert torch.equal(direct.state_dict()[key], value)
    for key, value in before_kd.items():
        assert torch.equal(kd.state_dict()[key], value)
