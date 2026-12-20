# SPDX-License-Identifier: AGPL-3.0-or-later
"""Queue/quota/proxy/audio-deletion review layer.

Defects pinned (all present before this layer):

* Behind a same-host trusted proxy, the metrics loopback gate fell
  back to the proxy peer (127.0.0.1) when X-Forwarded-For was
  absent/malformed/oversized, so any remote client could read
  /metrics and /admin/monitor without the metrics token by sending
  a garbage forwarding header (the proxy appends the real address,
  the whole chain is then ignored, and the peer looks local).
* A temp-audio deletion failure (unlink raising OSError) broke
  terminal-state transitions: queue expiry/shutdown aborted
  mid-list leaving later jobs stuck "queued" with audio on disk
  and quota never refunded, and a finished analysis lost its
  finished_at (never pruned) in handle_job's finally.
* The guard's body spool file (which carries the recording) was
  named tmp* in the tmp dir; where the platform gives it a name
  (not O_TMPFILE), a crash mid-upload left an orphan the startup
  isghaa-* sweep never deletes. It now carries the isghaa- prefix.
* A handler converting the shutdown CancelledError into another
  exception left the in-memory worker waiting forever, hanging
  queue stop() (and with it lifespan refunds/backend close).
* A worker raising a non-CancelledError during shutdown (e.g. the
  quota-refund store failing) aborted queue stop(), stranding the
  queued-job drain and the caller's refunds; likewise one orphan
  recovery store failure aborted recovery/refund of the rest.
* DailyQuota re-read the clock per snapshot field, so a midnight
  crossing during reserve reported the new day's usage/quota_day
  for a reservation charged to the old day.
"""
import asyncio
import time
from datetime import datetime, timezone

import pytest
from fastapi.testclient import TestClient

import app.quota as quota_module
from app.client_ip import (
    parse_trusted_proxies,
    resolve_client_ip,
    resolve_client_ip_for_authorization,
)
from app.config import Settings
from app.jobs import Job, JobQueue, delete_audio_file
from app.main import _GuardMiddleware, _RateLimiter, create_app
from app.metrics import MetricsRegistry
from app.model_port import AnalysisRequest, AnalysisResult
from app.quota import DailyQuota
from tests.conftest import post_analyze, wait_for_job
from tests.test_store_backends import GateHandler, Harness, make_job


# -- trusted-proxy metrics gate ---------------------------------------

def test_metrics_gate_fails_closed_behind_trusted_loopback_proxy(
        tmp_audio_dir):
    settings = Settings(
        tmp_dir=tmp_audio_dir,
        allow_unauthenticated=True,
        trusted_proxy_ips=("127.0.0.1",),
    )
    # Peer is the same-host proxy; the header values below are what
    # arrives after it appends the real (remote) client address.
    with TestClient(create_app(settings),
                    client=("127.0.0.1", 1234)) as client:
        for path in ("/metrics", "/admin/monitor", "/admin/monitor.json"):
            # Absent header: origin unknown, not "local".
            assert client.get(path).status_code == 401, path
            # Malformed entry + appended real client.
            assert client.get(
                path,
                headers={"X-Forwarded-For": "garbage, 203.0.113.9"},
            ).status_code == 401, path
            # Oversized chain + appended real client.
            assert client.get(
                path,
                headers={"X-Forwarded-For": "x" * 2000 + ", 203.0.113.9"},
            ).status_code == 401, path
            # Over-long chain.
            assert client.get(
                path,
                headers={"X-Forwarded-For": ", ".join(["1.1.1.1"] * 20)},
            ).status_code == 401, path
            # Valid chain resolving to a remote client.
            assert client.get(
                path,
                headers={"X-Forwarded-For": "203.0.113.9"},
            ).status_code == 401, path
            # Valid chain resolving to a genuinely local client
            # (proxy appended 127.0.0.1) still works.
            assert client.get(
                path,
                headers={"X-Forwarded-For": "127.0.0.1"},
            ).status_code == 200, path


def test_authorization_resolution_vs_rate_limit_fallback():
    trusted = parse_trusted_proxies(("127.0.0.1",))
    # Rate limiting keeps the conservative proxy bucket...
    assert resolve_client_ip(
        "127.0.0.1", "garbage, 203.0.113.9", trusted) == "127.0.0.1"
    assert resolve_client_ip("127.0.0.1", None, trusted) == "127.0.0.1"
    # ...authorization fails closed instead.
    assert resolve_client_ip_for_authorization(
        "127.0.0.1", "garbage, 203.0.113.9", trusted) is None
    assert resolve_client_ip_for_authorization(
        "127.0.0.1", None, trusted) is None
    assert resolve_client_ip_for_authorization(
        "127.0.0.1", "203.0.113.9", trusted) == "203.0.113.9"
    # Direct peers are themselves either way; header ignored.
    assert resolve_client_ip_for_authorization(
        "203.0.113.9", "127.0.0.1", trusted) == "203.0.113.9"
    assert resolve_client_ip_for_authorization(
        "127.0.0.1", "203.0.113.9", ()) == "127.0.0.1"


# -- audio deletion failure -------------------------------------------

def test_delete_audio_file_never_raises(tmp_path):
    missing = tmp_path / "isghaa-missing.wav"
    assert delete_audio_file(missing) is True
    real = tmp_path / "isghaa-real.wav"
    real.write_bytes(b"RIFF")
    assert delete_audio_file(real) is True
    assert not real.exists()
    # A directory at the path makes unlink raise IsADirectoryError.
    directory = tmp_path / "isghaa-dir.wav"
    directory.mkdir()
    assert delete_audio_file(directory) is False
    assert directory.exists()


def _job(tmp_path, label, *, directory=False):
    path = tmp_path / f"{label}.wav"
    if directory:
        path.mkdir()
    else:
        path.write_bytes(b"RIFF....")
    return Job(
        request=AnalysisRequest(1, 1, 7, "hafs", 60.0),
        audio_path=path,
        identity="device:" + "a" * 32,
        priority="normal",
        over_quota=False,
        quota_day="2026-12-19",
    )


def test_queue_expiry_survives_audio_deletion_failure(tmp_path):
    dropped = []

    async def handler(job):  # pragma: no cover - never runs
        raise AssertionError("expired jobs must not run")

    async def scenario():
        queue = JobQueue(
            max_concurrency=1, max_size=10,
            low_priority_max_wait_seconds=300.0,
            handler=handler,
            queue_max_wait_seconds=60.0,
            on_dropped=dropped.append,
        )
        stuck = _job(tmp_path, "stuck", directory=True)
        normal = _job(tmp_path, "normal")
        await queue.submit(stuck)
        await queue.submit(normal)
        for job in (stuck, normal):
            job.enqueued_monotonic = time.monotonic() - 120.0
        expired = await queue.expire_waiting()
        return stuck, normal, expired

    stuck, normal, expired = asyncio.run(scenario())
    # Both jobs reached a terminal state and were refunded via
    # on_dropped, even though the first one's audio could not be
    # deleted; the failure is reported honestly, not hidden.
    assert {j.id for j in expired} == {stuck.id, normal.id}
    assert {j.id for j in dropped} == {stuck.id, normal.id}
    assert stuck.status == normal.status == "failed"
    assert stuck.error == normal.error == "QUEUE_WAIT_TIMEOUT"
    assert stuck.audio_deleted is False
    assert stuck.finished_at is not None
    assert normal.audio_deleted is True
    assert not normal.audio_path.exists()


class DirectorySwapModel:
    """Replaces the audio file with a directory mid-analysis, so
    the post-analysis unlink raises."""

    name = "directory-swap"
    is_fake = True
    compute_info = None

    async def warmup(self):
        return None

    async def analyze(self, audio_path, request):
        audio_path.unlink()
        audio_path.mkdir()
        return AnalysisResult(
            model_name=self.name, is_fake=True, errors=[], warnings=[])


def test_finished_job_survives_audio_deletion_failure(tmp_audio_dir):
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    with TestClient(
            create_app(settings, model=DirectorySwapModel())) as client:
        response = post_analyze(client)
        assert response.status_code == 202
        body = wait_for_job(client, response.json()["job_id"])
    assert body["status"] == "succeeded"
    assert body["audio_deleted"] is False
    # finished_at is set, so retention pruning can evict the record.
    assert body["finished_at"] is not None


def test_guard_spool_named_for_orphan_sweep(tmp_audio_dir, monkeypatch):
    tmp_audio_dir.mkdir(parents=True)
    spool_kwargs = []
    real_spooled = __import__("tempfile").SpooledTemporaryFile

    def recording_spooled(*args, **kwargs):
        spool_kwargs.append(kwargs)
        return real_spooled(*args, **kwargs)

    monkeypatch.setattr(
        "app.main.tempfile.SpooledTemporaryFile", recording_spooled)

    async def downstream(scope, receive, send):
        while True:
            message = await receive()
            if not message.get("more_body", False):
                break
        await send({"type": "http.response.start", "status": 200,
                    "headers": []})
        await send({"type": "http.response.body", "body": b"ok"})

    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    guard = _GuardMiddleware(
        downstream,
        settings=settings,
        metrics=MetricsRegistry(),
        limiter=_RateLimiter(100),
        ip_limiter=_RateLimiter(100),
        poll_limiter=_RateLimiter(100),
        poll_ip_limiter=_RateLimiter(100),
        resolve_identity=lambda authorization, client_id: "legacy:x",
        client_ip=lambda request: "127.0.0.1",
    )
    body = b"x" * (1024 * 1024 + 4096)  # past the 1 MiB RAM spool
    scope = {
        "type": "http",
        "method": "POST",
        "path": "/v1/analyze",
        "headers": [
            (b"content-type",
             b"multipart/form-data; boundary=----test"),
            (b"content-length", str(len(body)).encode()),
        ],
        "client": ("127.0.0.1", 1234),
    }
    messages = [{"type": "http.request", "body": body,
                 "more_body": False}]

    async def receive():
        return messages.pop(0)

    sent = []

    async def send(message):
        sent.append(message)

    asyncio.run(guard(scope, receive, send))
    assert sent[0]["status"] == 200
    # The spool (which carries the recording) is created with the
    # isghaa- prefix, so where the platform names it on disk the
    # startup orphan sweep deletes it after a crash; on O_TMPFILE
    # platforms it is unnamed and dies with the process either way.
    assert spool_kwargs and spool_kwargs[0].get("prefix") == "isghaa-spool-"
    # A clean request leaves nothing behind.
    assert list(tmp_audio_dir.iterdir()) == []


# -- shutdown / recovery isolation -------------------------------------

def test_queue_stop_survives_worker_raising_during_shutdown(tmp_path):
    started = asyncio.Event()

    async def handler(job):
        started.set()
        try:
            await asyncio.sleep(3600)
        except asyncio.CancelledError:
            # e.g. the quota-refund store failing mid-shutdown.
            raise RuntimeError("refund store down") from None

    async def scenario():
        queue = JobQueue(
            max_concurrency=1, max_size=10,
            low_priority_max_wait_seconds=300.0,
            handler=handler,
        )
        running = _job(tmp_path, "running")
        queued = _job(tmp_path, "queued")
        await queue.start()
        await queue.submit(running)
        await asyncio.wait_for(started.wait(), timeout=5)
        await queue.submit(queued)
        dropped = await queue.stop()
        return queued, dropped

    queued, dropped = asyncio.run(scenario())
    # stop() returned the queued job for refund instead of aborting
    # on the worker's RuntimeError.
    assert [j.id for j in dropped] == [queued.id]
    assert queued.status == "failed"
    assert queued.error == "SERVICE_SHUTDOWN"
    assert queued.audio_deleted is True


@pytest.mark.parametrize("name", ["redis", "postgres"])
def test_orphan_recovery_survives_one_store_failure(name, tmp_path):
    harness = Harness(name)
    refunded = []

    async def scenario():
        dead = harness.make_queue(GateHandler())
        first = make_job(tmp_path, "orphan-first")
        second = make_job(tmp_path, "orphan-second")
        await dead.submit(first)
        await dead.submit(second)
        # No heartbeat from `dead`: both jobs are orphans. The
        # record update for one of them fails during recovery.
        original_update = harness.store.update

        def flaky_update(job):
            if job.id == first.id:
                raise RuntimeError("store down")
            return original_update(job)

        harness.store.update = flaky_update
        survivor = harness.make_queue(
            GateHandler(), on_dropped=refunded.append)
        recovered = survivor.recover_orphaned()
        return first, second, recovered

    first, second, recovered = asyncio.run(scenario())
    # Both orphans were recovered and refunded; one update failure
    # neither aborted the other nor skipped its own refund.
    assert {j.id for j in recovered} == {first.id, second.id}
    assert {j.id for j in refunded} == {first.id, second.id}
    assert all(j.status == "failed" for j in recovered)


# -- quota midnight consistency ----------------------------------------

def test_quota_reserve_snapshot_consistent_across_midnight(monkeypatch):
    moments = iter([
        datetime(2026, 12, 19, 23, 59, 59, tzinfo=timezone.utc),
        datetime(2026, 12, 20, 0, 0, 1, tzinfo=timezone.utc),
        datetime(2026, 12, 20, 0, 0, 2, tzinfo=timezone.utc),
        datetime(2026, 12, 20, 0, 0, 3, tzinfo=timezone.utc),
    ])

    class FakeDateTime(datetime):
        @classmethod
        def now(cls, tz=None):
            return next(moments)

    monkeypatch.setattr(quota_module, "datetime", FakeDateTime)
    quota = DailyQuota(30.0)
    snapshot = quota.reserve("device:" + "a" * 32, 120.0)
    # Charged to the 19th, and the snapshot says so consistently
    # (before the fix it reported the 20th with 0 used).
    assert snapshot.quota_day == "2026-12-19"
    assert snapshot.used_minutes == 2.0
    assert snapshot.remaining_minutes == 28.0
