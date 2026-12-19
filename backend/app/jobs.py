# SPDX-License-Identifier: AGPL-3.0-or-later
"""In-process asyncio job queue with two priorities.

Normal-priority jobs (within daily quota) run before low-priority jobs
(over quota — gradual queue, never rejected). Anti-starvation: a
low-priority job waiting longer than ``low_priority_max_wait_seconds``
is promoted ahead of normal jobs, so over-quota users still progress.

This is the default single-process implementation of the
``JobQueuePort`` / ``JobStorePort`` interfaces (app/ports.py);
optional Redis/Postgres adapters implement the same contracts with
shared quota/records/capacity (execution stays on the uploading
instance — audio locality; docs/scaling-redis-postgres.md). Audio
is never part of a stored job record: it lives in a worker-local
temp file and is deleted after analysis (see Job.to_record).
"""
from __future__ import annotations

import asyncio
import logging
import time
import uuid
from dataclasses import asdict, dataclass, field
from datetime import datetime, timezone
from pathlib import Path
from typing import Awaitable, Callable

from .model_port import AnalysisRequest, AnalysisResult

log = logging.getLogger("isghaa.jobs")

PRIORITY_NORMAL = "normal"
PRIORITY_LOW = "low"


@dataclass
class Job:
    request: AnalysisRequest
    audio_path: Path
    # Internal identity ("device:<id>" or "legacy:<client-id>"); a job
    # is readable only by the exact identity that submitted it.
    identity: str
    priority: str
    over_quota: bool
    id: str = field(default_factory=lambda: uuid.uuid4().hex)
    status: str = "queued"  # queued | running | succeeded | failed
    created_at: datetime = field(
        default_factory=lambda: datetime.now(timezone.utc)
    )
    started_at: datetime | None = None
    finished_at: datetime | None = None
    enqueued_monotonic: float = field(default_factory=time.monotonic)
    result: AnalysisResult | None = None
    error: str | None = None
    audio_deleted: bool = False
    # UTC day the quota reservation belongs to (refund target).
    quota_day: str | None = None
    # Durable-queue bookkeeping (Redis/Postgres adapters): which
    # instance accepted the upload (only it holds the audio temp
    # file, so only it may claim the job) and when it was enqueued.
    # Not part of to_record(); stores keep them as key/column data.
    instance_id: str | None = None
    enqueued_at: datetime | None = None

    def to_record(self) -> dict:
        """Serializable record for a durable JobStorePort (Redis hash /
        Postgres row — see docs/scaling-redis-postgres.md).

        Deliberately excludes ``audio_path`` and any audio bytes: a
        durable store must never become a recording archive. In a
        multi-worker deployment the audio handoff is a short-lived,
        worker-local temp file (or TTL'd object deleted after
        analysis), referenced outside this record.
        """
        return {
            "id": self.id,
            "identity": self.identity,
            "priority": self.priority,
            "over_quota": self.over_quota,
            "status": self.status,
            "request": asdict(self.request),
            "result": (
                {
                    "model_name": self.result.model_name,
                    "is_fake": self.result.is_fake,
                    "warnings": list(self.result.warnings),
                    "errors": [asdict(e) for e in self.result.errors],
                    # Coverage counts (contract v3): dropping them here
                    # silently lost them on every durable-store read.
                    "reference_word_count": self.result.reference_word_count,
                    "reference_phoneme_count": (
                        self.result.reference_phoneme_count
                    ),
                    "predicted_phoneme_count": (
                        self.result.predicted_phoneme_count
                    ),
                }
                if self.result is not None
                else None
            ),
            "error": self.error,
            "audio_deleted": self.audio_deleted,
            "quota_day": self.quota_day,
            "created_at": self.created_at.isoformat(),
            "started_at": self.started_at.isoformat() if self.started_at else None,
            "finished_at": (
                self.finished_at.isoformat() if self.finished_at else None
            ),
        }


def choose_next(
    waiting: list[Job], now_monotonic: float, low_max_wait_seconds: float
) -> Job | None:
    """Pick the next job to run (pure function, unit-tested)."""
    if not waiting:
        return None
    oldest = waiting[0]  # waiting is kept in arrival order
    if (
        oldest.priority == PRIORITY_LOW
        and now_monotonic - oldest.enqueued_monotonic >= low_max_wait_seconds
    ):
        return oldest  # anti-starvation promotion
    for job in waiting:
        if job.priority == PRIORITY_NORMAL:
            return job
    return oldest


class InMemoryJobStore:
    """JobStorePort implementation holding live Job objects.

    ``update`` is a no-op here because mutations are already visible
    through the shared object; a Redis/Postgres store persists
    ``job.to_record()`` instead. Callers must still call it at every
    transition so swapping the store needs no API-layer changes.
    """

    def __init__(self) -> None:
        self._jobs: dict[str, Job] = {}

    def put(self, job: Job) -> None:
        self._jobs[job.id] = job

    def get(self, job_id: str) -> Job | None:
        return self._jobs.get(job_id)

    def update(self, job: Job) -> None:
        self._jobs[job.id] = job

    def prune_finished(self, retention_seconds: float) -> int:
        """Evict finished jobs older than retention (results are user
        data; keeping them forever is both a leak and unbounded RAM)."""
        now = datetime.now(timezone.utc)
        stale = [
            jid for jid, job in self._jobs.items()
            if job.finished_at is not None
            and (now - job.finished_at).total_seconds() > retention_seconds
        ]
        for jid in stale:
            del self._jobs[jid]
        return len(stale)


class JobQueue:
    """Bounded waiting queue + fixed pool of async workers.

    Implements JobQueuePort; job records live in the injected
    JobStorePort (in-memory by default).
    """

    def __init__(
        self,
        *,
        max_concurrency: int,
        max_size: int,
        low_priority_max_wait_seconds: float,
        handler: Callable[[Job], Awaitable[None]],
        store=None,  # JobStorePort (app/ports.py); in-memory default
    ) -> None:
        self._max_concurrency = max_concurrency
        self._max_size = max_size
        self._low_max_wait = low_priority_max_wait_seconds
        self._handler = handler
        self.store = store or InMemoryJobStore()
        self._waiting: list[Job] = []
        self._running = 0
        self._condition = asyncio.Condition()
        self._workers: list[asyncio.Task] = []
        self._closed = False

    # -- lifecycle -----------------------------------------------------
    async def start(self) -> None:
        self._closed = False
        self._workers = [
            asyncio.create_task(self._worker(), name=f"isghaa-worker-{i}")
            for i in range(self._max_concurrency)
        ]

    async def stop(self) -> list[Job]:
        """Stop workers. Queued-but-never-run jobs still hold audio on
        disk: delete it, mark them terminally failed (never leave a
        job stuck in "queued" forever), and return them so the caller
        can refund their quota reservations."""
        # Close under the condition lock first: a submit racing
        # shutdown must either land in `dropped` (audio deleted,
        # quota refunded by the caller) or be refused — never
        # append after the snapshot and sit queued forever with
        # its audio on disk and no worker left to run it.
        async with self._condition:
            self._closed = True
            dropped = list(self._waiting)
            self._waiting.clear()
        for job in dropped:
            job.audio_path.unlink(missing_ok=True)
            job.audio_deleted = not job.audio_path.exists()
            job.status = "failed"
            job.error = "SERVICE_SHUTDOWN"
            job.finished_at = datetime.now(timezone.utc)
            try:
                self.store.update(job)
            except Exception:
                log.exception("job store update failed for job %s", job.id)
        for task in self._workers:
            task.cancel()
        for task in self._workers:
            try:
                await task
            except asyncio.CancelledError:
                pass
        self._workers = []
        return dropped

    # -- producer / lookup ---------------------------------------------
    async def submit(self, job: Job) -> int | None:
        """Enqueue; return 1-based queue position, or None if full
        (or shutting down — the caller refunds and deletes the
        audio either way)."""
        async with self._condition:
            if self._closed or len(self._waiting) >= self._max_size:
                return None
            self.store.put(job)
            self._waiting.append(job)
            position = self._position_locked(job)
            self._condition.notify()
            return position

    def get(self, job_id: str) -> Job | None:
        return self.store.get(job_id)

    def prune_finished(self, retention_seconds: float) -> int:
        return self.store.prune_finished(retention_seconds)

    @property
    def depth(self) -> int:
        return len(self._waiting)

    @property
    def running(self) -> int:
        return self._running

    def _position_locked(self, job: Job) -> int:
        """Approximate position: jobs that would be picked before it."""
        ahead = 0
        for other in self._waiting:
            if other is job:
                break
            if job.priority == PRIORITY_NORMAL and other.priority == PRIORITY_LOW:
                continue  # normal jobs overtake waiting low jobs
            ahead += 1
        return ahead + 1

    # -- workers ---------------------------------------------------------
    async def _worker(self) -> None:
        while True:
            async with self._condition:
                while not self._waiting:
                    await self._condition.wait()
                job = choose_next(
                    self._waiting, time.monotonic(), self._low_max_wait
                )
                assert job is not None
                self._waiting.remove(job)
                self._running += 1
            try:
                await self._handler(job)
            except asyncio.CancelledError:
                raise  # shutdown: handler already cleaned up/refunded
            except Exception:
                # A handler bug must not silently kill a worker and
                # shrink concurrency; the job record carries the error.
                log.exception("job handler failed for job %s", job.id)
            finally:
                self._running -= 1
                try:
                    self.store.update(job)
                except Exception:
                    log.exception(
                        "job store update failed for job %s", job.id)


# Explicit name for the current local implementation of JobQueuePort.
InMemoryJobQueue = JobQueue
