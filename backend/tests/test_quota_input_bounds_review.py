# SPDX-License-Identifier: AGPL-3.0-or-later
"""Quota port input bounds (review 2026-12-21): a negative
reservation minted quota and a NaN poisoned the in-memory day
counter so over_quota never tripped again. Every adapter now
refuses non-finite/negative durations and non-positive limits
itself, not only via the HTTP layer's duration validation."""
from __future__ import annotations

import math

import pytest

from app.postgres_store import PostgresQuota
from app.postgres_store import _to_ms as postgres_to_ms
from app.quota import DailyQuota
from app.redis_store import RedisQuota
from app.redis_store import _to_ms as redis_to_ms

BAD_DURATIONS = [-60.0, -0.001, math.nan, math.inf, -math.inf]
BAD_LIMITS = [0.0, -30.0, math.nan, math.inf]


@pytest.mark.parametrize("duration", BAD_DURATIONS)
def test_in_memory_reserve_refuses_bad_duration(duration):
    quota = DailyQuota(30.0)
    quota.reserve("device:x", 60.0)
    with pytest.raises(ValueError):
        quota.reserve("device:x", duration)
    # The refused reservation changed nothing.
    assert quota.snapshot("device:x").used_minutes == 1.0


@pytest.mark.parametrize("duration", BAD_DURATIONS)
def test_in_memory_refund_refuses_bad_duration(duration):
    quota = DailyQuota(30.0)
    quota.reserve("device:x", 60.0)
    with pytest.raises(ValueError):
        quota.refund("device:x", duration)
    assert quota.snapshot("device:x").used_minutes == 1.0


@pytest.mark.parametrize("limit", BAD_LIMITS)
def test_in_memory_refuses_bad_limit(limit):
    with pytest.raises(ValueError):
        DailyQuota(limit)


@pytest.mark.parametrize("to_ms", [redis_to_ms, postgres_to_ms])
@pytest.mark.parametrize("duration", BAD_DURATIONS)
def test_durable_adapters_refuse_bad_duration(to_ms, duration):
    with pytest.raises(ValueError):
        to_ms(duration)


class _ExplodingClient:
    """Any store round-trip fails the test: validation happens
    before the shared counter is touched."""

    def eval(self, *args, **kwargs):  # noqa: A003 - redis-py name
        raise AssertionError("store must not be touched")

    def cursor(self):
        raise AssertionError("store must not be touched")


@pytest.mark.parametrize("duration", BAD_DURATIONS)
def test_redis_reserve_validates_before_store(duration):
    quota = RedisQuota(_ExplodingClient(), 30.0)
    with pytest.raises(ValueError):
        quota.reserve("device:x", duration)
    with pytest.raises(ValueError):
        quota.refund("device:x", duration)


@pytest.mark.parametrize("duration", BAD_DURATIONS)
def test_postgres_reserve_validates_before_store(duration):
    quota = PostgresQuota(_ExplodingClient(), 30.0)
    with pytest.raises(ValueError):
        quota.reserve("device:x", duration)
    with pytest.raises(ValueError):
        quota.refund("device:x", duration)


@pytest.mark.parametrize("limit", BAD_LIMITS)
def test_durable_adapters_refuse_bad_limit(limit):
    with pytest.raises(ValueError):
        RedisQuota(_ExplodingClient(), limit)
    with pytest.raises(ValueError):
        PostgresQuota(_ExplodingClient(), limit)
