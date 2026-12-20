# SPDX-License-Identifier: AGPL-3.0-or-later
"""API contract tests: pin docs/api-contract.md against the code.

These tests are the anti-drift gate for the public contract: exact
route inventory, exact response field sets, the uniform error
envelope for domain AND framework errors, every documented error
code, boundary behaviour of the size/duration/quota limits, and the
default limit values. Changing any of those must update
docs/api-contract.md and this file in the same change.
"""
import re
from pathlib import Path

import pytest
from fastapi.routing import APIRoute
from fastapi.testclient import TestClient

from app.config import Settings
from app.main import VERSION, create_app
from tests.conftest import make_wav_bytes, post_analyze, wait_for_job

BACKEND = Path(__file__).resolve().parent.parent
CONTRACT_DOC = (BACKEND / "docs" / "api-contract.md").read_text(
    encoding="utf-8")
README = (BACKEND / "README.md").read_text(encoding="utf-8")

# Every error code a client can observe (docs/api-contract.md §7),
# plus the job-level failure codes (§4). A new code in the source
# that is not listed here (and documented) fails the drift test.
DOCUMENTED_CODES = {
    # HTTP errors
    "UNAUTHORIZED", "DEVICE_TOKEN_INVALID", "DEVICE_TOKEN_EXPIRED",
    "DEVICE_TOKEN_REVOKED", "METRICS_UNAUTHORIZED", "JOB_NOT_FOUND",
    "NOT_FOUND", "METRICS_DISABLED", "METHOD_NOT_ALLOWED",
    "IDEMPOTENCY_KEY_CONFLICT", "IDEMPOTENCY_IN_PROGRESS",
    "AUDIO_TOO_LARGE", "REQUEST_TOO_LARGE", "VALIDATION_ERROR",
    "RIWAYA_NOT_SUPPORTED_FOR_AI", "INVALID_SURAH",
    "INVALID_AYAH_RANGE", "AYAH_OUT_OF_RANGE",
    "UNSUPPORTED_AUDIO_FORMAT", "EMPTY_AUDIO", "DURATION_REQUIRED",
    "AUDIO_TOO_LONG", "INVALID_IDEMPOTENCY_KEY", "INVALID_CLIENT_ID",
    "RATE_LIMITED", "IDENTITY_QUEUE_LIMIT",
    "DEVICE_REGISTRATION_DISABLED", "MODEL_NOT_READY",
    "QUEUE_FULL", "SERVICE_UNAVAILABLE", "BAD_REQUEST", "FORBIDDEN",
    "REQUEST_TIMEOUT", "UNSUPPORTED_MEDIA_TYPE",
    "HTTP_ERROR", "INTERNAL_ERROR",
    # Job-level failure codes (GET /v1/jobs/{id} -> error, HTTP 200)
    "ANALYSIS_FAILED", "ANALYSIS_TIMEOUT", "ANALYSIS_CANCELLED",
    "SERVICE_SHUTDOWN", "QUEUE_WAIT_TIMEOUT",
}

EXPECTED_ROUTES = {
    ("GET", "/health"),
    ("GET", "/ready"),
    ("GET", "/metrics"),
    ("GET", "/admin/monitor.json"),
    ("GET", "/admin/monitor"),
    ("POST", "/v1/devices/register"),
    ("POST", "/v1/analyze"),
    ("GET", "/v1/jobs/{job_id}"),
}


def assert_envelope(response, status, code):
    assert response.status_code == status, response.text
    detail = response.json()["detail"]
    assert detail["code"] == code
    assert detail["message_ar"]
    assert detail["message_en"]
    return detail


def device_client(tmp_audio_dir, **overrides):
    settings = Settings(
        tmp_dir=tmp_audio_dir,
        device_token_secret="contract-test-secret-" + "x" * 32,
        **overrides,
    )
    return TestClient(create_app(settings))


def register(client):
    response = client.post("/v1/devices/register")
    assert response.status_code == 201, response.text
    return response.json()


def analyze_as(client, token, *, seconds=1.0, **form):
    data = {"surah": 1, "ayah_start": 1, "ayah_end": 7, "riwaya": "hafs"}
    data.update(form)
    return client.post(
        "/v1/analyze",
        files={"file": ("recitation.wav", make_wav_bytes(seconds),
                        "audio/wav")},
        data=data,
        headers={"Authorization": f"Bearer {token}"},
    )


# --- inventory, versions, defaults ------------------------------------

def test_route_inventory_is_exactly_the_documented_eight(tmp_audio_dir):
    app = create_app(Settings(tmp_dir=tmp_audio_dir,
                              allow_unauthenticated=True))
    routes = {
        (method, route.path)
        for route in app.routes if isinstance(route, APIRoute)
        for method in route.methods
    }
    assert routes == EXPECTED_ROUTES


def test_versions_are_pinned(client):
    assert VERSION == "0.1.0"
    assert client.get("/health").json()["version"] == "0.1.0"
    assert client.get("/ready").json()["version"] == "0.1.0"


def test_default_limits_are_pinned():
    settings = Settings()
    assert settings.max_audio_bytes == 10 * 1024 * 1024
    assert settings.max_audio_seconds == 180.0
    assert settings.daily_quota_minutes == 30.0
    assert settings.rate_limit_per_minute == 20
    assert settings.device_register_rate_limit_per_minute == 10
    assert settings.device_token_ttl_seconds == 30 * 24 * 3600
    assert settings.queue_max_size == 1000
    assert settings.queue_max_waiting_per_identity == 16
    assert settings.max_concurrency == 2
    assert settings.low_priority_max_wait_seconds == 300.0
    assert settings.analysis_timeout_seconds == 600.0
    assert settings.request_body_timeout_seconds == 120.0
    assert settings.max_non_audio_body_bytes == 16 * 1024
    assert settings.queue_max_wait_seconds == 3600.0
    assert settings.model_warmup_timeout_seconds == 900.0
    assert settings.job_retention_seconds == 3600.0
    assert settings.idempotency_retention_seconds == 24 * 3600.0
    assert settings.enable_docs is False
    assert settings.metrics_enabled is True


def test_every_documented_code_is_in_the_contract_doc():
    for code in sorted(DOCUMENTED_CODES):
        assert code in CONTRACT_DOC, f"{code} missing from api-contract.md"
    assert "docs/api-contract.md" in README


def test_no_undocumented_error_code_in_source():
    # Anti-drift: any UPPER_SNAKE literal that looks like an error
    # code in the API layer must be documented above. Env-var names
    # and container magics are not error codes.
    ignore = {"RIFF", "WAVE", "DENY", "OPTIONS", "POST", "PATH",
              "LC_ALL"}
    found = set()
    for name in ("main.py", "quran.py", "device_auth.py", "jobs.py",
                 "redis_store.py", "postgres_store.py"):
        source = (BACKEND / "app" / name).read_text(encoding="utf-8")
        for literal in re.findall(r'"([A-Z][A-Z0-9_]{3,})"', source):
            if literal.startswith("ISGHAA_") or literal in ignore:
                continue
            found.add(literal)
    assert found <= DOCUMENTED_CODES, (
        f"undocumented codes in source: {sorted(found - DOCUMENTED_CODES)}")
    # And every documented HTTP/job code really is produced somewhere
    # (framework fallbacks BAD_REQUEST/FORBIDDEN/HTTP_ERROR/
    # INTERNAL_ERROR are produced by the envelope wrapper).
    assert DOCUMENTED_CODES <= found | {
        "BAD_REQUEST", "FORBIDDEN", "HTTP_ERROR", "INTERNAL_ERROR"}


# --- health / ready field sets -----------------------------------------

HEALTH_KEYS = {
    "status", "version", "model_backend", "model_name", "is_fake_model",
    "store_backend", "store_ok", "max_concurrency", "queue_depth",
    "running_jobs", "daily_quota_minutes", "device_auth_enabled",
    "shared_token_enabled", "idempotency_supported", "model_ready",
    "warmup_state",
}
READY_KEYS = {
    "status", "version", "model_backend", "model_name", "is_fake_model",
    "compute", "store_backend", "store_ok", "queue_depth",
    "running_jobs", "warmup_state", "model_ready",
    "warmup_duration_seconds",
}


def test_health_and_ready_exact_field_sets(client):
    health = client.get("/health")
    assert health.status_code == 200
    assert set(health.json()) == HEALTH_KEYS
    assert health.json()["idempotency_supported"] is True
    ready = client.get("/ready")
    assert ready.status_code == 200
    assert set(ready.json()) == READY_KEYS
    assert ready.json()["status"] == "ready"
    # Security headers on every response (contract §2).
    for response in (health, ready):
        assert response.headers["x-content-type-options"] == "nosniff"
        assert response.headers["cache-control"] == "no-store"
        assert response.headers["referrer-policy"] == "no-referrer"


class WarmupFailingModel:
    name = "warmup-failing-test-model"
    is_fake = True
    compute_info = None

    async def warmup(self):
        raise RuntimeError("weights missing")

    async def analyze(self, audio_path, request):  # pragma: no cover
        raise AssertionError("must never run after failed warmup")


def test_ready_503_shape_and_model_not_ready(tmp_audio_dir):
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    with TestClient(create_app(settings,
                               model=WarmupFailingModel())) as client:
        # Liveness stays green; readiness gates traffic.
        assert client.get("/health").status_code == 200
        ready = client.get("/ready")
        assert ready.status_code == 503
        assert set(ready.json()) == READY_KEYS
        assert ready.json()["status"] == "not_ready"
        assert ready.json()["warmup_state"] == "failed"
        # Analyze fails fast, before quota, with Retry-After.
        refused = post_analyze(client)
        assert_envelope(refused, 503, "MODEL_NOT_READY")
        assert refused.headers["retry-after"] == "30"


# --- register / analyze / job field sets --------------------------------

def test_register_exact_fields_and_token_shape(tmp_audio_dir):
    with device_client(tmp_audio_dir) as client:
        body = register(client)
        assert set(body) == {
            "device_id", "device_token", "token_type", "issued_at",
            "expires_at", "expires_in_seconds", "daily_quota_minutes",
        }
        assert re.fullmatch(r"[0-9a-f]{32}", body["device_id"])
        assert body["device_token"].startswith("v1.")
        assert body["token_type"] == "device"
        assert body["expires_in_seconds"] == 2592000
        assert body["daily_quota_minutes"] == 30.0
        # A client-supplied id is ignored, never claimed.
        again = client.post("/v1/devices/register",
                            json={"device_id": body["device_id"]})
        assert again.status_code == 201
        assert again.json()["device_id"] != body["device_id"]


def test_register_disabled_without_secret(client):
    # The default test client has no device secret configured.
    assert_envelope(client.post("/v1/devices/register"),
                    503, "DEVICE_REGISTRATION_DISABLED")


ANALYZE_KEYS = {
    "job_id", "status", "priority", "over_quota", "queue_position",
    "poll_url", "quota", "idempotent_replay", "message_ar", "message_en",
}
QUOTA_KEYS = {
    "daily_limit_minutes", "used_minutes", "remaining_minutes",
    "over_quota", "quota_day",
}
JOB_KEYS = {
    "job_id", "status", "priority", "over_quota", "request", "result",
    "error", "audio_deleted", "created_at", "started_at", "finished_at",
}
RESULT_KEYS = {
    "model_name", "is_fake", "contract_version", "summary", "warnings",
    "errors",
}
SUMMARY_KEYS = {
    "range_ayah_count", "total_errors", "certain_errors",
    "uncertain_errors", "high_severity_certain_errors",
    "reference_word_count", "coverage_ratio",
}
ERROR_KEYS = {
    "ayah", "type", "severity", "message_ar", "message_en",
    "word_index", "is_fake", "position", "alignment_confidence",
    "alignment_uncertain", "alignment_method", "tajweed_codes",
}


def test_analyze_and_job_exact_field_sets(tmp_audio_dir):
    with device_client(tmp_audio_dir) as client:
        token = register(client)["device_token"]
        accepted = analyze_as(client, token)
        assert accepted.status_code == 202, accepted.text
        body = accepted.json()
        assert set(body) == ANALYZE_KEYS
        assert set(body["quota"]) == QUOTA_KEYS
        assert re.fullmatch(r"[0-9a-f]{32}", body["job_id"])
        assert body["status"] == "queued"
        assert body["priority"] == "normal"
        assert body["queue_position"] >= 1
        assert body["poll_url"] == f"/v1/jobs/{body['job_id']}"
        assert body["idempotent_replay"] is False
        assert re.fullmatch(r"\d{4}-\d{2}-\d{2}",
                            body["quota"]["quota_day"])

        headers = {"Authorization": f"Bearer {token}"}
        job = None
        for _ in range(250):
            job = client.get(body["poll_url"], headers=headers).json()
            if job["status"] in ("succeeded", "failed"):
                break
        assert set(job) == JOB_KEYS
        assert job["status"] == "succeeded"
        assert job["error"] is None
        assert job["audio_deleted"] is True
        assert set(job["request"]) == {
            "surah", "ayah_start", "ayah_end", "riwaya",
            "duration_seconds",
        }
        assert job["request"]["riwaya"] == "hafs"
        result = job["result"]
        assert set(result) == RESULT_KEYS
        assert result["contract_version"] == 3
        assert result["is_fake"] is True  # fake model, always labelled
        assert set(result["summary"]) == SUMMARY_KEYS
        assert result["summary"]["range_ayah_count"] == 7
        for error in result["errors"]:
            assert set(error) == ERROR_KEYS
            assert error["severity"] in ("low", "medium", "high")
            if error["position"] is not None:
                assert set(error["position"]) == {
                    "surah", "ayah", "word_index", "word_index_in_range"}
    assert list(tmp_audio_dir.iterdir()) == []  # audio always deleted


def test_failed_job_error_code_and_audio_deleted(tmp_audio_dir):
    class FailingModel:
        name = "failing-contract-model"
        is_fake = True

        async def analyze(self, audio_path, request):
            raise RuntimeError("boom with /secret/path")

    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    with TestClient(create_app(settings, model=FailingModel())) as client:
        job_id = post_analyze(client).json()["job_id"]
        job = wait_for_job(client, job_id)
        assert job["status"] == "failed"
        assert job["error"] == "ANALYSIS_FAILED"
        assert job["result"] is None
        assert job["audio_deleted"] is True
    assert list(tmp_audio_dir.iterdir()) == []


# --- uniform envelope: framework errors ---------------------------------

def test_unknown_route_and_wrong_method_use_uniform_envelope(client):
    assert_envelope(client.get("/v2/analyze"), 404, "NOT_FOUND")
    assert_envelope(client.get("/"), 404, "NOT_FOUND")
    assert_envelope(client.get("/docs"), 404, "NOT_FOUND")
    assert_envelope(client.get("/openapi.json"), 404, "NOT_FOUND")
    wrong = client.get("/v1/devices/register")
    assert_envelope(wrong, 405, "METHOD_NOT_ALLOWED")
    assert "POST" in wrong.headers["allow"]
    # HEAD is not part of the contract; health checks use GET.
    assert client.head("/health").status_code == 405


def test_protected_route_auth_precedes_method_check(tmp_audio_dir):
    with device_client(tmp_audio_dir) as client:
        # No credentials: 401 even for a wrong method (auth first).
        assert_envelope(client.get("/v1/analyze"), 401, "UNAUTHORIZED")
        assert_envelope(client.delete("/v1/jobs/abc"), 401, "UNAUTHORIZED")
        token = register(client)["device_token"]
        headers = {"Authorization": f"Bearer {token}"}
        assert_envelope(client.get("/v1/analyze", headers=headers),
                        405, "METHOD_NOT_ALLOWED")
        assert_envelope(client.delete("/v1/jobs/abc", headers=headers),
                        405, "METHOD_NOT_ALLOWED")


def test_validation_error_envelope_without_input_echo(tmp_audio_dir):
    with device_client(tmp_audio_dir) as client:
        token = register(client)["device_token"]
        response = client.post(
            "/v1/analyze",
            data={"surah": "secret-value"},
            headers={"Authorization": f"Bearer {token}"},
        )
        detail = assert_envelope(response, 422, "VALIDATION_ERROR")
        assert detail["fields"], "fields list must name the bad fields"
        for field in detail["fields"]:
            assert set(field) == {"loc", "type", "msg"}
        locs = {tuple(field["loc"]) for field in detail["fields"]}
        assert ("body", "file") in locs
        assert ("body", "surah") in locs
        # Submitted values are never echoed back.
        assert "secret-value" not in response.text


def test_docs_opt_in_openapi_matches_contract(tmp_audio_dir):
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True,
                        enable_docs=True)
    with TestClient(create_app(settings)) as client:
        spec = client.get("/openapi.json")
        assert spec.status_code == 200
        assert spec.json()["info"]["version"] == VERSION
        assert set(spec.json()["paths"]) == {
            path for _, path in EXPECTED_ROUTES}


# --- domain error codes ---------------------------------------------------

@pytest.mark.parametrize("form,code", [
    ({"riwaya": "warsh"}, "RIWAYA_NOT_SUPPORTED_FOR_AI"),
    ({"surah": 0}, "INVALID_SURAH"),
    ({"surah": 115}, "INVALID_SURAH"),
    ({"ayah_start": 0}, "INVALID_AYAH_RANGE"),
    ({"ayah_start": 5, "ayah_end": 4}, "INVALID_AYAH_RANGE"),
    ({"ayah_end": 8}, "AYAH_OUT_OF_RANGE"),  # Al-Fatiha has 7 ayahs
])
def test_range_and_riwaya_error_codes(client, form, code):
    assert_envelope(post_analyze(client, **form), 422, code)


def test_hafs_aliases_accepted(client):
    for alias in ("hafs", "HAFS", "hafs_an_asim", "حفص"):
        response = post_analyze(client, riwaya=alias)
        assert response.status_code == 202, (alias, response.text)
        wait_for_job(client, response.json()["job_id"])


def _post_file(client, filename, content, **form):
    data = {"surah": 1, "ayah_start": 1, "ayah_end": 7, "riwaya": "hafs"}
    data.update(form)
    return client.post(
        "/v1/analyze",
        files={"file": (filename, content, "application/octet-stream")},
        data=data,
        headers={"X-Client-Id": "device-1"},
    )


def test_audio_format_and_duration_error_codes(client, tmp_audio_dir):
    assert_envelope(_post_file(client, "r.txt", b"hello"),
                    422, "UNSUPPORTED_AUDIO_FORMAT")
    assert_envelope(_post_file(client, "r.wav", b""),
                    422, "EMPTY_AUDIO")
    # Right suffix, wrong magic bytes.
    assert_envelope(_post_file(client, "r.wav", b"not a wav file....."),
                    422, "UNSUPPORTED_AUDIO_FORMAT")
    # Non-WAV without a declared duration.
    assert_envelope(_post_file(client, "r.mp3", b"ID3" + b"\x00" * 64),
                    422, "DURATION_REQUIRED")
    # Non-finite / non-positive declared durations.
    for bad in ("nan", "inf", "0", "-5"):
        assert_envelope(
            _post_file(client, "r.mp3", b"ID3" + b"\x00" * 64,
                       duration_seconds=bad),
            422, "DURATION_REQUIRED")
    assert list(tmp_audio_dir.iterdir()) == []  # rejected audio deleted


def test_auth_and_job_error_codes(tmp_audio_dir):
    with device_client(tmp_audio_dir) as client:
        assert_envelope(client.get("/v1/jobs/abc"), 401, "UNAUTHORIZED")
        assert_envelope(
            client.get("/v1/jobs/abc",
                       headers={"Authorization": "Bearer v1.forged.x.y.z"}),
            401, "DEVICE_TOKEN_INVALID")
        token = register(client)["device_token"]
        headers = {"Authorization": f"Bearer {token}"}
        assert_envelope(client.get("/v1/jobs/does-not-exist",
                                   headers=headers),
                        404, "JOB_NOT_FOUND")
        # Another identity's job is indistinguishable from missing.
        job_id = analyze_as(client, token).json()["job_id"]
        other = register(client)["device_token"]
        assert_envelope(
            client.get(f"/v1/jobs/{job_id}",
                       headers={"Authorization": f"Bearer {other}"}),
            404, "JOB_NOT_FOUND")


def test_metrics_error_codes(tmp_audio_dir):
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True,
                        metrics_enabled=False)
    with TestClient(create_app(settings)) as client:
        assert_envelope(client.get("/metrics"), 404, "METRICS_DISABLED")
        assert_envelope(client.get("/admin/monitor.json"),
                        404, "METRICS_DISABLED")
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True,
                        metrics_token="contract-metrics-token-1234")
    with TestClient(create_app(settings)) as client:
        denied = client.get("/metrics")
        assert_envelope(denied, 401, "METRICS_UNAUTHORIZED")
        assert "www-authenticate" in denied.headers


# --- limit boundaries ------------------------------------------------------

def test_size_boundary_equal_is_accepted_over_is_413(tmp_audio_dir):
    wav = make_wav_bytes(1.0)
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True,
                        max_audio_bytes=len(wav))
    with TestClient(create_app(settings)) as client:
        accepted = _post_file(client, "r.wav", wav)
        assert accepted.status_code == 202, accepted.text
        wait_for_job(client, accepted.json()["job_id"])
        over = _post_file(client, "r.wav", wav + b"\x00")
        assert_envelope(over, 413, "AUDIO_TOO_LARGE")
    assert list(tmp_audio_dir.iterdir()) == []


def test_oversized_body_on_non_audio_route_is_request_too_large(
        tmp_audio_dir):
    with device_client(tmp_audio_dir, max_audio_bytes=1024) as client:
        response = client.post("/v1/devices/register",
                               content=b"x" * 200_000)
        assert_envelope(response, 413, "REQUEST_TOO_LARGE")


def test_duration_boundary_equal_is_accepted_over_is_422(tmp_audio_dir):
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True,
                        max_audio_seconds=2.0)
    with TestClient(create_app(settings)) as client:
        accepted = post_analyze(client, seconds=2.0)
        assert accepted.status_code == 202, accepted.text
        wait_for_job(client, accepted.json()["job_id"])
        assert_envelope(post_analyze(client, seconds=3.0),
                        422, "AUDIO_TOO_LONG")


def test_over_quota_is_low_priority_never_rejected(tmp_audio_dir):
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True,
                        daily_quota_minutes=0.01)  # 0.6s of normal priority
    with TestClient(create_app(settings)) as client:
        first = post_analyze(client, seconds=1.0)
        # Crossing the line inside one job keeps normal priority
        # (judged on usage before the deduction).
        assert first.status_code == 202
        assert first.json()["priority"] == "normal"
        second = post_analyze(client, seconds=1.0)
        assert second.status_code == 202  # gradual queue, NOT rejected
        assert second.json()["priority"] == "low"
        assert second.json()["over_quota"] is True
        assert second.json()["quota"]["remaining_minutes"] == 0.0
        for response in (first, second):
            wait_for_job(client, response.json()["job_id"])


def test_rate_limits_return_429_with_retry_after(tmp_audio_dir):
    with device_client(tmp_audio_dir,
                       device_register_rate_limit_per_minute=1) as client:
        register(client)
        limited = client.post("/v1/devices/register")
        assert_envelope(limited, 429, "RATE_LIMITED")
        assert int(limited.headers["retry-after"]) >= 1
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True,
                        rate_limit_per_minute=1)
    with TestClient(create_app(settings)) as client:
        assert post_analyze(client).status_code == 202
        limited = post_analyze(client)
        assert_envelope(limited, 429, "RATE_LIMITED")
        assert int(limited.headers["retry-after"]) >= 1


# --- idempotency contract ---------------------------------------------------

def test_idempotency_replay_conflict_and_invalid_key(tmp_audio_dir):
    with device_client(tmp_audio_dir) as client:
        token = register(client)["device_token"]
        headers = {"Authorization": f"Bearer {token}",
                   "Idempotency-Key": "contract-key-1"}
        wav = make_wav_bytes(1.0)
        form = {"surah": 1, "ayah_start": 1, "ayah_end": 7,
                "riwaya": "hafs"}
        first = client.post(
            "/v1/analyze", headers=headers, data=form,
            files={"file": ("r.wav", wav, "audio/wav")})
        assert first.status_code == 202, first.text
        assert first.json()["idempotent_replay"] is False

        replay = client.post(
            "/v1/analyze", headers=headers, data=form,
            files={"file": ("r.wav", wav, "audio/wav")})
        assert replay.status_code == 202
        assert replay.json()["job_id"] == first.json()["job_id"]
        assert replay.json()["idempotent_replay"] is True
        assert replay.headers["idempotent-replay"] == "true"
        assert set(replay.json()) == ANALYZE_KEYS
        # No second quota charge: the original snapshot comes back.
        assert replay.json()["quota"] == first.json()["quota"]

        conflict = client.post(
            "/v1/analyze", headers=headers,
            data={**form, "ayah_end": 6},
            files={"file": ("r.wav", wav, "audio/wav")})
        assert_envelope(conflict, 409, "IDEMPOTENCY_KEY_CONFLICT")

        invalid = client.post(
            "/v1/analyze",
            headers={"Authorization": f"Bearer {token}",
                     "Idempotency-Key": "bad key!"},
            data=form, files={"file": ("r.wav", wav, "audio/wav")})
        assert_envelope(invalid, 422, "INVALID_IDEMPOTENCY_KEY")
    assert list(tmp_audio_dir.iterdir()) == []
