# SPDX-License-Identifier: AGPL-3.0-or-later
"""Chaos tests: the backend must survive a misbehaving model and a
full/stopped queue without leaking audio, quota, or workers.

Invariants under every failure mode:
* the job reaches a terminal state (never stuck queued/running),
* the audio temp file is always deleted,
* the quota reservation is refunded,
* the next job still succeeds (worker pool intact).
"""
import asyncio
import math
import threading
import time

import pytest
from fastapi.testclient import TestClient

from app.config import Settings
from app.main import create_app
from app.model_port import FakeModel
from tests.conftest import post_analyze, wait_for_job

IDENTITY = "legacy:device-1"  # post_analyze default X-Client-Id


class ChaosModel:
    """Configurable failing model. ``plan`` is consumed one entry per
    call; when exhausted it behaves like the deterministic fake.

    Entries: "ok" | "raise" | "hang" | "cancel" (raises
    CancelledError spontaneously) | "block" (waits for ``release``).
    """

    name = "chaos-test-model"
    is_fake = True

    def __init__(self, plan=()):
        self.plan = list(plan)
        self.calls = 0
        self.started = threading.Event()
        self.release = threading.Event()
        self._fake = FakeModel()

    async def analyze(self, audio_path, request):
        self.calls += 1
        self.started.set()
        action = self.plan.pop(0) if self.plan else "ok"
        if action == "raise":
            raise RuntimeError("chaos: model exploded /secret/path")
        if action == "hang":
            await asyncio.sleep(3600)
        if action == "cancel":
            raise asyncio.CancelledError()
        if action == "block":
            while not self.release.is_set():
                await asyncio.sleep(0.01)
        return await self._fake.analyze(audio_path, request)


def make_client(tmp_audio_dir, model, **overrides):
    settings = Settings(
        tmp_dir=tmp_audio_dir,
        allow_unauthenticated=True,
        daily_quota_minutes=1.0,
        **overrides,
    )
    app = create_app(settings, model=model)
    return app, TestClient(app)


def used_minutes(app):
    return app.state.quota.snapshot(IDENTITY).used_minutes


def submit_and_wait(client, seconds=60.0):
    response = post_analyze(client, seconds=seconds)
    assert response.status_code == 202, response.text
    return wait_for_job(client, response.json()["job_id"])


def test_model_exception_fails_job_refunds_and_next_job_succeeds(tmp_audio_dir):
    app, client_cm = make_client(tmp_audio_dir, ChaosModel(["raise"]))
    with client_cm as client:
        job = submit_and_wait(client)
        assert job["status"] == "failed"
        assert job["error"] == "ANALYSIS_FAILED"
        # Exception text (paths etc.) never reaches the client.
        assert "secret" not in str(job)
        assert job["audio_deleted"] is True
        assert used_minutes(app) == 0.0  # refunded in full
        assert list(tmp_audio_dir.iterdir()) == []

        # Recovery: the worker survived and the next job succeeds.
        job = submit_and_wait(client)
        assert job["status"] == "succeeded"
        assert job["audio_deleted"] is True
        assert used_minutes(app) == 1.0  # only the success is charged
    assert list(tmp_audio_dir.iterdir()) == []


def test_hung_model_times_out_refunds_and_worker_recovers(tmp_audio_dir):
    app, client_cm = make_client(
        tmp_audio_dir,
        ChaosModel(["hang"]),
        analysis_timeout_seconds=0.3,
        max_concurrency=1,
    )
    with client_cm as client:
        started = time.monotonic()
        job = submit_and_wait(client)
        elapsed = time.monotonic() - started
        assert job["status"] == "failed"
        assert job["error"] == "ANALYSIS_TIMEOUT"
        assert job["audio_deleted"] is True
        assert elapsed < 5.0  # freed by the timeout, not the 3600s hang
        assert used_minutes(app) == 0.0
        assert list(tmp_audio_dir.iterdir()) == []

        # The single worker was released: a following job completes.
        job = submit_and_wait(client)
        assert job["status"] == "succeeded"
    assert list(tmp_audio_dir.iterdir()) == []


def test_model_raising_cancelled_error_does_not_kill_worker(tmp_audio_dir):
    # A buggy adapter raising CancelledError on its own must fail
    # only its job; mistaking it for shutdown would silently shrink
    # the worker pool (here: to zero, hanging every later job).
    app, client_cm = make_client(
        tmp_audio_dir, ChaosModel(["cancel"]), max_concurrency=1
    )
    with client_cm as client:
        job = submit_and_wait(client)
        assert job["status"] == "failed"
        assert job["error"] == "ANALYSIS_FAILED"
        assert job["audio_deleted"] is True
        assert used_minutes(app) == 0.0

        job = submit_and_wait(client)
        assert job["status"] == "succeeded"
    assert list(tmp_audio_dir.iterdir()) == []


def test_repeated_failures_leak_no_audio_or_quota(tmp_audio_dir):
    app, client_cm = make_client(
        tmp_audio_dir, ChaosModel(["raise"] * 5), max_concurrency=2
    )
    with client_cm as client:
        for _ in range(5):
            job = submit_and_wait(client)
            assert job["status"] == "failed"
            assert job["audio_deleted"] is True
        assert used_minutes(app) == 0.0
        assert list(tmp_audio_dir.iterdir()) == []
        assert client.get("/health").status_code == 200
        assert submit_and_wait(client)["status"] == "succeeded"
    assert list(tmp_audio_dir.iterdir()) == []


def test_queue_full_rejects_with_refund_and_audio_deleted(tmp_audio_dir):
    model = ChaosModel(["block", "ok"])
    app, client_cm = make_client(
        tmp_audio_dir, model, max_concurrency=1, queue_max_size=1
    )
    with client_cm as client:
        first = post_analyze(client, seconds=60.0)
        assert first.status_code == 202
        assert model.started.wait(timeout=5)  # worker busy on job 1

        second = post_analyze(client, seconds=60.0)
        assert second.status_code == 202  # fills the 1 waiting slot

        third = post_analyze(client, seconds=60.0)
        assert third.status_code == 503
        assert third.json()["detail"]["code"] == "QUEUE_FULL"
        assert third.headers["Retry-After"] == "30"
        # Only the two accepted recordings exist; the rejected one
        # was deleted and its quota refunded (2 x 1min charged).
        assert len(list(tmp_audio_dir.iterdir())) == 2
        assert used_minutes(app) == 2.0

        model.release.set()
        assert wait_for_job(client, first.json()["job_id"])["status"] == "succeeded"
        assert wait_for_job(client, second.json()["job_id"])["status"] == "succeeded"
        # Capacity recovered: new submissions are accepted again.
        assert submit_and_wait(client)["status"] == "succeeded"
    assert list(tmp_audio_dir.iterdir()) == []


def test_shutdown_mid_analysis_cancels_refunds_and_deletes(tmp_audio_dir):
    model = ChaosModel(["block", "block"])
    app, client_cm = make_client(tmp_audio_dir, model, max_concurrency=1)
    with client_cm as client:
        running = post_analyze(client, seconds=60.0)
        assert running.status_code == 202
        assert model.started.wait(timeout=5)
        queued = post_analyze(client, seconds=60.0)
        assert queued.status_code == 202
        running_id, queued_id = running.json()["job_id"], queued.json()["job_id"]
        assert len(list(tmp_audio_dir.iterdir())) == 2
    # Exiting the client runs lifespan shutdown: the running job is
    # cancelled, the queued one dropped — both terminal, refunded,
    # audio deleted, none left stuck in queued/running.
    running_job = app.state.queue.get(running_id)
    queued_job = app.state.queue.get(queued_id)
    assert running_job.status == "failed"
    assert running_job.error == "ANALYSIS_CANCELLED"
    assert queued_job.status == "failed"
    assert queued_job.error == "SERVICE_SHUTDOWN"
    assert running_job.audio_deleted is True
    assert queued_job.audio_deleted is True
    assert used_minutes(app) == 0.0
    assert list(tmp_audio_dir.iterdir()) == []


@pytest.mark.parametrize("bad", [0.0, -1.0, math.inf, math.nan])
def test_analysis_timeout_must_be_positive_finite(bad):
    with pytest.raises(ValueError, match="analysis_timeout_seconds"):
        Settings(allow_unauthenticated=True, analysis_timeout_seconds=bad)
