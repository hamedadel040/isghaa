"""Tests for validate_dataset.py gate (SYNTHETIC rows only, no audio)."""
import hashlib
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import validate_dataset as vd  # noqa: E402


def real_row(**over):
    row = {
        "sample_id": "s-001", "dataset_version": "v1",
        "audio_file": "audio/s-001.wav", "audio_sha256": "a" * 64,
        "speaker_id": "spk-01", "speaker_group": "adult_male",
        "recording_condition": "quiet_phone", "surah": "112",
        "ayah_start": "1", "ayah_end": "1",
        "reference_text": "one two three four",
        "reference_source": "licensed-source-x", "riwaya": "hafs",
        "category": "harakah",
        "errors_json": '[{"category": "harakah", "word_index": 1}]',
        "consent_id": "consent-001", "adjudicator_id": "adj-01",
        "adjudication_status": "accepted", "notes": "",
    }
    row.update(over)
    return row


class TestGate(unittest.TestCase):
    def test_clean_real_row_passes_with_count_warnings(self):
        report = vd.validate([real_row()], require_real=True)
        self.assertTrue(report["gate_passed"], report["errors"])
        self.assertTrue(any("below" in w or "< target" in w
                            for w in report["warnings"]))

    def test_synthetic_row_fails_require_real(self):
        report = vd.validate([real_row(sample_id="SYNTHETIC-01")],
                             require_real=True)
        self.assertFalse(report["gate_passed"])

    def test_non_hafs_fails(self):
        report = vd.validate([real_row(riwaya="warsh")], require_real=True)
        self.assertFalse(report["gate_passed"])

    def test_missing_consent_fails_for_accepted_real(self):
        report = vd.validate([real_row(consent_id="")], require_real=True)
        self.assertTrue(any("consent_id" in e for e in report["errors"]))

    def test_real_name_speaker_id_fails(self):
        report = vd.validate([real_row(speaker_id="someone@example.com")],
                             require_real=True)
        self.assertTrue(any("pseudonym" in e for e in report["errors"]))

    def test_word_index_outside_reference_fails(self):
        report = vd.validate(
            [real_row(errors_json='[{"category":"harakah","word_index":9}]')],
            require_real=True)
        self.assertTrue(any("outside reference" in e for e in report["errors"]))

    def test_category_disagreement_fails(self):
        report = vd.validate([real_row(category="correct")],
                             require_real=True)
        self.assertFalse(report["gate_passed"])

    def test_audio_hash_verified_under_root(self):
        with tempfile.TemporaryDirectory() as root:
            os.makedirs(os.path.join(root, "audio"))
            data = b"not-real-audio-synthetic-bytes"
            with open(os.path.join(root, "audio", "s-001.wav"), "wb") as f:
                f.write(data)
            good = real_row(audio_sha256=hashlib.sha256(data).hexdigest())
            self.assertTrue(vd.validate([good], require_real=True,
                                        audio_root=root)["gate_passed"])
            bad = real_row(audio_sha256="b" * 64)
            report = vd.validate([bad], require_real=True, audio_root=root)
            self.assertTrue(any("mismatch" in e for e in report["errors"]))


if __name__ == "__main__":
    unittest.main()


class TestAudioRootTraversal(unittest.TestCase):
    def test_audio_file_escaping_root_fails(self):
        with tempfile.TemporaryDirectory() as root:
            row = real_row(audio_file="../outside.wav")
            report = vd.validate([row], require_real=True, audio_root=root)
            self.assertTrue(any("escapes" in e for e in report["errors"]))
