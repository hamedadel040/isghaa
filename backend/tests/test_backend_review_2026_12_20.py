# SPDX-License-Identifier: AGPL-3.0-or-later
"""Backend review 2026-12-20: defects found by re-auditing security,
queue, quota, identity, metrics, and the API contract, each pinned
by a regression test.

1. A failing quota refund on the queue-refusal / submit-failure
   paths leaked the temp recording on disk (privacy contract) and
   masked the explicit refusal with a bare 500.
2. A fresh acceptance could report status running/succeeded,
   racing the workers, instead of the contract's "queued"; an
   adopted idempotent replay could report quota: null.
3. In-memory idempotency prune was O(n^2) (record delete scanned
   every bound key) and key bindings per fingerprint were
   unbounded under key rotation — in all three store backends.
4. Queue start() was not idempotent: a re-entered lifespan leaked
   a duplicate worker pool stop() could no longer cancel.
5. CORS origin validation accepted wildcards/paths/userinfo;
   retention/queue/rate bounds had no ceilings, so one env typo
   could silently disable them.
6. The ffmpeg decode grace was a flat 1s, so declaring ~0s bought
   ~1s of analysis (1000x quota discount at tiny segments).
7. Postgres dead-instance heartbeat rows accumulated forever.

Fake limits (also in docs/api-contract.md §8): the Redis/Postgres
fakes mirror Lua/SQL semantics by marker dispatch; these tests
prove adapter logic and parity, not the scripts against a real
server. The fake model proves API/queue/quota behaviour, never
Muaalem quality or capacity.
"""
import asyncio
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from app.config import Settings
from app.idempotency import (
    MAX_BOUND_KEYS_PER_FINGERPRINT,
    InMemoryIdempotencyStore,
    hash_identity,
    hash_key,
)
from app.jobs import (
    REFUSAL_QUEUE_FULL,
    InMemoryJobStore,
    Job,
    JobQueue,
    QueueSubmission,
)
from app.main import create_app
from app.model_port import AnalysisRequest
from app.muaalem_model import decode_limit_seconds
from app.postgres_store import (
    PostgresIdempotencyStore,
    PostgresJobQueue,
    PostgresJobStore,
)
from app.quota import DailyQuota
from app.redis_store import RedisIdempotencyStore, RedisJobQueue, RedisJobStore
from tests.conftest import make_wav_bytes
from tests.test_store_backends import FakePostgresConnection, FakeRedis


def _post(client, **headers):
    return client.post(
        "/v1/analyze",
        files={"file": ("recitation.wav", make_wav_bytes(1.0),
                        "audio/wav")},
        data={"surah": 1, "ayah_start": 1, "ayah_end": 7,
              "riwaya": "hafs"},
        headers={"X-Client-Id": "device-1", **headers},
    )


class _BadRefundQuota(DailyQuota):
    def refund(self, *args, **kwargs):
        raise RuntimeError("quota store down")


class _Queue:
    depth = 0
    running = 0

    async def start(self):
        pass

    async def stop(self):
        return []

    def get(self, job_id):
        return None

    def prune_finished(self, retention):
        return 0


# -- 1. audio deletion survives a failing refund --------------------

def test_queue_full_refund_failure_still_deletes_audio(tmp_audio_dir):
    class FullQueue(_Queue):
        async def submit(self, job):
            return QueueSubmission(refusal=REFUSAL_QUEUE_FULL)

    app = create_app(
        Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True),
        quota=_BadRefundQuota(30.0), queue=FullQueue())
    with TestClient(app, raise_server_exceptions=False) as client:
        response = _post(client)
    # The explicit refusal, not a bare 500 — and no recording left.
    assert response.status_code == 503
    assert response.json()["detail"]["code"] == "QUEUE_FULL"
    assert list(Path(tmp_audio_dir).iterdir()) == []


def test_submit_failure_refund_failure_still_deletes_audio(
        tmp_audio_dir):
    class BoomQueue(_Queue):
        async def submit(self, job):
            raise RuntimeError("queue store down")

    app = create_app(
        Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True),
        quota=_BadRefundQuota(30.0), queue=BoomQueue())
    with TestClient(app, raise_server_exceptions=False) as client:
        response = _post(client)
    assert response.status_code == 503
    assert response.json()["detail"]["code"] == "SERVICE_UNAVAILABLE"
    assert list(Path(tmp_audio_dir).iterdir()) == []


def test_shutdown_refund_failure_does_not_skip_other_refunds(
        tmp_audio_dir):
    def dropped(job_id):
        return Job(
            request=AnalysisRequest(1, 1, 7, "hafs", 5.0),
            audio_path=Path(tmp_audio_dir) / f"{job_id}.wav",
            identity="legacy:device-1", priority="normal",
            over_quota=False, id=job_id, status="failed",
            error="SERVICE_SHUTDOWN", audio_deleted=True)

    class DroppedQueue(_Queue):
        async def stop(self):
            return [dropped("a" * 32), dropped("b" * 32)]

    class FlakyRefundQuota(DailyQuota):
        def __init__(self):
            super().__init__(30.0)
            self.calls = 0

        def refund(self, *args, **kwargs):
            self.calls += 1
            if self.calls == 1:
                raise RuntimeError("quota store down")

    quota = FlakyRefundQuota()
    app = create_app(
        Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True),
        quota=quota, queue=DroppedQueue())
    with TestClient(app) as client:
        assert client.get("/health").status_code == 200
    # Lifespan shutdown refunded both, despite the first failing.
    assert quota.calls == 2


# -- 2. acceptance / replay contract shape ---------------------------

def test_fresh_acceptance_always_reports_queued(tmp_audio_dir):
    class InstantQueue(_Queue):
        async def submit(self, job):
            # Worker finished before the response was built.
            job.status = "succeeded"
            return QueueSubmission(position=1)

    app = create_app(
        Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True),
        queue=InstantQueue())
    with TestClient(app) as client:
        response = _post(client)
    assert response.status_code == 202
    assert response.json()["status"] == "queued"


def test_adopted_replay_quota_is_an_object_not_null(tmp_audio_dir):
    # Pending claim whose owner died after submitting: the record
    # has no stored quota snapshot, but the contract's quota field
    # is always an object.
    store = InMemoryIdempotencyStore(3600.0)
    job_store = InMemoryJobStore()
    identity = "legacy:device-1"
    audio = make_wav_bytes(1.0)
    from app.idempotency import ContentFingerprint
    fingerprint = ContentFingerprint(
        surah=1, ayah_start=1, ayah_end=7, riwaya="hafs")
    fingerprint.update(audio)
    job_id = "c" * 32
    claim = store.claim(
        identity_hash=hash_identity(identity),
        key_hash=hash_key("adopt-key-1"),
        fingerprint=fingerprint.hexdigest(), job_id=job_id)
    assert claim.outcome == "claimed"
    record = store._records[
        (hash_identity(identity), fingerprint.hexdigest())]
    record.updated_at = time.time() - 1000  # stale pending
    job_store.put(Job(
        request=AnalysisRequest(1, 1, 7, "hafs", 1.0),
        audio_path=Path(tmp_audio_dir) / "gone.wav",
        identity=identity, priority="normal", over_quota=False,
        id=job_id, status="queued"))

    app = create_app(
        Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True),
        job_store=job_store, queue=_Queue(),
        idempotency_store=store)
    with TestClient(app) as client:
        response = client.post(
            "/v1/analyze",
            files={"file": ("recitation.wav", audio, "audio/wav")},
            data={"surah": 1, "ayah_start": 1, "ayah_end": 7,
                  "riwaya": "hafs"},
            headers={"X-Client-Id": "device-1",
                     "Idempotency-Key": "adopt-key-1"})
    assert response.status_code == 202
    body = response.json()
    assert body["idempotent_replay"] is True
    assert body["job_id"] == job_id
    assert isinstance(body["quota"], dict)
    assert body["quota"]["daily_limit_minutes"] == 30.0
    assert list(Path(tmp_audio_dir).iterdir()) == []


# -- 3. idempotency binding cap + linear prune -----------------------

def _exercise_binding_cap(store):
    store.claim(identity_hash="h", key_hash="k0", fingerprint="f",
                job_id="j")
    store.complete(
        identity_hash="h", fingerprint="f", job_id="j",
        priority="normal", over_quota=False, queue_position=1,
        quota={})
    for i in range(1, MAX_BOUND_KEYS_PER_FINGERPRINT + 40):
        result = store.claim(
            identity_hash="h", key_hash=f"k{i}", fingerprint="f",
            job_id="other")
        # Replay by fingerprint keeps working past the cap.
        assert result.outcome == "existing"
        assert result.record.job_id == "j"
    # A bound key reused for different content still conflicts…
    conflict = store.claim(
        identity_hash="h", key_hash="k0", fingerprint="different",
        job_id="x")
    assert conflict.outcome == "conflict"
    # …while a key past the cap was never bound, so it cannot
    # conflict (the documented cap tradeoff).
    unbound = store.claim(
        identity_hash="h",
        key_hash=f"k{MAX_BOUND_KEYS_PER_FINGERPRINT + 39}",
        fingerprint="different", job_id="x")
    assert unbound.outcome == "claimed"


def test_idempotency_binding_cap_in_memory():
    store = InMemoryIdempotencyStore(3600.0)
    _exercise_binding_cap(store)
    assert len(store._keys) <= MAX_BOUND_KEYS_PER_FINGERPRINT + 1


def test_idempotency_binding_cap_redis_fake():
    _exercise_binding_cap(RedisIdempotencyStore(FakeRedis(), 3600.0))


def test_idempotency_binding_cap_postgres_fake():
    _exercise_binding_cap(
        PostgresIdempotencyStore(FakePostgresConnection(), 3600.0))


def test_idempotency_prune_expired_clears_keys():
    store = InMemoryIdempotencyStore(retention_seconds=0.01)
    for i in range(2000):
        store.claim(identity_hash="h", key_hash=f"k{i}",
                    fingerprint=f"f{i}", job_id=f"j{i}")
    time.sleep(0.02)
    assert store.prune_expired() == 2000
    assert store._records == {}
    assert store._keys == {}
    assert store._keys_by_record == {}


# -- 4. queue start idempotence ---------------------------------------

def test_inmemory_queue_double_start_keeps_one_pool():
    async def run():
        handled = []

        async def handler(job):
            handled.append(job.id)
            job.status = "succeeded"
            job.finished_at = datetime.now(timezone.utc)

        queue = JobQueue(
            max_concurrency=2, max_size=10,
            low_priority_max_wait_seconds=300, handler=handler)
        await queue.start()
        first = list(queue._workers)
        await queue.start()
        assert queue._workers == first
        assert len(queue._workers) == 2
        await queue.stop()
        assert all(task.done() for task in first)
        # Restart after stop still works.
        await queue.start()
        assert len(queue._workers) == 2
        await queue.stop()

    asyncio.run(run())


def test_redis_queue_double_start_keeps_one_pool():
    async def run():
        fake = FakeRedis()
        queue = RedisJobQueue(
            fake, RedisJobStore(fake), max_concurrency=2, max_size=10,
            low_priority_max_wait_seconds=300,
            handler=lambda job: asyncio.sleep(0))
        await queue.start()
        first = list(queue._workers)
        heartbeat = queue._heartbeat_task
        await queue.start()
        assert queue._workers == first
        assert queue._heartbeat_task is heartbeat
        await queue.stop()

    asyncio.run(run())


# -- 5. config validation ----------------------------------------------

@pytest.mark.parametrize("origin", [
    "*", "https://*", "http://*.example.com",
    "https://example.com/path", "https://example.com?x=1",
    "https://user:pass@example.com", "https://exa mple.com",
    "https://example.com:99999", "ftp://example.com",
    "example.com", "https://-bad-.example.com",
])
def test_cors_origin_must_be_exact(origin):
    with pytest.raises(ValueError):
        Settings(cors_origins=(origin,))


@pytest.mark.parametrize("origin", [
    "https://app.example.com", "http://localhost:3000",
    "https://example.com:8443", "http://127.0.0.1:8000",
    "https://[::1]:8080",
])
def test_cors_exact_origins_accepted(origin):
    assert Settings(cors_origins=(origin,)).cors_origins == (origin,)


@pytest.mark.parametrize("kwargs", [
    {"job_retention_seconds": 8 * 24 * 3600.0},
    {"idempotency_retention_seconds": 8 * 24 * 3600.0},
    {"queue_max_size": 10_001},
    {"queue_max_waiting_per_identity": 10_001},
    {"max_concurrency": 129},
    {"rate_limit_per_minute": 10_001},
    {"device_register_rate_limit_per_minute": 10_001},
    {"daily_quota_minutes": 1440.1},
    {"low_priority_max_wait_seconds": 24 * 3600.0 + 1},
])
def test_config_ceilings_reject_disabled_bounds(kwargs):
    with pytest.raises(ValueError):
        Settings(**kwargs)


def test_config_ceilings_accept_boundary_values():
    Settings(
        job_retention_seconds=7 * 24 * 3600.0,
        idempotency_retention_seconds=7 * 24 * 3600.0,
        queue_max_size=10_000, max_concurrency=128,
        rate_limit_per_minute=10_000, daily_quota_minutes=1440.0)


# -- 6. proportional decode grace ---------------------------------------

def test_decode_limit_grace_is_proportional():
    # Tiny declaration cannot buy a full second.
    assert decode_limit_seconds(180.0, 0.001) == pytest.approx(0.021)
    assert decode_limit_seconds(180.0, 1.0) == pytest.approx(1.1)
    assert decode_limit_seconds(180.0, 10.0) == pytest.approx(11.0)
    # Grace caps at 1s and the global maximum always wins.
    assert decode_limit_seconds(180.0, 100.0) == pytest.approx(101.0)
    assert decode_limit_seconds(180.0, 179.5) == 180.0
    assert decode_limit_seconds(180.0, None) == 180.0
    assert decode_limit_seconds(180.0, 0) == 180.0


# -- 7. postgres dead-instance pruning ----------------------------------

def test_postgres_recovery_prunes_dead_instance_rows():
    fake = FakePostgresConnection()
    now = datetime.now(timezone.utc)
    fake.instances["dead-instance"] = now - timedelta(hours=1)
    fake.instances["live-instance"] = now
    store = PostgresJobStore(fake)
    queue = PostgresJobQueue(
        fake, store, max_concurrency=1, max_size=10,
        low_priority_max_wait_seconds=300,
        handler=lambda job: asyncio.sleep(0),
        instance_id="own-instance")
    fake.instances["own-instance"] = now - timedelta(hours=1)
    queue.recover_orphaned()
    assert "dead-instance" not in fake.instances
    assert "live-instance" in fake.instances
    assert "own-instance" in fake.instances
