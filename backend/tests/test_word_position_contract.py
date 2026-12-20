# SPDX-License-Identifier: AGPL-3.0-or-later
"""Contract-v2 word-position tests: additive and backward compatible.

Old clients read only the flat v1 fields (ayah/type/severity/
message_ar/message_en/word_index/is_fake) and ignore unknown fields;
these tests pin that those fields keep name/type/meaning, that the
optional ``position`` object is validated before it can make a client
highlight a word, and that models without positions still work.
"""
from fastapi.testclient import TestClient

from app.config import Settings
from app.main import create_app
from app.model_port import (
    AnalysisRequest,
    AnalysisResult,
    RecitationError,
    WordPosition,
)
from app.muaalem_model import RawMuaalemOutput, map_raw_output

from tests.conftest import post_analyze, wait_for_job

LEGACY_FIELDS = {
    "ayah", "type", "severity", "message_ar", "message_en",
    "word_index", "is_fake",
}


def _run_with_model(tmp_audio_dir, model):
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    with TestClient(create_app(settings, model=model)) as client:
        job = wait_for_job(client, post_analyze(client).json()["job_id"])
    assert job["status"] == "succeeded", job
    return job["result"]


class _Model:
    name = "position-test-model"
    is_fake = True

    def __init__(self, errors):
        self._errors = errors

    async def analyze(self, audio_path, request):
        return AnalysisResult(
            model_name=self.name, is_fake=True, errors=self._errors
        )


def _error(**overrides):
    base = dict(
        ayah=2, type="nun_ikhfa", severity="medium",
        message_ar="ملحوظة للمراجعة بهدوء.", message_en="A note to review.",
        word_index=1, is_fake=True,
    )
    base.update(overrides)
    return RecitationError(**base)


def test_fake_model_result_carries_position_and_legacy_fields(client):
    job = wait_for_job(client, post_analyze(client).json()["job_id"])
    result = job["result"]
    # v3 only adds `summary`; the v2 position contract is unchanged.
    assert result["contract_version"] == 3
    error = result["errors"][0]
    # Every v1 field still present with its v1 type.
    assert LEGACY_FIELDS <= error.keys()
    assert isinstance(error["ayah"], int)
    assert isinstance(error["word_index"], int)
    assert error["is_fake"] is True
    # Extended position agrees with the legacy fields; the range index
    # is honestly unknown for the fake model.
    assert error["position"] == {
        "surah": 1,
        "ayah": error["ayah"],
        "word_index": error["word_index"],
        "word_index_in_range": None,
    }


def test_old_client_view_ignoring_position_still_works(client):
    job = wait_for_job(client, post_analyze(client).json()["job_id"])
    # Simulate a v1 client: read only the fields it knows.
    for error in job["result"]["errors"]:
        legacy = {k: error[k] for k in LEGACY_FIELDS}
        assert legacy["type"] and legacy["message_ar"]


def test_model_without_position_sends_null_and_keeps_legacy(tmp_audio_dir):
    result = _run_with_model(tmp_audio_dir, _Model([_error()]))
    error = result["errors"][0]
    assert error["position"] is None
    assert error["ayah"] == 2 and error["word_index"] == 1


def test_valid_position_with_range_index_passes_through(tmp_audio_dir):
    error = _error(position=WordPosition(
        surah=1, ayah=2, word_index=1, word_index_in_range=5))
    result = _run_with_model(tmp_audio_dir, _Model([error]))
    assert result["errors"][0]["position"] == {
        "surah": 1, "ayah": 2, "word_index": 1, "word_index_in_range": 5,
    }


def test_inconsistent_positions_dropped_note_kept(tmp_audio_dir):
    bad_positions = [
        WordPosition(surah=2, ayah=2, word_index=1),       # wrong surah
        WordPosition(surah=1, ayah=3, word_index=1),       # ayah mismatch
        WordPosition(surah=1, ayah=99, word_index=1),      # outside range
        WordPosition(surah=1, ayah=2, word_index=4),       # word mismatch
        WordPosition(surah=1, ayah=2, word_index=-1),      # negative word
        WordPosition(surah=1, ayah=2, word_index=1,
                     word_index_in_range=-3),              # negative range
    ]
    errors = [_error(position=p) for p in bad_positions]
    result = _run_with_model(tmp_audio_dir, _Model(errors))
    assert len(result["errors"]) == len(bad_positions)
    for error in result["errors"]:
        assert error["position"] is None
        # The note itself survives with its legacy fields intact.
        assert error["ayah"] == 2 and error["word_index"] == 1
        assert error["message_ar"]


def test_recitation_error_v1_construction_unchanged():
    # Positional v1 construction (pre-position code) still works.
    error = RecitationError(2, "tajweed", "low", "أ", "a", 1, True)
    assert error.position is None
    assert error.word_index == 1


def test_muaalem_mapping_without_raw_position_is_honest():
    request = AnalysisRequest(1, 1, 7, "hafs", 20.0)
    raw = RawMuaalemOutput(errors=[{"error_type": "tajweed"}])
    (error,) = map_raw_output(raw, request).errors
    assert error.position == WordPosition(surah=1, ayah=1)
    assert error.word_index is None


def test_muaalem_mapping_passes_reported_position():
    request = AnalysisRequest(1, 1, 7, "hafs", 20.0)
    raw = RawMuaalemOutput(errors=[{
        "error_type": "tajweed",
        "position": {"surah": 1, "ayah": 3, "word_index": 2,
                     "word_index_in_range": 9},
    }])
    result = map_raw_output(raw, request)
    (error,) = result.errors
    assert (error.ayah, error.word_index) == (3, 2)
    assert error.position.word_index_in_range == 9
    assert not any("AYAH_ATTRIBUTION" in w for w in result.warnings)


def test_position_survives_durable_record_round_trip():
    from pathlib import Path

    from app.job_record import record_to_job
    from app.jobs import Job

    request = AnalysisRequest(1, 1, 7, "hafs", 5.0)
    job = Job(
        request=request, audio_path=Path("/tmp/x.wav"),
        identity="device:test", priority="normal", over_quota=False,
        status="succeeded",
        result=AnalysisResult(
            model_name="m", is_fake=True,
            errors=[_error(
                position=WordPosition(
                    surah=1, ayah=2, word_index=1, word_index_in_range=5),
                tajweed_codes=("nun_ikhfa",),
            )],
        ),
    )
    restored = record_to_job(job.to_record())
    assert restored.result.errors[0].position == WordPosition(
        surah=1, ayah=2, word_index=1, word_index_in_range=5)
    assert restored.result.errors[0].tajweed_codes == ("nun_ikhfa",)
    # An old record without the additive keys still rebuilds.
    record = job.to_record()
    del record["result"]["errors"][0]["position"]
    del record["result"]["errors"][0]["tajweed_codes"]
    restored_old = record_to_job(record)
    assert restored_old.result.errors[0].position is None
    assert restored_old.result.errors[0].tajweed_codes == ()


def test_muaalem_mapping_drops_invalid_raw_position():
    request = AnalysisRequest(1, 1, 7, "hafs", 20.0)
    raw = RawMuaalemOutput(errors=[{
        "error_type": "tajweed",
        "position": {"surah": 2, "ayah": 3, "word_index": 2},
    }, {
        "error_type": "normal",
        "position": {"surah": 1, "ayah": 99, "word_index": -1},
    }])
    errors = map_raw_output(raw, request).errors
    assert all(e.position == WordPosition(surah=1, ayah=1) for e in errors)
    assert all(e.word_index is None for e in errors)
