#!/usr/bin/env python3
"""Score Muaalem error-detection against known-error samples.

Stdlib only. Reads metadata CSV (one row per sample, `errors_json` column)
and predictions JSONL (one line per sample, `predicted_errors` list).
A predicted error matches a known error when category is equal and
word_index differs by at most --tolerance (default 0). Matching is greedy
one-to-one per sample.

Reports per category: detection recall, precision, Wilson 95% CI;
and false-alarm rate on `correct` samples. This script measures whatever
data it is given; synthetic example data yields synthetic numbers only.
"""
import argparse
import csv
import json
import math
import sys
from collections import defaultdict

CATEGORIES = [
    "word_deletion", "word_insertion", "word_substitution",
    "harakah", "shadda", "madd", "qalqalah", "ikhfa",
]


def wilson(k, n, z=1.96):
    if n == 0:
        return (None, None)
    p = k / n
    denom = 1 + z * z / n
    centre = (p + z * z / (2 * n)) / denom
    half = z * math.sqrt(p * (1 - p) / n + z * z / (4 * n * n)) / denom
    return (max(0.0, centre - half), min(1.0, centre + half))


def load_metadata(path):
    samples = {}
    with open(path, newline="", encoding="utf-8") as f:
        for row in csv.DictReader(f):
            sid = (row.get("sample_id") or "").strip()
            if not sid:
                continue
            raw = (row.get("errors_json") or "[]").strip() or "[]"
            try:
                errors = json.loads(raw)
            except json.JSONDecodeError as e:
                raise SystemExit(f"{sid}: errors_json is not valid JSON: {e}")
            samples[sid] = {
                "category": (row.get("category") or "").strip(),
                "errors": errors,
                "status": (row.get("adjudication_status") or "").strip(),
            }
    return samples


def load_predictions(path):
    preds = {}
    with open(path, encoding="utf-8") as f:
        for lineno, line in enumerate(f, 1):
            line = line.strip()
            if not line:
                continue
            try:
                obj = json.loads(line)
            except json.JSONDecodeError as e:
                raise SystemExit(f"predictions line {lineno}: invalid JSON: {e}")
            sid = obj.get("sample_id")
            if not sid:
                raise SystemExit(f"predictions line {lineno}: missing sample_id")
            preds[sid] = obj.get("predicted_errors") or []
    return preds


def match_sample(known, predicted, tolerance):
    """Return (matched_known_idx, matched_pred_idx) via greedy one-to-one."""
    used_pred = set()
    matched_known = set()
    for ki, k in enumerate(known):
        for pi, p in enumerate(predicted):
            if pi in used_pred:
                continue
            if p.get("category") != k.get("category"):
                continue
            kw, pw = k.get("word_index"), p.get("word_index")
            if kw is None or pw is None or abs(int(kw) - int(pw)) <= tolerance:
                matched_known.add(ki)
                used_pred.add(pi)
                break
    return matched_known, used_pred


def score(metadata, predictions, tolerance=0, only_accepted=False):
    stats = {c: {"known": 0, "detected": 0, "predicted": 0, "pred_correct": 0}
              for c in CATEGORIES}
    unknown_categories = defaultdict(int)
    correct_total = 0
    correct_with_alarm = 0
    false_alarms = 0
    false_alarms_by_cat = defaultdict(int)
    missing_predictions = []
    scored = 0

    for sid, sample in metadata.items():
        if only_accepted and sample["status"] != "accepted":
            continue
        if sid not in predictions:
            missing_predictions.append(sid)
            continue
        scored += 1
        known = sample["errors"]
        predicted = predictions[sid]
        matched_known, matched_pred = match_sample(known, predicted, tolerance)

        for ki, k in enumerate(known):
            cat = k.get("category")
            if cat not in stats:
                unknown_categories[cat] += 1
                continue
            stats[cat]["known"] += 1
            if ki in matched_known:
                stats[cat]["detected"] += 1
        for pi, p in enumerate(predicted):
            cat = p.get("category")
            if cat not in stats:
                unknown_categories[cat] += 1
                continue
            stats[cat]["predicted"] += 1
            if pi in matched_pred:
                stats[cat]["pred_correct"] += 1

        if not known:  # correct/control sample
            correct_total += 1
            if predicted:
                correct_with_alarm += 1
            false_alarms += len(predicted)
            for p in predicted:
                false_alarms_by_cat[p.get("category")] += 1

    per_category = {}
    for cat in CATEGORIES:
        s = stats[cat]
        recall = s["detected"] / s["known"] if s["known"] else None
        precision = s["pred_correct"] / s["predicted"] if s["predicted"] else None
        lo, hi = wilson(s["detected"], s["known"])
        per_category[cat] = {
            **s,
            "recall": recall,
            "recall_wilson95": [lo, hi],
            "precision": precision,
        }

    far = correct_with_alarm / correct_total if correct_total else None
    lo, hi = wilson(correct_with_alarm, correct_total)
    return {
        "samples_scored": scored,
        "missing_predictions": missing_predictions,
        "extra_predictions": sorted(set(predictions) - set(metadata)),
        "unknown_categories": dict(unknown_categories),
        "tolerance_word_index": tolerance,
        "per_category": per_category,
        "false_alarm": {
            "correct_samples": correct_total,
            "correct_with_alarm": correct_with_alarm,
            "rate": far,
            "rate_wilson95": [lo, hi],
            "alarms_per_correct_sample": (
                false_alarms / correct_total if correct_total else None),
            "by_category": dict(false_alarms_by_cat),
        },
    }


def fmt(x):
    return "  n/a " if x is None else f"{x:6.1%}"


def print_report(report, synthetic):
    if synthetic:
        print("WARNING: SYNTHETIC example data - these numbers test the "
              "script only, they are NOT model accuracy.\n")
    print(f"samples scored: {report['samples_scored']}  "
          f"tolerance: ±{report['tolerance_word_index']} word")
    if report["missing_predictions"]:
        print(f"missing predictions: {report['missing_predictions']}")
    if report["extra_predictions"]:
        print(f"extra predictions (no metadata): {report['extra_predictions']}")
    if report["unknown_categories"]:
        print(f"unknown categories ignored: {report['unknown_categories']}")
    print(f"\n{'category':<20}{'known':>6}{'detected':>10}{'recall':>9}"
          f"{'Wilson95':>18}{'precision':>11}")
    for cat, s in report["per_category"].items():
        lo, hi = s["recall_wilson95"]
        ci = "n/a" if lo is None else f"[{lo:.1%}, {hi:.1%}]"
        print(f"{cat:<20}{s['known']:>6}{s['detected']:>10}"
              f"{fmt(s['recall']):>9}{ci:>18}{fmt(s['precision']):>11}")
    fa = report["false_alarm"]
    lo, hi = fa["rate_wilson95"]
    ci = "n/a" if lo is None else f"[{lo:.1%}, {hi:.1%}]"
    print(f"\nfalse alarm on correct samples: {fa['correct_with_alarm']}/"
          f"{fa['correct_samples']} = {fmt(fa['rate']).strip()} {ci}, "
          f"alarms/sample: {fa['alarms_per_correct_sample']}, "
          f"by category: {fa['by_category']}")


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--metadata", required=True)
    ap.add_argument("--predictions", required=True)
    ap.add_argument("--tolerance", type=int, default=0,
                    help="allowed word_index distance (default 0; document if used)")
    ap.add_argument("--only-accepted", action="store_true",
                    help="score only adjudication_status=accepted samples")
    ap.add_argument("--out", help="also write JSON report to this path")
    args = ap.parse_args(argv)

    metadata = load_metadata(args.metadata)
    predictions = load_predictions(args.predictions)
    synthetic = any(sid.startswith("SYNTHETIC") for sid in metadata)
    report = score(metadata, predictions, args.tolerance, args.only_accepted)
    report["synthetic_data"] = synthetic
    print_report(report, synthetic)
    if args.out:
        with open(args.out, "w", encoding="utf-8") as f:
            json.dump(report, f, ensure_ascii=False, indent=2)
    return 0


if __name__ == "__main__":
    sys.exit(main())
