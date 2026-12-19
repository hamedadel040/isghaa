# SPDX-License-Identifier: AGPL-3.0-or-later
from pathlib import Path

from fastapi.testclient import TestClient

from app.config import Settings
from app.jobs import PRIORITY_LOW, PRIORITY_NORMAL, Job, choose_next
from app.main import create_app
from app.model_port import AnalysisRequest
from tests.conftest import make_wav_bytes, post_analyze, wait_for_job


def test_health(client):
    response = client.get("/health")
    assert response.status_code == 200
    body = response.json()
    assert body["status"] == "ok"
    assert body["is_fake_model"] is True
    assert body["daily_quota_minutes"] == 30.0


def test_analyze_success_fake_result_and_audio_deleted(client, tmp_audio_dir):
    response = post_analyze(client, seconds=2.0)
    assert response.status_code == 202
    body = response.json()
    assert body["priority"] == "normal"
    assert body["over_quota"] is False
    assert body["poll_url"] == f"/v1/jobs/{body['job_id']}"

    job = wait_for_job(client, body["job_id"])
    assert job["status"] == "succeeded"
    assert job["audio_deleted"] is True
    assert job["result"]["is_fake"] is True
    assert job["result"]["errors"][0]["is_fake"] is True
    assert any("FAKE_RESULT" in w for w in job["result"]["warnings"])
    # No audio file remains on disk after analysis.
    assert list(tmp_audio_dir.iterdir()) == []


def test_fake_model_is_deterministic(client):
    first = wait_for_job(client, post_analyze(client).json()["job_id"])
    second = wait_for_job(client, post_analyze(client).json()["job_id"])
    assert first["result"]["errors"] == second["result"]["errors"]


def test_non_hafs_riwaya_rejected_with_clear_message(client, tmp_audio_dir):
    response = post_analyze(client, riwaya="warsh")
    assert response.status_code == 422
    detail = response.json()["detail"]
    assert detail["code"] == "RIWAYA_NOT_SUPPORTED_FOR_AI"
    assert "حفص" in detail["message_ar"]
    assert "Hafs" in detail["message_en"]


def test_invalid_ayah_range_rejected(client):
    # Al-Fatiha has 7 ayahs.
    response = post_analyze(client, ayah_end=8)
    assert response.status_code == 422
    assert response.json()["detail"]["code"] == "AYAH_OUT_OF_RANGE"


def test_quota_deduction_and_over_quota_low_priority(tmp_audio_dir):
    # 1-minute daily quota: first 60s job is normal, the next is
    # over quota -> still accepted (202) but low priority.
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True, daily_quota_minutes=1.0)
    with TestClient(create_app(settings)) as client:
        first = post_analyze(client, seconds=60.0)
        assert first.status_code == 202
        assert first.json()["priority"] == "normal"
        assert first.json()["quota"]["used_minutes"] == 1.0
        assert first.json()["quota"]["remaining_minutes"] == 0.0

        second = post_analyze(client, seconds=60.0)
        assert second.status_code == 202  # gradual queue, NOT rejected
        body = second.json()
        assert body["priority"] == "low"
        assert body["over_quota"] is True
        assert body["quota"]["used_minutes"] == 2.0
        assert "طابور" in body["message_ar"]

        # A different device has its own quota.
        other = post_analyze(client, seconds=60.0, client_id="device-2")
        assert other.json()["priority"] == "normal"

        for resp, cid in ((first, "device-1"), (second, "device-1"), (other, "device-2")):
            job = wait_for_job(client, resp.json()["job_id"], client_id=cid)
            assert job["status"] == "succeeded"
    assert list(tmp_audio_dir.iterdir()) == []


def test_size_limit_rejected_and_no_file_left(tmp_audio_dir):
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True, max_audio_bytes=1024)
    with TestClient(create_app(settings)) as client:
        response = post_analyze(client, seconds=2.0)  # ~64KB WAV
        assert response.status_code == 413
        assert response.json()["detail"]["code"] == "AUDIO_TOO_LARGE"
    assert list(tmp_audio_dir.iterdir()) == []


def test_duration_limit_rejected(tmp_audio_dir):
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True, max_audio_seconds=10.0)
    with TestClient(create_app(settings)) as client:
        response = post_analyze(client, seconds=20.0)
        assert response.status_code == 422
        assert response.json()["detail"]["code"] == "AUDIO_TOO_LONG"
    assert list(tmp_audio_dir.iterdir()) == []


class FailingModel:
    name = "failing-test-model"
    is_fake = True

    async def analyze(self, audio_path, request):
        raise RuntimeError("boom")


def test_audio_deleted_and_quota_refunded_on_model_error(tmp_audio_dir):
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True, daily_quota_minutes=1.0)
    with TestClient(create_app(settings, model=FailingModel())) as client:
        response = post_analyze(client, seconds=60.0)
        assert response.status_code == 202
        job = wait_for_job(client, response.json()["job_id"])
        assert job["status"] == "failed"
        assert job["audio_deleted"] is True
        # Quota was refunded, so the next job is normal priority again.
        retry = post_analyze(client, seconds=60.0)
        assert retry.json()["priority"] == "normal"
        wait_for_job(client, retry.json()["job_id"])
    assert list(tmp_audio_dir.iterdir()) == []


def test_optional_bearer_token(tmp_audio_dir):
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True, api_token="test-legacy-token-0123456789")
    with TestClient(create_app(settings)) as client:
        assert client.get("/health").status_code == 200  # health is open
        denied = post_analyze(client)
        assert denied.status_code == 401
        allowed = client.post(
            "/v1/analyze",
            files={"file": ("r.wav", make_wav_bytes(1.0), "audio/wav")},
            data={"surah": 1, "ayah_start": 1, "ayah_end": 7, "riwaya": "hafs"},
            headers={"Authorization": "Bearer test-legacy-token-0123456789", "X-Client-Id": "d1"},
        )
        assert allowed.status_code == 202
        job_id = allowed.json()["job_id"]
        assert client.get(f"/v1/jobs/{job_id}").status_code == 401
        ok = client.get(
            f"/v1/jobs/{job_id}", headers={"Authorization": "Bearer test-legacy-token-0123456789", "X-Client-Id": "d1"}
        )
        assert ok.status_code == 200


def test_unknown_job_404(client):
    response = client.get("/v1/jobs/does-not-exist")
    assert response.status_code == 404
    assert response.json()["detail"]["code"] == "JOB_NOT_FOUND"


def _job(priority, enqueued):
    job = Job(
        request=AnalysisRequest(1, 1, 7, "hafs", 60.0),
        audio_path=Path("/tmp/none.wav"),
        identity="d",
        priority=priority,
        over_quota=priority == PRIORITY_LOW,
    )
    job.enqueued_monotonic = enqueued
    return job


def test_queue_ordering_normal_first_then_anti_starvation():
    low = _job(PRIORITY_LOW, enqueued=0.0)
    normal = _job(PRIORITY_NORMAL, enqueued=10.0)
    waiting = [low, normal]
    # Normal overtakes a recently-queued low job.
    assert choose_next(waiting, now_monotonic=20.0, low_max_wait_seconds=300.0) is normal
    # But a low job waiting past the threshold is promoted (no starvation).
    assert choose_next(waiting, now_monotonic=400.0, low_max_wait_seconds=300.0) is low
    assert choose_next([], now_monotonic=0.0, low_max_wait_seconds=300.0) is None
