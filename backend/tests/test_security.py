# SPDX-License-Identifier: AGPL-3.0-or-later
"""Security regression tests (2026-12-19 audit)."""
import pytest
from fastapi.testclient import TestClient

from app.audio import matches_magic
from app.config import Settings
from app.main import create_app
from tests.conftest import make_wav_bytes, post_analyze, wait_for_job


def _settings(tmp_audio_dir, **kw):
    return Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True, **kw)


def test_fail_closed_without_token(tmp_audio_dir):
    with pytest.raises(ValueError, match="ISGHAA_API_TOKEN"):
        create_app(Settings(tmp_dir=tmp_audio_dir))


def test_docs_disabled_by_default(client):
    assert client.get("/docs").status_code == 404
    assert client.get("/openapi.json").status_code == 404


def test_security_headers(client):
    r = client.get("/health")
    assert r.headers["x-content-type-options"] == "nosniff"
    assert r.headers["cache-control"] == "no-store"


def test_no_cors_by_default(client):
    r = client.get("/health", headers={"Origin": "https://evil.example"})
    assert "access-control-allow-origin" not in r.headers


def test_cors_explicit_origin_only(tmp_audio_dir):
    settings = _settings(tmp_audio_dir, cors_origins=("https://app.example",))
    with TestClient(create_app(settings)) as c:
        ok = c.get("/health", headers={"Origin": "https://app.example"})
        assert ok.headers["access-control-allow-origin"] == "https://app.example"
        bad = c.get("/health", headers={"Origin": "https://evil.example"})
        assert "access-control-allow-origin" not in bad.headers
    with pytest.raises(ValueError):
        _settings(tmp_audio_dir, cors_origins=("*",))


def test_rate_limit_429_with_retry_after(tmp_audio_dir):
    settings = _settings(tmp_audio_dir, rate_limit_per_minute=2)
    with TestClient(create_app(settings)) as c:
        assert post_analyze(c).status_code == 202
        assert post_analyze(c).status_code == 202
        third = post_analyze(c)
        assert third.status_code == 429
        assert third.json()["detail"]["code"] == "RATE_LIMITED"
        assert int(third.headers["retry-after"]) >= 1
        # A different client id has its own bucket.
        assert post_analyze(c, client_id="device-2").status_code == 202


def test_invalid_client_id_rejected(client):
    r = post_analyze(client, client_id="bad id\r\nX-Injected: 1")
    assert r.status_code == 422
    assert r.json()["detail"]["code"] == "INVALID_CLIENT_ID"
    assert post_analyze(client, client_id="x" * 129).status_code == 422


def test_job_not_readable_by_other_client(client):
    job_id = post_analyze(client).json()["job_id"]
    wait_for_job(client, job_id)
    other = client.get(f"/v1/jobs/{job_id}", headers={"X-Client-Id": "device-2"})
    assert other.status_code == 404
    assert client.get(f"/v1/jobs/{job_id}").status_code == 404  # anonymous != owner


def test_renamed_non_audio_rejected_and_deleted(client, tmp_audio_dir):
    r = client.post(
        "/v1/analyze",
        files={"file": ("evil.wav", b"#EXTM3U\nhttp://169.254.169.254/", "audio/wav")},
        data={"surah": 1, "ayah_start": 1, "ayah_end": 7, "riwaya": "hafs",
              "duration_seconds": 5},
        headers={"X-Client-Id": "device-1"},
    )
    assert r.status_code == 422
    assert list(tmp_audio_dir.iterdir()) == []


def test_nan_duration_rejected(client):
    r = client.post(
        "/v1/analyze",
        files={"file": ("r.mp3", b"ID3" + b"\x00" * 100, "audio/mpeg")},
        data={"surah": 1, "ayah_start": 1, "ayah_end": 7, "riwaya": "hafs",
              "duration_seconds": "nan"},
        headers={"X-Client-Id": "device-1"},
    )
    assert r.status_code == 422


def test_oversized_content_length_rejected_before_parse(tmp_audio_dir):
    settings = _settings(tmp_audio_dir, max_audio_bytes=1024)
    with TestClient(create_app(settings)) as c:
        r = post_analyze(c, seconds=2.0)
        assert r.status_code == 413


class LeakyModel:
    name = "leaky"
    is_fake = True

    async def analyze(self, audio_path, request):
        raise RuntimeError("/secret/path token=abc ffmpeg stderr detail")


def test_model_error_not_leaked(tmp_audio_dir):
    with TestClient(create_app(_settings(tmp_audio_dir), model=LeakyModel())) as c:
        job = wait_for_job(c, post_analyze(c).json()["job_id"])
        assert job["status"] == "failed"
        assert job["error"] == "ANALYSIS_FAILED"
        assert "secret" not in str(job)


def test_matches_magic():
    assert matches_magic(".wav", b"RIFF\x00\x00\x00\x00WAVEfmt ")
    assert not matches_magic(".wav", b"#EXTM3U\nhttp://x")
    assert matches_magic(".mp3", b"ID3\x04\x00")
    assert matches_magic(".flac", b"fLaC\x00")
    assert matches_magic(".ogg", b"OggS\x00")
    assert not matches_magic(".exe", b"MZ\x90\x00")


def test_settings_reject_non_finite(tmp_audio_dir):
    with pytest.raises(ValueError):
        _settings(tmp_audio_dir, max_audio_seconds=float("nan"))
    with pytest.raises(ValueError):
        _settings(tmp_audio_dir, rate_limit_per_minute=0)


def test_wav_upload_still_accepted(client):
    assert post_analyze(client).status_code == 202
    assert make_wav_bytes(1.0)[:4] == b"RIFF"
