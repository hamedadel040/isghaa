# SPDX-License-Identifier: AGPL-3.0-or-later
"""Daily analysed-minutes quota per user/device.

Policy (proposed): 30 minutes/day at normal priority. Exceeding the
quota NEVER rejects a request — the job is queued at lower priority
(gradual queue) and the response says so explicitly.

In-memory and per-process: correct for a single instance, and the
default. It implements ``QuotaPort`` (app/ports.py); the optional
Redis/Postgres adapters implement the same contract for multiple
instances — schema and atomic operations in
docs/scaling-redis-postgres.md.
"""
from __future__ import annotations

import math
import threading
from dataclasses import dataclass
from datetime import date, datetime, timezone


def _charged_seconds(duration_seconds: float) -> float:
    # A negative reservation would mint quota and a NaN would
    # poison the day's counter (every comparison false, so
    # over_quota never trips again that day). The HTTP layer
    # validates duration before reserving; the port refuses
    # nonsense itself so no caller can bypass the 30-minute
    # policy through a crafted duration.
    if not math.isfinite(duration_seconds) or duration_seconds < 0:
        raise ValueError("duration_seconds must be finite and >= 0")
    return math.ceil(duration_seconds * 1000) / 1000.0


@dataclass(frozen=True)
class QuotaSnapshot:
    daily_limit_minutes: float
    used_minutes: float
    remaining_minutes: float
    over_quota: bool
    # UTC day (ISO date) this reservation belongs to. Refunds must
    # target this day, not the refund day (midnight-crossing jobs).
    quota_day: str = ""


class DailyQuota:
    def __init__(self, daily_limit_minutes: float) -> None:
        if not math.isfinite(daily_limit_minutes) or (
            daily_limit_minutes <= 0
        ):
            raise ValueError(
                "daily_limit_minutes must be positive and finite")
        self._limit_seconds = daily_limit_minutes * 60.0
        self._used: dict[tuple[str, date], float] = {}
        self._lock = threading.Lock()
        self._last_cleanup_day: date | None = None

    def _key(
        self, identity: str, day: date | None = None
    ) -> tuple[str, date]:
        return (
            identity,
            day if day is not None
            else datetime.now(timezone.utc).date(),
        )

    def _snapshot_locked(
        self,
        identity: str,
        over_quota: bool | None = None,
        day: date | None = None,
    ) -> QuotaSnapshot:
        # One day for the whole snapshot: re-reading the clock per
        # field let a midnight crossing between the deduction and
        # the snapshot report the NEW day's usage (0) and quota_day
        # for a reservation charged to the old day, so the refund
        # then targeted a day with no entry.
        day = day if day is not None else datetime.now(timezone.utc).date()
        used = self._used.get((identity, day), 0.0)
        return QuotaSnapshot(
            daily_limit_minutes=self._limit_seconds / 60.0,
            used_minutes=round(used / 60.0, 4),
            remaining_minutes=round(max(0.0, self._limit_seconds - used) / 60.0, 4),
            over_quota=(used >= self._limit_seconds)
            if over_quota is None
            else over_quota,
            quota_day=day.isoformat(),
        )

    def reserve(self, identity: str, duration_seconds: float) -> QuotaSnapshot:
        """Deduct ``duration_seconds`` up front (prevents race bypass).

        ``used/remaining`` reflect the state AFTER deduction, while
        ``over_quota`` is judged on the state BEFORE it: a job that
        starts within the quota keeps normal priority even if it crosses
        the line; jobs after the quota is exhausted go to low priority
        instead of being rejected.
        """
        with self._lock:
            today = datetime.now(timezone.utc).date()
            # Rotating identities must not grow this dict forever;
            # sweep stale days once per day change, not per request.
            if self._last_cleanup_day != today:
                self._last_cleanup_day = today
                for stale in [k for k in self._used if k[1] != today]:
                    del self._used[stale]
            key = self._key(identity, today)
            used_before = self._used.get(key, 0.0)
            # Charge whole milliseconds (ceil), matching the
            # Redis/Postgres adapters: a sub-ms segment is never
            # free, and reserve/refund agree exactly.
            self._used[key] = used_before + _charged_seconds(
                duration_seconds)
            return self._snapshot_locked(
                identity,
                over_quota=used_before >= self._limit_seconds,
                day=today,
            )

    def refund(
        self,
        identity: str,
        duration_seconds: float,
        quota_day: str | None = None,
    ) -> None:
        """Give minutes back when analysis fails or cannot be queued.

        ``quota_day`` is the reservation day from the snapshot; a
        refund landing after midnight must not reduce the new day's
        usage. Unknown/malformed days fall back to today (the
        reservation day is server-generated, so this is defensive).
        """
        try:
            day = date.fromisoformat(quota_day) if quota_day else None
        except ValueError:
            day = None
        with self._lock:
            key = (identity, day) if day else self._key(identity)
            if key in self._used:
                self._used[key] = max(
                    0.0,
                    self._used[key] - _charged_seconds(duration_seconds),
                )

    def snapshot(self, identity: str) -> QuotaSnapshot:
        with self._lock:
            return self._snapshot_locked(identity)


# Explicit name for the current local implementation of QuotaPort.
InMemoryDailyQuota = DailyQuota
