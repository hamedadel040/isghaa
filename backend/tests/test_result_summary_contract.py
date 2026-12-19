# SPDX-License-Identifier: AGPL-3.0-or-later
"""Contract-v3 result summary: labelled-confidence tallies + coverage.

The summary lets clients (the adaptive hifz plan) refuse to act on
uncertain or partial results: certain vs uncertain error counts are
tallied from the errors themselves, and ``coverage_ratio`` is a
heuristic completeness signal (predicted/reference phonemes), never
an accuracy score. Unknown coverage is ``None``, not 1.0. All fields
are additive; v1/v2 fields keep name, type, and meaning.
"""
from fastapi.testclient import TestClient

from app.config import Settings
from app.main import create_app
from app.model_port import AnalysisResult, RecitationError
from app.muaalem_model import RawMuaalemOutput, map_raw_output
from app.model_port import AnalysisRequest

from tests.conftest import post_analyze, wait_for_job


def _run(tmp_audio_dir, result):
    class _Model:
        name = "summary-test-model"
        is_fake = result.is_fake

        async def analyze(self, audio_path, request):
            return result

    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    with TestClient(create_app(settings, model=_Model())) as client:
        job = wait_for_job(client, post_analyze(client).json()["job_id"])
    assert job["status"] == "succeeded", job
    return job["result"]


def _error(**overrides):
    base = dict(
        ayah=2, type="normal", severity="medium",
        message_ar="ملحوظة.", message_en="A note.",
        word_index=1, is_fake=False,
    )
    base.update(overrides)
    return RecitationError(**base)


def test_fake_result_summary_has_unknown_coverage(client):
    job = wait_for_job(client, post_analyze(client).json()["job_id"])
    result = job["result"]
    assert result["contract_version"] == 3
    summary = result["summary"]
    assert summary["range_ayah_count"] == 7
    assert summary["total_errors"] == len(result["errors"])
    assert summary["certain_errors"] + summary["uncertain_errors"] == (
        summary["total_errors"]
    )
    # The fake model reports no coverage facts: honestly unknown,
    # so no client may treat a fake result as a complete recitation.
    assert summary["coverage_ratio"] is None
    assert summary["reference_word_count"] is None


def test_summary_tallies_certain_uncertain_and_coverage(tmp_audio_dir):
    result = _run(tmp_audio_dir, AnalysisResult(
        model_name="m", is_fake=False,
        errors=[
            _error(severity="high"),
            _error(severity="low", alignment_uncertain=True,
                   alignment_confidence=0.0, word_index=None),
            _error(severity="high", alignment_uncertain=True,
                   alignment_confidence=0.0, word_index=None),
        ],
        reference_word_count=29,
        reference_phoneme_count=200,
        predicted_phoneme_count=190,
    ))
    summary = result["summary"]
    assert summary["total_errors"] == 3
    assert summary["certain_errors"] == 1
    assert summary["uncertain_errors"] == 2
    # Only certain high-severity errors count as such.
    assert summary["high_severity_certain_errors"] == 1
    assert summary["reference_word_count"] == 29
    assert summary["coverage_ratio"] == 0.95


def test_coverage_clamped_and_malformed_counts_sanitised(tmp_audio_dir):
    result = _run(tmp_audio_dir, AnalysisResult(
        model_name="m", is_fake=False, errors=[],
        reference_word_count=-5,
        reference_phoneme_count=100,
        predicted_phoneme_count=250,  # repeats/extra speech
    ))
    summary = result["summary"]
    assert summary["coverage_ratio"] == 1.0
    assert summary["reference_word_count"] is None


def test_missing_phoneme_counts_mean_unknown_coverage(tmp_audio_dir):
    result = _run(tmp_audio_dir, AnalysisResult(
        model_name="m", is_fake=False, errors=[],
        reference_word_count=29,
    ))
    assert result["summary"]["coverage_ratio"] is None
    assert result["summary"]["reference_word_count"] == 29


def test_muaalem_mapping_reports_coverage_facts():
    raw = RawMuaalemOutput(
        predicted_phonemes="abc",
        reference_phonemes="abcdef",
        errors=[],
        ayah_texts=[(1, "one two three"), (2, "four five")],
    )
    request = AnalysisRequest(
        surah=1, ayah_start=1, ayah_end=2, riwaya="hafs",
        duration_seconds=5.0,
    )
    result = map_raw_output(raw, request)
    assert result.reference_word_count == 5
    assert result.reference_phoneme_count == 6
    assert result.predicted_phoneme_count == 3


def test_muaalem_mapping_without_reference_stays_unknown():
    raw = RawMuaalemOutput(errors=[])
    request = AnalysisRequest(
        surah=1, ayah_start=1, ayah_end=2, riwaya="hafs",
        duration_seconds=5.0,
    )
    result = map_raw_output(raw, request)
    assert result.reference_word_count is None
    assert result.reference_phoneme_count is None
    assert result.predicted_phoneme_count is None
