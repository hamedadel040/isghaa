# SPDX-License-Identifier: AGPL-3.0-or-later
"""Model error interface + full local fake-model experience.

The fake model is labelled everywhere and proves plumbing only —
never accuracy. These tests pin the boundary around whatever model
is plugged in:

* a structurally invalid result fails the job as ANALYSIS_FAILED
  (quota refunded, audio deleted, worker alive) instead of being
  stored "succeeded" and 500ing on every poll;
* fake labelling is enforced by the API layer, not trusted from
  the adapter;
* a TimeoutError raised by the model itself is a model failure,
  not the server's analysis timeout;
* one complete local journey on the default fake backend:
  health/ready -> device register -> analyze -> poll -> replay,
  with ownership isolation and the fake gauge in metrics.
"""
import math
import time

import pytest
from fastapi.testclient import TestClient

from app.config import Settings
from app.job_record import record_to_job
from app.main import create_app
from app.model_port import AnalysisResult, FakeModel, RecitationError
from tests.conftest import make_wav_bytes, post_analyze, wait_for_job

IDENTITY = "legacy:device-1"


def _error(**overrides):
    base = dict(
        ayah=1, type="tajweed", severity="low",
        message_ar="ملحوظة.", message_en="A note.",
        word_index=0, is_fake=True,
    )
    base.update(overrides)
    return RecitationError(**base)


class _PlanModel:
    """Returns/raises queued plan entries, then behaves as the fake."""

    name = "plan-test-model"
    is_fake = True

    def __init__(self, plan):
        self.plan = list(plan)
        self._fake = FakeModel()

    async def analyze(self, audio_path, request):
        action = self.plan.pop(0) if self.plan else "ok"
        if isinstance(action, BaseException):
            raise action
        if action == "ok":
            return await self._fake.analyze(audio_path, request)
        return action


def _client(tmp_audio_dir, model, **overrides):
    settings = Settings(
        tmp_dir=tmp_audio_dir, allow_unauthenticated=True,
        daily_quota_minutes=1.0, **overrides)
    app = create_app(settings, model=model)
    return app, TestClient(app)


MALFORMED = [
    None,
    {"errors": []},
    AnalysisResult("m", True, errors=None),
    AnalysisResult("m", True, errors="boom"),
    AnalysisResult("m", True, errors=[{"ayah": 1}]),
    AnalysisResult("m", True, warnings="FAKE_RESULT"),
    AnalysisResult("m", True, warnings=[123]),
    AnalysisResult("", True),
    AnalysisResult("m" * 300, True),
    AnalysisResult("m", True, errors=[_error(ayah=8)]),   # outside range
    AnalysisResult("m", True, errors=[_error(ayah=0)]),
    AnalysisResult("m", True, errors=[_error(ayah=True)]),
    AnalysisResult("m", True, errors=[_error(severity="critical")]),
    AnalysisResult("m", True, errors=[_error(word_index=-1)]),
    AnalysisResult("m", True, errors=[_error(word_index=True)]),
    AnalysisResult("m", True, errors=[_error(message_ar=None)]),
    AnalysisResult("m", True, errors=[_error(message_en="x" * 10_001)]),
    AnalysisResult("m", True, errors=[_error(type="")]),
    AnalysisResult("m", True, warnings=["w"] * 101),
    AnalysisResult("m", True, errors=[_error()] * 10_001),
]


@pytest.mark.parametrize("bad_result", MALFORMED)
def test_malformed_model_result_fails_refunds_and_recovers(
        tmp_audio_dir, bad_result):
    app, client_cm = _client(tmp_audio_dir, _PlanModel([bad_result]))
    with client_cm as client:
        response = post_analyze(client, seconds=60.0)
        assert response.status_code == 202
        job = wait_for_job(client, response.json()["job_id"])
        assert job["status"] == "failed"
        assert job["error"] == "ANALYSIS_FAILED"
        assert job["result"] is None
        assert job["audio_deleted"] is True
        assert app.state.quota.snapshot(IDENTITY).used_minutes == 0.0
        assert list(tmp_audio_dir.iterdir()) == []
        # The worker survived: the next (well-formed) job succeeds
        # and is the only one charged.
        job = wait_for_job(
            client, post_analyze(client, seconds=60.0).json()["job_id"])
        assert job["status"] == "succeeded"
        assert app.state.quota.snapshot(IDENTITY).used_minutes == 1.0
    assert list(tmp_audio_dir.iterdir()) == []


def test_fake_labelling_enforced_even_if_adapter_claims_real(tmp_audio_dir):
    lying = AnalysisResult(
        model_name="real-looking-name", is_fake=False,
        errors=[_error(is_fake=False)], warnings=[])
    _app, client_cm = _client(tmp_audio_dir, _PlanModel([lying]))
    with client_cm as client:
        job = wait_for_job(
            client, post_analyze(client).json()["job_id"])
    assert job["status"] == "succeeded"
    assert job["result"]["is_fake"] is True
    assert job["result"]["errors"][0]["is_fake"] is True
    assert any("FAKE_RESULT" in w for w in job["result"]["warnings"])


def test_self_labelled_fake_stays_fake_from_real_model(tmp_audio_dir):
    class RealModel(_PlanModel):
        is_fake = False

    result = AnalysisResult(
        model_name="m", is_fake=True, errors=[_error(is_fake=False)])
    _app, client_cm = _client(tmp_audio_dir, RealModel([result]))
    with client_cm as client:
        job = wait_for_job(
            client, post_analyze(client).json()["job_id"])
    assert job["result"]["is_fake"] is True
    assert job["result"]["errors"][0]["is_fake"] is True
    assert any("FAKE_RESULT" in w for w in job["result"]["warnings"])


def test_additive_metadata_sanitised_and_record_round_trips(tmp_audio_dir):
    # Additive fields are sanitised to honest unknowns, and the
    # stored record must read back through the durable-record
    # validator instead of turning into "not found".
    messy = AnalysisResult(
        model_name="m", is_fake=True,
        errors=[_error(
            alignment_confidence=math.nan,
            alignment_uncertain="yes",
            alignment_method="x" * 100,
            position={"surah": 1, "ayah": 1, "word_index": 0},
        )],
        reference_word_count=10**12,
        reference_phoneme_count=-3,
        predicted_phoneme_count="many",
    )
    app, client_cm = _client(tmp_audio_dir, _PlanModel([messy]))
    with client_cm as client:
        job_id = post_analyze(client).json()["job_id"]
        job = wait_for_job(client, job_id)
    assert job["status"] == "succeeded"
    (error,) = job["result"]["errors"]
    assert error["alignment_confidence"] is None
    assert error["alignment_uncertain"] is False
    assert error["alignment_method"] is None
    assert error["position"] is None
    assert job["result"]["summary"]["reference_word_count"] is None
    assert job["result"]["summary"]["coverage_ratio"] is None
    restored = record_to_job(app.state.queue.get(job_id).to_record())
    assert restored.status == "succeeded"
    assert restored.result.errors[0].alignment_uncertain is False


def test_model_raising_timeout_error_is_failure_not_server_timeout(
        tmp_audio_dir):
    model = _PlanModel([TimeoutError("inner deadline /secret/path")])
    app, client_cm = _client(
        tmp_audio_dir, model, analysis_timeout_seconds=60.0)
    with client_cm as client:
        job = wait_for_job(
            client, post_analyze(client, seconds=60.0).json()["job_id"])
        assert job["status"] == "failed"
        assert job["error"] == "ANALYSIS_FAILED"
        assert "secret" not in str(job)
        assert app.state.quota.snapshot(IDENTITY).used_minutes == 0.0
        assert wait_for_job(
            client, post_analyze(client).json()["job_id"]
        )["status"] == "succeeded"


def test_warmup_raising_timeout_error_marks_not_ready(tmp_audio_dir):
    class WarmupTimeout(FakeModel):
        async def warmup(self):
            raise TimeoutError("inner load deadline")

    settings = Settings(
        tmp_dir=tmp_audio_dir, allow_unauthenticated=True,
        model_warmup_timeout_seconds=60.0)
    with TestClient(create_app(settings, model=WarmupTimeout())) as client:
        deadline = time.time() + 5
        while client.get("/ready").json()["warmup_state"] == "pending":
            assert time.time() < deadline
            time.sleep(0.02)
        ready = client.get("/ready")
        assert ready.status_code == 503
        assert ready.json()["warmup_state"] == "failed"
        assert client.get("/health").status_code == 200
        refused = post_analyze(client)
        assert refused.status_code == 503
        assert refused.json()["detail"]["code"] == "MODEL_NOT_READY"


def test_full_local_fake_experience_end_to_end(tmp_audio_dir):
    """Default backend, no injected model: the whole local journey
    a developer runs, with the fake labelled at every surface."""
    settings = Settings(
        tmp_dir=tmp_audio_dir,
        device_token_secret="e2e-local-test-secret-0123456789abcdef",
        metrics_token="e2e-metrics-token-0123456789",
        daily_quota_minutes=1.0,
    )
    assert settings.model_backend == "fake"
    with TestClient(create_app(settings)) as client:
        health = client.get("/health").json()
        assert health["is_fake_model"] is True
        assert health["model_name"] == "fake-deterministic-v1"
        ready = client.get("/ready")
        assert ready.status_code == 200
        assert ready.json()["is_fake_model"] is True
        assert ready.json()["compute"] is None

        # No credential: the API is not silently open.
        assert post_analyze(client).status_code == 401

        registered = client.post("/v1/devices/register")
        assert registered.status_code == 201
        token = registered.json()["device_token"]
        auth = {"Authorization": f"Bearer {token}"}

        def analyze(key):
            return client.post(
                "/v1/analyze",
                files={"file": ("recitation.wav", make_wav_bytes(60.0),
                                "audio/wav")},
                data={"surah": 1, "ayah_start": 1, "ayah_end": 7,
                      "riwaya": "hafs"},
                headers={**auth, "Idempotency-Key": key},
            )

        accepted = analyze("e2e-local-key-1")
        assert accepted.status_code == 202, accepted.text
        body = accepted.json()
        assert body["quota"]["used_minutes"] == 1.0

        deadline = time.time() + 5
        while True:
            job = client.get(body["poll_url"], headers=auth).json()
            if job["status"] in ("succeeded", "failed"):
                break
            assert time.time() < deadline, job
            time.sleep(0.02)
        assert job["status"] == "succeeded"
        assert job["audio_deleted"] is True
        result = job["result"]
        assert result["is_fake"] is True
        assert all(e["is_fake"] for e in result["errors"])
        assert any("FAKE_RESULT" in w for w in result["warnings"])
        # Fake coverage is honestly unknown, never "complete".
        assert result["summary"]["coverage_ratio"] is None

        # Replay: same job, no second quota charge or analysis.
        replay = analyze("e2e-local-key-1")
        assert replay.status_code == 202
        assert replay.json()["job_id"] == body["job_id"]
        assert replay.json()["idempotent_replay"] is True
        assert replay.json()["quota"]["used_minutes"] == 1.0

        # Another device cannot read the job (404, not 403).
        other = client.post("/v1/devices/register").json()
        denied = client.get(
            body["poll_url"],
            headers={"Authorization": f"Bearer {other['device_token']}"})
        assert denied.status_code == 404
        assert denied.json()["detail"]["code"] == "JOB_NOT_FOUND"

        # Operator surface labels the fake too.
        metrics = client.get(
            "/metrics",
            headers={"X-Metrics-Token": "e2e-metrics-token-0123456789"})
        assert metrics.status_code == 200
        assert "isghaa_fake_model 1" in metrics.text
    assert list(tmp_audio_dir.iterdir()) == []
