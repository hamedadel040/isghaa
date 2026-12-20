# SPDX-License-Identifier: AGPL-3.0-or-later
"""Backend specialist review (analysis/queue/quota), 2026-12-20.

Defect: in ``handle_job`` the queue-wait-expiry branch refunded the
quota reservation from inside the analysis ``try`` block. A refund
is not idempotent in any adapter (in-memory decrement, Redis Lua
decrement, Postgres UPDATE), so a store error raised *after* the
refund was applied (applied-but-ack-lost: socket timeout reading
the Redis reply, connection drop after the Postgres commit) fell
into the generic ``except`` handler, which relabelled the job
ANALYSIS_FAILED and refunded a second time — erasing another
job's charge for the same day (refunds floor at zero, so the
double refund eats into other reservations) and hiding the real
QUEUE_WAIT_TIMEOUT outcome from the client and the metrics.

The fix refunds exactly once and quietly on every handle_job
failure path, like the queue-refusal paths already did: the
terminal state and the audio deletion never depend on the quota
store answering, and a non-idempotent refund is never retried
blindly.

Fake limits: the fake model and in-memory quota prove API/queue/
quota behaviour only, never Muaalem quality, capacity, or a real
Redis/Postgres server.
"""
import asyncio
import threading
import time

import pytest
from fastapi.testclient import TestClient

from app.config import Settings
from app.jobs import JobQueue
from app.main import create_app
from app.model_port import FakeModel
from app.quota import DailyQuota
from tests.conftest import make_wav_bytes


class _ApplyThenRaiseRefundQuota(DailyQuota):
    """Refund that applies, then raises — the applied-but-ack-lost
    shape a durable store produces on a dropped connection."""

    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self.refund_calls = 0

    def refund(self, *args, **kwargs):
        self.refund_calls += 1
        super().refund(*args, **kwargs)
        raise RuntimeError("quota store ack lost")


def _submit(client):
    response = client.post(
        "/v1/analyze",
        files={"file": ("r.wav", make_wav_bytes(2.0), "audio/wav")},
        data={"surah": 1, "ayah_start": 1, "ayah_end": 1})
    assert response.status_code == 202, response.text
    return response.json()["job_id"]


def _wait_terminal(client, job_id, timeout=5.0):
    deadline = time.time() + timeout
    body = None
    while time.time() < deadline:
        body = client.get(f"/v1/jobs/{job_id}").json()
        if body["status"] in ("succeeded", "failed"):
            return body
        time.sleep(0.02)
    raise AssertionError(f"job {job_id} did not finish: {body}")


def test_queue_wait_expiry_refund_ack_lost_refunds_exactly_once(
        tmp_audio_dir, monkeypatch):
    # Disable the queue reaper so the second job is claimed after
    # the wait ceiling and expires on handle_job's belt-and-braces
    # path (the path an injected non-reaping queue would take),
    # not in expire_waiting.
    async def _no_reap(self):
        return []

    monkeypatch.setattr(JobQueue, "expire_waiting", _no_reap)
    release = threading.Event()

    class BlockingModel(FakeModel):
        async def analyze(self, audio_path, request):
            while not release.is_set():
                await asyncio.sleep(0.01)
            return await super().analyze(audio_path, request)

    quota = _ApplyThenRaiseRefundQuota(30.0)
    settings = Settings(
        tmp_dir=tmp_audio_dir, allow_unauthenticated=True,
        max_concurrency=1, queue_max_wait_seconds=0.3)
    app = create_app(settings, model=BlockingModel(), quota=quota)
    with TestClient(app) as client:
        first = _submit(client)
        second = _submit(client)
        # Let the second job wait past the ceiling behind the
        # blocked worker, then free the worker to claim it.
        time.sleep(0.5)
        release.set()
        second_body = _wait_terminal(client, second)
        first_body = _wait_terminal(client, first)
    assert first_body["status"] == "succeeded"
    # The real outcome survives the refund-store error...
    assert second_body["status"] == "failed"
    assert second_body["error"] == "QUEUE_WAIT_TIMEOUT"
    assert second_body["audio_deleted"] is True
    # ...the non-idempotent refund was attempted exactly once...
    assert quota.refund_calls == 1
    # ...and the first job's 2s charge was not erased by a
    # second refund of the expired job's reservation.
    snapshot = quota.snapshot("legacy:anonymous")
    assert snapshot.used_minutes == pytest.approx(2.0 / 60.0, abs=1e-4)
    assert list(tmp_audio_dir.iterdir()) == []


def test_model_failure_refund_store_down_keeps_terminal_state(
        tmp_audio_dir):
    class FailingThenOkModel(FakeModel):
        def __init__(self):
            self.calls = 0

        async def analyze(self, audio_path, request):
            self.calls += 1
            if self.calls == 1:
                raise RuntimeError("model blew up")
            return await super().analyze(audio_path, request)

    class BadRefundQuota(DailyQuota):
        def refund(self, *args, **kwargs):
            raise RuntimeError("quota store down")

    settings = Settings(
        tmp_dir=tmp_audio_dir, allow_unauthenticated=True,
        max_concurrency=1)
    app = create_app(
        settings, model=FailingThenOkModel(),
        quota=BadRefundQuota(30.0))
    with TestClient(app) as client:
        failed = _wait_terminal(client, _submit(client))
        # The worker survives the refund failure and runs the
        # next job; the failed job's terminal state and audio
        # deletion never depended on the quota store.
        succeeded = _wait_terminal(client, _submit(client))
    assert failed["status"] == "failed"
    assert failed["error"] == "ANALYSIS_FAILED"
    assert failed["audio_deleted"] is True
    assert succeeded["status"] == "succeeded"
    assert list(tmp_audio_dir.iterdir()) == []
