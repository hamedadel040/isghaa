#!/usr/bin/env python3
"""Gate-check an eval metadata CSV before scoring / before any claim.

Stdlib only, read-only. This checks the *paperwork and balance* of a
dataset, never the recitation itself — only human adjudicators do that
(see COLLECTION.md). Passing this gate is necessary, not sufficient,
for quoting an accuracy number.

Errors (exit 1 with --strict, the default for real datasets):
  duplicate ids, non-Hafs rows, category/errors_json disagreement,
  word_index outside the reference text, accepted real samples missing
  consent_id / adjudicator_id / audio_file / audio_sha256 /
  reference_source, malformed sha256, non-pseudonymous speaker_id,
  surah/ayah out of range, synthetic/template rows under --require-real,
  audio file missing or hash mismatch under --audio-root.

Warnings (reported, exit 0): category counts below target, a speaker
over 25% of a category, fewer than 6 speakers, pending/rejected rows,
synthetic rows present without --require-real.
"""
import argparse
import csv
import hashlib
import json
import re
import sys
from collections import Counter, defaultdict
from pathlib import Path

from score import ALL_CATEGORIES, CATEGORIES, _check_error_list, _looks_synthetic

SHA256_RE = re.compile(r"^[0-9a-fA-F]{64}$")
SPEAKER_RE = re.compile(r"^spk-[A-Za-z0-9][A-Za-z0-9_-]*$")
REQUIRED_COLUMNS = {
    "sample_id", "dataset_version", "audio_file", "audio_sha256",
    "speaker_id", "surah", "ayah_start", "ayah_end", "reference_text",
    "reference_source", "riwaya", "category", "errors_json",
    "consent_id", "adjudicator_id", "adjudication_status",
}


def validate(rows, *, require_real=False, audio_root=None,
             min_per_category=30, min_correct=60, min_speakers=6,
             max_speaker_share=0.25):
    errors, warnings = [], []
    seen = set()
    accepted_by_cat = Counter()
    speakers_by_cat = defaultdict(Counter)
    speakers = set()
    status_counts = Counter()

    for row in rows:
        sid = (row.get("sample_id") or "").strip()
        if not sid:
            errors.append("row with empty sample_id")
            continue
        if sid in seen:
            errors.append(f"{sid}: duplicate sample_id")
            continue
        seen.add(sid)
        synthetic = _looks_synthetic(row)
        if synthetic and require_real:
            errors.append(f"{sid}: synthetic/template row in a real dataset")
        status = (row.get("adjudication_status") or "").strip()
        status_counts[status or "(blank)"] += 1
        accepted = status == "accepted"
        real_accepted = accepted and not synthetic

        if (row.get("riwaya") or "").strip().lower() != "hafs":
            errors.append(f"{sid}: riwaya is not hafs (eval is Hafs-only)")
        cat = (row.get("category") or "").strip()
        if cat not in ALL_CATEGORIES:
            errors.append(f"{sid}: unknown category {cat!r}")
        try:
            errs = json.loads((row.get("errors_json") or "[]").strip() or "[]")
            _check_error_list(errs, sid, require_index=True)
        except (json.JSONDecodeError, SystemExit) as e:
            errors.append(f"{sid}: errors_json invalid: {e}")
            errs = []
        if cat == "correct" and errs:
            errors.append(f"{sid}: category=correct but errors_json non-empty")
        if cat in CATEGORIES:
            if not errs:
                errors.append(f"{sid}: category={cat} but errors_json empty")
            if any(e["category"] != cat for e in errs):
                errors.append(f"{sid}: errors_json category != category column")
        ref_words = len((row.get("reference_text") or "").split())
        for e in errs:
            if ref_words and e["word_index"] >= ref_words:
                errors.append(
                    f"{sid}: word_index {e['word_index']} outside reference "
                    f"text ({ref_words} words)")

        try:
            surah = int(row.get("surah") or 0)
            a0, a1 = int(row.get("ayah_start") or 0), int(row.get("ayah_end") or 0)
            if not synthetic and not (1 <= surah <= 114 and 1 <= a0 <= a1):
                errors.append(f"{sid}: surah/ayah range invalid "
                              f"({surah}, {a0}-{a1})")
        except ValueError:
            if not synthetic:
                errors.append(f"{sid}: surah/ayah not integers")

        speaker = (row.get("speaker_id") or "").strip()
        if real_accepted:
            for field in ("consent_id", "adjudicator_id", "audio_file",
                          "audio_sha256", "reference_source",
                          "reference_text", "dataset_version"):
                if not (row.get(field) or "").strip():
                    errors.append(f"{sid}: accepted real sample missing {field}")
            if "TEMPLATE" in (row.get("reference_source") or "").upper():
                errors.append(f"{sid}: reference_source is a template value")
            if speaker and not SPEAKER_RE.match(speaker):
                errors.append(f"{sid}: speaker_id {speaker!r} is not a "
                              "pseudonym like spk-01 (no real names/emails)")
            if not speaker:
                errors.append(f"{sid}: accepted real sample missing speaker_id")
        sha = (row.get("audio_sha256") or "").strip()
        if sha and not SHA256_RE.match(sha):
            errors.append(f"{sid}: audio_sha256 is not 64 hex chars")
        if audio_root and real_accepted and (row.get("audio_file") or "").strip():
            root = Path(audio_root).resolve()
            p = (root / row["audio_file"].strip()).resolve()
            if root not in p.parents and p != root:
                errors.append(f"{sid}: audio_file escapes audio-root")
            elif not p.is_file():
                errors.append(f"{sid}: audio file not found under audio-root")
            elif sha:
                digest = hashlib.sha256(p.read_bytes()).hexdigest()
                if digest.lower() != sha.lower():
                    errors.append(f"{sid}: audio sha256 mismatch (file changed "
                                  "after freeze?)")

        if accepted and not synthetic and cat in ALL_CATEGORIES:
            accepted_by_cat[cat] += 1
            if speaker:
                speakers.add(speaker)
                speakers_by_cat[cat][speaker] += 1

    synthetic_rows = sum(1 for r in rows if _looks_synthetic(r))
    if synthetic_rows and not require_real:
        warnings.append(f"{synthetic_rows} synthetic/template row(s) present; "
                        "numbers from them are script tests, not accuracy")
    for cat in CATEGORIES:
        n = accepted_by_cat[cat]
        if n < min_per_category:
            warnings.append(f"category {cat}: {n} accepted real samples "
                            f"(< target {min_per_category})")
    if accepted_by_cat["correct"] < min_correct:
        warnings.append(f"correct: {accepted_by_cat['correct']} accepted real "
                        f"samples (< target {min_correct})")
    if 0 < len(speakers) < min_speakers:
        warnings.append(f"only {len(speakers)} speaker(s) "
                        f"(< target {min_speakers})")
    for cat, counter in speakers_by_cat.items():
        total = sum(counter.values())
        for spk, n in counter.items():
            if total >= 4 and n / total > max_speaker_share:
                warnings.append(f"{cat}: speaker {spk} is {n}/{total} "
                                f"(> {max_speaker_share:.0%} of the category)")
    for status in ("pending", "rejected", "(blank)"):
        if status_counts[status]:
            warnings.append(f"{status_counts[status]} row(s) with "
                            f"adjudication_status={status} (not scored "
                            "under --only-accepted)")

    return {
        "rows": len(rows),
        "accepted_real_by_category": dict(accepted_by_cat),
        "speakers": len(speakers),
        "status_counts": dict(status_counts),
        "errors": errors,
        "warnings": warnings,
        "gate_passed": not errors,
    }


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--metadata", required=True)
    ap.add_argument("--require-real", action="store_true",
                    help="fail if any synthetic/template row is present")
    ap.add_argument("--audio-root",
                    help="verify audio_file exists + sha256 matches")
    ap.add_argument("--min-per-category", type=int, default=30)
    ap.add_argument("--min-correct", type=int, default=60)
    ap.add_argument("--no-strict", action="store_true",
                    help="report errors but exit 0 (exploration only)")
    ap.add_argument("--out", help="also write JSON report to this path")
    args = ap.parse_args(argv)

    with open(args.metadata, newline="", encoding="utf-8-sig") as f:
        reader = csv.DictReader(f)
        missing = REQUIRED_COLUMNS - set(reader.fieldnames or [])
        if missing:
            print(f"ERROR: metadata missing columns: {sorted(missing)}")
            return 1
        rows = list(reader)

    report = validate(rows, require_real=args.require_real,
                      audio_root=args.audio_root,
                      min_per_category=args.min_per_category,
                      min_correct=args.min_correct)
    print(f"rows: {report['rows']}  speakers: {report['speakers']}  "
          f"status: {report['status_counts']}")
    print(f"accepted real by category: {report['accepted_real_by_category']}")
    for w in report["warnings"]:
        print(f"WARN: {w}")
    for e in report["errors"]:
        print(f"ERROR: {e}")
    print("GATE: " + ("PASSED (paperwork/balance only - not an accuracy "
                       "claim)" if report["gate_passed"] else "FAILED"))
    if args.out:
        with open(args.out, "w", encoding="utf-8") as f:
            json.dump(report, f, ensure_ascii=False, indent=2)
    return 0 if (report["gate_passed"] or args.no_strict) else 1


if __name__ == "__main__":
    sys.exit(main())
