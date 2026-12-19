#!/usr/bin/env python3
"""Score Muaalem error-detection against known-error samples (Hafs only).

Stdlib only. Reads metadata CSV (one row per sample, `errors_json` column)
and predictions JSONL (one line per sample, `predicted_errors` list).
A predicted error matches a known error when category is equal and
word_index differs by at most --tolerance (default 0). Matching is
maximum one-to-one per sample (not greedy).

Integrity rules (a bad row must never silently inflate a number):
- Non-Hafs samples are excluded and listed, never scored: AI correction
  is Hafs-only, so a correct riwaya difference must not count as an error.
- Samples whose `category` column disagrees with `errors_json`
  (e.g. category=correct but errors listed, or an error category with an
  empty list) are excluded as invalid and listed with the reason.
- A known error must carry an integer word_index >= 0. A predicted error
  with word_index=null (the backend legitimately emits unlocated errors)
  never matches; it is counted in `unlocated_predictions` and still
  counts against precision / false-alarm.
- Duplicate sample_id in either file is a hard error, not an overwrite.

This script measures whatever data it is given; synthetic example data
yields synthetic numbers only. It makes no accuracy claim by itself.
"""
import argparse
import csv
import json
import math
import sys
from collections import Counter, defaultdict

CATEGORIES = [
    "word_deletion", "word_insertion", "word_substitution",
    "harakah", "shadda", "madd", "qalqalah", "ikhfa",
]
ALL_CATEGORIES = CATEGORIES + ["correct"]

DISCLAIMER = (
    "Numbers describe only the dataset scored here. They are model "
    "accuracy only if the samples are real, consented, adjudicator-"
    "accepted Hafs recitation (see COLLECTION.md); synthetic or "
    "template data yields script-test numbers, not accuracy."
)


def wilson(k, n, z=1.96):
    if n == 0:
        return (None, None)
    p = k / n
    denom = 1 + z * z / n
    centre = (p + z * z / (2 * n)) / denom
    half = z * math.sqrt(p * (1 - p) / n + z * z / (4 * n * n)) / denom
    return (max(0.0, centre - half), min(1.0, centre + half))


def _is_word_index(v):
    return isinstance(v, int) and not isinstance(v, bool) and v >= 0


def _check_error_list(errors, where, *, require_index):
    if not isinstance(errors, list):
        raise SystemExit(f"{where}: errors must be a JSON list")
    for i, e in enumerate(errors):
        if not isinstance(e, dict):
            raise SystemExit(f"{where}: error #{i} is not a JSON object")
        if not isinstance(e.get("category"), str) or not e["category"]:
            raise SystemExit(f"{where}: error #{i} has no category string")
        wi = e.get("word_index")
        if require_index and not _is_word_index(wi):
            raise SystemExit(
                f"{where}: error #{i} word_index must be an integer >= 0, "
                f"got {wi!r}")
        if wi is not None and not _is_word_index(wi):
            raise SystemExit(
                f"{where}: error #{i} word_index must be null or an "
                f"integer >= 0, got {wi!r}")


def load_metadata(path):
    samples = {}
    with open(path, newline="", encoding="utf-8-sig") as f:
        reader = csv.DictReader(f)
        required = {"sample_id", "category", "errors_json", "riwaya"}
        missing_cols = required - set(reader.fieldnames or [])
        if missing_cols:
            raise SystemExit(
                f"metadata missing required columns: {sorted(missing_cols)}")
        for row in reader:
            sid = (row.get("sample_id") or "").strip()
            if not sid:
                continue
            if sid in samples:
                raise SystemExit(f"duplicate sample_id in metadata: {sid}")
            raw = (row.get("errors_json") or "[]").strip() or "[]"
            try:
                errors = json.loads(raw)
            except json.JSONDecodeError as e:
                raise SystemExit(f"{sid}: errors_json is not valid JSON: {e}")
            _check_error_list(errors, sid, require_index=True)
            samples[sid] = {
                "category": (row.get("category") or "").strip(),
                "errors": errors,
                "status": (row.get("adjudication_status") or "").strip(),
                "riwaya": (row.get("riwaya") or "").strip().lower(),
                "dataset_version": (row.get("dataset_version") or "").strip(),
                "speaker_id": (row.get("speaker_id") or "").strip(),
                "speaker_group": (row.get("speaker_group") or "").strip(),
                "recording_condition":
                    (row.get("recording_condition") or "").strip(),
                "synthetic": _looks_synthetic(row),
            }
    return samples


def _looks_synthetic(row):
    blob = " ".join(str(row.get(k) or "") for k in
                    ("sample_id", "dataset_version", "reference_source",
                     "notes")).upper()
    return "SYNTHETIC" in blob or "TEMPLATE" in blob


def load_predictions(path):
    preds = {}
    with open(path, encoding="utf-8-sig") as f:
        for lineno, line in enumerate(f, 1):
            line = line.strip()
            if not line:
                continue
            try:
                obj = json.loads(line)
            except json.JSONDecodeError as e:
                raise SystemExit(f"predictions line {lineno}: invalid JSON: {e}")
            if not isinstance(obj, dict):
                raise SystemExit(f"predictions line {lineno}: not a JSON object")
            sid = obj.get("sample_id")
            if not sid or not isinstance(sid, str):
                raise SystemExit(f"predictions line {lineno}: missing sample_id")
            if sid in preds:
                raise SystemExit(f"duplicate sample_id in predictions: {sid}")
            errors = obj.get("predicted_errors")
            if errors is None:
                errors = []
            _check_error_list(errors, f"predictions {sid}",
                              require_index=False)
            preds[sid] = errors
    return preds


def match_sample(known, predicted, tolerance):
    """Maximum one-to-one matching; returns (matched_known, matched_pred).

    A predicted error with word_index=None never matches (unlocated).
    """
    def compatible(k, p):
        if p.get("category") != k.get("category"):
            return False
        pw = p.get("word_index")
        return pw is not None and abs(k["word_index"] - pw) <= tolerance

    match_pred = {}  # pred idx -> known idx

    def augment(ki, seen):
        for pi, p in enumerate(predicted):
            if pi in seen or not compatible(known[ki], p):
                continue
            seen.add(pi)
            if pi not in match_pred or augment(match_pred[pi], seen):
                match_pred[pi] = ki
                return True
        return False

    for ki in range(len(known)):
        augment(ki, set())
    return set(match_pred.values()), set(match_pred.keys())


def _invalid_reason(sample):
    cat, errors = sample["category"], sample["errors"]
    if cat not in ALL_CATEGORIES:
        return f"unknown category column: {cat!r}"
    if cat == "correct" and errors:
        return "category=correct but errors_json is non-empty"
    if cat != "correct":
        if not errors:
            return f"category={cat} but errors_json is empty"
        if any(e["category"] != cat for e in errors):
            return "errors_json category disagrees with category column"
    return None


def score(metadata, predictions, tolerance=0, only_accepted=False):
    if tolerance < 0:
        raise ValueError("tolerance must be >= 0")
    stats = {c: {"known": 0, "detected": 0, "predicted": 0, "pred_correct": 0}
              for c in CATEGORIES}
    unknown_categories = Counter()
    correct_total = correct_with_alarm = false_alarms = 0
    false_alarms_by_cat = Counter()
    missing_predictions, excluded = [], []
    unlocated = 0
    scored_ids = []
    by_category, by_status = Counter(), Counter()
    by_speaker_group, by_condition = Counter(), Counter()

    for sid, sample in metadata.items():
        if sample["riwaya"] != "hafs":
            excluded.append({"sample_id": sid,
                             "reason": f"non-Hafs riwaya: {sample['riwaya']!r}"})
            continue
        reason = _invalid_reason(sample)
        if reason:
            excluded.append({"sample_id": sid, "reason": reason})
            continue
        if only_accepted and sample["status"] != "accepted":
            excluded.append({"sample_id": sid,
                             "reason": f"status={sample['status']!r} "
                                       "(--only-accepted)"})
            continue
        if sid not in predictions:
            missing_predictions.append(sid)
            continue
        scored_ids.append(sid)
        by_category[sample["category"]] += 1
        by_status[sample["status"] or "(blank)"] += 1
        by_speaker_group[sample["speaker_group"] or "(blank)"] += 1
        by_condition[sample["recording_condition"] or "(blank)"] += 1

        known = sample["errors"]
        predicted = predictions[sid]
        matched_known, matched_pred = match_sample(known, predicted, tolerance)

        for ki, k in enumerate(known):
            cat = k["category"]
            if cat not in stats:  # unreachable after _invalid_reason
                unknown_categories[cat] += 1
                continue
            stats[cat]["known"] += 1
            if ki in matched_known:
                stats[cat]["detected"] += 1
        for pi, p in enumerate(predicted):
            if p.get("word_index") is None:
                unlocated += 1
            cat = p["category"]
            if cat not in stats:
                unknown_categories[cat] += 1
                continue
            stats[cat]["predicted"] += 1
            if pi in matched_pred:
                stats[cat]["pred_correct"] += 1

        if sample["category"] == "correct":
            correct_total += 1
            if predicted:
                correct_with_alarm += 1
            false_alarms += len(predicted)
            for p in predicted:
                false_alarms_by_cat[p["category"]] += 1

    per_category = {}
    for cat in CATEGORIES:
        s = stats[cat]
        recall = s["detected"] / s["known"] if s["known"] else None
        precision = s["pred_correct"] / s["predicted"] if s["predicted"] else None
        per_category[cat] = {
            **s,
            "recall": recall,
            "recall_wilson95": list(wilson(s["detected"], s["known"])),
            "precision": precision,
            "precision_wilson95":
                list(wilson(s["pred_correct"], s["predicted"])),
        }

    far = correct_with_alarm / correct_total if correct_total else None
    excluded_ids = {e["sample_id"] for e in excluded}
    synthetic_ids = [sid for sid in scored_ids if metadata[sid]["synthetic"]]
    return {
        "disclaimer": DISCLAIMER,
        "samples_scored": len(scored_ids),
        "synthetic_samples_scored": len(synthetic_ids),
        "mixed_synthetic_and_real": bool(synthetic_ids) and
            len(synthetic_ids) < len(scored_ids),
        "dataset_versions": sorted({metadata[s]["dataset_version"]
                                     for s in scored_ids} - {""}),
        "missing_predictions": missing_predictions,
        "excluded_samples": excluded,
        "predictions_for_excluded_samples":
            sorted(excluded_ids & set(predictions)),
        "extra_predictions": sorted(set(predictions) - set(metadata)),
        "unknown_categories": dict(unknown_categories),
        "unlocated_predictions": unlocated,
        "tolerance_word_index": tolerance,
        "only_accepted": only_accepted,
        "scored_breakdown": {
            "by_category": dict(by_category),
            "by_adjudication_status": dict(by_status),
            "by_speaker_group": dict(by_speaker_group),
            "by_recording_condition": dict(by_condition),
        },
        "per_category": per_category,
        "false_alarm": {
            "correct_samples": correct_total,
            "correct_with_alarm": correct_with_alarm,
            "rate": far,
            "rate_wilson95": list(wilson(correct_with_alarm, correct_total)),
            "alarms_per_correct_sample": (
                false_alarms / correct_total if correct_total else None),
            "by_category": dict(false_alarms_by_cat),
        },
    }


def fmt(x):
    return "  n/a " if x is None else f"{x:6.1%}"


def print_report(report):
    if report["synthetic_samples_scored"]:
        print("WARNING: SYNTHETIC/TEMPLATE data scored "
              f"({report['synthetic_samples_scored']} samples) - these "
              "numbers test the script only, they are NOT model accuracy.")
        if report["mixed_synthetic_and_real"]:
            print("WARNING: synthetic and non-synthetic samples are MIXED "
                  "in one score - do not quote any number from this run.")
        print()
    print(f"samples scored: {report['samples_scored']}  "
          f"tolerance: ±{report['tolerance_word_index']} word  "
          f"dataset_versions: {report['dataset_versions'] or 'n/a'}")
    if report["missing_predictions"]:
        print(f"missing predictions: {report['missing_predictions']}")
    if report["excluded_samples"]:
        print(f"excluded samples: {report['excluded_samples']}")
    if report["extra_predictions"]:
        print(f"extra predictions (no metadata): {report['extra_predictions']}")
    if report["unknown_categories"]:
        print(f"unknown predicted categories (counted as alarms on correct "
              f"samples, excluded from precision): "
              f"{report['unknown_categories']}")
    if report["unlocated_predictions"]:
        print(f"unlocated predictions (word_index=null, never match): "
              f"{report['unlocated_predictions']}")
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
    print(f"\n{DISCLAIMER}")


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--metadata", required=True)
    ap.add_argument("--predictions", required=True)
    ap.add_argument("--tolerance", type=int, default=0,
                    help="allowed word_index distance (default 0; document if used)")
    ap.add_argument("--only-accepted", action="store_true",
                    help="score only adjudication_status=accepted samples")
    ap.add_argument("--model-version", default="",
                    help="model/inference version recorded in the report")
    ap.add_argument("--run-label", default="",
                    help="free-text run label recorded in the report")
    ap.add_argument("--out", help="also write JSON report to this path")
    args = ap.parse_args(argv)
    if args.tolerance < 0:
        ap.error("--tolerance must be >= 0")

    metadata = load_metadata(args.metadata)
    predictions = load_predictions(args.predictions)
    report = score(metadata, predictions, args.tolerance, args.only_accepted)
    report["model_version"] = args.model_version or None
    report["run_label"] = args.run_label or None
    print_report(report)
    if args.out:
        with open(args.out, "w", encoding="utf-8") as f:
            json.dump(report, f, ensure_ascii=False, indent=2)
    return 0


if __name__ == "__main__":
    sys.exit(main())
