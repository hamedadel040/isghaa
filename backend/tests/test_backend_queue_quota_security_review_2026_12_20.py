# SPDX-License-Identifier: AGPL-3.0-or-later
"""Backend queue/quota/security specialist review (2026-12-20).

Defects pinned (all present before this layer):

* Cancelling POST /v1/analyze while it awaited queue.submit()
  (client disconnect / shutdown) leaked the temp recording on
  disk, kept the quota charge, and left the idempotency claim
  pending: the submit-failure cleanup caught only Exception,
  never CancelledError. Cleanup must still not run when the job
  was actually accepted before the cancellation landed — that
  job owns the audio and the charge, and an idempotent retry
  replays it.
* A job queued while model warmup was still pending, then
  claimed after warmup had failed, still called model.analyze:
  every such queued job re-attempted the (terminally failed)
  model load instead of failing fast with quota refunded, even
  though new submissions already fail fast with MODEL_NOT_READY.
* MuaalemModelPort.analyze mapped the raw output (word
  alignment over every error and reference word) on the event
  loop; a large ayah range with many errors blocked health,
  auth, and every other request for the mapping duration.
* A durable queue submit whose acknowledgement was lost after
  the write applied (Redis Lua member added / Postgres COMMIT
  applied, then the connection dropped) left the job queued
  with no live registry entry while the caller refunded quota
  and deleted the audio: the phantom member occupied capacity
  and the identity's waiting cap, and the worker's
  missing-registry path could refund a second time. Submit now
  rolls back the member/row best-effort, like the record.
"""
import asyncio
import threading
import time

import httpx
import pytest
from fastapi.testclient import TestClient

import app.muaalem_model as muaalem_model
from app.config import Settings
from app.idempotency import InMemoryIdempotencyStore
from app.jobs import InMemoryJobStore, QueueSubmission
from app.main import create_app
from app.model_port import AnalysisRequest, AnalysisResult
from app.muaalem_model import MuaalemModelPort, RawMuaalemOutput
from app.postgres_store import (
    PostgresJobQueue,
    PostgresJobStore,
    ensure_schema,
)
from app.quota import DailyQuota
from app.redis_store import RedisJobQueue, RedisJobStore
from tests.conftest import make_wav_bytes, post_analyze, wait_for_job
from tests.test_store_backends import (
    FakePostgresConnection,
    FakeRedis,
    make_job,
)


# -- analyze cancellation during queue.submit -------------------------

class _SubmitQueue:
    """Queue stub whose first submit hangs (so the request task can
    be cancelled mid-submit), optionally after accepting the job
    into the store; later submits accept normally."""

    def __init__(self, store, *, accept_before_hang: bool):
        self.store = store
        self.accept_before_hang = accept_before_hang
        self.started = asyncio.Event()
        self.hang = True
        self.depth = 0
        self.running = 0

    async def start(self):
        pass

    async def stop(self):
        return []

    def get(self, job_id):
        return self.store.get(job_id)

    def prune_finished(self, retention_seconds):
        return 0

    async def submit(self, job):
        if self.hang:
            if self.accept_before_hang:
                self.store.put(job)
            self.started.set()
            await asyncio.Event().wait()  # until cancelled
        self.store.put(job)
        return QueueSubmission(position=1)


def _cancelled_analyze(tmp_path, *, accept_before_hang):
    store = InMemoryJobStore()
    quota = DailyQuota(30.0)
    queue = _SubmitQueue(store, accept_before_hang=accept_before_hang)
    settings = Settings(
        tmp_dir=tmp_path / "audio-tmp", allow_unauthenticated=True)
    app = create_app(
        settings, quota=quota, job_store=store, queue=queue,
        idempotency_store=InMemoryIdempotencyStore(3600.0))
    wav = make_wav_bytes(2.0)

    async def scenario():
        transport = httpx.ASGITransport(app=app)
        async with httpx.AsyncClient(
                transport=transport, base_url="http://test") as client:
            task = asyncio.create_task(client.post(
                "/v1/analyze",
                files={"file": ("recitation.wav", wav, "audio/wav")},
                data={"surah": 1, "ayah_start": 1, "ayah_end": 7,
                      "riwaya": "hafs"},
                headers={"X-Client-Id": "device-1",
                         "Idempotency-Key": "cancel-key-0001"},
            ))
            await asyncio.wait_for(queue.started.wait(), timeout=5)
            task.cancel()
            with pytest.raises(asyncio.CancelledError):
                await task
            # Retry with the same key/recording once submit works.
            queue.hang = False
            retry = await client.post(
                "/v1/analyze",
                files={"file": ("recitation.wav", wav, "audio/wav")},
                data={"surah": 1, "ayah_start": 1, "ayah_end": 7,
                      "riwaya": "hafs"},
                headers={"X-Client-Id": "device-1",
                         "Idempotency-Key": "cancel-key-0001"},
            )
            return retry

    retry = asyncio.run(scenario())
    audio_files = list((tmp_path / "audio-tmp").glob("isghaa-*"))
    return retry, audio_files, quota.snapshot("legacy:device-1")


def test_analyze_cancelled_before_acceptance_cleans_up(tmp_path):
    retry, audio_files, snapshot = _cancelled_analyze(
        tmp_path, accept_before_hang=False)
    # The cancelled submission's recording is gone; only the
    # accepted retry's audio remains (its stub queue never runs).
    assert len(audio_files) == 1
    # Quota charged exactly once (the retry), not for the
    # cancelled submission too.
    assert snapshot.used_minutes == round(2.0 / 60.0, 4)
    # The idempotency claim was released: the retry is a fresh
    # acceptance, not a 409 in-progress or a replay of nothing.
    assert retry.status_code == 202
    assert retry.json()["idempotent_replay"] is False


def test_analyze_cancelled_after_acceptance_keeps_job(tmp_path):
    retry, audio_files, snapshot = _cancelled_analyze(
        tmp_path, accept_before_hang=True)
    # The accepted job owns its audio and charge: cancellation
    # must not delete/refund under it. The retry replays it and
    # adds no second file or charge.
    assert len(audio_files) == 1
    assert snapshot.used_minutes == round(2.0 / 60.0, 4)
    assert retry.status_code == 202
    assert retry.json()["idempotent_replay"] is True


# -- queued job claimed after warmup failure fails fast ---------------

class _WarmupFailsModel:
    name = "warmup-fails-stub"
    is_fake = True
    compute_info = None

    def __init__(self):
        self.analyze_calls = 0
        self.first_started = threading.Event()
        self.release_first = asyncio.Event()
        self.loop = None

    async def warmup(self):
        await asyncio.sleep(0.3)
        raise RuntimeError("weights broken")

    async def analyze(self, audio_path, request):
        self.analyze_calls += 1
        if self.analyze_calls == 1:
            self.loop = asyncio.get_running_loop()
            self.first_started.set()
            await self.release_first.wait()
        return AnalysisResult(
            model_name=self.name, is_fake=True, errors=[],
            warnings=["FAKE_RESULT: stub"])


def test_queued_job_fails_fast_after_warmup_failure(tmp_path):
    model = _WarmupFailsModel()
    settings = Settings(
        tmp_dir=tmp_path / "audio-tmp", allow_unauthenticated=True,
        max_concurrency=1)
    app = create_app(settings, model=model)
    with TestClient(app) as client:
        first = post_analyze(client)
        assert first.status_code == 202
        assert model.first_started.wait(timeout=5)
        # Second job queues behind the first while warmup is
        # still pending (accepted, quota charged).
        second = post_analyze(client)
        assert second.status_code == 202
        deadline = time.time() + 5
        while time.time() < deadline:
            if client.get("/ready").json()["warmup_state"] == "failed":
                break
            time.sleep(0.02)
        else:
            raise AssertionError("warmup never failed")
        model.loop.call_soon_threadsafe(model.release_first.set)
        first_job = wait_for_job(client, first.json()["job_id"])
        second_job = wait_for_job(client, second.json()["job_id"])
    assert first_job["status"] == "succeeded"
    # Claimed after the terminal warmup failure: fail fast with
    # refund + audio deletion, never another model load attempt.
    assert second_job["status"] == "failed"
    assert second_job["error"] == "ANALYSIS_FAILED"
    assert second_job["audio_deleted"] is True
    assert model.analyze_calls == 1
    assert list((tmp_path / "audio-tmp").glob("isghaa-*")) == []
    snapshot = app.state.quota.snapshot("legacy:device-1")
    assert snapshot.used_minutes == round(2.0 / 60.0, 4)


# -- raw-output mapping stays off the event loop ----------------------

def test_muaalem_mapping_runs_off_event_loop(tmp_path, monkeypatch):
    mapped_on = {}
    real_map = muaalem_model.map_raw_output

    def recording_map(raw, request):
        mapped_on["thread"] = threading.get_ident()
        return real_map(raw, request)

    monkeypatch.setattr(muaalem_model, "map_raw_output", recording_map)
    port = MuaalemModelPort(
        runner=lambda path, request: RawMuaalemOutput())
    audio = tmp_path / "a.wav"
    audio.write_bytes(b"RIFF....")
    result = asyncio.run(port.analyze(
        audio, AnalysisRequest(1, 1, 7, "hafs", 2.0)))
    assert result.model_name == muaalem_model.MODEL_NAME
    assert mapped_on["thread"] != threading.get_ident()


# -- durable submit acknowledgement lost after the write applied ------

async def _noop_handler(job):
    pass


def test_redis_submit_ack_lost_rolls_back_member(tmp_path):
    class AckLostRedis(FakeRedis):
        def eval(self, script, numkeys, *args):
            result = super().eval(script, numkeys, *args)
            if script.splitlines()[0].strip() == "-- isghaa:queue_submit":
                raise ConnectionError("ack lost after Lua applied")
            return result

    fake = AckLostRedis()
    store = RedisJobStore(fake)
    queue = RedisJobQueue(
        fake, store, max_concurrency=1, max_size=10,
        low_priority_max_wait_seconds=300.0, handler=_noop_handler)
    job = make_job(tmp_path, "ack-lost-redis")
    with pytest.raises(ConnectionError):
        asyncio.run(queue.submit(job))
    # No phantom member occupying capacity / the identity cap,
    # no record for a worker to refund a second time.
    assert queue.depth == 0
    assert store.get(job.id) is None
    assert queue._registry == {}


def test_postgres_submit_ack_lost_rolls_back_row(tmp_path):
    class AckLostPostgres(FakePostgresConnection):
        def _sql_tx_commit(self, params):
            raise ConnectionError("ack lost after COMMIT applied")

    fake = AckLostPostgres()
    ensure_schema(fake)
    lock = threading.Lock()
    store = PostgresJobStore(fake, lock=lock)
    queue = PostgresJobQueue(
        fake, store, lock=lock, max_concurrency=1, max_size=10,
        low_priority_max_wait_seconds=300.0, handler=_noop_handler)
    job = make_job(tmp_path, "ack-lost-postgres")
    with pytest.raises(ConnectionError):
        asyncio.run(queue.submit(job))
    assert queue.depth == 0
    assert store.get(job.id) is None
    assert queue._registry == {}
