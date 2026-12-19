# SPDX-License-Identifier: AGPL-3.0-or-later
"""Portable-interface tests: the API layer runs on the app/ports.py
contracts, so Redis/Postgres adapters can replace the in-memory
implementations without API changes (docs/scaling-redis-postgres.md).
"""
import asyncio
import json
from pathlib import Path

from fastapi.testclient import TestClient

from app.config import Settings
from app.jobs import PRIORITY_NORMAL, InMemoryJobStore, Job, JobQueue
from app.main import create_app
from app.model_port import AnalysisRequest
from app.ports import JobQueuePort, JobStorePort, QuotaPort
from app.quota import DailyQuota
from tests.conftest import post_analyze, wait_for_job


def test_local_implementations_satisfy_ports():
    assert isinstance(DailyQuota(30.0), QuotaPort)
    assert isinstance(InMemoryJobStore(), JobStorePort)

    async def handler(job):  # pragma: no cover - never run here
        pass

    queue = JobQueue(
        max_concurrency=1, max_size=10,
        low_priority_max_wait_seconds=300, handler=handler,
    )
    assert isinstance(queue, JobQueuePort)


class CountingQuota:
    """Delegating QuotaPort adapter, as a Redis/Postgres one would be."""

    def __init__(self):
        self.inner = DailyQuota(30.0)
        self.reserves = self.refunds = 0

    def reserve(self, identity, duration_seconds):
        self.reserves += 1
        return self.inner.reserve(identity, duration_seconds)

    def refund(self, identity, duration_seconds, quota_day=None):
        self.refunds += 1
        return self.inner.refund(identity, duration_seconds, quota_day)

    def snapshot(self, identity):
        return self.inner.snapshot(identity)


class CountingStore:
    """Delegating JobStorePort adapter recording every transition."""

    def __init__(self):
        self.inner = InMemoryJobStore()
        self.puts = self.updates = 0
        self.statuses = []

    def put(self, job):
        self.puts += 1
        self.inner.put(job)

    def get(self, job_id):
        return self.inner.get(job_id)

    def update(self, job):
        self.updates += 1
        self.statuses.append(job.status)
        self.inner.update(job)

    def prune_finished(self, retention_seconds):
        return self.inner.prune_finished(retention_seconds)


def test_api_runs_on_injected_port_adapters(tmp_audio_dir):
    quota, store = CountingQuota(), CountingStore()
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    with TestClient(
        create_app(settings, quota=quota, job_store=store)
    ) as client:
        job_id = post_analyze(client).json()["job_id"]
        assert wait_for_job(client, job_id)["status"] == "succeeded"
    assert quota.reserves == 1 and quota.refunds == 0
    assert store.puts == 1
    # Running + terminal transitions are persisted through the port.
    assert "running" in store.statuses
    assert store.statuses[-1] == "succeeded"


def test_job_record_is_serializable_and_has_no_audio(tmp_path):
    audio = tmp_path / "secret-recitation.wav"
    audio.write_bytes(b"RIFF....")
    job = Job(
        request=AnalysisRequest(1, 1, 7, "hafs", 12.0),
        audio_path=audio,
        identity="device:" + "a" * 32,
        priority=PRIORITY_NORMAL,
        over_quota=False,
        quota_day="2026-12-19",
    )
    record = job.to_record()
    encoded = json.dumps(record)  # must not raise
    assert "audio_path" not in record
    assert "secret-recitation" not in encoded
    assert record["identity"].startswith("device:")
    assert record["request"]["riwaya"] == "hafs"
    assert record["quota_day"] == "2026-12-19"


def test_queue_stop_drops_queued_jobs_terminally(tmp_path):
    """Shutdown: queued jobs fail terminally, audio deleted, returned
    for quota refund — never stuck in "queued" with audio on disk."""

    async def scenario():
        started = asyncio.Event()

        async def blocking_handler(job):
            started.set()
            await asyncio.sleep(60)

        queue = JobQueue(
            max_concurrency=1, max_size=10,
            low_priority_max_wait_seconds=300, handler=blocking_handler,
        )
        await queue.start()
        jobs = []
        for _ in range(2):
            path = tmp_path / f"{len(jobs)}.wav"
            path.write_bytes(b"x")
            job = Job(
                request=AnalysisRequest(1, 1, 7, "hafs", 60.0),
                audio_path=path, identity="device:x",
                priority=PRIORITY_NORMAL, over_quota=False,
            )
            jobs.append(job)
            assert await queue.submit(job) is not None
        await asyncio.wait_for(started.wait(), timeout=5)
        dropped = await queue.stop()
        return jobs, dropped

    jobs, dropped = asyncio.run(scenario())
    assert dropped == [jobs[1]]  # only the never-ran job
    assert jobs[1].status == "failed"
    assert jobs[1].error == "SERVICE_SHUTDOWN"
    assert jobs[1].audio_deleted is True
    assert not Path(jobs[1].audio_path).exists()


class ExplodingUpdateStore(CountingStore):
    def update(self, job):
        raise RuntimeError("store down")


class ExplodingPutStore(CountingStore):
    def put(self, job):
        raise RuntimeError("store down")


def test_store_update_failure_still_deletes_audio(tmp_audio_dir):
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    with TestClient(
        create_app(settings, job_store=ExplodingUpdateStore())
    ) as client:
        job_id = post_analyze(client).json()["job_id"]
        job = wait_for_job(client, job_id)
        assert job["status"] == "failed"
        assert job["audio_deleted"] is True
    assert list(tmp_audio_dir.iterdir()) == []


def test_queue_submit_failure_refunds_and_deletes(tmp_audio_dir):
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    app = create_app(settings, job_store=ExplodingPutStore())
    with TestClient(app, raise_server_exceptions=False) as client:
        response = post_analyze(client, seconds=60.0)
        assert response.status_code == 503
        assert response.json()["detail"]["code"] == "SERVICE_UNAVAILABLE"
    assert app.state.quota.snapshot("legacy:device-1").used_minutes == 0.0
    assert list(tmp_audio_dir.iterdir()) == []


def test_startup_sweeps_orphan_temp_audio(tmp_audio_dir):
    tmp_audio_dir.mkdir(parents=True)
    orphan = tmp_audio_dir / "isghaa-deadbeef.wav"
    orphan.write_bytes(b"old recording")
    keep = tmp_audio_dir / "unrelated.txt"
    keep.write_bytes(b"keep")
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    with TestClient(create_app(settings)) as client:
        assert client.get("/health").status_code == 200
        assert not orphan.exists()
        assert keep.exists()
