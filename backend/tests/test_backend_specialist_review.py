# SPDX-License-Identifier: AGPL-3.0-or-later
"""Backend specialist review layer (queue/quota/idempotency/CORS/config).

Defects pinned (all present before this layer):

* Orphan recovery removed the queue member / flipped the job row
  to ``failed`` BEFORE reading the job record; a transient store
  failure on that read then lost the quota refund permanently
  (nothing retries a member/row that is already gone/terminal),
  contradicting the code's own "must not skip the refund" comment.
  The record is now read first, so a failed read leaves the job
  for the next recovery sweep.
* Redis retention pruning removed the finished-index entry before
  deleting the record; a transient delete failure orphaned the
  finished record (user data) forever, past its retention window.
* Env booleans silently fell back to defaults on typos
  (``ISGHAA_METRICS_ENABLED=disabled`` left metrics on), and
  zero/negative queue sizes from the environment were silently
  clamped to 1 instead of failing startup like other invalid
  settings.
* CORS did not expose ``Retry-After`` / ``Idempotent-Replay``, so
  a cross-origin web client could not read the retry/replay
  signals the API contract relies on.
"""
import asyncio
from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

from app.config import Settings
from app.main import create_app
from tests.test_store_backends import GateHandler, Harness, make_job


# -- orphan recovery: transient read failure must not lose refund ----

@pytest.mark.parametrize("name", ["redis", "postgres"])
def test_orphan_recovery_retries_after_transient_read_failure(
        name, tmp_path):
    harness = Harness(name)
    refunded = []

    async def scenario():
        dead = harness.make_queue(GateHandler())
        first = make_job(tmp_path, "orphan-first")
        second = make_job(tmp_path, "orphan-second")
        await dead.submit(first)
        await dead.submit(second)
        # No heartbeat from `dead`: both jobs are orphans. Reading
        # the first record fails once (transient store outage).
        original_get = harness.store.get
        state = {"failed": False}

        def flaky_get(job_id):
            if job_id == first.id and not state["failed"]:
                state["failed"] = True
                raise RuntimeError("store down")
            return original_get(job_id)

        harness.store.get = flaky_get
        survivor = harness.make_queue(
            GateHandler(), on_dropped=refunded.append)
        recovered_first_sweep = survivor.recover_orphaned()
        recovered_second_sweep = survivor.recover_orphaned()
        return first, second, recovered_first_sweep, recovered_second_sweep

    first, second, sweep1, sweep2 = asyncio.run(scenario())
    # First sweep: only the readable orphan is recovered/refunded.
    assert {j.id for j in sweep1} == {second.id}
    # Second sweep retries the unreadable one instead of having
    # stranded it terminal-but-unrefunded.
    assert {j.id for j in sweep2} == {first.id}
    assert {j.id for j in refunded} == {first.id, second.id}
    assert all(j.status == "failed" for j in sweep1 + sweep2)


# -- redis retention prune: delete failure must not orphan record ----

def test_redis_prune_retries_record_after_transient_delete_failure(
        tmp_path):
    harness = Harness("redis")
    job = make_job(tmp_path, "finished")
    job.status = "succeeded"
    job.finished_at = datetime.now(timezone.utc) - timedelta(hours=2)
    harness.store.put(job)

    original_delete = harness.fake.delete
    state = {"failed": False}

    def flaky_delete(*keys):
        if not state["failed"]:
            state["failed"] = True
            raise ConnectionError("fake redis down")
        return original_delete(*keys)

    harness.fake.delete = flaky_delete
    with pytest.raises(ConnectionError):
        harness.store.prune_finished(3600.0)
    # The index entry survived the failed delete, so the next
    # prune still finds and removes the record.
    harness.fake.delete = original_delete
    assert harness.store.prune_finished(3600.0) == 1
    assert harness.store.get(job.id) is None


# -- env config: strict booleans, no silent size clamping -------------

@pytest.mark.parametrize("var", [
    "ISGHAA_METRICS_ENABLED",
    "ISGHAA_MODEL_WARMUP",
    "ISGHAA_ALLOW_UNAUTHENTICATED",
    "ISGHAA_ENABLE_DOCS",
])
def test_env_boolean_typo_fails_startup(monkeypatch, var):
    monkeypatch.setenv(var, "disabled")
    with pytest.raises(ValueError, match=var):
        Settings.from_env()


@pytest.mark.parametrize("value,expected", [
    ("1", True), ("true", True), ("yes", True), ("on", True),
    ("0", False), ("false", False), ("no", False), ("off", False),
])
def test_env_boolean_spellings(monkeypatch, value, expected):
    monkeypatch.setenv("ISGHAA_METRICS_ENABLED", value)
    assert Settings.from_env().metrics_enabled is expected


@pytest.mark.parametrize("var", [
    "ISGHAA_MAX_CONCURRENCY",
    "ISGHAA_QUEUE_MAX_SIZE",
    "ISGHAA_QUEUE_MAX_WAITING_PER_IDENTITY",
])
@pytest.mark.parametrize("value", ["0", "-3"])
def test_env_queue_size_not_silently_clamped(monkeypatch, var, value):
    monkeypatch.setenv(var, value)
    with pytest.raises(ValueError, match="must be positive"):
        Settings.from_env()


# -- CORS: retry/replay headers readable cross-origin -----------------

def test_cors_exposes_retry_and_replay_headers(tmp_audio_dir):
    settings = Settings(
        tmp_dir=tmp_audio_dir,
        allow_unauthenticated=True,
        cors_origins=("https://app.example",),
    )
    with TestClient(create_app(settings)) as client:
        response = client.get(
            "/health", headers={"Origin": "https://app.example"})
    assert response.status_code == 200
    exposed = response.headers.get(
        "access-control-expose-headers", "").lower()
    assert "retry-after" in exposed
    assert "idempotent-replay" in exposed
