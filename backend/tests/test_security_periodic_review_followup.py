# SPDX-License-Identifier: AGPL-3.0-or-later
"""Follow-up specialist review of the periodic backend security
layer (layer 6). Defects reproduced against the layer-6 code:

* aggregate-rejected identity rotation still minted a fresh
  per-identity rate-limiter bucket per request (the per-identity
  hit was recorded before the aggregate check), so one IP grew
  the limiter dict without bound while nominally rate-limited;
  distinct-key growth (rotating IPs) had no hard cap either;
* job polling (GET /v1/jobs/*) was unlimited, and on the
  Postgres backend every poll queues on the single
  shared-connection lock;
* retention pruning ran only on submit/poll, so finished
  results and idempotency records outlived their retention
  window indefinitely on an idle service.
"""
import time
from collections import deque

from fastapi.testclient import TestClient

from app.config import Settings
from app.main import _RateLimiter, create_app
from tests.conftest import make_wav_bytes


def test_aggregate_rejected_rotation_mints_no_buckets(tmp_audio_dir):
    # Per-identity 2/min, aggregate 6/min: after the aggregate
    # fills, rotating fresh identities must be rejected WITHOUT
    # creating per-identity buckets for them.
    settings = Settings(
        tmp_dir=tmp_audio_dir, allow_unauthenticated=True,
        rate_limit_per_minute=2,
    )
    app = create_app(settings)
    with TestClient(app) as client:
        def submit(identity):
            return client.post(
                "/v1/analyze",
                files={"file": ("r.wav", make_wav_bytes(1.0),
                                "audio/wav")},
                data={"surah": 1, "ayah_start": 1, "ayah_end": 1},
                headers={"X-Client-Id": identity},
            ).status_code

        for identity in ("a", "b", "c"):
            assert submit(identity) == 202
            assert submit(identity) == 202
        # Aggregate full: 200 fresh identities, all rejected.
        for i in range(200):
            assert submit(f"rot-{i}") == 429
    # White-box: reach the guard's limiters through the middleware
    # stack and prove rotation created no buckets. (Guard is the
    # outermost user middleware added last-but-one; walk the stack
    # by attribute instead of assuming positions.)
    stack = app.middleware_stack
    guard = None
    while stack is not None:
        if hasattr(stack, "_limiter") and hasattr(stack, "_ip_limiter"):
            guard = stack
            break
        stack = getattr(stack, "app", None)
    assert guard is not None
    assert len(guard._limiter._hits) == 3
    assert len(guard._ip_limiter._hits) == 1


def test_rate_limiter_bucket_cap_bounds_memory():
    limiter = _RateLimiter(20)
    now = time.monotonic()
    for i in range(_RateLimiter._MAX_BUCKETS):
        limiter._hits[(f"192.0.2.{i % 256}", f"id-{i}")] = deque([now])
    limiter._last_cleanup = now  # cleanup throttled: nothing idle
    # A brand-new key is refused instead of growing the dict...
    assert limiter.allow(("198.51.100.7", "new")) is not None
    assert len(limiter._hits) == _RateLimiter._MAX_BUCKETS
    # ...while a known key under its limit keeps working.
    assert limiter.allow(("192.0.2.0", "id-0")) is None


def test_job_polling_rate_limited(tmp_audio_dir):
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    app = create_app(settings)
    # Shrink the poll caps white-box so the test stays fast; the
    # production values (300/900 per minute) are far above app
    # polling and would need hundreds of requests to trip.
    with TestClient(app) as client:
        assert client.get("/health").status_code == 200
        stack = app.middleware_stack
        guard = None
        while stack is not None:
            if hasattr(stack, "_poll_limiter"):
                guard = stack
                break
            stack = getattr(stack, "app", None)
        assert guard is not None
        guard._poll_limiter._limit = 3
        guard._poll_ip_limiter._limit = 5
        codes = [
            client.get("/v1/jobs/" + "0" * 32).status_code
            for _ in range(4)
        ]
        # 404 (unknown job, owner-scoped) until the cap, then 429.
        assert codes == [404, 404, 404, 429]
        response = client.get("/v1/jobs/" + "0" * 32)
        assert response.status_code == 429
        assert response.json()["detail"]["code"] == "RATE_LIMITED"
        assert "retry-after" in response.headers


def test_retention_prune_runs_at_startup_without_traffic(tmp_audio_dir):
    settings = Settings(tmp_dir=tmp_audio_dir, allow_unauthenticated=True)
    app = create_app(settings)
    calls = [0]
    original = app.state.queue.prune_finished

    def counting(retention):
        calls[0] += 1
        return original(retention)

    app.state.queue.prune_finished = counting
    with TestClient(app):
        # No submit/poll happened: startup prune already ran, so
        # expired results do not wait for user traffic to expire.
        assert calls[0] >= 1
