# SPDX-License-Identifier: AGPL-3.0-or-later
"""Portable interfaces (ports) for quota, job storage, and the queue.

The API layer depends only on these Protocols, never on a concrete
implementation. The default implementations are single-process and
in-memory (``DailyQuota``, ``InMemoryJobStore``, ``JobQueue``);
optional Redis/Postgres adapters (app/redis_store.py,
app/postgres_store.py, selected by ``ISGHAA_STORE_BACKEND``) honour
the same contracts — see ``docs/scaling-redis-postgres.md`` for the
schema, atomic operations, and honest limits (audio locality,
sync store calls). Their client packages are optional
(requirements-store.txt) and imported only when selected.

Contract notes every implementation must honour:

* ``QuotaPort.reserve`` is atomic: the over-quota judgement (usage
  BEFORE this reservation) and the deduction happen as one step, so
  concurrent submissions cannot race past the limit. Over quota never
  rejects — it only lowers queue priority.
* ``QuotaPort.refund`` targets the UTC day the reservation was made
  (``snapshot.quota_day``), not the day of the refund, so a job that
  fails after midnight cannot mint minutes on the new day.
* ``JobStorePort.update`` persists job mutations (status/result/...).
  The in-memory store holds live objects so it is a no-op there; a
  Redis/Postgres store must write the record (``Job.to_record()``).
  Audio bytes/paths are NEVER part of the stored record.
* ``JobQueuePort.submit`` returns a ``QueueSubmission``: the 1-based
  approximate queue position under the fairness ordering (band:
  normal/aged-low before fresh low; then per-identity fair round;
  then arrival), or an explicit refusal — global capacity/shutdown
  (``queue_full``, caller answers 503) vs the identity's own waiting
  cap (``identity_queue_limit``, caller answers 429). The caller
  refunds quota and deletes audio on either; neither is a quota
  refusal (over quota only lowers priority).
* ``IdempotencyPort.claim`` is atomic: the key-binding check, the
  fingerprint-record check, and creating the pending record happen
  as one step (lock / Lua / advisory-lock transaction), so two
  concurrent duplicate uploads cannot both be claimed. See
  app/idempotency.py for the full semantics.
"""
from __future__ import annotations

from typing import Protocol, runtime_checkable

from .idempotency import ClaimResult
from .jobs import Job, QueueSubmission
from .quota import QuotaSnapshot


@runtime_checkable
class QuotaPort(Protocol):
    """Daily analysed-minutes quota per identity (see module notes)."""

    def reserve(self, identity: str, duration_seconds: float) -> QuotaSnapshot:
        ...

    def refund(
        self,
        identity: str,
        duration_seconds: float,
        quota_day: str | None = None,
    ) -> None:
        ...

    def snapshot(self, identity: str) -> QuotaSnapshot:
        ...


@runtime_checkable
class JobStorePort(Protocol):
    """Durable job records: lookup, mutation persistence, retention."""

    def put(self, job: Job) -> None:
        ...

    def get(self, job_id: str) -> Job | None:
        ...

    def update(self, job: Job) -> None:
        ...

    def prune_finished(self, retention_seconds: float) -> int:
        ...


@runtime_checkable
class JobQueuePort(Protocol):
    """Fair gradual-priority queue + worker pool (see app/jobs.py
    module docstring for the exact scheduling key every adapter
    must honour)."""

    async def start(self) -> None:
        ...

    async def stop(self) -> list[Job]:
        """Stop workers; return queued jobs that never ran (their audio
        is already deleted; the caller refunds their quota)."""
        ...

    async def submit(self, job: Job) -> QueueSubmission:
        ...

    def get(self, job_id: str) -> Job | None:
        ...

    def prune_finished(self, retention_seconds: float) -> int:
        ...

    @property
    def depth(self) -> int:
        ...

    @property
    def running(self) -> int:
        ...


@runtime_checkable
class IdempotencyPort(Protocol):
    """Exactly-once submission records (app/idempotency.py)."""

    def claim(
        self,
        *,
        identity_hash: str,
        key_hash: str,
        fingerprint: str,
        job_id: str,
        supersede_job_id: str | None = None,
    ) -> ClaimResult:
        ...

    def complete(
        self,
        *,
        identity_hash: str,
        fingerprint: str,
        job_id: str,
        priority: str,
        over_quota: bool,
        queue_position: int,
        quota: dict,
    ) -> bool:
        ...

    def release(
        self, *, identity_hash: str, fingerprint: str, job_id: str
    ) -> bool:
        ...

    def prune_expired(self) -> int:
        ...
