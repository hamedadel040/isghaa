# SPDX-License-Identifier: AGPL-3.0-or-later
"""Size/timeout/log-safety layer.

Defects pinned (all present before this layer):
* a slow-drip request body pinned its connection + spool file
  forever (no body-arrival deadline), and chunked bodies on
  non-audio routes were unbounded (only Content-Length was capped,
  at the audio limit);
* ambiguous framing (duplicate Content-Length/Authorization,
  Content-Length + Transfer-Encoding, negative length) was guessed
  at instead of refused, and a non-multipart analyze body or a
  malformed Idempotency-Key was discovered only after spooling and
  parsing up to 10 MiB;
* model warmup had no ceiling (readiness pending forever while
  analyze queued audio), and a queued job had no wait ceiling
  (audio retained behind a deep queue for days);
* ``log.exception`` emitted raw exception messages (DSNs, paths,
  model/transcript text) and uvicorn access logs carried job ids
  and query strings;
* ffmpeg stdout/stderr were buffered unbounded via capture_output;
* Postgres had a connect timeout but no statement/lock timeout.
"""
import asyncio
import logging
import os
import sys
import threading
import time
import types

import httpx
import pytest
from fastapi.testclient import TestClient

from app.config import Settings
from app.jobs import Job
from app.log_safety import sanitize_log_text
from app.main import create_app
from app.model_port import AnalysisRequest, FakeModel
from tests.conftest import make_wav_bytes

SECRET = "size-timeout-secret-0123456789abcdef"


# -- log safety ------------------------------------------------------

def test_sanitize_redacts_credentials_and_sensitive_payloads():
    device_token = "v1." + "a" * 32 + ".1700000000.1702592000." + "b" * 43
    cases = [
        f"Authorization: Bearer {device_token}",
        f"token={device_token}",
        "redis://:redis-password@localhost:6379/0",
        "postgresql://user:pg-password@localhost/isghaa",
        "password=hunter2 secret: abcdef",
        "predicted_phonemes='sensitive-phoneme-text'",
        "transcript: sensitive-recitation-text",
        "data:audio/wav;base64,UklGRiQAAABXQVZF",
        "api_key=" + "k" * 48,
    ]
    for text in cases:
        cleaned = sanitize_log_text(text)
        for leaked in (
            device_token, "redis-password", "pg-password", "hunter2",
            "abcdef", "sensitive-phoneme-text",
            "sensitive-recitation-text", "UklGRiQAAABXQVZF", "k" * 48,
        ):
            assert leaked not in cleaned, (text, cleaned)


def test_sanitize_redacts_quoted_keys_and_cookies():
    # JSON / dict-repr shapes put a quote between key and colon,
    # which defeated the bare key=value pattern: short secrets
    # leaked verbatim (only >=48-char tokens were caught by the
    # generic long-token patterns). Cookie values likewise.
    cases = [
        '{"password": "hunter2secret", "api_key": "abc123short"}',
        "{'device_token': 'v1shorttoken', 'secret': 'shhh-value'}",
        '"token": "shorttok"',
        '{"transcript": "sensitive words here", "ok": 1}',
        "Cookie: session=abc123short; theme=dark",
        "Set-Cookie: session=abc123short; HttpOnly; Path=/",
        "session_id=abc123short",
    ]
    for text in cases:
        cleaned = sanitize_log_text(text)
        for leaked in (
            "hunter2secret", "abc123short", "v1shorttoken",
            "shhh-value", "shorttok", "sensitive words",
        ):
            assert leaked not in cleaned, (text, cleaned)
    # Non-sensitive neighbours survive: redaction is targeted.
    assert '"ok": 1' in sanitize_log_text(cases[3])


def test_sanitize_redacts_job_id_in_path_and_query():
    job_id = "0123456789abcdef" * 2
    cleaned = sanitize_log_text(
        f'"GET /v1/jobs/{job_id}?token=abc HTTP/1.1" 200')
    assert job_id not in cleaned
    assert "abc" not in cleaned
    # A bare job id in an app log line stays (operational, not a
    # credential; polling still requires the owner's identity).
    assert job_id in sanitize_log_text(f"analysis failed for job {job_id}")


def test_exception_message_never_reaches_log(caplog):
    log = logging.getLogger("isghaa.api")
    with caplog.at_level(logging.ERROR, logger="isghaa.api"):
        try:
            raise RuntimeError(
                "connect postgresql://u:pg-password@h/db failed; "
                "transcript: sensitive-text; "
                "Authorization: Bearer " + "t" * 48)
        except RuntimeError:
            log.exception("analysis failed for job %s", "a" * 32)
    assert "pg-password" not in caplog.text
    assert "sensitive-text" not in caplog.text
    assert "t" * 48 not in caplog.text
    assert "RuntimeError" in caplog.text  # type + frames survive
    assert "message redacted" in caplog.text


def test_log_args_bytes_objects_and_newlines_are_neutralised(caplog):
    log = logging.getLogger("isghaa.jobs")
    with caplog.at_level(logging.WARNING, logger="isghaa.jobs"):
        log.warning("audio %s path %s note %s",
                    b"RIFF-secret-audio-bytes",
                    types.SimpleNamespace(secret="nope"),
                    "line1\nFAKE-LOG-LINE")
    assert "RIFF-secret-audio-bytes" not in caplog.text
    assert "<bytes:23>" in caplog.text
    assert "nope" not in caplog.text
    assert "\nFAKE-LOG-LINE" not in caplog.text
    assert "\\nFAKE-LOG-LINE" in caplog.text


def test_uvicorn_access_log_path_is_redacted(caplog):
    job_id = "fedcba9876543210" * 2
    log = logging.getLogger("uvicorn.access")
    with caplog.at_level(logging.INFO, logger="uvicorn.access"):
        log.info('%s - "%s %s HTTP/%s" %d', "203.0.113.9:1", "GET",
                 f"/v1/jobs/{job_id}?x=1", "1.1", 200)
    assert job_id not in caplog.text
    # And uvicorn's own AccessFormatter (which unpacks
    # record.args) still formats the sanitised record.
    from uvicorn.logging import AccessFormatter

    record = caplog.records[-1]
    rendered = AccessFormatter(
        '%(client_addr)s - "%(request_line)s" %(status_code)s'
    ).format(record)
    assert job_id not in rendered
    assert "<redacted>" in rendered


# -- framing / early rejection ----------------------------------------

def _call_asgi(app, *, method="GET", path="/health", headers=()):
    sent = []

    async def receive():
        return {"type": "http.request", "body": b"", "more_body": False}

    async def send(message):
        sent.append(message)

    scope = {
        "type": "http", "http_version": "1.1", "method": method,
        "scheme": "http", "path": path, "raw_path": path.encode(),
        "query_string": b"", "root_path": "",
        "headers": [(k.lower().encode(), v.encode())
                    for k, v in headers],
        "client": ("203.0.113.9", 1234), "server": ("test", 80),
    }
    asyncio.run(app(scope, receive, send))
    status = next(m["status"] for m in sent
                  if m["type"] == "http.response.start")
    body = b"".join(m.get("body", b"") for m in sent
                    if m["type"] == "http.response.body")
    return status, body


@pytest.mark.parametrize("headers", [
    [("Content-Length", "0"), ("Content-Length", "0")],
    [("Content-Length", "-1")],
    [("Content-Length", "+5")],
    [("Content-Length", "5"), ("Transfer-Encoding", "chunked")],
    [("Transfer-Encoding", "gzip")],
    [("Authorization", "Bearer x"), ("Authorization", "Bearer y")],
    [("Authorization", "Bearer " + "x" * 5000)],
    [("Idempotency-Key", "k" * 9000)],
])
def test_ambiguous_framing_refused_400(tmp_audio_dir, headers):
    app = create_app(Settings(
        tmp_dir=tmp_audio_dir, allow_unauthenticated=True))
    status, body = _call_asgi(app, headers=headers)
    assert status == 400
    assert b"BAD_REQUEST" in body


def test_non_audio_declared_body_over_small_cap_413(tmp_audio_dir):
    settings = Settings(
        tmp_dir=tmp_audio_dir, device_token_secret=SECRET)
    with TestClient(create_app(settings)) as client:
        response = client.post(
            "/v1/devices/register", content=b"x" * (17 * 1024))
        assert response.status_code == 413
        assert response.json()["detail"]["code"] == "REQUEST_TOO_LARGE"
        # A small ignored JSON body still registers (contract).
        ok = client.post("/v1/devices/register", json={"device_id": "x"})
        assert ok.status_code == 201


def test_non_audio_chunked_body_capped_while_streaming(tmp_audio_dir):
    settings = Settings(
        tmp_dir=tmp_audio_dir, device_token_secret=SECRET)
    chunks = [b"x" * 8192] * 20
    consumed = [0]

    async def gen():
        for chunk in chunks:
            consumed[0] += 1
            yield chunk

    async def run():
        transport = httpx.ASGITransport(app=create_app(settings))
        async with httpx.AsyncClient(
                transport=transport, base_url="http://test") as client:
            return await client.post("/v1/devices/register",
                                     content=gen())

    response = asyncio.run(run())
    assert response.status_code == 413
    assert response.json()["detail"]["code"] == "REQUEST_TOO_LARGE"
    assert consumed[0] < len(chunks) // 2  # aborted at the cap


def test_analyze_non_multipart_refused_before_spool(tmp_audio_dir):
    settings = Settings(
        tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    consumed = [0]

    async def gen():
        consumed[0] += 1
        yield b'{"not": "multipart"}' * 1000

    async def run():
        transport = httpx.ASGITransport(app=create_app(settings))
        async with httpx.AsyncClient(
                transport=transport, base_url="http://test") as client:
            return await client.post(
                "/v1/analyze", content=gen(),
                headers={"Content-Type": "application/json"})

    response = asyncio.run(run())
    assert response.status_code == 415
    assert response.json()["detail"]["code"] == "UNSUPPORTED_MEDIA_TYPE"
    assert consumed[0] == 0  # body never read, nothing spooled
    assert not tmp_audio_dir.exists() or list(tmp_audio_dir.iterdir()) == []


def test_analyze_bad_idempotency_key_refused_before_spool(tmp_audio_dir):
    settings = Settings(
        tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    with TestClient(create_app(settings)) as client:
        response = client.post(
            "/v1/analyze",
            files={"file": ("r.wav", make_wav_bytes(1.0), "audio/wav")},
            data={"surah": 1, "ayah_start": 1, "ayah_end": 1},
            headers={"Idempotency-Key": "bad key!"},
        )
        assert response.status_code == 422
        assert response.json()["detail"]["code"] == (
            "INVALID_IDEMPOTENCY_KEY")
    assert list(tmp_audio_dir.iterdir()) == []


# -- body deadline -----------------------------------------------------

def test_slow_drip_body_gets_408_and_spool_cleaned(tmp_audio_dir):
    settings = Settings(
        tmp_dir=tmp_audio_dir, allow_unauthenticated=True,
        request_body_timeout_seconds=0.2)

    async def gen():
        yield b"--boundary\r\npartial"
        await asyncio.sleep(5)
        yield b"rest"

    async def run():
        transport = httpx.ASGITransport(app=create_app(settings))
        async with httpx.AsyncClient(
                transport=transport, base_url="http://test") as client:
            started = time.monotonic()
            response = await client.post(
                "/v1/analyze", content=gen(),
                headers={"Content-Type":
                         "multipart/form-data; boundary=boundary"})
            return response, time.monotonic() - started

    response, elapsed = asyncio.run(run())
    assert response.status_code == 408
    assert response.json()["detail"]["code"] == "REQUEST_TIMEOUT"
    assert elapsed < 2.0  # deadline, not the client's 5s drip
    assert list(tmp_audio_dir.iterdir()) == []


# -- warmup / queue ceilings -------------------------------------------

class _HangingWarmupModel(FakeModel):
    async def warmup(self):
        await asyncio.sleep(30)


def test_warmup_timeout_fails_readiness_explicitly(tmp_audio_dir):
    settings = Settings(
        tmp_dir=tmp_audio_dir, allow_unauthenticated=True,
        model_warmup_timeout_seconds=0.2)
    with TestClient(create_app(
            settings, model=_HangingWarmupModel())) as client:
        deadline = time.time() + 5
        ready = None
        while time.time() < deadline:
            ready = client.get("/ready")
            if ready.json()["warmup_state"] == "failed":
                break
            time.sleep(0.02)
        assert ready.status_code == 503
        assert ready.json()["warmup_state"] == "failed"
        response = client.post(
            "/v1/analyze",
            files={"file": ("r.wav", make_wav_bytes(1.0), "audio/wav")},
            data={"surah": 1, "ayah_start": 1, "ayah_end": 1})
        assert response.status_code == 503
        assert response.json()["detail"]["code"] == "MODEL_NOT_READY"


@pytest.mark.parametrize("backend", ["memory", "redis", "postgres"])
def test_queue_wait_expiry_all_backends(backend, tmp_path):
    from tests.test_store_backends import Harness

    harness = Harness(backend)
    dropped = []
    queue = harness.make_queue(
        handler=lambda job: asyncio.sleep(0),
        on_dropped=dropped.append,
        max_concurrency=1, max_size=10,
        low_priority_max_wait_seconds=300.0,
        queue_max_wait_seconds=60.0,
    )
    audio = tmp_path / "waiting.wav"
    audio.write_bytes(b"recording")
    job = Job(
        request=AnalysisRequest(1, 1, 1, "hafs", 5.0),
        audio_path=audio, identity="device:x",
        priority="normal", over_quota=False)

    async def run():
        assert (await queue.submit(job)).accepted
        job.enqueued_monotonic -= 61.0  # waited past the ceiling
        if backend == "memory":
            return await queue.expire_waiting()
        return queue.expire_waiting()

    expired = asyncio.run(run())
    assert expired == [job]
    assert job.status == "failed"
    assert job.error == "QUEUE_WAIT_TIMEOUT"
    assert job.audio_deleted is True
    assert not audio.exists()
    assert dropped == [job]  # caller refunds quota from this


def test_queue_expiry_refunds_quota_and_deletes_audio(tmp_audio_dir):
    release = threading.Event()

    class BlockingModel(FakeModel):
        async def analyze(self, audio_path, request):
            while not release.is_set():
                await asyncio.sleep(0.01)
            return await super().analyze(audio_path, request)

    settings = Settings(
        tmp_dir=tmp_audio_dir, allow_unauthenticated=True,
        max_concurrency=1, queue_max_wait_seconds=0.3)
    app = create_app(settings, model=BlockingModel())
    with TestClient(app) as client:
        def submit():
            return client.post(
                "/v1/analyze",
                files={"file": ("r.wav", make_wav_bytes(2.0),
                                "audio/wav")},
                data={"surah": 1, "ayah_start": 1, "ayah_end": 1})

        first = submit().json()["job_id"]
        second = submit().json()["job_id"]
        deadline = time.time() + 5
        body = None
        while time.time() < deadline:
            body = client.get(f"/v1/jobs/{second}").json()
            if body["status"] == "failed":
                break
            time.sleep(0.02)
        assert body["error"] == "QUEUE_WAIT_TIMEOUT"
        assert body["audio_deleted"] is True
        # Only the running job's 2s remain charged; the expired
        # job's reservation was refunded.
        snapshot = app.state.quota.snapshot("legacy:anonymous")
        assert snapshot.used_minutes == pytest.approx(2.0 / 60.0, abs=1e-4)
        release.set()
        deadline = time.time() + 5
        while time.time() < deadline:
            if client.get(f"/v1/jobs/{first}").json()["status"] in (
                    "succeeded", "failed"):
                break
            time.sleep(0.02)
    assert list(tmp_audio_dir.iterdir()) == []


# -- config ceilings ----------------------------------------------------

@pytest.mark.parametrize("kwargs", [
    {"request_body_timeout_seconds": 0},
    {"request_body_timeout_seconds": 7200},
    {"model_warmup_timeout_seconds": -1},
    {"model_warmup_timeout_seconds": 7200},
    {"queue_max_wait_seconds": 0},
    {"queue_max_wait_seconds": 90000},
    {"max_non_audio_body_bytes": 0},
    {"max_non_audio_body_bytes": 2 * 1024 * 1024},
    {"analysis_timeout_seconds": 7200},
    {"max_audio_bytes": 128 * 1024 * 1024},
    {"max_audio_seconds": 7200},
])
def test_timeout_and_size_settings_have_sane_bounds(kwargs):
    with pytest.raises(ValueError):
        Settings(allow_unauthenticated=True, **kwargs)


# -- ffmpeg / store timeouts --------------------------------------------

def test_ffmpeg_output_is_bounded_and_stderr_discarded(
        tmp_path, monkeypatch):
    pytest.importorskip("numpy")
    from app.muaalem_model import decode_audio_ffmpeg

    fake = tmp_path / "ffmpeg"
    fake.write_text(
        "#!/bin/sh\n"
        "echo 'secret-stderr-text' >&2\n"
        "head -c 5000000 /dev/zero\n")
    fake.chmod(0o755)
    monkeypatch.setenv(
        "PATH", f"{tmp_path}{os.pathsep}{os.environ['PATH']}")
    audio = tmp_path / "x.wav"
    audio.write_bytes(b"RIFF")
    with pytest.raises(RuntimeError) as excinfo:
        decode_audio_ffmpeg(audio, 180.0, declared_seconds=1.0)
    assert "exceeds" in str(excinfo.value)
    assert "secret-stderr-text" not in str(excinfo.value)


def test_postgres_connect_has_statement_and_lock_timeouts(monkeypatch):
    captured = {}

    class FakeCursor:
        def __enter__(self):
            return self

        def __exit__(self, *exc):
            return False

        def execute(self, *args):
            pass

    class FakeConnection:
        def cursor(self):
            return FakeCursor()

        def close(self):
            pass

    def fake_connect(dsn, **kwargs):
        captured["dsn"] = dsn
        captured.update(kwargs)
        return FakeConnection()

    monkeypatch.setitem(
        sys.modules, "psycopg",
        types.SimpleNamespace(connect=fake_connect))
    from app.store_backends import build_store_backend

    backend = build_store_backend(Settings(
        allow_unauthenticated=True, store_backend="postgres",
        postgres_dsn="postgresql://u:p@localhost/isghaa"))
    backend.close()
    assert captured["connect_timeout"] == 5
    assert "statement_timeout=10000" in captured["options"]
    assert "lock_timeout=5000" in captured["options"]


def test_redis_connect_has_socket_timeouts_no_retry(monkeypatch):
    captured = {}

    class FakeRedisClient:
        def ping(self):
            return True

        def close(self):
            pass

    def fake_from_url(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return FakeRedisClient()

    monkeypatch.setitem(
        sys.modules, "redis",
        types.SimpleNamespace(
            Redis=types.SimpleNamespace(from_url=fake_from_url)))
    from app.store_backends import build_store_backend

    backend = build_store_backend(Settings(
        allow_unauthenticated=True, store_backend="redis",
        redis_url="redis://:pw@localhost:6379/0"))
    backend.close()
    assert captured["socket_connect_timeout"] == 5
    assert captured["socket_timeout"] == 10
    assert captured["retry_on_timeout"] is False
