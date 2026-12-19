"""Unit tests for score.py using SYNTHETIC data only (no audio, no model)."""
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import score  # noqa: E402

EXAMPLES = os.path.join(os.path.dirname(__file__), "..", "examples")


class TestSyntheticExamples(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        meta = score.load_metadata(
            os.path.join(EXAMPLES, "synthetic_metadata.csv"))
        preds = score.load_predictions(
            os.path.join(EXAMPLES, "synthetic_predictions.jsonl"))
        cls.report = score.score(meta, preds, tolerance=0)

    def test_all_scored(self):
        self.assertEqual(self.report["samples_scored"], 8)
        self.assertEqual(self.report["missing_predictions"], [])

    def test_word_deletion_half_detected_at_zero_tolerance(self):
        # SYNTHETIC-03 matched at word 2; SYNTHETIC-04 predicted word 4 vs known 5.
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
        # qalqalah predicted once correctly; shadda predicted once, never known.
        self.assertEqual(
            self.report["per_category"]["qalqalah"]["precision"], 1.0)
        self.assertEqual(
            self.report["per_category"]["shadda"]["precision"], 0.0)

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


if __name__ == "__main__":
    unittest.main()
