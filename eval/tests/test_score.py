"""Unit tests for score.py using SYNTHETIC data only (no audio, no model)."""
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import score  # noqa: E402

EXAMPLES = os.path.join(os.path.dirname(__file__), "..", "examples")


def sample(category="correct", errors=(), riwaya="hafs", status="accepted",
           synthetic=False):
    return {"category": category, "errors": list(errors), "status": status,
            "riwaya": riwaya, "dataset_version": "v-test", "speaker_id": "",
            "speaker_group": "", "recording_condition": "",
            "synthetic": synthetic}


def err(cat, wi):
    return {"category": cat, "word_index": wi}


class TestSyntheticExamples(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        meta = score.load_metadata(
            os.path.join(EXAMPLES, "synthetic_metadata.csv"))
        preds = score.load_predictions(
            os.path.join(EXAMPLES, "synthetic_predictions.jsonl"))
        cls.report = score.score(meta, preds, tolerance=0)

    def test_all_scored_and_flagged_synthetic(self):
        self.assertEqual(self.report["samples_scored"], 12)
        self.assertEqual(self.report["missing_predictions"], [])
        self.assertEqual(self.report["synthetic_samples_scored"], 12)
        self.assertFalse(self.report["mixed_synthetic_and_real"])
        self.assertIn("not accuracy", self.report["disclaimer"])

    def test_every_category_has_a_known_synthetic_case(self):
        for cat in score.CATEGORIES:
            self.assertGreaterEqual(
                self.report["per_category"][cat]["known"], 1, cat)

    def test_word_deletion_half_detected_at_zero_tolerance(self):
        s = self.report["per_category"]["word_deletion"]
        self.assertEqual((s["known"], s["detected"]), (2, 1))
        self.assertEqual(s["recall"], 0.5)

    def test_missed_madd(self):
        s = self.report["per_category"]["madd"]
        self.assertEqual((s["known"], s["detected"], s["recall"]), (1, 0, 0.0))

    def test_false_alarm_rate(self):
        fa = self.report["false_alarm"]
        self.assertEqual((fa["correct_samples"], fa["correct_with_alarm"]), (2, 1))
        self.assertEqual(fa["rate"], 0.5)
        self.assertEqual(fa["by_category"], {"harakah": 1})

    def test_extra_prediction_lowers_precision(self):
        self.assertEqual(
            self.report["per_category"]["qalqalah"]["precision"], 1.0)
        # shadda: one spurious (SYNTHETIC-07) + one correct (SYNTHETIC-11).
        self.assertEqual(
            self.report["per_category"]["shadda"]["precision"], 0.5)

    def test_unlocated_prediction_never_matches(self):
        # SYNTHETIC-12: harakah known at word 3, predicted word_index=null.
        self.assertEqual(self.report["unlocated_predictions"], 1)
        s = self.report["per_category"]["harakah"]
        self.assertEqual((s["known"], s["detected"]), (2, 1))

    def test_tolerance_recovers_off_by_one(self):
        meta = score.load_metadata(
            os.path.join(EXAMPLES, "synthetic_metadata.csv"))
        preds = score.load_predictions(
            os.path.join(EXAMPLES, "synthetic_predictions.jsonl"))
        report = score.score(meta, preds, tolerance=1)
        self.assertEqual(
            report["per_category"]["word_deletion"]["recall"], 1.0)

    def test_wilson_bounds(self):
        lo, hi = score.wilson(0, 0)
        self.assertIsNone(lo)
        lo, hi = score.wilson(5, 10)
        self.assertTrue(0.0 < lo < 0.5 < hi < 1.0)


class TestIntegrityRules(unittest.TestCase):
    def test_non_hafs_excluded_not_scored(self):
        meta = {"a": sample("harakah", [err("harakah", 1)], riwaya="warsh")}
        report = score.score(meta, {"a": [err("harakah", 1)]})
        self.assertEqual(report["samples_scored"], 0)
        self.assertIn("non-Hafs", report["excluded_samples"][0]["reason"])
        self.assertEqual(report["predictions_for_excluded_samples"], ["a"])

    def test_category_errors_disagreement_excluded(self):
        meta = {
            "a": sample("correct", [err("harakah", 0)]),   # would poison FAR
            "b": sample("madd", []),                        # would fake correct
            "c": sample("madd", [err("harakah", 0)]),
        }
        report = score.score(meta, {k: [] for k in meta})
        self.assertEqual(report["samples_scored"], 0)
        self.assertEqual(len(report["excluded_samples"]), 3)
        self.assertEqual(report["false_alarm"]["correct_samples"], 0)

    def test_only_accepted_excludes_pending(self):
        meta = {"a": sample(status="pending"), "b": sample()}
        report = score.score(meta, {"a": [], "b": []}, only_accepted=True)
        self.assertEqual(report["samples_scored"], 1)
        self.assertEqual(report["missing_predictions"], [])

    def test_maximum_matching_beats_greedy(self):
        # tolerance=1: greedy known0->pred1 blocks known2; optimum matches both.
        known = [err("harakah", 0), err("harakah", 2)]
        pred = [err("harakah", 1), err("harakah", 0)]
        matched_known, matched_pred = score.match_sample(known, pred, 1)
        # pred1 only fits known0, pred0 fits both -> optimum is 2 matches
        # only if known0 takes pred1... pred0 (word1) fits known0/2,
        # pred1 (word0) fits known0 only. Maximum = 2.
        self.assertEqual(len(matched_known), 2)
        self.assertEqual(len(matched_pred), 2)

    def test_negative_tolerance_rejected(self):
        with self.assertRaises(ValueError):
            score.score({}, {}, tolerance=-1)

    def test_mixed_synthetic_flagged(self):
        meta = {"a": sample(synthetic=True), "b": sample()}
        report = score.score(meta, {"a": [], "b": []})
        self.assertTrue(report["mixed_synthetic_and_real"])


class TestLoaders(unittest.TestCase):
    def _tmp(self, text, suffix):
        fd, path = tempfile.mkstemp(suffix=suffix)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(text)
        self.addCleanup(os.unlink, path)
        return path

    def test_duplicate_metadata_id_is_hard_error(self):
        path = self._tmp(
            "sample_id,category,errors_json,riwaya\n"
            "x,correct,[],hafs\nx,correct,[],hafs\n", ".csv")
        with self.assertRaises(SystemExit):
            score.load_metadata(path)

    def test_duplicate_prediction_id_is_hard_error(self):
        path = self._tmp('{"sample_id":"x","predicted_errors":[]}\n'
                         '{"sample_id":"x","predicted_errors":[]}\n', ".jsonl")
        with self.assertRaises(SystemExit):
            score.load_predictions(path)

    def test_known_error_without_word_index_rejected(self):
        path = self._tmp(
            "sample_id,category,errors_json,riwaya\n"
            'x,harakah,"[{""category"": ""harakah"", ""word_index"": null}]",hafs\n',
            ".csv")
        with self.assertRaises(SystemExit):
            score.load_metadata(path)

    def test_bool_word_index_rejected(self):
        path = self._tmp(
            '{"sample_id":"x","predicted_errors":'
            '[{"category":"harakah","word_index":true}]}\n', ".jsonl")
        with self.assertRaises(SystemExit):
            score.load_predictions(path)


if __name__ == "__main__":
    unittest.main()
