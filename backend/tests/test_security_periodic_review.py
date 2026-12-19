# SPDX-License-Identifier: AGPL-3.0-or-later
"""Regression tests from the periodic backend security review
(layer 6). Each test names the defect it pins; all were reproduced
against the pre-fix code:

* chunked (no Content-Length) oversized upload spooled to disk in
  full by the multipart parser before any cap ran;
* analyze rate limit keyed per (IP, identity) bypassed by rotating
  freshly registered identities, and checked only after parsing;
* per-IP limits keyed on exact IPv6 address, bypassed by rotating
  addresses inside one /64;
* client-declared duration trusted for non-WAV: a 180s recording
  declared as 1s was decoded/analysed in full for 1s of quota;
* retention prune (two DELETE scans on Postgres) ran on every
  submission and every job poll;
* submit racing queue shutdown stranded a queued job + its audio
  with no worker left;
* Settings repr leaked every secret; the legacy shared token had
  no minimum length; attacker-controlled job_id was logged raw.
"""
import asyncio
import logging
import shutil
import subprocess

import httpx
import pytest
from fastapi.testclient import TestClient

from app.config import Settings
from app.jobs import Job, JobQueue
from app.main import _rate_limit_bucket, create_app
from app.model_port import AnalysisRequest
from tests.conftest import make_wav_bytes

SECRET = "periodic-review-secret-0123456789abcdef"


def _multipart_payload(boundary: str, file_bytes: bytes) -> bytes:
    head = (
        f"--{boundary}\r\n"
        'Content-Disposition: form-data; name="surah"\r\n\r\n1\r\n'
        f"--{boundary}\r\n"
        'Content-Disposition: form-data; name="ayah_start"\r\n\r\n1\r\n'
        f"--{boundary}\r\n"
        'Content-Disposition: form-data; name="ayah_end"\r\n\r\n1\r\n'
        f"--{boundary}\r\n"
        'Content-Disposition: form-data; name="file"; '
        'filename="x.wav"\r\nContent-Type: audio/wav\r\n\r\n'
    ).encode()
    return head + file_bytes + f"\r\n--{boundary}--\r\n".encode()


def test_chunked_oversized_upload_aborted_at_cap(tmp_audio_dir):
    # No Content-Length (async-streamed body): the guard must stop
    # reading at the cap and answer 413, not spool the whole body
    # through the multipart parser first.
    settings = Settings(
        tmp_dir=tmp_audio_dir, allow_unauthenticated=True,
        max_audio_bytes=2048,
    )
    app = create_app(settings)
    boundary = "----periodic-boundary"
    payload = _multipart_payload(
        boundary, b"RIFF" + b"\x00" * 8 + b"WAVE" + b"A" * (200 * 1024)
    )
    chunks = [payload[i:i + 8192] for i in range(0, len(payload), 8192)]
    consumed = [0]

    async def gen():
        for chunk in chunks:
            consumed[0] += 1
            yield chunk

    async def run():
        transport = httpx.ASGITransport(app=app)
        async with httpx.AsyncClient(
            transport=transport, base_url="http://test"
        ) as client:
            return await client.post(
                "/v1/analyze",
                content=gen(),
                headers={
                    "Content-Type":
                        f"multipart/form-data; boundary={boundary}"
                },
            )

    response = asyncio.run(run())
    assert response.status_code == 413
    assert response.json()["detail"]["code"] == "AUDIO_TOO_LARGE"
    assert response.headers["x-content-type-options"] == "nosniff"
    # Aborted near the cap (2048 + 64KiB margin), nowhere near the
    # full 200KiB body.
    assert consumed[0] < len(chunks) // 2


def test_chunked_valid_upload_still_accepted(tmp_audio_dir):
    # The spool-and-replay guard must not break a normal streamed
    # (chunked) submission within the cap.
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    boundary = "----periodic-boundary"
    payload = _multipart_payload(boundary, make_wav_bytes(1.0))
    chunks = [payload[i:i + 4096] for i in range(0, len(payload), 4096)]

    async def gen():
        for chunk in chunks:
            yield chunk

    async def run():
        transport = httpx.ASGITransport(app=create_app(settings))
        async with httpx.AsyncClient(
            transport=transport, base_url="http://test"
        ) as client:
            return await client.post(
                "/v1/analyze",
                content=gen(),
                headers={
                    "Content-Type":
                        f"multipart/form-data; boundary={boundary}"
                },
            )

    response = asyncio.run(run())
    assert response.status_code == 202


def test_identity_rotation_hits_aggregate_ip_limit(tmp_audio_dir):
    # Per-identity limit 2/min: rotating identities from one IP
    # used to multiply the effective limit without bound. The
    # aggregate per-IP cap is 3x the per-identity limit.
    settings = Settings(
        tmp_dir=tmp_audio_dir, allow_unauthenticated=True,
        rate_limit_per_minute=2,
    )
    with TestClient(create_app(settings)) as client:
        def submit(identity):
            return client.post(
                "/v1/analyze",
                files={"file": ("r.wav", make_wav_bytes(1.0),
                                "audio/wav")},
                data={"surah": 1, "ayah_start": 1, "ayah_end": 1},
                headers={"X-Client-Id": identity},
            ).status_code

        # Single identity still limited at 2.
        assert [submit("a"), submit("a"), submit("a")] == [202, 202, 429]
        # Rotation: b and c fill the aggregate bucket (2+2+2=6).
        assert [submit("b"), submit("b")] == [202, 202]
        assert [submit("c"), submit("c")] == [202, 202]
        # A fresh identity from the same IP is now aggregate-limited.
        assert submit("d") == 429


def test_ipv6_rotation_inside_slash64_shares_register_bucket(tmp_audio_dir):
    settings = Settings(
        tmp_dir=tmp_audio_dir,
        device_token_secret=SECRET,
        trusted_proxy_ips=("127.0.0.1",),
        device_register_rate_limit_per_minute=2,
    )
    with TestClient(
        create_app(settings), client=("127.0.0.1", 12345)
    ) as client:
        def register(ip):
            return client.post(
                "/v1/devices/register",
                headers={"X-Forwarded-For": ip},
            ).status_code

        assert register("2001:db8:1:2::1") == 201
        assert register("2001:db8:1:2::2") == 201
        # Same /64, fresh address: same bucket.
        assert register("2001:db8:1:2::99") == 429
        # A different /64 is a different host allocation.
        assert register("2001:db8:1:3::1") == 201


def test_rate_limit_bucket_shapes():
    assert _rate_limit_bucket("203.0.113.9") == "203.0.113.9"
    assert _rate_limit_bucket("2001:db8:1:2::99") == "2001:db8:1:2::/64"
    assert _rate_limit_bucket("::ffff:203.0.113.9") == "203.0.113.9"
    assert _rate_limit_bucket("testclient") == "testclient"


def test_prune_throttled_across_polls(tmp_audio_dir):
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    app = create_app(settings)
    calls = [0]
    original = app.state.queue.prune_finished

    def counting(retention):
        calls[0] += 1
        return original(retention)

    app.state.queue.prune_finished = counting
    with TestClient(app) as client:
        response = client.post(
            "/v1/analyze",
            files={"file": ("r.wav", make_wav_bytes(1.0), "audio/wav")},
            data={"surah": 1, "ayah_start": 1, "ayah_end": 1},
        )
        assert response.status_code == 202
        job_id = response.json()["job_id"]
        calls[0] = 0
        for _ in range(20):
            assert client.get(f"/v1/jobs/{job_id}").status_code == 200
        # Was 20 (one per poll); throttled to at most one per 10s.
        assert calls[0] <= 1


def test_submit_after_queue_stop_refused(tmp_path):
    async def run():
        async def handler(job):
            pass

        queue = JobQueue(
            max_concurrency=1, max_size=10,
            low_priority_max_wait_seconds=300, handler=handler,
        )
        await queue.start()
        await queue.stop()
        audio = tmp_path / "orphan.wav"
        audio.write_bytes(b"x")
        job = Job(
            request=AnalysisRequest(1, 1, 1, "hafs", 1.0),
            audio_path=audio, identity="device:x",
            priority="normal", over_quota=False,
        )
        # Refused (caller refunds + deletes audio) instead of
        # stranding the job queued forever with no worker.
        assert (await queue.submit(job)).refusal == "queue_full"

    asyncio.run(run())


def test_durable_queue_submit_after_stop_refused(tmp_path):
    # Redis/Postgres queues: submit must refuse before touching
    # the store once stopping, for the same shutdown race.
    from app.postgres_store import PostgresJobQueue
    from app.redis_store import RedisJobQueue

    audio = tmp_path / "orphan.wav"
    audio.write_bytes(b"x")
    job = Job(
        request=AnalysisRequest(1, 1, 1, "hafs", 1.0),
        audio_path=audio, identity="device:x",
        priority="normal", over_quota=False,
    )

    async def handler(j):
        pass

    redis_queue = RedisJobQueue(
        client=None, store=None, max_concurrency=1, max_size=10,
        low_priority_max_wait_seconds=300, handler=handler,
    )
    redis_queue._stopping = True
    assert asyncio.run(redis_queue.submit(job)).refusal == "queue_full"

    postgres_queue = PostgresJobQueue(
        connection=None, store=None, max_concurrency=1, max_size=10,
        low_priority_max_wait_seconds=300, handler=handler,
    )
    postgres_queue._stopping = True
    assert asyncio.run(postgres_queue.submit(job)).refusal == "queue_full"


def test_settings_repr_never_contains_secrets():
    settings = Settings(
        api_token="legacy-secret-value-0123456789",
        device_token_secret=SECRET,
        metrics_token="metrics-secret-value-0123456789",
        store_backend="redis",
        redis_url="redis://:redis-password@localhost:6379/0",
    )
    rendered = repr(settings)
    for secret in (
        "legacy-secret-value-0123456789",
        SECRET,
        "metrics-secret-value-0123456789",
        "redis-password",
    ):
        assert secret not in rendered


def test_weak_legacy_api_token_rejected():
    with pytest.raises(ValueError, match="api_token must be at least 16"):
        Settings(api_token="short")


def test_malformed_job_id_not_logged_raw(tmp_audio_dir, caplog):
    class ExplodingQueue:
        depth = 0
        running = 0

        async def start(self):
            pass

        async def stop(self):
            return []

        async def submit(self, job):
            return 1

        def get(self, job_id):
            raise RuntimeError("store down")

        def prune_finished(self, retention):
            return 0

    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    app = create_app(settings, queue=ExplodingQueue())
    with TestClient(app, raise_server_exceptions=False) as client:
        with caplog.at_level(logging.ERROR, logger="isghaa.api"):
            response = client.get("/v1/jobs/abc%0AFAKE-LOG-LINE")
    assert response.status_code == 503
    assert "FAKE-LOG-LINE" not in caplog.text
    assert "<malformed>" in caplog.text


@pytest.mark.skipif(
    shutil.which("ffmpeg") is None, reason="ffmpeg not installed"
)
def test_decode_capped_at_declared_duration(tmp_path):
    # A 10s MP3 declared as 1s (quota charged 1s) must decode to
    # roughly the paid duration + grace, not the full 10s; with no
    # declaration the global cap applies as before. Also pins the
    # demuxer whitelist against every allowed container format.
    np = pytest.importorskip("numpy")
    from app.muaalem_model import SAMPLE_RATE, decode_audio_ffmpeg

    def generate(name, *extra):
        path = tmp_path / name
        subprocess.run(
            ["ffmpeg", "-v", "error", "-f", "lavfi",
             "-i", "sine=frequency=440:duration=10",
             "-ar", "16000", "-ac", "1", *extra, str(path), "-y"],
            check=True, capture_output=True,
        )
        return path

    mp3 = generate("ten.mp3")
    capped = decode_audio_ffmpeg(mp3, 180.0, declared_seconds=1.0)
    assert len(capped) <= 2.5 * SAMPLE_RATE
    full = decode_audio_ffmpeg(mp3, 180.0)
    assert len(full) >= 9 * SAMPLE_RATE

    for name, extra in (
        ("a.wav", []),
        ("a.mp3", []),
        ("a.m4a", []),
        ("a.ogg", ["-c:a", "libopus"]),
        ("a.webm", ["-c:a", "libopus"]),
        ("a.aac", ["-c:a", "aac", "-f", "adts"]),
        ("a.flac", []),
    ):
        path = tmp_path / name
        subprocess.run(
            ["ffmpeg", "-v", "error", "-f", "lavfi",
             "-i", "sine=frequency=440:duration=1",
             "-ar", "16000", "-ac", "1", *extra, str(path), "-y"],
            check=True, capture_output=True,
        )
        wave = decode_audio_ffmpeg(path, 180.0, declared_seconds=1.0)
        assert 0 < len(wave) <= 2.5 * SAMPLE_RATE, name
    assert np is not None
