# SPDX-License-Identifier: AGPL-3.0-or-later
"""Layer 5: corrupt/legacy durable records must not crash reads.

A corrupt job/idempotency record in Redis/Postgres reads as missing
(or a safe conflict), old records missing additive fields migrate
with defaults, and coverage counts survive a record round-trip.
"""
from __future__ import annotations

import copy
import json
from pathlib import Path

import pytest

from app.idempotency import IdempotencyRecord
from app.job_record import record_to_job
from app.jobs import Job
from app.model_port import AnalysisRequest, AnalysisResult, RecitationError


def _job() -> Job:
    return Job(
        request=AnalysisRequest(
            surah=112, ayah_start=1, ayah_end=4,
            riwaya="hafs", duration_seconds=12.5,
        ),
        audio_path=Path("/tmp/x.wav"),
        identity="device:abc",
        priority="normal",
        over_quota=False,
        status="succeeded",
        result=AnalysisResult(
            model_name="m",
            is_fake=False,
            errors=[
                RecitationError(
                    ayah=1, type="tajweed", severity="low",
                    message_ar="أ", message_en="a",
                )
            ],
            warnings=["w"],
            reference_word_count=15,
            reference_phoneme_count=60,
            predicted_phoneme_count=58,
        ),
    )


def test_coverage_counts_survive_record_round_trip():
    restored = record_to_job(_job().to_record())
    assert restored.result.reference_word_count == 15
    assert restored.result.reference_phoneme_count == 60
    assert restored.result.predicted_phoneme_count == 58


def test_legacy_record_missing_additive_fields_migrates():
    record = _job().to_record()
    # Pre-v2/v3 shape: no position, no coverage, no quota_day.
    del record["result"]["errors"][0]["position"]
    for key in (
        "reference_word_count",
        "reference_phoneme_count",
        "predicted_phoneme_count",
    ):
        del record["result"][key]
    del record["quota_day"]
    del record["audio_deleted"]
    restored = record_to_job(record)
    assert restored.result.errors[0].position is None
    assert restored.result.reference_word_count is None
    assert restored.quota_day is None


def test_unknown_future_fields_are_ignored():
    record = _job().to_record()
    record["future_field"] = {"x": 1}
    record["result"]["future"] = [1, 2]
    record["result"]["errors"][0]["future"] = "y"
    assert record_to_job(record).status == "succeeded"


@pytest.mark.parametrize(
    "mutate",
    [
        lambda r: r.update(status="exploded"),
        lambda r: r.update(priority="urgent"),
        lambda r: r.update(identity=42),
        lambda r: r.update(created_at="not-a-date"),
        lambda r: r["request"].update(surah=999),
        lambda r: r["request"].update(duration_seconds=float("inf")),
        lambda r: r.update(result={"model_name": "m", "errors": "x"}),
        lambda r: r["result"].update(warnings="not-a-list"),
        lambda r: r["result"].update(errors=[{"ayah": "x"}]),
        lambda r: r["result"].update(errors=[{}] * 10001),
        lambda r: r.update(request=None),
        lambda r: r.clear(),
    ],
)
def test_corrupt_job_record_raises_value_error(mutate):
    record = copy.deepcopy(_job().to_record())
    mutate(record)
    with pytest.raises(ValueError):
        record_to_job(record)


@pytest.mark.parametrize("raw", [None, [], "x", 42, {"request": {}}])
def test_non_dict_job_record_raises_value_error(raw):
    with pytest.raises(ValueError):
        record_to_job(raw)


def test_corrupt_record_error_text_leaks_no_contents():
    record = _job().to_record()
    record["identity"] = "device:secret-identity"
    record["status"] = "exploded"
    with pytest.raises(ValueError) as excinfo:
        record_to_job(record)
    assert "secret-identity" not in str(excinfo.value)


def test_redis_store_corrupt_record_reads_as_missing():
    from app.redis_store import RedisJobStore

    class FakeRedis:
        def __init__(self, raw):
            self.raw = raw

        def get(self, key):
            return self.raw

    for raw in ("{broken json", json.dumps({"status": "x"}), "[]"):
        store = RedisJobStore(FakeRedis(raw))
        assert store.get("job1") is None


def test_idempotency_record_validation():
    good = {
        "identity_hash": "a" * 64,
        "fingerprint": "b" * 64,
        "job_id": "job1",
        "state": "complete",
        "priority": "normal",
        "queue_position": 3,
        "quota": {"used": 1},
        "created_at": 1.0,
        "updated_at": 2.0,
        "expires_at": 3.0,
        "future": True,
    }
    assert IdempotencyRecord.from_dict(good).job_id == "job1"
    for bad in (
        None,
        [],
        {**good, "job_id": 42},
        {**good, "state": "weird"},
        {**good, "created_at": "soon"},
        {**good, "expires_at": float("nan")},
        {**good, "queue_position": -1},
        {**good, "quota": "lots"},
        {k: v for k, v in good.items() if k != "fingerprint"},
    ):
        with pytest.raises(ValueError):
            IdempotencyRecord.from_dict(bad)


@pytest.mark.parametrize(
    "mutate",
    [
        lambda r: r.update(over_quota="false"),
        lambda r: r.update(audio_deleted="no"),
        lambda r: r["result"].update(is_fake="false"),
        lambda r: r["request"].update(ayah_start=5, ayah_end=2),
        lambda r: r["request"].update(surah=114, ayah_start=1, ayah_end=286),
        lambda r: r["request"].update(riwaya="warsh"),
        lambda r: r["request"].update(riwaya="x" * 100),
    ],
)
def test_corrupt_job_record_semantics_rejected(mutate):
    record = copy.deepcopy(_job().to_record())
    mutate(record)
    with pytest.raises(ValueError):
        record_to_job(record)


def test_naive_legacy_timestamp_migrates_as_utc():
    record = _job().to_record()
    record["created_at"] = "2026-01-01T00:00:00"
    record["finished_at"] = "2026-01-01T00:01:00"
    restored = record_to_job(record)
    assert restored.created_at.tzinfo is not None
    assert restored.finished_at.tzinfo is not None


def test_idempotency_corrupt_bool_times_and_quota_rejected():
    good = {
        "identity_hash": "a" * 64,
        "fingerprint": "b" * 64,
        "job_id": "job1",
        "state": "complete",
        "over_quota": False,
        "quota": {"used_minutes": 1.0, "over_quota": False},
        "created_at": 1.0,
        "updated_at": 2.0,
        "expires_at": 3.0,
    }
    assert IdempotencyRecord.from_dict(good).over_quota is False
    for bad in (
        {**good, "over_quota": "false"},
        {**good, "expires_at": 999999999999.0},
        {**good, "created_at": -5.0},
        {**good, "quota": {"x": {"nested": "blob"}}},
        {**good, "quota": {"x": "y" * 10000}},
    ):
        with pytest.raises(ValueError):
            IdempotencyRecord.from_dict(bad)
