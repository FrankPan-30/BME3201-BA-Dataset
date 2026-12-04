"""Audit saved V3 predictions and write reproducible tables. This script performs no training."""

import argparse
import csv
import json
from collections import Counter, defaultdict
from pathlib import Path

import numpy as np
from scipy.stats import rankdata

MODELS = ('Teacher', 'Student_Direct', 'Student_KD', 'InFold_Ridge_Phys')
TASKS = ('ALL_TASKS', 'BA', 'HM', 'HH')
DENSE = ('td_curve_mae_m', 'td_curve_r', 'wspeed_curve_mae_m_s',
         'wspeed_curve_r', 'phase_acc', 'phase_macro_f1')


def read(path):
    with path.open(encoding='utf-8-sig', newline='') as file:
        return list(csv.DictReader(file))


def write(path, rows):
    if not rows:
        raise ValueError('Empty analysis table: ' + str(path))
    with path.open('w', encoding='utf-8-sig', newline='') as file:
        writer = csv.DictWriter(file, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)


def subject_values(rows, metric, *, errors=False):
    values = defaultdict(list)
    for row in rows:
        value = abs(float(row['truth']) - float(row['pred'])) if errors else float(row[metric])
        if np.isfinite(value):
            values[row['subject']].append(value)
    return {subject: float(np.mean(values)) for subject, values in values.items()}


def subset(rows, task, model, target=None, group='all'):
    return [r for r in rows if (task == 'ALL_TASKS' or r['task'] == task)
            and r['model'] == model and (target is None or r['target'] == target)
            and (group == 'all' or r['group'] == group)]


def paired_row(task, target, group, direct, kd, higher=False):
    if direct.keys() != kd.keys() or not direct:
        raise ValueError(f'Unpaired comparison {task}/{target}/{group}')
    subjects = sorted(direct)
    delta = np.array([kd[s] - direct[s] for s in subjects])
    rng = np.random.default_rng(3201)
    draws = rng.choice(delta, size=(20000, len(delta)), replace=True).mean(axis=1)
    low, high = np.quantile(draws, (.025, .975))
    wins = delta > 0 if higher else delta < 0
    return dict(task=task, metric=target, group=group, n_subjects=len(subjects),
                direct_mean=float(np.mean(list(direct.values()))),
                kd_mean=float(np.mean(list(kd.values()))), delta_kd_minus_direct=float(delta.mean()),
                conditional_bootstrap_low=float(low), conditional_bootstrap_high=float(high),
                kd_improved_subjects=int(wins.sum()), higher_is_better=higher)


def classify(rows):
    results = []
    for model in sorted({r['model'] for r in rows}):
        selected = [r for r in rows if r['model'] == model]
        assert len({r['subject'] for r in selected}) == len(selected) == 20
        truth = np.array([int(r['truth']) for r in selected])
        prob = np.array([float(r['prob']) for r in selected])
        pred = prob >= .5
        tp, tn = int(np.sum(pred & (truth == 1))), int(np.sum(~pred & (truth == 0)))
        fp, fn = int(np.sum(pred & (truth == 0))), int(np.sum(~pred & (truth == 1)))
        sensitivity, specificity = tp / (tp + fn), tn / (tn + fp)
        n1, n0 = int(truth.sum()), int((truth == 0).sum())
        auc = (rankdata(prob)[truth == 1].sum() - n1 * (n1 + 1) / 2) / (n1 * n0)
        results.append(dict(model=model, n_subjects=len(selected), true_positive=tp,
                            false_negative=fn, true_negative=tn, false_positive=fp,
                            sensitivity=sensitivity, specificity=specificity,
                            balanced_accuracy=(sensitivity+specificity)/2, roc_auc=float(auc)))
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, default=Path(__file__).resolve().parents[2] /
                        'model_results/colab_distill_v3_BA_HM_HH_emg6')
    args = parser.parse_args()
    source = args.source
    if not source.is_dir():
        raise FileNotFoundError(source)
    out = source / 'results'
    out.mkdir(exist_ok=True)
    trials = read(source / 'v3_trial_predictions.csv')
    dense = read(source / 'v3_dense_trial_metrics.csv')
    published_trial = read(source / 'v3_trial_summary.csv')
    published_dense = read(source / 'v3_dense_summary.csv')
    hybrid = read(source / 'v3_hybrid_readout_summary.csv')
    cohort = classify(read(source / 'v3_cohort_probe.csv'))
    folds = defaultdict(set)
    for row in trials + dense:
        folds[row['subject']].add(row['fold'])
    assert len(folds) == 20 and all(len(v) == 1 for v in folds.values())
    assert len(trials) == 5256 and len(dense) == 1314
    assert Counter(r['task'] for r in dense if r['model'] == 'Teacher') == {'BA':149, 'HM':145, 'HH':144}
    trial_summary, subjects, trial_pairs, dense_summary, dense_pairs = [], [], [], [], []
    targets = sorted({r['target'] for r in trials})
    for task in TASKS:
        for target in targets:
            for model in MODELS:
                scores = subject_values(subset(trials, task, model, target), '', errors=True)
                trial_summary.append(dict(task=task, target=target, model=model,
                                          n_subjects=len(scores), macro_mae=float(np.mean(list(scores.values())))))
                for subject, value in scores.items():
                    subjects.append(dict(task=task, metric=target, model=model, subject=subject,
                                         fold=next(iter(folds[subject])), value=value))
            for group in ('all', 'healthy', 'affected', 'nonaffected'):
                direct = subject_values(subset(trials, task, 'Student_Direct', target, group), '', errors=True)
                kd = subject_values(subset(trials, task, 'Student_KD', target, group), '', errors=True)
                trial_pairs.append(paired_row(task, target, group, direct, kd))
        for model in MODELS[:3]:
            rows = subset(dense, task, model)
            scores = {metric: subject_values(rows, metric) for metric in DENSE}
            dense_summary.append(dict(task=task, model=model, **{k:float(np.mean(list(v.values()))) for k,v in scores.items()}))
        for metric in DENSE:
            for group in ('all', 'affected'):
                direct = subject_values(subset(dense, task, 'Student_Direct', group=group), metric)
                kd = subject_values(subset(dense, task, 'Student_KD', group=group), metric)
                dense_pairs.append(paired_row(task, metric, group, direct, kd,
                                              higher=metric.endswith('_r') or metric.startswith('phase_')))
    actual = {(r['task'], r['target'], r['model']):r for r in trial_summary}
    for row in published_trial:
        recomputed = actual[(row['task'], row['target'], row['model'])]
        assert recomputed['n_subjects'] == int(row['n_subjects'])
        assert abs(recomputed['macro_mae']-float(row['macro_mae'])) < 1e-10
    actual_dense = {(r['task'],r['model']):r for r in dense_summary}
    for row in published_dense:
        assert all(abs(actual_dense[(row['task'],row['model'])][k]-float(row[k])) < 1e-10 for k in DENSE)
    for row in hybrid:
        checked = next(r for r in cohort if r['model'] == row['model'])
        assert abs(checked['balanced_accuracy']-float(row['cohort_bal_acc'])) < 1e-10
    for name, data in (('trial_summary_verified.csv', trial_summary), ('dense_summary_verified.csv', dense_summary),
                       ('subject_trial_errors.csv', subjects), ('kd_paired_trial.csv',trial_pairs),
                       ('kd_paired_dense.csv',dense_pairs), ('cohort_verified.csv',cohort)):
        write(out/name, data)
    verification = dict(trial_rows=len(trials), dense_rows=len(dense), subjects=len(folds),
                        valid_trials=438, all_published_mae_f1_verified=True,
                        cohort_threshold=.5, seed=3201, bootstrap_replicates=20000,
                        bootstrap_scope='conditional on saved five-fold models; participant resampling, no retraining',
                        limitations=['No trial_id in uploaded per-trial tables',
                                     'No individual L_CA prediction table uploaded',
                                     'No real-IMU validation in this result archive'])
    (out/'verification.json').write_text(json.dumps(verification,ensure_ascii=False,indent=2),encoding='utf-8')
    print('Verified published tables. Analysis saved to', out)


if __name__ == '__main__':
    main()
