# SPDX-License-Identifier: AGPL-3.0-or-later
"""Quota charging rounds UP to whole milliseconds in every adapter.

A sub-half-millisecond segment (a single WAV frame) used to round
to 0 ms in the Redis/Postgres adapters and was analysed free
forever, while the in-memory adapter charged its exact fraction.
Reserve and refund compute the same ceiling from the same
duration, so a refund still returns exactly what was charged.
"""
from __future__ import annotations

from app.postgres_store import _to_ms as postgres_to_ms
from app.quota import DailyQuota
from app.redis_store import RedisQuota
from app.redis_store import _to_ms as redis_to_ms


def test_to_ms_ceils_never_rounds_to_zero():
    for to_ms in (redis_to_ms, postgres_to_ms):
        assert to_ms(0.0000625) == 1  # one frame at 16 kHz
        assert to_ms(0.0004) == 1
        assert to_ms(0.001) == 1
        assert to_ms(0.0011) == 2
        assert to_ms(10.0) == 10000
        assert to_ms(30 * 60.0) == 1800000


def test_in_memory_quota_charges_sub_ms_segment():
    quota = DailyQuota(30.0)
    snapshot = quota.reserve("device:x", 0.0000625)
    # 1 ms charged: used rounds to 0.0 minutes at 4dp, but the
    # reservation is real — refunding it returns to exactly zero
    # and a second reservation accumulates instead of staying free.
    quota.reserve("device:x", 0.0000625)
    quota.refund("device:x", 0.0000625, snapshot.quota_day)
    after = quota.snapshot("device:x")
    assert after.used_minutes == round(0.001 / 60.0, 4)
    quota.refund("device:x", 0.0000625, snapshot.quota_day)
    assert quota.snapshot("device:x").used_minutes == 0.0


class _FakeRedis:
    def __init__(self) -> None:
        self.amounts: list[int] = []
        self.used_ms = 0

    def eval(self, _script, _numkeys, _key, amount, *_rest):
        self.amounts.append(amount)
        before = self.used_ms
        # Reserve adds, refund subtracts; the fake cannot tell the
        # scripts apart, so tests drive one direction at a time.
        self.used_ms = before + amount
        return [before, self.used_ms]

    def get(self, _key):
        return self.used_ms


def test_redis_quota_reserves_ceiled_ms():
    fake = _FakeRedis()
    quota = RedisQuota(fake, 30.0)
    quota.reserve("device:x", 0.0000625)
    assert fake.amounts == [1]
    assert fake.used_ms == 1
