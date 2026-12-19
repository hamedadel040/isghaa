# SPDX-License-Identifier: AGPL-3.0-or-later
"""Queue fairness layer: per-identity waiting cap, gradual priority,
and the 30-minute quota boundary, at the API surface.

Cross-backend scheduling parity (memory/Redis/Postgres fakes) lives
in tests/test_store_backends.py; this file pins the HTTP contract:
a flooding identity gets an explicit 429 IDENTITY_QUEUE_LIMIT with
quota refunded and audio deleted, while another identity is still
accepted, and over-quota work is low priority — never a refusal.
All models here are the labelled fake; nothing measures capacity.
"""
import asyncio
import threading

from fastapi.testclient import TestClient

from app.config import Settings
from app.jobs import PRIORITY_LOW, PRIORITY_NORMAL, Job, choose_next
from app.main import create_app
from app.model_port import AnalysisRequest, AnalysisResult
from app.quota import DailyQuota
from tests.conftest import post_analyze, wait_for_job


class BlockingFakeModel:
    """Fake model whose first analysis blocks until released."""

    name = "fake-blocking-v1"
    is_fake = True

    def __init__(self):
        self.started = threading.Event()
        self.release = threading.Event()
        self.calls = 0
        self._lock = threading.Lock()

    async def analyze(self, audio_path, request):
        with self._lock:
            self.calls += 1
            first = self.calls == 1
        if first:
            self.started.set()
            # Async wait (never block the event loop); bounded so a
            # broken test cannot hang CI forever.
            for _ in range(3000):
                if self.release.is_set():
                    break
                await asyncio.sleep(0.01)
        return AnalysisResult(
            model_name=self.name, is_fake=True,
            warnings=["FAKE_RESULT"], errors=[],
        )


def _job(identity, priority, fair_round, enqueued=0.0):
    from pathlib import Path

    job = Job(
        request=AnalysisRequest(1, 1, 7, "hafs", 60.0),
        audio_path=Path("/tmp/none.wav"),
        identity=identity,
        priority=priority,
        over_quota=priority == PRIORITY_LOW,
        fair_round=fair_round,
    )
    job.enqueued_monotonic = enqueued
    return job


def test_choose_next_fair_round_beats_backlog():
    flood = [_job("flooder", PRIORITY_NORMAL, r) for r in range(5)]
    victim = _job("victim", PRIORITY_NORMAL, 0, enqueued=1.0)
    waiting = flood + [victim]
    # Flooder's round-0 job first (earlier arrival), then victim.
    assert choose_next(waiting, 2.0, 300.0) is flood[0]
    waiting.remove(flood[0])
    assert choose_next(waiting, 2.0, 300.0) is victim


def test_choose_next_fresh_low_still_behind_normal():
    # Gradual priority is not abolished by fairness: a fresh
    # over-quota first job does not jump a normal backlog.
    normal = _job("a", PRIORITY_NORMAL, 3)
    fresh_low = _job("b", PRIORITY_LOW, 0, enqueued=1.0)
    assert choose_next([normal, fresh_low], 2.0, 300.0) is normal
    # Once aged past the cap it joins the band and its round 0 wins.
    assert choose_next([normal, fresh_low], 400.0, 300.0) is fresh_low


def test_choose_next_hard_aging_bounds_wait():
    # A high-round job cannot be starved forever by round-0
    # arrivals: past 2x the anti-starvation threshold it enters
    # the hard-aged band ahead of both priority bands.
    old_low = _job("over-quota", PRIORITY_LOW, 9, enqueued=0.0)
    fresh_normal = _job("new", PRIORITY_NORMAL, 0, enqueued=650.0)
    assert choose_next(
        [old_low, fresh_normal], 650.0, 300.0) is old_low
    # Before the hard threshold, fair round still interleaves.
    aged_low = _job("over-quota", PRIORITY_LOW, 9, enqueued=0.0)
    normal = _job("new", PRIORITY_NORMAL, 0, enqueued=400.0)
    assert choose_next([aged_low, normal], 400.0, 300.0) is normal


def test_daily_quota_30_minute_boundary():
    quota = DailyQuota(30.0)
    # Exactly 30 analysed minutes: the job that reaches the line
    # started within quota, so it keeps normal priority.
    snap = quota.reserve("device:x", 30 * 60.0)
    assert snap.over_quota is False
    assert snap.used_minutes == 30.0 and snap.remaining_minutes == 0.0
    # The next job is over quota: low priority, never rejected.
    snap = quota.reserve("device:x", 60.0)
    assert snap.over_quota is True
    # Another identity is untouched by x's usage.
    assert quota.snapshot("device:y").over_quota is False


def test_identity_queue_limit_429_refund_and_victim_accepted(tmp_audio_dir):
    model = BlockingFakeModel()
    settings = Settings(
        tmp_dir=tmp_audio_dir,
        allow_unauthenticated=True,
        max_concurrency=1,
        queue_max_size=100,
        queue_max_waiting_per_identity=2,
        rate_limit_per_minute=1000,
    )
    app = create_app(settings, model=model)
    with TestClient(app) as client:
        first = post_analyze(client, seconds=60.0, client_id="flooder")
        assert first.status_code == 202
        assert model.started.wait(timeout=5)  # worker busy
        # Two waiting jobs fill the flooder's own cap.
        for _ in range(2):
            resp = post_analyze(client, seconds=60.0, client_id="flooder")
            assert resp.status_code == 202
        refused = post_analyze(client, seconds=60.0, client_id="flooder")
        assert refused.status_code == 429
        detail = refused.json()["detail"]
        assert detail["code"] == "IDENTITY_QUEUE_LIMIT"
        assert detail["message_ar"] and detail["message_en"]
        assert refused.headers["Retry-After"] == "10"
        # Refunded: only the 3 accepted minutes are charged, and the
        # refused recording is not on disk (3 accepted files only).
        snap = app.state.quota.snapshot("legacy:flooder")
        assert snap.used_minutes == 3.0
        assert len(list(tmp_audio_dir.iterdir())) == 3
        # Another identity is unaffected by the flooder's cap and
        # gets a fair (small) queue position, not position 4+.
        victim = post_analyze(client, seconds=60.0, client_id="victim")
        assert victim.status_code == 202
        assert victim.json()["queue_position"] <= 2
        # The refusal is counted separately from global queue-full.
        metrics = client.get("/metrics").text
        assert 'outcome="identity_queue_limit"} 1' in metrics
        assert 'outcome="queue_full"} 0' in metrics

        model.release.set()
        for resp, who in ((first, "flooder"), (victim, "victim")):
            job = wait_for_job(
                client, resp.json()["job_id"], client_id=who)
            assert job["status"] == "succeeded"
            assert job["result"]["is_fake"] is True
    assert list(tmp_audio_dir.iterdir()) == []


def test_over_quota_accepted_low_below_identity_cap(tmp_audio_dir):
    # Quota never rejects: with a tiny quota the second job is
    # over quota but still accepted at low priority (cap not hit).
    settings = Settings(
        tmp_dir=tmp_audio_dir,
        allow_unauthenticated=True,
        daily_quota_minutes=0.05,  # 3 seconds
        queue_max_waiting_per_identity=16,
    )
    with TestClient(create_app(settings)) as client:
        first = post_analyze(client, seconds=3.0, client_id="reciter")
        assert first.status_code == 202
        assert first.json()["priority"] == "normal"
        second = post_analyze(client, seconds=3.0, client_id="reciter")
        assert second.status_code == 202
        assert second.json()["priority"] == "low"
        assert second.json()["over_quota"] is True
        for resp in (first, second):
            job = wait_for_job(
                client, resp.json()["job_id"], client_id="reciter")
            assert job["status"] == "succeeded"
