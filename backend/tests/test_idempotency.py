# SPDX-License-Identifier: AGPL-3.0-or-later
"""Server-side idempotency for POST /v1/analyze (app/idempotency.py).

Covers: same key replay, same fingerprint under a different key,
key/content conflict, no-key legacy behaviour, per-identity
isolation, in-progress duplicates, failed-job and stale-claim
supersede, queue-full release, expiry, concurrent claims, and
restart survival on the durable (fake-driven) Redis/Postgres
adapters vs the documented memory-backend limit.
"""
import asyncio
import threading
import time

import pytest
from fastapi.testclient import TestClient

from app.config import Settings
from app.idempotency import (
    CLAIMED,
    CONFLICT,
    EXISTING,
    ContentFingerprint,
    InMemoryIdempotencyStore,
    hash_identity,
    hash_key,
)
from app.main import create_app
from app.model_port import AnalysisResult
from app.postgres_store import (
    PostgresIdempotencyStore,
    PostgresJobStore,
    PostgresQuota,
    ensure_schema,
)
from app.redis_store import (
    RedisIdempotencyStore,
    RedisJobStore,
    RedisQuota,
)
from tests.conftest import make_wav_bytes, wait_for_job
from tests.test_store_backends import FakePostgresConnection, FakeRedis

KEY = "11111111-2222-4333-8444-555555555555"
KEY2 = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"


def post(client, *, key=None, client_id="device-1", seconds=2.0, **form):
    data = {"surah": 1, "ayah_start": 1, "ayah_end": 7, "riwaya": "hafs"}
    data.update(form)
    headers = {"X-Client-Id": client_id}
    if key is not None:
        headers["Idempotency-Key"] = key
    return client.post(
        "/v1/analyze",
        files={"file": ("recitation.wav", make_wav_bytes(seconds),
                        "audio/wav")},
        data=data,
        headers=headers,
    )


def used_minutes(app, client_id="device-1"):
    return app.state.quota.snapshot(f"legacy:{client_id}").used_minutes


# ---------------------------------------------------------------------
# API behaviour (memory backend)
# ---------------------------------------------------------------------
def test_same_key_replay_returns_same_job_without_second_quota(
        client, tmp_audio_dir):
    first = post(client, key=KEY)
    assert first.status_code == 202
    assert first.json()["idempotent_replay"] is False
    job_id = first.json()["job_id"]
    wait_for_job(client, job_id)
    quota_after_first = used_minutes(client.app)
    assert quota_after_first > 0

    replay = post(client, key=KEY)
    assert replay.status_code == 202
    assert replay.headers["idempotent-replay"] == "true"
    body = replay.json()
    assert body["job_id"] == job_id
    assert body["idempotent_replay"] is True
    assert body["status"] == "succeeded"
    assert body["quota"] == first.json()["quota"]
    # No second reservation, and the duplicate upload was deleted.
    assert used_minutes(client.app) == quota_after_first
    assert list(tmp_audio_dir.glob("isghaa-*")) == []
    snapshot = client.app.state.metrics.snapshot()
    assert snapshot["requests"]["idempotent_replay"] == 1


def test_same_fingerprint_different_key_replays_and_binds_key(client):
    first = post(client, key=KEY)
    job_id = first.json()["job_id"]
    wait_for_job(client, job_id)
    quota_after_first = used_minutes(client.app)

    replay = post(client, key=KEY2)
    assert replay.status_code == 202
    assert replay.json()["job_id"] == job_id
    assert replay.json()["idempotent_replay"] is True
    assert used_minutes(client.app) == quota_after_first

    # KEY2 is now bound to that fingerprint: different content with
    # it conflicts instead of silently creating a second job.
    conflict = post(client, key=KEY2, seconds=3.0)
    assert conflict.status_code == 409
    assert conflict.json()["detail"]["code"] == "IDEMPOTENCY_KEY_CONFLICT"
    assert used_minutes(client.app) == quota_after_first


def test_same_key_different_content_conflicts_without_quota(client):
    first = post(client, key=KEY)
    wait_for_job(client, first.json()["job_id"])
    quota_after_first = used_minutes(client.app)

    conflict = post(client, key=KEY, seconds=3.0)
    assert conflict.status_code == 409
    assert conflict.json()["detail"]["code"] == "IDEMPOTENCY_KEY_CONFLICT"
    assert used_minutes(client.app) == quota_after_first

    # Same audio, different ayah range: different fingerprint.
    conflict = post(client, key=KEY, ayah_end=5)
    assert conflict.status_code == 409
    assert used_minutes(client.app) == quota_after_first


def test_no_key_keeps_legacy_behaviour(client):
    first = post(client)
    second = post(client)
    assert first.status_code == second.status_code == 202
    assert first.json()["job_id"] != second.json()["job_id"]
    assert second.json()["idempotent_replay"] is False
    wait_for_job(client, first.json()["job_id"])
    wait_for_job(client, second.json()["job_id"])
    # Both uploads were charged.
    assert used_minutes(client.app) == pytest.approx(
        2 * first.json()["quota"]["used_minutes"], abs=0.001)


def test_invalid_key_rejected_before_quota(client):
    response = post(client, key="bad key!")
    assert response.status_code == 422
    assert response.json()["detail"]["code"] == "INVALID_IDEMPOTENCY_KEY"
    assert used_minutes(client.app) == 0


def test_isolation_between_identities(client):
    first = post(client, key=KEY, client_id="device-1")
    wait_for_job(client, first.json()["job_id"], client_id="device-1")

    # Same key + same recording, different identity: its own job,
    # its own quota — never a replay of the other device's job.
    other = post(client, key=KEY, client_id="device-2")
    assert other.status_code == 202
    assert other.json()["job_id"] != first.json()["job_id"]
    assert other.json()["idempotent_replay"] is False
    wait_for_job(client, other.json()["job_id"], client_id="device-2")
    assert used_minutes(client.app, "device-1") > 0
    assert used_minutes(client.app, "device-2") > 0
    # And it still cannot read the first device's job.
    denied = client.get(
        f"/v1/jobs/{first.json()['job_id']}",
        headers={"X-Client-Id": "device-2"})
    assert denied.status_code == 404


def test_duplicate_while_pending_is_in_progress(client):
    store = client.app.state.idempotency_store
    fingerprint = ContentFingerprint(
        surah=1, ayah_start=1, ayah_end=7, riwaya="hafs")
    fingerprint.update(make_wav_bytes(2.0))
    claim = store.claim(
        identity_hash=hash_identity("legacy:device-1"),
        key_hash=hash_key(KEY),
        fingerprint=fingerprint.hexdigest(),
        job_id="pending-job",
    )
    assert claim.outcome == CLAIMED

    response = post(client, key=KEY)
    assert response.status_code == 409
    assert response.json()["detail"]["code"] == "IDEMPOTENCY_IN_PROGRESS"
    assert response.headers["retry-after"] == "2"
    assert used_minutes(client.app) == 0


def test_stale_pending_claim_without_job_is_superseded(client):
    store = client.app.state.idempotency_store
    fingerprint = ContentFingerprint(
        surah=1, ayah_start=1, ayah_end=7, riwaya="hafs")
    fingerprint.update(make_wav_bytes(2.0))
    digest = fingerprint.hexdigest()
    store.claim(
        identity_hash=hash_identity("legacy:device-1"),
        key_hash=hash_key(KEY),
        fingerprint=digest,
        job_id="dead-claim-job",
    )
    # Simulate the claiming process dying long ago.
    record = store._records[(hash_identity("legacy:device-1"), digest)]
    record.updated_at -= 3600

    response = post(client, key=KEY)
    assert response.status_code == 202
    assert response.json()["job_id"] != "dead-claim-job"
    assert response.json()["idempotent_replay"] is False
    wait_for_job(client, response.json()["job_id"])


class FailingModel:
    name = "failing-test-model"
    is_fake = True

    async def analyze(self, audio_path, request):
        raise RuntimeError("boom")


def test_failed_job_can_be_retried_with_same_key_and_recording(
        tmp_audio_dir):
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    with TestClient(create_app(settings, model=FailingModel())) as client:
        first = post(client, key=KEY)
        job = wait_for_job(client, first.json()["job_id"])
        assert job["status"] == "failed"
        # Failure refunded the quota.
        assert used_minutes(client.app) == 0

        retry = post(client, key=KEY)
        assert retry.status_code == 202
        assert retry.json()["job_id"] != first.json()["job_id"]
        assert retry.json()["idempotent_replay"] is False
        assert wait_for_job(
            client, retry.json()["job_id"])["status"] == "failed"


def test_stale_pending_claim_with_failed_job_is_superseded(tmp_audio_dir):
    # The claiming process submitted the job but died (or its
    # complete() failed) before marking the record complete, and
    # the job then failed with its quota refunded. Adopting that
    # record would replay the failure forever (until retention
    # expiry): the same recording could never be retried. A stale
    # pending claim whose job failed must supersede, exactly like
    # a completed record whose job failed.
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    with TestClient(create_app(settings, model=FailingModel())) as client:
        first = post(client, key=KEY)
        job = wait_for_job(client, first.json()["job_id"])
        assert job["status"] == "failed"
        assert used_minutes(client.app) == 0

        store = client.app.state.idempotency_store
        fingerprint = ContentFingerprint(
            surah=1, ayah_start=1, ayah_end=7, riwaya="hafs")
        fingerprint.update(make_wav_bytes(2.0))
        record = store._records[
            (hash_identity("legacy:device-1"), fingerprint.hexdigest())]
        # Simulate the lost complete(): still pending, long stale.
        record.state = "pending"
        record.updated_at -= 3600

        retry = post(client, key=KEY)
        assert retry.status_code == 202
        assert retry.json()["job_id"] != first.json()["job_id"]
        assert retry.json()["idempotent_replay"] is False
        assert wait_for_job(
            client, retry.json()["job_id"])["status"] == "failed"
        # The retry's own failure refunded its reservation too.
        assert used_minutes(client.app) == 0
        assert list(tmp_audio_dir.glob("isghaa-*")) == []


class BlockingModel:
    name = "blocking-test-model"
    is_fake = True

    def __init__(self):
        self.release = threading.Event()

    async def analyze(self, audio_path, request):
        while not self.release.is_set():
            await asyncio.sleep(0.01)
        return AnalysisResult(model_name=self.name, is_fake=True)


def test_queue_full_releases_claim_for_fresh_retry(tmp_audio_dir):
    model = BlockingModel()
    settings = Settings(
        tmp_dir=tmp_audio_dir, allow_unauthenticated=True,
        max_concurrency=1, queue_max_size=1)
    with TestClient(create_app(settings, model=model)) as client:
        first = post(client, seconds=2.0)
        # Wait until the single worker is busy with job 1.
        deadline = time.time() + 5
        while time.time() < deadline:
            body = client.get(
                f"/v1/jobs/{first.json()['job_id']}",
                headers={"X-Client-Id": "device-1"}).json()
            if body["status"] == "running":
                break
            time.sleep(0.02)
        second = post(client, seconds=3.0)  # fills the waiting queue
        assert second.status_code == 202
        refused = post(client, key=KEY, seconds=4.0)
        assert refused.status_code == 503
        assert refused.json()["detail"]["code"] == "QUEUE_FULL"

        model.release.set()
        wait_for_job(client, first.json()["job_id"])
        wait_for_job(client, second.json()["job_id"])

        # The refused submission left no record: same key + recording
        # now submits afresh instead of replaying/conflicting.
        retry = post(client, key=KEY, seconds=4.0)
        assert retry.status_code == 202
        assert retry.json()["idempotent_replay"] is False
        wait_for_job(client, retry.json()["job_id"])


def test_expired_record_allows_fresh_submission(tmp_audio_dir):
    settings = Settings(
        tmp_dir=tmp_audio_dir, allow_unauthenticated=True,
        idempotency_retention_seconds=0.05)
    with TestClient(create_app(settings)) as client:
        first = post(client, key=KEY)
        wait_for_job(client, first.json()["job_id"])
        time.sleep(0.1)
        again = post(client, key=KEY)
        assert again.status_code == 202
        assert again.json()["job_id"] != first.json()["job_id"]
        assert again.json()["idempotent_replay"] is False
        wait_for_job(client, again.json()["job_id"])


# ---------------------------------------------------------------------
# Restart survival: durable adapters vs memory limit
# ---------------------------------------------------------------------
def _durable_app(tmp_audio_dir, kind, fake):
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    if kind == "redis":
        return create_app(
            settings,
            quota=RedisQuota(fake, settings.daily_quota_minutes),
            job_store=RedisJobStore(fake),
            idempotency_store=RedisIdempotencyStore(fake, 3600.0),
        )
    lock = threading.Lock()
    return create_app(
        settings,
        quota=PostgresQuota(fake, settings.daily_quota_minutes, lock=lock),
        job_store=PostgresJobStore(fake, lock=lock),
        idempotency_store=PostgresIdempotencyStore(
            fake, 3600.0, lock=lock),
    )


@pytest.mark.parametrize("kind", ["redis", "postgres"])
def test_restart_replays_from_durable_store(tmp_audio_dir, kind):
    fake = FakeRedis() if kind == "redis" else FakePostgresConnection()
    if kind == "postgres":
        ensure_schema(fake)
    with TestClient(_durable_app(tmp_audio_dir, kind, fake)) as client:
        first = post(client, key=KEY)
        assert first.status_code == 202
        job_id = first.json()["job_id"]
        wait_for_job(client, job_id)
        quota_after_first = used_minutes(client.app)
    # Simulated restart: brand-new app/store objects, same durable
    # backend. The re-upload must replay, not duplicate or re-charge.
    with TestClient(_durable_app(tmp_audio_dir, kind, fake)) as client:
        replay = post(client, key=KEY2)  # even under a fresh key
        assert replay.status_code == 202
        assert replay.json()["job_id"] == job_id
        assert replay.json()["idempotent_replay"] is True
        assert used_minutes(client.app) == quota_after_first


def test_memory_backend_restart_forgets_records(tmp_audio_dir):
    """Documented limit: memory backend = per-process records."""
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    with TestClient(create_app(settings)) as client:
        first = post(client, key=KEY)
        wait_for_job(client, first.json()["job_id"])
    with TestClient(create_app(settings)) as client:
        again = post(client, key=KEY)
        assert again.status_code == 202
        assert again.json()["job_id"] != first.json()["job_id"]
        assert again.json()["idempotent_replay"] is False
        wait_for_job(client, again.json()["job_id"])


# ---------------------------------------------------------------------
# Store contract: same semantics on all three backends
# ---------------------------------------------------------------------
def make_store(kind):
    if kind == "memory":
        return InMemoryIdempotencyStore(3600.0)
    if kind == "redis":
        return RedisIdempotencyStore(FakeRedis(), 3600.0)
    fake = FakePostgresConnection()
    ensure_schema(fake)
    return PostgresIdempotencyStore(fake, 3600.0)


@pytest.mark.parametrize("kind", ["memory", "redis", "postgres"])
def test_store_contract(kind):
    store = make_store(kind)
    ih, kh, kh2 = hash_identity("device:a"), hash_key("k1"), hash_key("k2")
    claim = store.claim(identity_hash=ih, key_hash=kh,
                        fingerprint="fp1", job_id="job1")
    assert claim.outcome == CLAIMED
    # Duplicate while pending: existing, no key binding yet.
    dup = store.claim(identity_hash=ih, key_hash=kh2,
                      fingerprint="fp1", job_id="jobX")
    assert dup.outcome == EXISTING
    assert dup.record.job_id == "job1"
    assert dup.record.is_pending
    # Same key, different fingerprint: conflict.
    conflict = store.claim(identity_hash=ih, key_hash=kh,
                           fingerprint="fp2", job_id="jobY")
    assert conflict.outcome == CONFLICT
    # Other identity is fully isolated.
    other = store.claim(identity_hash=hash_identity("device:b"),
                        key_hash=kh, fingerprint="fp1", job_id="jobB")
    assert other.outcome == CLAIMED

    assert store.complete(
        identity_hash=ih, fingerprint="fp1", job_id="job1",
        priority="normal", over_quota=False, queue_position=1,
        quota={"used_minutes": 0.5})
    # Complete with a wrong job id is a no-op.
    assert not store.complete(
        identity_hash=ih, fingerprint="fp1", job_id="nope",
        priority="normal", over_quota=False, queue_position=1, quota={})
    # Different key + same fingerprint now binds and replays.
    replay = store.claim(identity_hash=ih, key_hash=kh2,
                         fingerprint="fp1", job_id="jobZ")
    assert replay.outcome == EXISTING
    assert replay.record.job_id == "job1"
    assert replay.record.quota == {"used_minutes": 0.5}
    bound_conflict = store.claim(identity_hash=ih, key_hash=kh2,
                                 fingerprint="fp9", job_id="jobW")
    assert bound_conflict.outcome == CONFLICT
    # A completed record cannot be released; supersede replaces it.
    assert not store.release(
        identity_hash=ih, fingerprint="fp1", job_id="job1")
    superseded = store.claim(
        identity_hash=ih, key_hash=kh, fingerprint="fp1",
        job_id="job2", supersede_job_id="job1")
    assert superseded.outcome == CLAIMED
    assert superseded.record.job_id == "job2"
    # Supersede with a stale expected id does not replace.
    stale = store.claim(
        identity_hash=ih, key_hash=kh, fingerprint="fp1",
        job_id="job3", supersede_job_id="job1")
    assert stale.outcome == EXISTING
    assert stale.record.job_id == "job2"
    # Releasing the pending superseding claim frees key+fingerprint.
    assert store.release(
        identity_hash=ih, fingerprint="fp1", job_id="job2")
    fresh = store.claim(identity_hash=ih, key_hash=kh2,
                        fingerprint="fp1", job_id="job4")
    assert fresh.outcome == CLAIMED


def test_concurrent_claims_exactly_one_wins():
    store = InMemoryIdempotencyStore(3600.0)
    ih, kh = hash_identity("device:a"), hash_key("k1")
    outcomes = []
    barrier = threading.Barrier(20)

    def attempt(i):
        barrier.wait()
        outcomes.append(store.claim(
            identity_hash=ih, key_hash=kh, fingerprint="fp1",
            job_id=f"job{i}").outcome)

    threads = [threading.Thread(target=attempt, args=(i,))
               for i in range(20)]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join()
    assert outcomes.count(CLAIMED) == 1
    assert outcomes.count(EXISTING) == 19
