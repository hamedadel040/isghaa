# SPDX-License-Identifier: AGPL-3.0-or-later
"""In-process asyncio job queue: gradual priority + per-user fairness.

Scheduling key, identical in the Redis/Postgres adapters:

1. **Band** — normal jobs (within the 30-minute daily quota) and
   low-priority jobs (over quota — gradual queue, never rejected for
   quota) that have waited at least ``low_priority_max_wait_seconds``
   share band 0; fresh low jobs are band 1. Anti-starvation aging
   therefore promotes an over-quota job into the normal band instead
   of letting a whole aged low backlog burst ahead of every normal
   job (the pre-fairness rule did exactly that once the oldest job
   was an aged low one). As a hard bound, any job waiting at least
   twice that threshold enters band -1 ahead of both: fair-round
   ordering alone could otherwise let an endless stream of round-0
   arrivals starve a high-round job forever under sustained
   overload, so maximum wait stays bounded by the aged backlog.
2. **Fair round** — stamped at submit time as the number of jobs the
   same identity already had waiting or running. A first job from a
   new identity (round 0) runs before another identity's second,
   third, … queued job, so one flooding identity cannot monopolise
   the workers or push a later arrival behind its whole backlog.
   The stamp is static (not recomputed at claim time): recomputing
   would collapse back to FIFO, because after the flooder's first
   job is claimed its next job would again look like a "first" job.
3. **Arrival order** breaks remaining ties (FIFO within a round).

Admission is bounded twice: the global waiting capacity
(``max_size``) and a per-identity waiting cap
(``max_waiting_per_identity``), so one identity cannot fill the
whole queue (and its on-disk audio) and get everyone else refused.
Refusals are explicit and distinguishable (``QueueSubmission``):
global capacity/shutdown vs the identity's own cap. Neither is a
quota refusal — over-quota jobs are still accepted at low priority
whenever both caps have room.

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
import math
import time
import uuid
from dataclasses import asdict, dataclass, field
from datetime import datetime, timezone
from pathlib import Path
from typing import Awaitable, Callable

from .log_safety import install_log_safety
from .model_port import AnalysisRequest, AnalysisResult

install_log_safety()
log = logging.getLogger("isghaa.jobs")

PRIORITY_NORMAL = "normal"
PRIORITY_LOW = "low"

# QueueSubmission.refusal values (fixed vocabulary, never user input).
REFUSAL_QUEUE_FULL = "queue_full"  # global capacity, or shutting down
REFUSAL_IDENTITY_LIMIT = "identity_queue_limit"  # own waiting cap

# Default per-identity waiting cap (config overrides it). 16 waiting
# segments is far above interactive recitation (submit, listen,
# submit) while bounding one identity to 16/1000 of the default
# global queue and its queued-audio disk footprint.
DEFAULT_MAX_WAITING_PER_IDENTITY = 16

# Default hard ceiling on queue wait (config overrides it). Past
# it a queued job fails as QUEUE_WAIT_TIMEOUT (audio deleted,
# quota refunded via on_dropped): a recording must not sit on
# disk waiting for days behind a deep queue.
DEFAULT_QUEUE_MAX_WAIT_SECONDS = 3600.0


def delete_audio_file(path: Path) -> bool:
    """Delete a temp audio file; True only when it is confirmed gone.

    Never raises: a deletion failure (permissions, a directory
    planted at the path, a dying filesystem) must not break the
    caller's terminal-state transition, quota refund, or retention
    pruning, nor mask the original request error — the job record
    then honestly reports ``audio_deleted=False`` and the startup
    orphan sweep retries the file. The path is never logged.
    """
    try:
        path.unlink(missing_ok=True)
    except OSError:
        log.warning("could not delete a temp audio file")
        return False
    return not path.exists()


@dataclass(frozen=True)
class QueueSubmission:
    """Result of ``JobQueuePort.submit``.

    Exactly one of ``position`` (accepted; 1-based approximate queue
    position under the fairness ordering at submit time) and
    ``refusal`` (one of the REFUSAL_* constants) is set. The caller
    refunds quota and deletes the audio on any refusal.
    """

    position: int | None = None
    refusal: str | None = None

    @property
    def accepted(self) -> bool:
        return self.position is not None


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
    # Fairness round stamped by the queue at submit time (see module
    # docstring). Queue bookkeeping only: not part of to_record();
    # Redis carries it in the queue member, Postgres in a column.
    fair_round: int = 0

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


def scheduling_band(
    priority: str, waited_seconds: float, low_max_wait_seconds: float
) -> int:
    """-1 = hard-aged (waited >= 2x the anti-starvation threshold,
    any priority: bounded-wait guarantee), 0 = normal or aged-low,
    1 = fresh low."""
    if waited_seconds >= 2 * low_max_wait_seconds:
        return -1
    if priority == PRIORITY_LOW and waited_seconds < low_max_wait_seconds:
        return 1
    return 0


def choose_next(
    waiting: list[Job], now_monotonic: float, low_max_wait_seconds: float
) -> Job | None:
    """Pick the next job to run (pure function, unit-tested).

    Minimum by (band, fair_round, arrival index); ``waiting`` is kept
    in arrival order. O(len(waiting)) per claim — bounded by the
    global queue cap (default 1000), trivial next to one analysis.
    """
    if not waiting:
        return None
    return min(
        enumerate(waiting),
        key=lambda pair: (
            scheduling_band(
                pair[1].priority,
                now_monotonic - pair[1].enqueued_monotonic,
                low_max_wait_seconds,
            ),
            pair[1].fair_round,
            pair[0],
        ),
    )[1]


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
        max_waiting_per_identity: int = DEFAULT_MAX_WAITING_PER_IDENTITY,
        queue_max_wait_seconds: float = DEFAULT_QUEUE_MAX_WAIT_SECONDS,
        on_dropped: Callable[[Job], None] | None = None,
    ) -> None:
        if max_waiting_per_identity <= 0:
            raise ValueError("max_waiting_per_identity must be positive")
        if not math.isfinite(queue_max_wait_seconds) or (
            queue_max_wait_seconds <= 0
        ):
            raise ValueError(
                "queue_max_wait_seconds must be positive and finite")
        self._max_concurrency = max_concurrency
        self._max_size = max_size
        self._max_waiting_per_identity = max_waiting_per_identity
        self._low_max_wait = low_priority_max_wait_seconds
        self._handler = handler
        self._queue_max_wait = queue_max_wait_seconds
        self._on_dropped = on_dropped
        self.store = store or InMemoryJobStore()
        self._waiting: list[Job] = []
        self._running = 0
        # Running jobs per identity, for the fair-round stamp. Only
        # identities with a job actually running appear, and entries
        # are removed at zero — rotating identities cannot grow it.
        self._running_by_identity: dict[str, int] = {}
        self._condition = asyncio.Condition()
        self._workers: list[asyncio.Task] = []
        self._reaper: asyncio.Task | None = None
        self._closed = False

    # -- lifecycle -----------------------------------------------------
    async def start(self) -> None:
        if self._workers:
            # Already running: a second start (re-entered lifespan)
            # must not spawn a duplicate worker pool that stop()
            # can no longer cancel (it only tracks the newest
            # list), silently doubling model concurrency.
            return
        if self._closed:
            # Restart after stop: fresh condition, because after a
            # stop on a previous event loop the old one may be
            # bound to that loop. (First start keeps the original
            # so a submit that raced ahead of start() still
            # notifies the workers through the same condition.)
            self._condition = asyncio.Condition()
        self._closed = False
        self._workers = [
            asyncio.create_task(self._worker(), name=f"isghaa-worker-{i}")
            for i in range(self._max_concurrency)
        ]
        self._reaper = asyncio.create_task(
            self._expire_loop(), name="isghaa-queue-expiry")

    def _fail_waiting(self, job: Job, error: str) -> None:
        job.audio_deleted = delete_audio_file(job.audio_path)
        job.status = "failed"
        job.error = error
        job.finished_at = datetime.now(timezone.utc)
        try:
            self.store.update(job)
        except Exception:
            log.exception("job store update failed for job %s", job.id)

    async def expire_waiting(self) -> list[Job]:
        """Fail jobs that waited past the ceiling (audio deleted,
        quota refunded via on_dropped). Removal under the
        condition lock races worker claims safely: a job is
        either claimed, expired, or stop()-dropped, never two."""
        now = time.monotonic()
        async with self._condition:
            expired = [
                job for job in self._waiting
                if now - job.enqueued_monotonic >= self._queue_max_wait
            ]
            for job in expired:
                self._waiting.remove(job)
        for job in expired:
            self._fail_waiting(job, "QUEUE_WAIT_TIMEOUT")
            log.warning(
                "job %s expired in queue after %.3fs; audio deleted, "
                "quota refunded", job.id, self._queue_max_wait)
            if self._on_dropped is not None:
                try:
                    self._on_dropped(job)
                except Exception:
                    log.exception("on_dropped failed for job %s", job.id)
        return expired

    async def _expire_loop(self) -> None:
        interval = min(30.0, max(0.05, self._queue_max_wait / 4))
        while not self._closed:
            await asyncio.sleep(interval)
            if self._closed:
                break
            try:
                await self.expire_waiting()
            except asyncio.CancelledError:
                raise
            except Exception:
                log.exception("queue expiry sweep failed; retrying")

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
            # Wake idle workers so they observe the closed, drained
            # queue and exit on their own (cancellation below is
            # for workers busy in a handler).
            self._condition.notify_all()
        if self._reaper is not None:
            self._reaper.cancel()
            try:
                await self._reaper
            except asyncio.CancelledError:
                pass
            self._reaper = None
        for job in dropped:
            self._fail_waiting(job, "SERVICE_SHUTDOWN")
        for task in self._workers:
            task.cancel()
        for task in self._workers:
            try:
                await task
            except asyncio.CancelledError:
                pass
            except Exception:
                # A worker whose handler raised something other
                # than CancelledError during shutdown (e.g. the
                # quota-refund store failing) must not abort
                # stop(): the remaining workers, the queued-job
                # drain, and the caller's refunds still have to run.
                log.exception("worker raised during shutdown")
        self._workers = []
        return dropped

    # -- producer / lookup ---------------------------------------------
    async def submit(self, job: Job) -> QueueSubmission:
        """Enqueue, or refuse explicitly (global capacity/shutdown
        first, then the identity's own waiting cap — the caller
        refunds quota and deletes the audio on any refusal).

        Capacity check, fair-round stamp, and append happen under
        the condition lock as one step, so concurrent submissions
        from one identity cannot race past its cap or share a round.
        """
        async with self._condition:
            if self._closed or len(self._waiting) >= self._max_size:
                return QueueSubmission(refusal=REFUSAL_QUEUE_FULL)
            own_waiting = sum(
                1 for other in self._waiting
                if other.identity == job.identity
            )
            if own_waiting >= self._max_waiting_per_identity:
                return QueueSubmission(refusal=REFUSAL_IDENTITY_LIMIT)
            job.enqueued_monotonic = time.monotonic()
            job.fair_round = own_waiting + self._running_by_identity.get(
                job.identity, 0)
            self.store.put(job)
            self._waiting.append(job)
            position = self._position_locked(job)
            self._condition.notify()
            return QueueSubmission(position=position)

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
        """Approximate position under the fairness ordering *now*:
        waiting jobs whose (band, fair_round, arrival) key sorts
        before this job's. Snapshot only — a fresh low job's band
        improves as it ages, and later arrivals with a lower fair
        round may legitimately pass a high-round job, so the real
        wait can differ in both directions. Running jobs are not
        counted (position 1 = next to be claimed)."""
        now = time.monotonic()
        own_key = (
            scheduling_band(
                job.priority,
                now - job.enqueued_monotonic,
                self._low_max_wait,
            ),
            job.fair_round,
        )
        ahead = 0
        for other in self._waiting:
            if other is job:
                break
            other_key = (
                scheduling_band(
                    other.priority,
                    now - other.enqueued_monotonic,
                    self._low_max_wait,
                ),
                other.fair_round,
            )
            # Earlier arrival wins key ties, and every job scanned
            # here arrived earlier than `job`.
            if other_key <= own_key:
                ahead += 1
        return ahead + 1

    # -- workers ---------------------------------------------------------
    async def _worker(self) -> None:
        while True:
            async with self._condition:
                while not self._waiting and not self._closed:
                    await self._condition.wait()
                if not self._waiting:
                    # Closed and drained. Cancellation is not the
                    # only way out: a handler that converts the
                    # shutdown CancelledError into another exception
                    # (e.g. its quota-refund store failing) is caught
                    # below and loops back here — without this exit
                    # the worker waited forever and stop() hung.
                    return
                job = choose_next(
                    self._waiting, time.monotonic(), self._low_max_wait
                )
                assert job is not None
                self._waiting.remove(job)
                self._running += 1
                self._running_by_identity[job.identity] = (
                    self._running_by_identity.get(job.identity, 0) + 1
                )
            try:
                await self._handler(job)
            except asyncio.CancelledError:
                raise  # shutdown: handler already cleaned up/refunded
            except Exception:
                # A handler bug must not silently kill a worker and
                # shrink concurrency; the job record carries the error.
                log.exception("job handler failed for job %s", job.id)
            finally:
                # No await in this block: on the single event loop it
                # cannot interleave with a submit stamping fair_round.
                self._running -= 1
                remaining = self._running_by_identity.get(
                    job.identity, 1) - 1
                if remaining > 0:
                    self._running_by_identity[job.identity] = remaining
                else:
                    self._running_by_identity.pop(job.identity, None)
                try:
                    self.store.update(job)
                except Exception:
                    log.exception(
                        "job store update failed for job %s", job.id)


# Explicit name for the current local implementation of JobQueuePort.
InMemoryJobQueue = JobQueue
